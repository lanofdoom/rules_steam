# Design Rationale

[`metadata-resolution.md`](metadata-resolution.md) covers how Steam and `DepotDownloader` behave and maps out the design space. This document explains why `rules_steam` unifies configuration around **`steam.app` in `MODULE.bazel`**, centering on **a committed JSON lockfile (`steam.lock(file = "//:steam.lock.json")` + `bazel run @rules_steam//steam:update_lock`) updated on a CI schedule** while supporting unpinned branch-HEAD resolution when `steam.lock` is omitted.

## Pinning in source

Bazel rulesets normally declare dependencies in `MODULE.bazel` and resolve floating versions into committed JSON or lockfiles outside `bazel build`:

- `rules_jvm_external` declares artifacts in `maven.install(..., lock_file = "//:maven_install.json")` and repins via `bazel run @unpinned_maven//:pin`.
- `rules_rust` pins crates in `Cargo.Bazel.lock` / `Cargo.lock`, and `rules_python` compiles `requirements_lock.txt` via `bazel run`.

Steam branches (`public`, `beta`) are mutable channels too. Adding `steam.lock(file = "//:steam.lock.json")` keeps `bazel build` deterministic, turns server updates into small CI-tested JSON commits showing the new `buildId` and manifest IDs, fails builds immediately if `MODULE.bazel` and the lockfile drift out of sync, and keeps `MODULE.bazel.lock` clean (`reproducible = True`).

## Automated updates

Renovate and Dependabot work by querying public HTTP registries, which Valve does not provide for PICS depot metadata or encrypted CDN manifests (and unofficial third-party mirrors are neither trustworthy for builds nor able to see AES-encrypted `0x20` file flags). Resolving `(app_id, branch, os, arch)` requires logging into Steam3 anonymously (`17906`), walking PICS `depotfromapp` links, and decrypting depot manifests.

`@rules_steam//steam:update_lock` fills that gap as a scheduled CI step (for example, `bazelisk run @rules_steam//steam:update_lock` in [`examples/`](../examples) via [`.github/workflows/update-example.yml`](../.github/workflows/update-example.yml)), resolving all declared `steam.app` entries into `steam.lock.json` for `bazel test`-gated bumps.

## Update-time vs. fetch-time flags

Pinning bare `(app_id, depot_id, manifest_id)` tuples and resolving `0x20` flags at fetch time ([Option 2](metadata-resolution.md#2-pinned-manifests-fetch-time-flags)) is a natural middle ground, but resolving flags at update time wins out in practice:

1. **Bumping already needs Steam3.** Discovering depots, following `depotfromapp`, and reading `buildid` already runs `DepotDownloader` in CI. Recording the `0x20` flags from that same metadata run is free; omitting them does not remove `//steam:update_lock`.
2. **Faster cold fetches.** Each `steam_depot` runs one download instead of adding a 2-5 second Steam3 login per depot.
3. **Self-contained pins.** The committed lockfile already holds everything `steam_tar` needs during `bazel build`.

## Implementation choices

- **Single `steam.app` declaration for pinned and unpinned modes.** Both modes share the same `steam.app` tag, manifest dict parser (`parse_manifest`), and `@<repo>` surface (`@<repo>`, `defs.bzl`, and `steam_tar`), while `//steam:update_lock` reads tag definitions from an internal `@steam_lock_config` metadata repo without downloading depots.
- **Isolate `-manifest-only` parsing behind a structured-dict shim until `-manifest-json` lands upstream.** Upstream `SteamRE/DepotDownloader` publishes binaries for all six host platforms (`linux`/`macos`/`windows` on `x64`/`arm64`), and wrapping `-manifest-only` inside a small shim (`manifest_shim.bzl` / `manifest_shim.py`) that emits the target `-manifest-json` dictionary shape avoids `rules_dotnet`, Paket, or custom Steam3 clients today while making `-manifest-json` a drop-in swap once upstreamed.
- **Stage depot-relative `DefaultInfo` symlinks alongside `steam_tar` (`tar.bzl`).** Keeping mount paths, ownership, and permissions in `BUILD.bazel` preserves standard Bazel separation between fetching (`MODULE.bazel`) and image layout (`BUILD.bazel`). `@<repo>` stages an overlaid, root-relative symlink tree in `DefaultInfo` so [`rules_img`](https://github.com/bazel-contrib/rules_img)'s `image_layer` can stream depot files directly into compressed OCI layers (or compact streams) in a single action without an intermediate tarball or a `rules_img` dependency in `rules_steam`, while `SteamAppInfo` + `steam_tar` (statically-linked C `bsdtar`) remains available for standalone `.tar`/`.tar.gz`/`.tar.zst` archives and `rules_oci`.

## Costs

- `manifest_shim.bzl` and `manifest_shim.py` parse `DepotDownloader -manifest-only` console/table output until `-manifest-json` and strict `-branch` land upstream in `SteamRE/DepotDownloader`.
- `rules_python` and `tar.bzl` are in consumers' Bzlmod graph (toolchains are only fetched when `//steam:update_lock` or `steam_tar` is built).
- Executable file lists in `steam.lock.json` and `steam.app(executables = [...])` only apply to `steam_tar`; `rules_img` consumers declare executable modes in `image_layer.file_metadata` (see [`executable-permissions.md`](executable-permissions.md)).
- Automated bumps need a scheduled CI workflow with push or PR permissions.
