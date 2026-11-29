load("//steam/private:manifest.bzl", "parse_manifest")
load("//steam/private:repo_rules.bzl", "depotdownloader_bin", "isolated_env", "steam_app", "steam_lock_config_repo", "steam_repo")

_DEPOTDOWNLOADER_BUILD = Label("@depotdownloader//:BUILD.bazel")

def _lock_rel_path(lbl):
    if lbl.repo_name != "":
        fail("steam.lock file '{}' must belong to the root module repository".format(lbl))
    return "{}/{}".format(lbl.package, lbl.name) if lbl.package else lbl.name

def _lock_matches_tag(data, tag):
    return (
        type(data) == "dict" and
        data.get("appId") == tag.app and
        data.get("branch") == tag.branch and
        data.get("os") == tag.os and
        data.get("arch") == tag.arch and
        data.get("language", "") == tag.language and
        bool(data.get("depots")) and
        data.get("buildId") != None
    )

def _read_lockfile(module_ctx, root_lock, rel_lock, root_apps):
    if root_lock == None:
        return None, None
    lock_path = module_ctx.path(root_lock)
    module_ctx.watch(lock_path)
    if not lock_path.exists:
        return None, "Missing lockfile '{}'; run: bazel run @rules_steam//steam:update_lock".format(rel_lock)
    raw_lock = module_ctx.read(lock_path)
    decoded = json.decode(raw_lock) if raw_lock.strip() else None
    root_names = {a["name"]: True for a in root_apps}
    if type(decoded) != "dict" or any([k not in root_names for k in decoded]):
        return None, "Lockfile '{}' is out of sync with MODULE.bazel; run: bazel run @rules_steam//steam:update_lock".format(rel_lock)
    return decoded, None

def _steam_impl(module_ctx):
    entries = []
    root_apps = []
    root_lock = None
    for mod in module_ctx.modules:
        if mod.tags.lock:
            if not mod.is_root:
                fail("steam.lock is only supported in the root module")
            if len(mod.tags.lock) > 1:
                fail("Multiple steam.lock tags in MODULE.bazel")
            root_lock = mod.tags.lock[0].file
        for tag in mod.tags.app:
            if tag.app <= 0:
                fail("steam.app '{}': app must be positive, got {}".format(tag.name, tag.app))
            if mod.is_root:
                root_apps.append({
                    "name": tag.name,
                    "app": tag.app,
                    "os": tag.os,
                    "arch": tag.arch,
                    "branch": tag.branch,
                    "language": tag.language,
                })
            entries.append((mod.is_root and root_lock != None, tag))

    rel_lock = _lock_rel_path(root_lock) if root_lock != None else None
    steam_lock_config_repo(
        name = "steam_lock_config",
        content = json.encode({"lock_file": rel_lock, "apps": root_apps} if rel_lock else {}),
    )
    if not entries:
        return module_ctx.extension_metadata(reproducible = True)

    lock_data, lock_err = _read_lockfile(module_ctx, root_lock, rel_lock, root_apps)
    has_unpinned = any([not pinned for pinned, _ in entries])
    dd_bin = None
    home_dir = None
    if has_unpinned:
        dd_bin = depotdownloader_bin(module_ctx, _DEPOTDOWNLOADER_BUILD)
        home_dir = module_ctx.path("_home")
        module_ctx.file("_home/.keep", "")

    for pinned, tag in entries:
        if pinned:
            if lock_err != None:
                steam_repo(name = tag.name, error = lock_err)
                continue
            entry = lock_data.get(tag.name)
            if not _lock_matches_tag(entry, tag):
                steam_repo(
                    name = tag.name,
                    error = "Lockfile '{}' is out of sync with steam.app '{}'; run: bazel run @rules_steam//steam:update_lock".format(
                        rel_lock,
                        tag.name,
                    ),
                )
                continue
        else:
            manifest_json = module_ctx.path("_manifest_" + tag.name + ".json")
            cmd = [
                dd_bin,
                "-app",
                str(tag.app),
                "-branch",
                tag.branch,
                "-os",
                tag.os,
                "-osarch",
                tag.arch,
                "-manifest-json",
                manifest_json,
            ]
            if tag.language:
                cmd += ["-language", tag.language]

            res = module_ctx.execute(
                cmd,
                timeout = 300,
                environment = isolated_env(home_dir),
            )
            if res.return_code != 0:
                fail("DepotDownloader failed for steam.app '{}' (app {}, exit {}):\n{}\n{}".format(
                    tag.name,
                    tag.app,
                    res.return_code,
                    res.stdout,
                    res.stderr,
                ))
            entry = json.decode(module_ctx.read(manifest_json))

        build_id, depots = parse_manifest(
            entry,
            extra_executables = tag.executables,
            files = tag.files,
        )
        steam_app(name = tag.name, depots = depots, build_id = build_id)

    return module_ctx.extension_metadata(reproducible = not has_unpinned)

_lock_tag = tag_class(
    doc = "Configures the workspace lockfile updated by @rules_steam//steam:update_lock.",
    attrs = {"file": attr.label(mandatory = True, doc = "Root-module label of the JSON lockfile.")},
)

_app_tag = tag_class(
    doc = "Declares a Steam application repository.",
    attrs = {
        "name": attr.string(mandatory = True, doc = "Repository name."),
        "app": attr.int(mandatory = True, doc = "Steam AppID."),
        "os": attr.string(mandatory = True, values = ["linux", "macos", "windows"], doc = 'Target OS: "linux", "macos", or "windows".'),
        "arch": attr.string(default = "64", values = ["32", "64"], doc = 'Target architecture: "64" or "32".'),
        "branch": attr.string(default = "public", doc = "Steam branch name."),
        "language": attr.string(default = "", doc = "Optional Steam language filter."),
        "executables": attr.string_list(doc = "Additional depot-relative paths marked 0755."),
        "files": attr.string_list(doc = "DepotDownloader -filelist entries (exact paths or regex: patterns)."),
    },
)

steam = module_extension(
    doc = "Fetches Steam application depots.",
    implementation = _steam_impl,
    tag_classes = {"app": _app_tag, "lock": _lock_tag},
)
