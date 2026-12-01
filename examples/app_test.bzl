load("@bazel_skylib//lib:unittest.bzl", "asserts", "unittest")

def _app_tree_test_impl(ctx):
    env = unittest.begin(ctx)
    files = ctx.attr.app[DefaultInfo].files.to_list()
    asserts.true(env, len(files) > 0, "expected non-empty app files")
    repo_prefix = "../" + ctx.attr.app.label.workspace_name + "/"
    rels = {}
    for f in files:
        asserts.true(env, f.short_path.startswith(repo_prefix), f.short_path)
        rels[f.short_path[len(repo_prefix):]] = True
    asserts.true(env, "LocalAdmin" in rels, "missing LocalAdmin at repo root")
    asserts.true(env, "SCPSL.x86_64" in rels, "missing SCPSL.x86_64 at repo root")
    return unittest.end(env)

app_tree_test = unittest.make(
    _app_tree_test_impl,
    attrs = {
        "app": attr.label(mandatory = True),
    },
)
