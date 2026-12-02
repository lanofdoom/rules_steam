# rules_steam

Bazel rules for fetching Steam applications and packaging container layers. Only anonymous ([free-to-download](https://steamdb.info/sub/17906/apps/)) apps are supported.

## Usage

### [`MODULE.bazel`](examples/MODULE.bazel)

```python
bazel_dep(name = "rules_steam")
git_override(
    module_name = "rules_steam",
    commit = "...",
    remote = "https://github.com/lanofdoom/rules_steam.git",
)

steam = use_extension("@rules_steam//steam:extensions.bzl", "steam")
steam.lock(file = "//:steam.lock.json")
steam.app(
    name = "my_server",
    app = 996560,
    os = "linux",
    executables = ["LocalAdmin", "SCPSL.x86_64"],
)
use_repo(steam, "my_server")
```

Run `bazel run @rules_steam//steam:update_lock` to update the [lockfile](examples/steam.lock.json) (see [update-example.yml](.github/workflows/update-example.yml) for scheduled CI updates), or omit `steam.lock` to resolve from branch HEAD during `bazel build`.

### [`BUILD.bazel`](examples/BUILD.bazel)

Each app repo exposes `@<name>` (an overlaid, root-relative file tree) and `BUILD_ID` in `@<name>//:defs.bzl`.

With [`rules_img`](https://github.com/bazel-contrib/rules_img) (`image_layer` defaults files to `0755` and ignores `SteamAppInfo`, so set `mode = "0644"` and mark binaries in `file_metadata`; see [executable-permissions.md](docs/executable-permissions.md)):

```python
load("@my_server//:defs.bzl", "BUILD_ID")
load("@rules_img//img:layer.bzl", "file_metadata", "image_layer")

image_layer(
    name = "my_server_layer",
    srcs = {"/opt/scpsl/": "@my_server"},
    default_metadata = file_metadata(mode = "0644", uid = 1000, gid = 1000),
    file_metadata = {
        "/opt/scpsl/LocalAdmin": file_metadata(mode = "0755"),
        "/opt/scpsl/SCPSL.x86_64": file_metadata(mode = "0755"),
    },
)
```

Or as a standalone tar layer via `steam_tar` (which reads manifest `0x20` executable flags and `steam.app(executables = [...])`):

```python
load("@my_server//:defs.bzl", "BUILD_ID")
load("@rules_steam//steam:defs.bzl", "steam_tar")

steam_tar(
    name = "my_server_layer",
    src = "@my_server",
    package_dir = "/opt/scpsl",
    owner = 1000,
    group = 1000,
)
```

## Reference

### `steam.lock`

| Attribute | Default | Description |
| --- | --- | --- |
| `file` | required | Label of the JSON lockfile. |

### `steam.app`

| Attribute | Default | Description |
| --- | --- | --- |
| `name` | required | Repository name for `use_repo`. |
| `app` | required | Steam AppID. |
| `os` | required | `"linux"`, `"macos"`, or `"windows"`. |
| `arch` | `"64"` | `"64"` or `"32"`. |
| `branch` | `"public"` | Steam branch. |
| `language` | `""` | Steam language filter. |
| `executables` | `[]` | Additional paths marked executable (`0755`) in `steam_tar` (unused by `rules_img`; use `image_layer.file_metadata`). |
| `files` | `[]` | Paths or `regex:` patterns to download. |

### `steam_tar`

| Attribute | Default | Description |
| --- | --- | --- |
| `name` | required | Target name. |
| `src` | required | `@<app>` target. |
| `package_dir` | `""` | Archive path prefix. |
| `owner` | `0` | Numeric UID. |
| `group` | `0` | Numeric GID. |
| `compress` | `"gzip"` in `-c opt`, else `""` | `""` (`.tar`), `"gzip"` (`.tar.gz`), or `"zstd"` (`.tar.zst`). |
| `out` | `<name>.<ext>` | Output filename. |
