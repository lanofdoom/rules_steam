import unittest

from manifest_shim import parse_manifest_only_output


class ManifestShimTest(unittest.TestCase):
    def test_parses_ansi_beta_fallback_and_flags(self) -> None:
        stdout = "\n".join(
            [
                "Depot 213 is not available from this account.",
                'Warning: Depot 1 does not have branch named "beta". Trying public branch.',
                "\x1b]9;4;3;0\x07Processing depot 1",
                "Manifest 2667117727132184734 (09/13/2024 19:20:39)",
                "\x1b]9;4;0\x1b\\Processing depot 92",
                "Manifest 111 (10/08/2024 02:46:16)",
            ]
        )
        txt_1 = "\n".join(
            [
                "Content Manifest for Depot 1 ",
                "",
                "          Size Chunks File SHA                                 Flags Name",
                "          1240      1 bd116f7fc3fed86263130a19a1cf2ff5606a8b86     0 valve/a.txt",
                "             0      0 0000000000000000000000000000000000000000    60 valve/dir",
                "             0      0 0000000000000000000000000000000000000000   220 valve/link",
                "        149901      1 73b085137fe8d5ef545fbd02aa9edf6c585e2f50    20 hlds_linux",
            ]
        )
        txt_92 = "\n".join(
            [
                "Content Manifest for Depot 92 ",
                "",
                "          Size Chunks File SHA                                 Flags Name",
                "          7778      1 496c53b72860b777de163b326a0a481aba6e4b3a    20 café/my launcher.sh",
            ]
        )
        res = parse_manifest_only_output(
            90,
            "beta",
            stdout,
            {
                "1:2667117727132184734": ("15961496", txt_1),
                "92:111": ("19999999", txt_92),
            },
        )
        self.assertEqual(res["buildId"], 19999999)
        self.assertEqual(
            res["depots"],
            [
                {
                    "depotId": 1,
                    "branch": "public",
                    "manifestId": "2667117727132184734",
                    "files": [
                        {"path": "valve/dir", "flags": 0x60},
                        {"path": "valve/link", "flags": 0x220},
                        {"path": "hlds_linux", "flags": 0x20},
                    ],
                },
                {
                    "depotId": 92,
                    "branch": "beta",
                    "manifestId": "111",
                    "files": [{"path": "café/my launcher.sh", "flags": 0x20}],
                },
            ],
        )

    def test_rejects_total_fallback_and_partial_depot_errors(self) -> None:
        txt = "          Size Chunks File SHA                                 Flags Name\n"
        with self.assertRaisesRegex(RuntimeError, "all depots fell back to public"):
            parse_manifest_only_output(
                1007,
                "typo-branch",
                'Warning: Depot 1006 does not have branch named "typo-branch". Trying public branch.\n'
                "Processing depot 1006\nManifest 111 (09/15/2026 18:29:10)\n",
                {"1006:111": ("25329704", txt)},
            )
        with self.assertRaisesRegex(RuntimeError, "No valid depot key"):
            parse_manifest_only_output(
                90,
                "public",
                "No valid depot key for 99, unable to download.\nProcessing depot 1\nManifest 111 (01/01/2024)\n",
                {"1:111": ("100", txt)},
            )
        with self.assertRaisesRegex(RuntimeError, "did not resolve a manifest"):
            parse_manifest_only_output(
                90,
                "public",
                "Processing depot 99\nProcessing depot 1\nManifest 111 (01/01/2024)\n",
                {"1:111": ("100", txt)},
            )
        with self.assertRaisesRegex(RuntimeError, "Invalid buildId"):
            parse_manifest_only_output(
                90,
                "beta",
                "Processing depot 1\nManifest 111 (01/01/2024)\n",
                {"1:111": ("0", txt)},
            )


if __name__ == "__main__":
    unittest.main()
