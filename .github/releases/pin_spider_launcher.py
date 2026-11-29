#!/usr/bin/env python3
"""Find and verify the launcher CI artifact built from this merged main revision."""

import argparse
import json
from pathlib import Path
import re
import subprocess
import time
import zipfile

from package_granada import LAUNCHER, check, digest, entries, git


REPO = "terminaldetector/RayLight-"
WORKFLOW = ".github/workflows/abaddon-windows.yml"
ARTIFACT = "AbaddonLauncher-Windows-x64"


def gh(*args):
    return subprocess.check_output(("gh", *args))


def gh_json(*args):
    return json.loads(gh(*args))


def find_run(revision, wait):
    deadline = time.monotonic() + wait
    while True:
        runs = gh_json(
            "run", "list", "--repo", REPO, "--branch", "main", "--event", "push",
            "--workflow", Path(WORKFLOW).name, "--commit", revision, "--limit", "10", "--json",
            "databaseId,headSha,status,conclusion,event,headBranch,url",
        )
        matching = [
            run for run in runs
            if run["headSha"] == revision and run["event"] == "push" and run["headBranch"] == "main"
        ]
        for run in matching:
            if run["status"] == "completed" and run["conclusion"] == "success":
                return run
        check(any(run["status"] != "completed" for run in matching) or not matching,
              f"Windows CI failed on the merged main commit: {matching}")
        check(time.monotonic() < deadline, "Timed out waiting for the merged main Windows workflow")
        time.sleep(8)


def pin_launcher(source, revision, inputs, go, wait, metadata_only):
    run = find_run(revision, wait)
    run_id = run["databaseId"]
    jobs_metadata = gh_json("api", f"repos/{REPO}/actions/runs/{run_id}/jobs?per_page=100")
    windows = [job for job in jobs_metadata["jobs"] if job["name"] == "windows" and job["conclusion"] == "success"]
    passed = {
        step["name"] for job in windows for step in job["steps"] if step["conclusion"] == "success"
    }
    check({"Installation and launch contract tests", "Real Win32 window smoke"} <= passed,
          "CI artifact does not have successful launcher installation and real window checks")
    metadata = gh_json("api", f"repos/{REPO}/actions/runs/{run_id}/artifacts?per_page=100")
    matches = [item for item in metadata["artifacts"] if item["name"] == ARTIFACT and not item["expired"]]
    check(len(matches) == 1, f"Expected one active {ARTIFACT} artifact for {run_id}")
    artifact = gh_json("api", f"repos/{REPO}/actions/artifacts/{matches[0]['id']}")
    pin = artifact["workflow_run"]
    check(not artifact["expired"] and pin["id"] == run_id and pin["head_sha"] == revision
          and pin["head_branch"] == "main" and pin["repository_id"] == pin["head_repository_id"],
          f"Artifact did not build from merged main: {artifact['id']}")
    expected = artifact["digest"]
    check(isinstance(expected, str) and re.fullmatch(r"sha256:[0-9a-f]{64}", expected),
          "Windows CI artifact is missing its GitHub digest")
    launcher_pin = {
        "id": artifact["id"],
        "name": ARTIFACT,
        "run_id": run_id,
        "head_revision": revision,
        "input_zip_sha256": expected.removeprefix("sha256:"),
        "require_pinned_vcs": True,
        "input_git_objects": {
            path: git(source, "rev-parse", f"{revision}:{path}").decode().strip()
            for path in ("DRMD-6DOF/launcher", WORKFLOW)
        },
    }
    if metadata_only:
        return launcher_pin

    download = subprocess.run(
        ("gh", "api", f"repos/{REPO}/actions/artifacts/{artifact['id']}/zip"), capture_output=True,
    )
    # The CLI's error can display a signed URL. Keep it out of diagnostics.
    check(download.returncode == 0, "The local network could not download the official Windows CI ZIP")
    archive = download.stdout
    check(digest(archive) == expected.removeprefix("sha256:"), "Downloaded launcher ZIP differs from GitHub")
    inputs.mkdir(parents=True, exist_ok=True)
    archive_path = inputs / "launcher.zip"
    archive_path.write_bytes(archive)
    with zipfile.ZipFile(archive_path) as content:
        check(entries(content) == [LAUNCHER], "Windows CI ZIP must contain just AbaddonLauncher.exe")
        launcher = content.read(LAUNCHER)
    exe = inputs / LAUNCHER
    exe.write_bytes(launcher)
    embedded = set(subprocess.check_output((go, "version", "-m", exe), text=True).splitlines())
    check({
        "\tpath\tabaddon/launcher", "\tbuild\tGOOS=windows", "\tbuild\tGOARCH=amd64",
        f"\tbuild\tvcs.revision={revision}", "\tbuild\tvcs.modified=false",
    } <= embedded,
          "Downloaded launcher does not carry the clean merged revision")
    return launcher_pin | {"exe_sha256": digest(launcher)}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--source", required=True, type=Path)
    parser.add_argument("--pin", required=True, type=Path)
    parser.add_argument("--out", required=True, type=Path)
    parser.add_argument("--inputs", required=True, type=Path)
    parser.add_argument("--go", default="go")
    parser.add_argument("--wait", type=int, default=480)
    parser.add_argument("--metadata-only", action="store_true",
                        help="Pin the official ZIP digest; defer byte checks and installer smoke to hosted CI")
    args = parser.parse_args()
    source = args.source.resolve()
    config = json.loads(args.pin.read_text(encoding="utf-8"))
    revision = git(source, "rev-parse", "HEAD").decode().strip()
    check(re.fullmatch(r"[0-9a-f]{40}", revision), "Invalid source revision")
    git(source, "merge-base", "--is-ancestor", revision, "origin/main")
    config["revision"] = revision
    config["launcher"] = pin_launcher(
        source, revision, args.inputs.resolve(), args.go, args.wait, args.metadata_only,
    )
    args.out.write_text(json.dumps(config, indent=2) + "\n", encoding="utf-8")
    print(json.dumps(config["launcher"], indent=2))


if __name__ == "__main__":
    main()
