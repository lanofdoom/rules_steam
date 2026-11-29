load(":repo_rules.bzl", "isolated_env")

visibility(["//steam/..."])

def _parse_manifest_txt(depot_id, content):
    in_table = False
    files = []
    for line in content.replace("\r\n", "\n").replace("\r", "\n").split("\n"):
        if not in_table:
            if line.strip().startswith("Size Chunks File SHA"):
                in_table = True
            continue
        tokens = [t for t in line.strip().split(" ") if t]
        if not tokens:
            continue
        if len(tokens) < 5:
            fail("Malformed manifest row in depot {}: {}".format(depot_id, line))
        flags_hex = tokens[3]
        if flags_hex != "0":
            after_sha = line.split(tokens[2], 1)[1].lstrip(" ")
            path = after_sha.split(" ", 1)[1]
            files.append({"path": path, "flags": int(flags_hex, 16)})
    if not in_table:
        fail("Missing file table header in manifest for depot {}".format(depot_id))
    return files

def parse_manifest_only_output(app_id, branch, output, depot_manifests):
    clean = output.replace("\007", "\n").replace("\033\\", "\n").replace("\r\n", "\n").replace("\r", "\n")
    fallback_depots = {}
    ordered_pairs = []
    cur_depot = None

    for raw_line in clean.split("\n"):
        line = raw_line.strip()
        if not line:
            continue
        if (
            "No valid depot key for " in line or
            (line.startswith("App ") and "is not available from this account" in line) or
            "Password required for branch " in line or
            "Password was invalid for branch " in line
        ):
            fail("DepotDownloader error for app {}: {}".format(app_id, line))
        if line.startswith("Warning: Depot ") and " does not have branch named " in line:
            fallback_depots[line[len("Warning: Depot "):].split(" ", 1)[0]] = True
        elif line.startswith("Processing depot "):
            if cur_depot != None:
                fail("Depot {} did not resolve a manifest for app {}".format(cur_depot, app_id))
            cur_depot = line[len("Processing depot "):].strip()
        elif line.startswith("Manifest ") and cur_depot != None:
            manifest_id = line[len("Manifest "):].split(" ", 1)[0]
            ordered_pairs.append((cur_depot, manifest_id))
            cur_depot = None

    if cur_depot != None:
        fail("Depot {} did not resolve a manifest for app {}".format(cur_depot, app_id))
    if not ordered_pairs:
        fail("No depot manifests resolved from DepotDownloader output")

    if branch.lower() != "public" and all([d in fallback_depots for d, _ in ordered_pairs]):
        fail("Branch '{}' was not found on app {} (all depots fell back to public)".format(branch, app_id))

    app_build_id = None
    depots = []
    for depot_id, manifest_id in ordered_pairs:
        key = "{}:{}".format(depot_id, manifest_id)
        if key not in depot_manifests:
            fail("Missing manifest file on disk for depot {} manifest {}".format(depot_id, manifest_id))
        dir_build_id, content = depot_manifests[key]
        if depot_id not in fallback_depots or branch.lower() == "public":
            if not dir_build_id.isdigit() or int(dir_build_id) <= 0:
                fail("Invalid buildId '{}' in DepotDownloader output for app {}".format(dir_build_id, app_id))
            bid = int(dir_build_id)
            if app_build_id == None:
                app_build_id = bid
            elif app_build_id != bid:
                fail("Conflicting build IDs across depots for app {}: {} vs {}".format(app_id, app_build_id, bid))
        depots.append({
            "depotId": int(depot_id),
            "branch": "public" if (depot_id in fallback_depots and branch.lower() != "public") else branch,
            "manifestId": manifest_id,
            "files": _parse_manifest_txt(depot_id, content),
        })

    if app_build_id == None:
        fail("Missing buildId in DepotDownloader output for app {}".format(app_id))

    return {
        "appId": int(app_id),
        "branch": branch,
        "buildId": app_build_id,
        "depots": depots,
    }

def resolve_app_manifest(module_ctx, dd_bin, home_dir, tag):
    work_rel = "_work_" + tag.name
    work_dir = module_ctx.path(work_rel)
    cmd = [
        dd_bin,
        "-app",
        str(tag.app),
        "-branch",
        tag.branch,
        "-os",
        tag.os,
        "-osarch",
        tag.arch,
        "-manifest-only",
    ]
    if tag.language:
        cmd += ["-language", tag.language]

    res = None
    for _ in range(3):
        if work_dir.exists:
            module_ctx.delete(work_dir)
        module_ctx.file(work_rel + "/.keep", "")
        res = module_ctx.execute(
            cmd,
            timeout = 300,
            environment = isolated_env(home_dir),
            working_directory = str(work_dir),
        )
        if res.return_code == 0:
            break
    if res.return_code != 0:
        fail("DepotDownloader failed for steam.app '{}' (app {}, exit {}):\n{}\n{}".format(
            tag.name,
            tag.app,
            res.return_code,
            res.stdout,
            res.stderr,
        ))

    depot_manifests = {}
    depots_dir = work_dir.get_child("depots")
    if depots_dir.exists:
        for depot_dir in depots_dir.readdir():
            prefix = "manifest_" + depot_dir.basename + "_"
            for build_dir in depot_dir.readdir() if depot_dir.is_dir else []:
                for f in build_dir.readdir() if build_dir.is_dir else []:
                    if f.basename.startswith(prefix) and f.basename.endswith(".txt"):
                        manifest_id = f.basename[len(prefix):-4]
                        depot_manifests[depot_dir.basename + ":" + manifest_id] = (
                            build_dir.basename,
                            module_ctx.read(f),
                        )

    return parse_manifest_only_output(
        tag.app,
        tag.branch,
        res.stdout + "\n" + res.stderr,
        depot_manifests,
    )
