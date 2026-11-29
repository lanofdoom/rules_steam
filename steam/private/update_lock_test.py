import json
import os
from pathlib import Path
import sys
import tempfile
import unittest
from unittest.mock import patch

from update_lock import build_lock_entry, main


class UpdateLockTest(unittest.TestCase):
    def test_build_lock_entry_extracts_buildid_and_executables(self) -> None:
        data = {
            "appId": 90,
            "name": "Half-Life Dedicated Server",
            "branch": "beta",
            "buildId": 2500,
            "timeUpdated": "2024-09-13T19:20:39Z",
            "depots": [
                {
                    "depotId": 1006,
                    "containingAppId": 70,
                    "branch": "public",
                    "manifestId": "111",
                    "files": [
                        {"path": "bin/engine.so", "flags": 0},
                        {"path": "bin", "flags": 96},
                        {"path": "bin/link", "flags": 544, "linkTarget": "bin/engine.so"},
                    ],
                },
                {
                    "depotId": 92,
                    "containingAppId": 90,
                    "branch": "beta",
                    "manifestId": "2667117727132184734",
                    "files": [
                        {"path": "/hlds_linux", "flags": 32},
                        {"path": "café/my launcher.sh", "flags": 32},
                    ],
                },
            ],
        }
        spec = {
            "name": "hlds",
            "app": 90,
            "branch": "beta",
            "os": "linux",
            "arch": "64",
            "language": "",
        }
        self.assertEqual(
            build_lock_entry(data, spec),
            {
                "appId": 90,
                "branch": "beta",
                "os": "linux",
                "arch": "64",
                "buildId": 2500,
                "timeUpdated": "2024-09-13T19:20:39Z",
                "depots": [
                    {"depotId": 1006, "manifestId": "111"},
                    {
                        "depotId": 92,
                        "manifestId": "2667117727132184734",
                        "executables": ["café/my launcher.sh", "hlds_linux"],
                    },
                ],
            },
        )

    def test_update_all_apps(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            tmp_dir = Path(tmp)
            ws_dir = tmp_dir / "ws"
            ws_dir.mkdir()

            fake_dd_py = tmp_dir / "fake_dd.py"
            fake_dd_py.write_text(
                "import json, pathlib, sys\n"
                "app = int(sys.argv[sys.argv.index('-app') + 1])\n"
                "idx = sys.argv.index('-manifest-json')\n"
                "pathlib.Path(sys.argv[idx + 1]).write_text(\n"
                "    json.dumps({\n"
                "        'appId': app,\n"
                "        'branch': 'public',\n"
                "        'buildId': app * 10,\n"
                "        'timeUpdated': '2024-09-13T19:20:39Z',\n"
                "        'depots': [{'depotId': 1, 'manifestId': '999', 'files': []}],\n"
                "    }),\n"
                "    encoding='utf-8',\n"
                ")\n",
                encoding="utf-8",
            )
            if os.name == "nt":
                fake_dd = tmp_dir / "fake_dd.cmd"
                fake_dd.write_text(f'@"{sys.executable}" "{fake_dd_py}" %*\r\n', encoding="utf-8")
            else:
                fake_dd = tmp_dir / "fake_dd.sh"
                fake_dd.write_text(f'#!/bin/sh\nexec "{sys.executable}" "{fake_dd_py}" "$@"\n', encoding="utf-8")
                fake_dd.chmod(0o755)

            config_file = tmp_dir / "config.json"
            config_file.write_text(
                json.dumps(
                    {
                        "lock_file": "nested/steam.lock.json",
                        "apps": [
                            {"name": "srv_a", "app": 90, "branch": "public", "os": "linux", "arch": "64", "language": ""},
                            {"name": "srv_b", "app": 996560, "branch": "public", "os": "linux", "arch": "64", "language": ""},
                        ],
                    }
                ),
                encoding="utf-8",
            )

            with patch.dict(os.environ, {"BUILD_WORKSPACE_DIRECTORY": str(ws_dir)}):
                self.assertEqual(main(["--depotdownloader", str(fake_dd), "--config", str(config_file)]), 0)
                raw = (ws_dir / "nested" / "steam.lock.json").read_bytes()
                self.assertNotIn(b"\r\n", raw)
                lock = json.loads(raw.decode("utf-8"))
                self.assertEqual(list(lock.keys()), ["srv_a", "srv_b"])
                self.assertEqual(lock["srv_a"]["buildId"], 900)
                self.assertEqual(lock["srv_b"]["buildId"], 9965600)

                empty_config = tmp_dir / "empty.json"
                empty_config.write_text("{}", encoding="utf-8")
                with self.assertRaises(SystemExit):
                    main(["--depotdownloader", str(fake_dd), "--config", str(empty_config)])


if __name__ == "__main__":
    unittest.main()
