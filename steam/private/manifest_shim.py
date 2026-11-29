import os
from pathlib import Path
import subprocess
import tempfile


def _parse_manifest_txt(depot_id: str, content: str) -> list[dict[str, object]]:
    lines = content.splitlines()
    header_idx = next((i for i, line in enumerate(lines) if line.strip().startswith("Size Chunks File SHA")), None)
    if header_idx is None:
        raise RuntimeError(f"Missing file table header in manifest for depot {depot_id}")
    files: list[dict[str, object]] = []
    for line in lines[header_idx + 1 :]:
        if not line.strip():
            continue
        parts = line.split(None, 4)
        if len(parts) < 5:
            raise RuntimeError(f"Malformed manifest row in depot {depot_id}: {line}")
        if parts[3] != "0":
            files.append({"path": parts[4], "flags": int(parts[3], 16)})
    return files


def parse_manifest_only_output(
    app_id: int,
    branch: str,
    output: str,
    depot_manifests: dict[str, tuple[str, str]],
) -> dict[str, object]:
    clean = output.replace("\x07", "\n").replace("\x1b\\", "\n")
    fallback_depots: set[str] = set()
    ordered_pairs: list[tuple[str, str]] = []
    cur_depot: str | None = None

    for raw_line in clean.splitlines():
        line = raw_line.strip()
        if not line:
            continue
        if (
            "No valid depot key for " in line
            or (line.startswith("App ") and "is not available from this account" in line)
            or "Password required for branch " in line
            or "Password was invalid for branch " in line
        ):
            raise RuntimeError(f"DepotDownloader error for app {app_id}: {line}")
        if line.startswith("Warning: Depot ") and " does not have branch named " in line:
            fallback_depots.add(line.removeprefix("Warning: Depot ").split(" ", 1)[0])
        elif line.startswith("Processing depot "):
            if cur_depot is not None:
                raise RuntimeError(f"Depot {cur_depot} did not resolve a manifest for app {app_id}")
            cur_depot = line.removeprefix("Processing depot ").strip()
        elif line.startswith("Manifest ") and cur_depot is not None:
            manifest_id = line.removeprefix("Manifest ").split(" ", 1)[0]
            ordered_pairs.append((cur_depot, manifest_id))
            cur_depot = None

    if cur_depot is not None:
        raise RuntimeError(f"Depot {cur_depot} did not resolve a manifest for app {app_id}")
    if not ordered_pairs:
        raise RuntimeError("No depot manifests resolved from DepotDownloader output")

    if branch.lower() != "public" and all(d in fallback_depots for d, _ in ordered_pairs):
        raise RuntimeError(f"Branch '{branch}' was not found on app {app_id} (all depots fell back to public)")

    app_build_id: int | None = None
    depots: list[dict[str, object]] = []
    for depot_id, manifest_id in ordered_pairs:
        key = f"{depot_id}:{manifest_id}"
        if key not in depot_manifests:
            raise RuntimeError(f"Missing manifest file on disk for depot {depot_id} manifest {manifest_id}")
        dir_build_id, content = depot_manifests[key]
        if depot_id not in fallback_depots or branch.lower() == "public":
            if not dir_build_id.isdigit() or int(dir_build_id) <= 0:
                raise RuntimeError(f"Invalid buildId '{dir_build_id}' in DepotDownloader output for app {app_id}")
            bid = int(dir_build_id)
            if app_build_id is None:
                app_build_id = bid
            elif app_build_id != bid:
                raise RuntimeError(f"Conflicting build IDs across depots for app {app_id}: {app_build_id} vs {bid}")
        depots.append(
            {
                "depotId": int(depot_id),
                "branch": "public" if (depot_id in fallback_depots and branch.lower() != "public") else branch,
                "manifestId": manifest_id,
                "files": _parse_manifest_txt(depot_id, content),
            }
        )

    if app_build_id is None:
        raise RuntimeError(f"Missing buildId in DepotDownloader output for app {app_id}")

    return {
        "appId": int(app_id),
        "branch": branch,
        "buildId": app_build_id,
        "depots": depots,
    }


def isolated_env(home_dir: Path) -> dict[str, str]:
    h = str(home_dir)
    return {
        **os.environ,
        "APPDATA": h,
        "DOTNET_EnableDiagnostics": "0",
        "HOME": h,
        "LOCALAPPDATA": h,
        "USERPROFILE": h,
        "XDG_DATA_HOME": h,
    }


def resolve_app_manifest(depotdownloader_bin: Path, spec: dict[str, object]) -> dict[str, object]:
    cmd = [
        str(depotdownloader_bin),
        "-app",
        str(spec["app"]),
        "-branch",
        str(spec["branch"]),
        "-os",
        str(spec["os"]),
        "-osarch",
        str(spec["arch"]),
        "-manifest-only",
    ]
    if spec.get("language"):
        cmd += ["-language", str(spec["language"])]

    proc: subprocess.CompletedProcess[str] | None = None
    for _ in range(3):
        with tempfile.TemporaryDirectory() as tmp:
            work_dir = Path(tmp) / "work"
            home_dir = Path(tmp) / "home"
            work_dir.mkdir()
            home_dir.mkdir()
            proc = subprocess.run(
                cmd,
                cwd=work_dir,
                env=isolated_env(home_dir),
                timeout=300,
                text=True,
                capture_output=True,
            )
            if proc.returncode == 0:
                depot_manifests = {
                    f"{f.parent.parent.name}:{f.stem.removeprefix(f'manifest_{f.parent.parent.name}_')}": (
                        f.parent.name,
                        f.read_text(encoding="utf-8"),
                    )
                    for f in work_dir.glob("depots/*/*/manifest_*_*.txt")
                }
                return parse_manifest_only_output(
                    int(spec["app"]),
                    str(spec["branch"]),
                    proc.stdout + "\n" + proc.stderr,
                    depot_manifests,
                )
    assert proc is not None
    raise RuntimeError(
        f"DepotDownloader failed for '{spec['name']}' (exit {proc.returncode}):\n"
        f"{proc.stdout}\n{proc.stderr}"
    )
