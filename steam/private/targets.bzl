SteamDepotInfo = provider(fields = ["entries"])
SteamAppInfo = provider(fields = ["entries"])

_MTREE_TIME = "1672560000"
_TAR_TOOLCHAIN = "@tar.bzl//tar/toolchain:type"
_COMPRESS_EXT = {"": ".tar", "gzip": ".tar.gz", "zstd": ".tar.zst"}

_BYTES_1_TO_255 = (
    "\001\002\003\004\005\006\007\010\011\012\013\014\015\016\017" +
    "\020\021\022\023\024\025\026\027\030\031\032\033\034\035\036\037" +
    "\040\041\042\043\044\045\046\047\050\051\052\053\054\055\056\057" +
    "\060\061\062\063\064\065\066\067\070\071\072\073\074\075\076\077" +
    "\100\101\102\103\104\105\106\107\110\111\112\113\114\115\116\117" +
    "\120\121\122\123\124\125\126\127\130\131\132\133\134\135\136\137" +
    "\140\141\142\143\144\145\146\147\150\151\152\153\154\155\156\157" +
    "\160\161\162\163\164\165\166\167\170\171\172\173\174\175\176\177" +
    "\200\201\202\203\204\205\206\207\210\211\212\213\214\215\216\217" +
    "\220\221\222\223\224\225\226\227\230\231\232\233\234\235\236\237" +
    "\240\241\242\243\244\245\246\247\250\251\252\253\254\255\256\257" +
    "\260\261\262\263\264\265\266\267\270\271\272\273\274\275\276\277" +
    "\300\301\302\303\304\305\306\307\310\311\312\313\314\315\316\317" +
    "\320\321\322\323\324\325\326\327\330\331\332\333\334\335\336\337" +
    "\340\341\342\343\344\345\346\347\350\351\352\353\354\355\356\357" +
    "\360\361\362\363\364\365\366\367\370\371\372\373\374\375\376\377"
)

_VIS_ESCAPES = {
    ch: ch if (33 <= i + 1 and i + 1 <= 126 and ch not in "#=\\") else "\\" + ("00" + ("%o" % (i + 1)))[-3:]
    for i, ch in enumerate(_BYTES_1_TO_255.elems())
}

def _vis_encode(s):
    return "".join([_VIS_ESCAPES[ch] for ch in s.elems()])

def _render_mtree(entries, package_dir, owner, group):
    prefix = package_dir.strip("/")
    attrs = "uid={} gid={} time={}".format(owner, group, _MTREE_TIME)
    lines = ["#mtree"]
    seen_dirs = {}
    for path, mode, f in entries:
        full = prefix + "/" + path if prefix else path
        parts = full.split("/")
        for i in range(1, len(parts)):
            d = "/".join(parts[:i]) + "/"
            if d not in seen_dirs:
                seen_dirs[d] = True
                lines.append("{} {} mode=0755 type=dir nlink=1".format(_vis_encode(d), attrs))
        lines.append("{} {} mode={} type=file nlink=1 content={}".format(
            _vis_encode(full),
            attrs,
            mode,
            _vis_encode(f.path),
        ))
    return "\n".join(lines) + "\n"

def _steam_depot_files_impl(ctx):
    exec_set = {p: True for p in ctx.attr.executables}
    pkg_prefix = "/".join([p for p in [ctx.label.workspace_root, ctx.label.package, ctx.attr.strip_prefix] if p]) + "/"
    entries = []
    for f in ctx.files.srcs:
        prefix = f.root.path + "/" + pkg_prefix if f.root.path else pkg_prefix
        if not f.path.startswith(prefix):
            fail("File '{}' is outside strip_prefix '{}'".format(f.path, prefix))
        rel = f.path[len(prefix):]
        entries.append((rel, "0755" if rel in exec_set else "0644", f))
    return [SteamDepotInfo(entries = entries)]

steam_depot_files = rule(
    implementation = _steam_depot_files_impl,
    attrs = {
        "srcs": attr.label_list(allow_files = True),
        "strip_prefix": attr.string(mandatory = True),
        "executables": attr.string_list(),
    },
)

def _steam_app_files_impl(ctx):
    by_path = {}
    for depot in ctx.attr.depots:
        for path, mode, src in depot[SteamDepotInfo].entries:
            by_path[path] = (mode, src)
    entries = []
    staged = []
    for p in sorted(by_path):
        mode, src = by_path[p]
        out = ctx.actions.declare_file(p)
        ctx.actions.symlink(output = out, target_file = src)
        staged.append(out)
        entries.append((p, mode, src))
    return [
        DefaultInfo(files = depset(staged)),
        SteamAppInfo(entries = entries),
    ]

steam_app_files = rule(
    implementation = _steam_app_files_impl,
    attrs = {
        "depots": attr.label_list(providers = [SteamDepotInfo]),
    },
)

def _steam_tar_impl(ctx):
    if ctx.attr.owner < 0 or ctx.attr.group < 0:
        fail("steam_tar owner and group must be non-negative")
    entries = ctx.attr.src[SteamAppInfo].entries
    mtree = ctx.actions.declare_file(ctx.label.name + ".mtree")
    ctx.actions.write(
        mtree,
        _render_mtree(entries, ctx.attr.package_dir, ctx.attr.owner, ctx.attr.group),
    )

    bsdtar = ctx.toolchains[_TAR_TOOLCHAIN]
    options = ["pax:hdrcharset=BINARY"] if bsdtar.tarinfo.binary.extension == "exe" else []
    args = ctx.actions.args()
    args.add("--create")
    if ctx.attr.compress == "gzip":
        args.add("--gzip")
        options.append("gzip:!timestamp")
    elif ctx.attr.compress == "zstd":
        args.add("--zstd")
    if options:
        args.add("--options=" + ",".join(options))

    out = ctx.outputs.out or ctx.actions.declare_file(ctx.label.name + _COMPRESS_EXT[ctx.attr.compress])
    args.add("--file", out)
    args.add(mtree, format = "@%s")

    ctx.actions.run(
        executable = bsdtar.tarinfo.binary,
        inputs = depset(
            direct = [mtree] + [f for _, _, f in entries],
            transitive = [bsdtar.default.files],
        ),
        outputs = [out],
        arguments = [args],
        env = bsdtar.tarinfo.default_env,
        mnemonic = "Tar",
        toolchain = _TAR_TOOLCHAIN,
    )
    return [DefaultInfo(files = depset([out]))]

_steam_tar_rule = rule(
    doc = "Packages a Steam app repository into a reproducible tar layer.",
    implementation = _steam_tar_impl,
    attrs = {
        "src": attr.label(mandatory = True, providers = [SteamAppInfo], doc = "@<app> target."),
        "package_dir": attr.string(doc = "Archive path prefix."),
        "owner": attr.int(default = 0, doc = "Numeric UID for all entries."),
        "group": attr.int(default = 0, doc = "Numeric GID for all entries."),
        "compress": attr.string(default = "", values = _COMPRESS_EXT.keys(), doc = 'Compression: "", "gzip", or "zstd".'),
        "out": attr.output(doc = "Explicit output filename."),
    },
    toolchains = [_TAR_TOOLCHAIN],
)

def steam_tar(name, src, **kwargs):
    "Packages a Steam app repository into a reproducible tar layer (gzip under -c opt, uncompressed otherwise)."
    _steam_tar_rule(
        name = name,
        src = src,
        compress = kwargs.pop(
            "compress",
            select({
                Label("@tar.bzl//tar:compilation_mode.opt"): "gzip",
                "//conditions:default": "",
            }),
        ),
        **kwargs
    )
