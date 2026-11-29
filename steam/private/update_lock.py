import argparse
import json
import os
from pathlib import Path
import subprocess
import tempfile
from python.runfiles import runfiles

FLAG_EXECUTABLE = 0x20
FLAG_DIRECTORY = 0x40
FLAG_SYMLINK = 0x200


def resolve_runfile(raw: str) -> Path:
    if Path(raw).is_file():
        return Path(raw).resolve()
    r = runfiles.Create()
    resolved = r.Rlocation(raw) if r else None
    if resolved and Path(resolved).is_file():
        return Path(resolved).resolve()
    raise FileNotFoundError(f"Unable to locate runfile: {raw}")


def build_lock_entry(data: dict[str, object], spec: dict[str, object]) -> dict[str, object]:
    raw_depots = data.get("depots") or []
    if not raw_depots:
        raise RuntimeError("No depot manifests resolved from DepotDownloader output")

    build_id = data.get("buildId")
    if build_id is None:
        raise RuntimeError("Missing buildId in DepotDownloader manifest metadata")

    depots: list[dict[str, object]] = []
    for d in raw_depots:
        executables = sorted(
            {
                norm
                for f in d.get("files", ())
                if (int(f["flags"]) & FLAG_EXECUTABLE)
                and not (int(f["flags"]) & (FLAG_DIRECTORY | FLAG_SYMLINK))
                if (norm := str(f["path"]).replace("\\", "/").lstrip("/"))
            }
        )
        entry: dict[str, object] = {
            "depotId": int(d["depotId"]),
            "manifestId": str(d["manifestId"]),
        }
        if executables:
            entry["executables"] = executables
        depots.append(entry)

    lock: dict[str, object] = {
        "appId": int(spec["app"]),
        "branch": str(spec["branch"]),
        "os": str(spec["os"]),
        "arch": str(spec["arch"]),
    }
    if spec.get("language"):
        lock["language"] = str(spec["language"])
    lock["buildId"] = int(build_id)
    if data.get("timeUpdated") is not None:
        lock["timeUpdated"] = str(data["timeUpdated"])
    lock["depots"] = depots
    return lock


def resolve_app_manifest(depotdownloader_bin: Path, spec: dict[str, object]) -> dict[str, object]:
    with tempfile.TemporaryDirectory() as tmp:
        json_path = Path(tmp) / "manifest.json"
        home_dir = Path(tmp) / "home"
        home_dir.mkdir()
        h = str(home_dir)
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
            "-manifest-json",
            str(json_path),
        ]
        if spec.get("language"):
            cmd += ["-language", str(spec["language"])]
        proc = subprocess.run(
            cmd,
            env={
                **os.environ,
                "APPDATA": h,
                "HOME": h,
                "LOCALAPPDATA": h,
                "USERPROFILE": h,
                "XDG_DATA_HOME": h,
            },
            timeout=300,
            text=True,
            capture_output=True,
        )
        if proc.returncode != 0:
            raise RuntimeError(
                f"DepotDownloader failed for '{spec['name']}' (exit {proc.returncode}):\n"
                f"{proc.stdout}\n{proc.stderr}"
            )
        return json.loads(json_path.read_text(encoding="utf-8"))


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--depotdownloader", required=True)
    parser.add_argument("--config", required=True)
    args = parser.parse_args(argv)

    dd_bin = resolve_runfile(args.depotdownloader)
    config: dict[str, object] = json.loads(
        resolve_runfile(args.config).read_text(encoding="utf-8")
    )
    lock_file = config.get("lock_file")
    if not lock_file:
        raise SystemExit("No steam.lock tag configured in MODULE.bazel")
    apps = config.get("apps")
    if not isinstance(apps, list) or not apps:
        raise SystemExit("No steam.app tags configured in MODULE.bazel")

    ws = os.environ.get("BUILD_WORKSPACE_DIRECTORY")
    if not ws:
        raise SystemExit("BUILD_WORKSPACE_DIRECTORY is not set; run via 'bazel run @rules_steam//steam:update_lock'")

    lock = {
        str(spec["name"]): build_lock_entry(resolve_app_manifest(dd_bin, spec), spec)
        for spec in apps
    }
    out = Path(ws) / str(lock_file)
    out.parent.mkdir(parents=True, exist_ok=True)
    out.write_text(json.dumps(lock, indent=2, ensure_ascii=False) + "\n", encoding="utf-8", newline="\n")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
