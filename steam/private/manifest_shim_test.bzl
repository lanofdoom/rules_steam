load(":manifest.bzl", "parse_manifest")
load(":manifest_shim.bzl", "parse_manifest_only_output")

visibility(["//steam/private"])

def _manifest_shim_test_impl(ctx):
    stdout = "\n".join([
        "Depot 213 is not available from this account.",
        'Warning: Depot 1 does not have branch named "beta". Trying public branch.',
        "\033]9;4;3;0\007Processing depot 1",
        "Manifest 2667117727132184734 (09/13/2024 19:20:39)",
        "\033]9;4;0\033\\Processing depot 92",
        "Manifest 111 (10/08/2024 02:46:16)",
    ])
    txt_1 = "\n".join([
        "Content Manifest for Depot 1 ",
        "",
        "          Size Chunks File SHA                                 Flags Name",
        "          1240      1 bd116f7fc3fed86263130a19a1cf2ff5606a8b86     0 valve/a.txt",
        "             0      0 0000000000000000000000000000000000000000    60 valve/dir",
        "             0      0 0000000000000000000000000000000000000000   220 valve/link",
        "        149901      1 73b085137fe8d5ef545fbd02aa9edf6c585e2f50    20 hlds_linux",
    ])
    txt_92 = "\n".join([
        "Content Manifest for Depot 92 ",
        "",
        "          Size Chunks File SHA                                 Flags Name",
        "          7778      1 496c53b72860b777de163b326a0a481aba6e4b3a    20 tools/my launcher.sh",
    ])
    shim_data = parse_manifest_only_output(
        90,
        "beta",
        stdout,
        {
            "1:2667117727132184734": ("15961496", txt_1),
            "92:111": ("19999999", txt_92),
        },
    )
    build_id, depots = parse_manifest(shim_data)
    if build_id != "19999999":
        fail("expected beta buildId '19999999', got {}".format(build_id))
    expected_depots = [
        {
            "app": "90",
            "depot": "1",
            "manifest": "2667117727132184734",
            "branch": "public",
            "executables": ["hlds_linux"],
            "files": [],
        },
        {
            "app": "90",
            "depot": "92",
            "manifest": "111",
            "branch": "beta",
            "executables": ["tools/my launcher.sh"],
            "files": [],
        },
    ]
    if depots != expected_depots:
        fail("expected {}, got {}".format(expected_depots, depots))

    return [AnalysisTestResultInfo(success = True, message = "ok")]

manifest_shim_test = rule(
    implementation = _manifest_shim_test_impl,
    test = True,
    analysis_test = True,
)
