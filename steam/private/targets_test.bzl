load("@rules_python//python:py_test.bzl", "py_test")
load(":targets.bzl", "steam_app_files", "steam_depot_files", "steam_tar")

visibility(["//steam/private"])

def _fixture_file_impl(ctx):
    out = ctx.actions.declare_file(ctx.attr.rel_path)
    ctx.actions.write(out, ctx.attr.content)
    return [DefaultInfo(files = depset([out]))]

_fixture_file = rule(
    implementation = _fixture_file_impl,
    attrs = {
        "rel_path": attr.string(mandatory = True),
        "content": attr.string(mandatory = True),
    },
)

def steam_tar_test(name):
    _fixture_file(name = name + "_d1_run", rel_path = name + "_d1/my #run=1.sh", content = "#!/bin/sh\necho 1\n")
    _fixture_file(name = name + "_d1_dem", rel_path = name + "_d1/demoted.sh", content = "old\n")
    _fixture_file(name = name + "_d1_cfg", rel_path = name + "_d1/café/cfg.txt", content = "old\n")
    _fixture_file(name = name + "_d2_dem", rel_path = name + "_d2/demoted.sh", content = "new\n")
    _fixture_file(name = name + "_d2_cfg", rel_path = name + "_d2/café/cfg.txt", content = "new\n")
    steam_depot_files(
        name = name + "_depot_1",
        srcs = [":" + name + "_d1_run", ":" + name + "_d1_dem", ":" + name + "_d1_cfg"],
        strip_prefix = name + "_d1",
        executables = ["my #run=1.sh", "demoted.sh"],
    )
    steam_depot_files(
        name = name + "_depot_2",
        srcs = [":" + name + "_d2_dem", ":" + name + "_d2_cfg"],
        strip_prefix = name + "_d2",
    )
    steam_app_files(
        name = name + "_app",
        depots = [":" + name + "_depot_1", ":" + name + "_depot_2"],
    )
    steam_tar(
        name = name + "_layer",
        src = ":" + name + "_app",
        package_dir = "/opt/srv",
        owner = 1000,
        group = 1000,
    )
    py_test(
        name = name,
        size = "small",
        srcs = ["steam_tar_test.py"],
        main = "steam_tar_test.py",
        args = ["$(rlocationpath :{}_layer)".format(name)],
        data = [":" + name + "_layer"],
        python_version = "3.12",
        deps = ["@rules_python//python/runfiles"],
    )
