# Executable Permissions

Getting the right `0755` / `0644` bits onto Steam depot files inside an OCI image layer is surprisingly awkward because no single layer of the stack — Steam's manifests, host filesystems, Bazel's action graph, or `rules_img` — carries executable metadata cleanly on its own.

## Where executable bits get lost

1. **Steam depot manifests (`0x20`):** Encrypted CDN depot manifests carry a per-file `DepotFileFlag.Executable` (`0x20`) bit, which Valve's own dedicated servers set reliably (`srcds_linux`, `srcds_run`, `hlds_linux`, `hlds_run`, `hltv`). Many third-party Linux dedicated servers omit `0x20` on every binary (*observed:* SCP: Secret Laboratory `996560` sets flags `0` on `LocalAdmin` and `SCPSL.x86_64`; Valheim `896660` sets flags `0` on `valheim_server.x86_64`). Any solution therefore needs a user-supplied `executables` override alongside manifest flags. Manifest file tables are also per-depot and unfiltered by `-filelist` (`steam.app(files = [...])`), and a later depot in an overlay sequence can overwrite an earlier depot's `0x20` path with `flags = 0`.
2. **`DepotDownloader` and host filesystems:** During content downloads, `DepotDownloader` `chmod`s `0x20` files `+x` on Linux and macOS, but does nothing for user-declared `executables` overrides. On Windows, NTFS has no POSIX execute bit at all, so `0x20` information disappears the moment files hit disk. Starlark's `repository_ctx.path` also exposes neither `stat` nor `chmod`.
3. **Bazel's action graph (`DefaultInfo`):** `@<repo>` (`steam_app_files`) stages an overlaid, depot-relative tree via `ctx.actions.symlink` in `DefaultInfo`. Bazel does not attach arbitrary POSIX modes to `File` objects; in Remote Execution (REAPI v2), `FileNode` carries only a boolean `is_executable` bit populated from `stat().st_mode & 0100` on POSIX clients (and lost on Windows clients).
4. **Layer packagers (`steam_tar` vs. `rules_img`):**
   - `steam_tar` (`tar.bzl` + `bsdtar`) reads `SteamAppInfo` at analysis time and writes explicit `mode=0755` / `mode=0644` entries into a BSD `mtree` spec, bypassing host `stat` completely at the cost of materializing an intermediate `.tar`/`.tar.gz` archive.
   - `rules_img`'s `image_layer` (`img layer`) reads only `DefaultInfo`, never inspects host filesystem modes, stamps every regular file `0755` unless `default_metadata` sets `mode = "0644"`, and accepts per-file overrides only through `file_metadata` — an `attr.string_dict` evaluated during `BUILD` loading that fails the build (`unused file metadata for path: ...`) if any named path is absent from the layer.

## Current behavior

- **`steam_tar`** honors both `steam.lock.json` `0x20` flags and `steam.app(executables = [...])`, intersected with the actual downloaded files in depot overlay order.
- **`rules_img` `image_layer`** ignores both `steam.lock.json` `executables` and `steam.app(executables = [...])`. Consumers set `default_metadata = file_metadata(mode = "0644", ...)` and list the binaries they want marked `0755` in `image_layer.file_metadata`.

### Why not export `EXECUTABLES` in `@<repo>//:defs.bzl`?

Because `image_layer.file_metadata` is evaluated at `BUILD` load time rather than from providers, the only zero-dependency bridge today would be generating `EXECUTABLES = [...]` alongside `BUILD_ID` in `@<repo>//:defs.bzl` for consumers to expand in a dict comprehension. `rules_steam` deliberately avoids that:

1. **Dynamic state vs. static layout.** `BUILD_ID` changes on every `//steam:update_lock` run and must come from `defs.bzl`; container entrypoint paths are static across Steam updates and already live next to `srcs` and `entrypoint` in `BUILD.bazel`.
2. **Round-trip boilerplate when manifests omit `0x20`.** For third-party servers that omit `0x20` in Steam, consumers would still maintain `executables = [...]` by hand in `MODULE.bazel` only to `load` `EXECUTABLES` back into a `BUILD.bazel` dict comprehension repeating the mount prefix — more indirection than a one-line `file_metadata` entry on `image_layer` (which `rules_img` already validates at build time).
3. **`files = [...]` and overlay hazards without eager downloads.** `steam_repo` cannot inspect `@<repo>_depot_<id>` on disk without forcing multi-GB depot downloads during `BUILD` loading and `bazel query`. An unfiltered `EXECUTABLES` list computed from manifest metadata contains `0x20` binaries excluded by `steam.app(files = [...])` — failing `image_layer` with `unused file metadata for path` — and cannot represent executable demotion when a later depot overlays the same path with `flags = 0`.

## Proposed solutions

Eliminating manual `file_metadata` lists on `image_layer` without reintroducing an intermediate tarball requires teaching `rules_img` to consume executable bits produced after `BUILD` loading. Two designs cover the main trade-off between POSIX simplicity and Windows portability.

### 1. Persist permissions through the native filesystem

Lean on POSIX `+x` bits from depot download all the way into `img layer`:

- **In `rules_steam` (`_steam_depot_impl`):** `DepotDownloader` already `chmod +x`s `0x20` files during POSIX downloads. After `DepotDownloader` finishes, `_steam_depot_impl` runs `chmod +x` on any downloaded files matching `steam.app(executables = [...])` (skipping missing paths when `-filelist` excluded them). In `steam_app_files`, `ctx.actions.symlink` outputs are declared via `declare_file` (so Bazel passes them to `img layer` as type `'f'`, not symlink `'l'`), and pointing each symlink at the winning depot's file makes multi-depot overlay demotion and `-filelist` filtering automatic.
- **In `rules_img` (`img layer` / `image_layer`):** Add an opt-in mode policy (for example, `file_metadata(mode = "0644", preserve_executable = True)` on `default_metadata` / `--preserve-executable` on `img layer`). `img layer` already `os.Stat`s every regular input file to read its byte size; following the execroot symlink to the depot inode and checking `info.Mode() & 0111 != 0` lets it promote executable files from `0644` to `0755` (`mode | ((mode & 0444) >> 2)`), while explicit `file_metadata` entries still take precedence.
- **Lockfile upside:** Because `DepotDownloader` applies `0x20` directly during the content download from the encrypted `.manifest` it already fetches, `steam.lock.json` would no longer need to store `"executables"` arrays at all once `steam_tar` is retired (or taught a matching host-`stat` fallback).
- **Portability & RBE:** Works on Linux and macOS local builds and survives POSIX-to-Linux Remote Execution because Bazel records `stat().st_mode & 0100` in REAPI v2 `FileNode.is_executable`, which remote workers materialize back onto disk as `+x`. **Breaks on Windows hosts:** NTFS drops `+x` on download, `chmod +x` is a no-op, and a Windows Bazel client (even targeting Linux RBE) uploads `is_executable = false` for extensionless ELF binaries (`srcds_linux`, `LocalAdmin`) and `.x86_64` binaries (`valheim_server.x86_64`).

### 2. Sidecar metadata files (Windows-capable)

Carry executable bits out-of-band in generated metadata files instead of host filesystem inodes, mirroring how `image_layer` already pairs load-time `annotations` (`attr.string_dict`) with build-time `annotations_file` (`attr.label`):

- **Analysis-time metadata output in `rules_steam`:** `_steam_app_files_impl` already computes the exact overlaid, `-filelist`-filtered, demotion-aware `(rel_path, is_exec, File)` list in Starlark during analysis (only after depots are fetched for a build, never during `BUILD` loading or `bazel query`). Writing a small sidecar file via `ctx.actions.write` — either newline-delimited `rel_path=json` records (`srcds_run={"mode":"0755"}`) or a relative BSD `mtree` spec using `rules_steam`'s existing `_render_mtree` encoder — takes ~10 lines of pure Starlark, needs no `rules_img` dependency, and never touches host `chmod` or `stat`.
- **Optional fetch-time sidecar to shrink `steam.lock.json`:** During content download, `DepotDownloader` already caches and decrypts `.DepotDownloader/<depot>_<manifest>.manifest` on every OS, including Windows. Having `DepotDownloader` (or a small fetch-time step before `.DepotDownloader/` is pruned) write `.executables.json` inside `@<repo>_depot_<id>` lets `steam_depot_files` read `0x20` flags from the depot repo on Windows, macOS, and Linux alike without checking `"executables"` into `steam.lock.json`.
- **Execution-time consumption in `rules_img` (`--file-metadata-from-file`):** Teach `img layer` a `--file-metadata-from-file [<prefix>=]<path>` flag applied after `--default-metadata` and before inline `--file-metadata` overrides, rebasing relative keys under `<prefix>`. `image_layer` can wire this up in either of two ways:
  - **Explicit attribute** (`file_metadata_files = {"/opt/scpsl/": "@my_server//:file_metadata"}`): Zero shared providers between `rules_steam` and `rules_img`; one line per app layer in `BUILD.bazel`.
  - **Implicit convention on `srcs` targets** (a well-known `OutputGroupInfo` group such as `file_metadata` / `mtree`, or a tiny shared provider in `@package_metadata`, which `rules_img` already depends on): `srcs = {"/opt/scpsl/": "@my_server"}` picks up per-file modes automatically with zero extra `BUILD.bazel` attributes — and gives other rulesets (`rules_sourcemod`, `rules_pkg`-style filegroups) the same zero-tar bridge into `image_layer`.
- **Portability & RBE:** Works identically on Linux, macOS, Windows (NTFS), and cross-OS RBE, preserves `-filelist` filtering and multi-depot overlay demotion, and adds zero intermediate tar copies.

### 3. Downstream-only workarounds (no `rules_img` changes)

Without upstream `rules_img` support, neither downstream-only option beats explicit `image_layer.file_metadata` for typical 1-to-3 binary game servers:

- **`steam_tar` -> `layer_from_tar`:** Works today on Linux, macOS, and Windows and honors `0x20` + `steam.app(executables = [...])`, but writes a multi-gigabyte intermediate tarball via `bsdtar`, bypasses `rules_img` compact streams / CAS deduplication, and keeps `tar.bzl` in the build.
- **Custom `steam_layer` rule in `rules_steam`:** `@rules_img//img:toolchain_type` and `LayersInfo` / `SingleLayerInfo` are public, so a rule depending on `rules_img` could invoke `img layer` directly from `SteamAppInfo`. However, `rules_img`'s `create_tar_layer` Starlark machinery (compression tuning, compact streams, `cas-dir`, `mtree`, `ztoc`) is `//img:__subpackages__`-private, so `rules_steam` would have to depend on `rules_img`, duplicate internal `img` CLI flags, and still pass per-file modes on argv unless `img layer` adds `--file-metadata-from-file`.

### Comparison

| Approach | Windows host | Zero intermediate tar | Auto `0x20` + `executables` | `-filelist` & overlay safe | Drops lockfile `executables` | Upstream `rules_img` change |
| --- | --- | --- | --- | --- | --- | --- |
| Status quo (`image_layer.file_metadata` in `BUILD.bazel`) | Yes | Yes | No (manual per binary) | Yes (manual) | If `steam_tar` dropped | None |
| Rejected `@<repo>//:defs.bzl` `EXECUTABLES` | Yes | Yes | Partial (comprehension in `BUILD`) | No (fails on filtered `0x20`; no demotion) | No | None |
| `steam_tar` + `layer_from_tar` | Yes | No (`bsdtar` archive) | Yes | Yes | No | None |
| **1. Native filesystem `+x`** (`chmod` + `preserve_executable`) | **No** (NTFS has no `+x`) | Yes | Yes | Yes (via winning symlink) | Yes | Small (`os.Stat` `+x` flag in `img layer`) |
| **2. Sidecar metadata files** (`ctx.actions.write` + `--file-metadata-from-file`) | **Yes** | Yes | Yes | Yes (computed in `steam_app_files`) | Optional (with fetch sidecar) | Small (`--file-metadata-from-file` + attr/output group) |
