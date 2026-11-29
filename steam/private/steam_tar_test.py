import gzip
import os
from pathlib import Path
import sys
import tarfile
import unittest

from python.runfiles import runfiles


class SteamTarTest(unittest.TestCase):
    def test_layer_contents(self) -> None:
        r = runfiles.Create()
        assert r is not None
        tar_path = r.Rlocation(sys.argv[1])
        assert tar_path is not None
        raw = Path(tar_path).read_bytes()
        if raw[:2] == b"\x1f\x8b":
            self.assertEqual(raw[4:8], b"\x00\x00\x00\x00")
            raw = gzip.decompress(raw)
        self.assertEqual(b"hdrcharset=BINARY\n" in raw, os.name == "nt")
        with tarfile.open(tar_path, "r:*", encoding="utf-8") as tf:
            by_name = {m.name.lstrip("./"): m for m in tf.getmembers()}
            for d in ("opt", "opt/srv", "opt/srv/café"):
                self.assertIn(d, by_name, ascii(sorted(by_name)))
                self.assertTrue(by_name[d].isdir(), d)
                self.assertEqual((by_name[d].uid, by_name[d].gid), (1000, 1000), d)
            expected_files = {
                "opt/srv/my #run=1.sh": (0o755, b"#!/bin/sh\necho 1\n"),
                "opt/srv/demoted.sh": (0o644, b"new\n"),
                "opt/srv/café/cfg.txt": (0o644, b"new\n"),
            }
            for path, (mode, content) in expected_files.items():
                m = by_name[path]
                self.assertEqual(m.mode, mode, path)
                self.assertEqual((m.uid, m.gid), (1000, 1000), path)
                ex = tf.extractfile(m)
                assert ex is not None
                self.assertEqual(ex.read(), content, path)


if __name__ == "__main__":
    unittest.main(argv=sys.argv[:1])
