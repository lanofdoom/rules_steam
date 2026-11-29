load("//steam/private:manifest.bzl", "parse_manifest")
load("//steam/private:manifest_shim.bzl", "resolve_app_manifest")
load("//steam/private:repo_rules.bzl", "depotdownloader_bin", "steam_app")

_DEPOTDOWNLOADER_BUILD = Label("@depotdownloader//:BUILD.bazel")

def _steam_impl(module_ctx):
    tags = []
    for mod in module_ctx.modules:
        for tag in mod.tags.app:
            if tag.app <= 0:
                fail("steam.app '{}': app must be positive, got {}".format(tag.name, tag.app))
            tags.append(tag)

    if not tags:
        return module_ctx.extension_metadata(reproducible = True)

    dd_bin = depotdownloader_bin(module_ctx, _DEPOTDOWNLOADER_BUILD)
    home_dir = module_ctx.path("_home")
    module_ctx.file("_home/.keep", "")

    for tag in tags:
        build_id, depots = parse_manifest(
            resolve_app_manifest(module_ctx, dd_bin, home_dir, tag),
            extra_executables = tag.executables,
            files = tag.files,
        )
        steam_app(name = tag.name, depots = depots, build_id = build_id)

    return module_ctx.extension_metadata(reproducible = False)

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
    tag_classes = {"app": _app_tag},
)
