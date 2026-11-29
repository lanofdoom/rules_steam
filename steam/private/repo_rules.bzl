visibility(["//steam/..."])

_DOWNLOAD_TIMEOUT = 14400
_TARGETS_BZL = str(Label("//steam/private:targets.bzl"))

def isolated_env(home_dir):
    h = str(home_dir)
    return {
        "APPDATA": h,
        "DOTNET_EnableDiagnostics": "0",
        "HOME": h,
        "LOCALAPPDATA": h,
        "USERPROFILE": h,
        "XDG_DATA_HOME": h,
    }

def depotdownloader_bin(ctx, build_label):
    exe = "DepotDownloader.exe" if ctx.os.name.lower().startswith("windows") else "DepotDownloader"
    return ctx.path(build_label).dirname.get_child(exe)

def _steam_depot_impl(repository_ctx):
    dd_bin = depotdownloader_bin(repository_ctx, repository_ctx.attr._depotdownloader_build)
    manifest_dir = repository_ctx.path(repository_ctx.attr.manifest)

    repository_ctx.report_progress("Downloading from Steam app:{} depot:{} manifest:{}".format(
        repository_ctx.attr.app,
        repository_ctx.attr.depot,
        repository_ctx.attr.manifest,
    ))
    args = [
        dd_bin,
        "-app",
        repository_ctx.attr.app,
        "-depot",
        repository_ctx.attr.depot,
        "-manifest",
        repository_ctx.attr.manifest,
        "-branch",
        repository_ctx.attr.branch,
        "-dir",
        manifest_dir,
    ]

    if repository_ctx.attr.files:
        repository_ctx.file("filelist.txt", "\n".join(repository_ctx.attr.files) + "\n")
        args += ["-filelist", "filelist.txt"]

    home_dir = repository_ctx.path("_home")
    result = None
    for _ in range(3):
        if home_dir.exists:
            repository_ctx.delete(home_dir)
        repository_ctx.file("_home/.keep", "")
        result = repository_ctx.execute(
            args,
            timeout = _DOWNLOAD_TIMEOUT,
            environment = isolated_env(home_dir),
        )
        if result.return_code == 0:
            break

    if result.return_code != 0:
        fail("DepotDownloader failed for app:{} depot:{} manifest:{} (exit {})\n{}\n{}".format(
            repository_ctx.attr.app,
            repository_ctx.attr.depot,
            repository_ctx.attr.manifest,
            result.return_code,
            result.stdout,
            result.stderr,
        ))

    dd_meta = manifest_dir.get_child(".DepotDownloader")
    if dd_meta.exists:
        repository_ctx.delete(dd_meta)

    manifest = repository_ctx.attr.manifest
    repository_ctx.file(
        "BUILD.bazel",
        """load({targets_bzl}, "steam_depot_files")

steam_depot_files(
    name = "depot",
    srcs = glob([{glob_pattern}], allow_empty = True),
    strip_prefix = {manifest},
    executables = {executables},
    visibility = ["//visibility:public"],
)
""".format(
            targets_bzl = json.encode(_TARGETS_BZL),
            glob_pattern = json.encode(manifest + "/**"),
            manifest = json.encode(manifest),
            executables = json.encode(repository_ctx.attr.executables),
        ),
    )

    return repository_ctx.repo_metadata(reproducible = True)

steam_depot = repository_rule(
    implementation = _steam_depot_impl,
    attrs = {
        "app": attr.string(mandatory = True),
        "depot": attr.string(mandatory = True),
        "manifest": attr.string(mandatory = True),
        "branch": attr.string(default = "public"),
        "executables": attr.string_list(),
        "files": attr.string_list(),
        "_depotdownloader_build": attr.label(
            default = Label("@depotdownloader//:BUILD.bazel"),
        ),
    },
)

def _steam_repo_impl(repository_ctx):
    if repository_ctx.attr.error:
        fail(repository_ctx.attr.error)
    repository_ctx.file(
        "defs.bzl",
        "BUILD_ID = {}\n".format(json.encode(repository_ctx.attr.build_id)),
    )
    repository_ctx.file(
        "BUILD.bazel",
        """load({targets_bzl}, "steam_app_files")

steam_app_files(
    name = {name},
    depots = {depots},
    visibility = ["//visibility:public"],
)
""".format(
            targets_bzl = json.encode(_TARGETS_BZL),
            name = json.encode(repository_ctx.original_name),
            depots = json.encode(repository_ctx.attr.depots),
        ),
    )
    return repository_ctx.repo_metadata(reproducible = True)

steam_repo = repository_rule(
    implementation = _steam_repo_impl,
    attrs = {
        "depots": attr.string_list(),
        "build_id": attr.string(),
        "error": attr.string(),
    },
)

def steam_app(name, depots, build_id):
    depot_targets = []
    for x in depots:
        depot_repo = "{}_depot_{}".format(name, x["depot"])
        steam_depot(
            name = depot_repo,
            app = x["app"],
            depot = x["depot"],
            manifest = x["manifest"],
            branch = x.get("branch", "public"),
            executables = x["executables"],
            files = x["files"],
        )
        depot_targets.append("@{}//:depot".format(depot_repo))

    steam_repo(
        name = name,
        depots = depot_targets,
        build_id = build_id,
    )

def _lock_config_repo_impl(repository_ctx):
    repository_ctx.file("config.json", repository_ctx.attr.content + "\n")
    repository_ctx.file("BUILD.bazel", 'exports_files(["config.json"], visibility = ["//visibility:public"])\n')
    return repository_ctx.repo_metadata(reproducible = True)

steam_lock_config_repo = repository_rule(
    implementation = _lock_config_repo_impl,
    attrs = {
        "content": attr.string(mandatory = True),
    },
)
