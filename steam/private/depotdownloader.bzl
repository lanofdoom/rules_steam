visibility(["//..."])

_VERSION = "DepotDownloader_3.4.0"

_INTEGRITY = {
    "linux-arm64": "sha256-2fthLM68Hbju6jtARdIiHscEMTgTk86Qj7cvAdT5yBI=",
    "linux-x64": "sha256-qZnexmtIUPyWG9UDZmltI8LQ+texh5DmpWR7LxkJelM=",
    "macos-arm64": "sha256-YOgMfElvP5oHnNPGIDazXQiMJ7wBSbrzjwCetXpS9qU=",
    "macos-x64": "sha256-MhS2iVZNc+k0KopK72k95q09KTgBsPMApEZvYOx1vvs=",
    "windows-arm64": "sha256-FEm6R3demXQDbmFb7fANcr73R8xbk6eASO1OCyxjsrM=",
    "windows-x64": "sha256-Qcnp8N9Us60C5noRcmdW5ccyg718LhsErPpa5MLtN2c=",
}

def _detect_platform(repository_ctx):
    os_name = repository_ctx.os.name.lower()
    arch = repository_ctx.os.arch.lower()
    if arch in ("amd64", "x86_64", "x64"):
        cpu = "x64"
    elif arch in ("aarch64", "arm64"):
        cpu = "arm64"
    else:
        fail("Unsupported host architecture '{}' for DepotDownloader".format(repository_ctx.os.arch))

    if os_name.startswith("linux"):
        return "linux-" + cpu
    if os_name.startswith("mac") or os_name.startswith("darwin"):
        return "macos-" + cpu
    if os_name.startswith("windows"):
        return "windows-" + cpu
    fail("Unsupported host OS '{}' for DepotDownloader".format(repository_ctx.os.name))

def _depotdownloader_repo_impl(repository_ctx):
    platform = _detect_platform(repository_ctx)
    exe = "DepotDownloader.exe" if platform.startswith("windows") else "DepotDownloader"
    repository_ctx.download_and_extract(
        url = "https://github.com/SteamRE/DepotDownloader/releases/download/{}/DepotDownloader-{}.zip".format(
            _VERSION,
            platform,
        ),
        integrity = _INTEGRITY[platform],
    )
    repository_ctx.file(
        "BUILD.bazel",
        'exports_files(["{exe}"])\nalias(name = "bin", actual = "{exe}", visibility = ["//visibility:public"])\n'.format(
            exe = exe,
        ),
    )
    return repository_ctx.repo_metadata(reproducible = True)

depotdownloader_repo = repository_rule(
    implementation = _depotdownloader_repo_impl,
)

def _depotdownloader_ext_impl(module_ctx):
    depotdownloader_repo(name = "depotdownloader")
    return module_ctx.extension_metadata(reproducible = True)

depotdownloader = module_extension(
    implementation = _depotdownloader_ext_impl,
)
