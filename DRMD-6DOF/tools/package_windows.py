#!/usr/bin/env python3
"""Build a pinned Windows launcher and a complete offline Abaddon source/payload ZIP."""
import argparse
import hashlib
import io
import json
import os
from pathlib import Path
import shutil
import struct
import subprocess
import tempfile
import zipfile


def run(*args, cwd=None, env=None):
    return subprocess.check_output(args, cwd=cwd, env=env, text=True).strip()


def sha256(path):
    h = hashlib.sha256()
    with path.open("rb") as f:
        for block in iter(lambda: f.read(1024 * 1024), b""):
            h.update(block)
    return h.hexdigest()


def prebuilt_launcher_version(go, executable):
    data = executable.read_bytes()
    try:
        pe = struct.unpack_from("<I", data, 0x3c)[0]
        machine, _, _, _, _, optional_size, characteristics = struct.unpack_from("<HHIIIHH", data, pe + 4)
        magic = struct.unpack_from("<H", data, pe + 24)[0]
        subsystem = struct.unpack_from("<H", data, pe + 24 + 68)[0]
        if (data[:2] != b"MZ" or data[pe:pe + 4] != b"PE\0\0" or machine != 0x8664
                or optional_size < 70 or magic != 0x20b or subsystem != 2 or characteristics & 0x2000):
            raise ValueError("Expected an x64 Windows GUI executable for --launcher-exe.")
    except struct.error as error:
        raise ValueError("Invalid PE header in --launcher-exe.") from error

    try:
        version, *entries = run(go, "version", "-m", str(executable)).splitlines()
        version = version.rsplit(": ", 1)[-1]
    except (subprocess.CalledProcessError, ValueError) as error:
        raise ValueError("Could not read Go build metadata from --launcher-exe.") from error
    fields = [line.strip().split("\t", 2) for line in entries]
    packages = {parts[1] for parts in fields if parts[0] == "path" and len(parts) >= 2}
    settings = dict(parts[1].split("=", 1) for parts in fields
                    if parts[0] == "build" and len(parts) >= 2 and "=" in parts[1])
    if (not version.startswith("go") or packages != {"abaddon/launcher"}
            or settings.get("GOOS") != "windows" or settings.get("GOARCH") != "amd64"):
        raise ValueError("Expected Go build metadata for abaddon/launcher on windows/amd64.")
    return f"go version {version} windows/amd64"


def read_native_archive(path):
    if path.suffix.lower() != ".zip" or any(ch in path.name for ch in "\\:"):
        raise ValueError("Expected a ZIP file for --native-archive.")
    content = path.read_bytes()
    required = {"bin/client.dll", "bin/server.dll", "gameinfo.txt", "maps/d6_native_flightlab.bsp",
                "LICENSE", "thirdpartylegalnotices.txt"}
    try:
        with zipfile.ZipFile(io.BytesIO(content)) as archive:
            names = {entry.filename for entry in archive.infolist() if entry.file_size and not entry.is_dir()}
            missing = sorted({"abaddon_native/" + name for name in required} - names)
            if missing:
                raise ValueError("Native archive is missing " + ", ".join(missing))
            bad_entry = archive.testzip()
            if bad_entry:
                raise ValueError(f"Native archive has an invalid entry: {bad_entry}")
    except (zipfile.BadZipFile, RuntimeError) as error:
        raise ValueError(f"Cannot read --native-archive as a valid ZIP: {error}") from error
    return content


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--go", default="go")
    parser.add_argument("--out", type=Path, required=True)
    parser.add_argument("--runtime-only", action="store_true",
                        help="Package the launcher, installable content and native lab source without authoring assets")
    parser.add_argument("--launcher-exe", type=Path, help="Use a prebuilt Windows x64 GUI Abaddon launcher")
    parser.add_argument("--native-archive", type=Path, help="Include the Win32 SDK build, unpacked for a portable runtime or nested in the full archive")
    args = parser.parse_args()
    repo = Path(__file__).resolve().parents[2]
    if run("git", "status", "--porcelain", "--untracked-files=normal", cwd=repo):
        raise SystemExit("Commit all source changes before packaging a pinned build.")
    revision = run("git", "rev-parse", "HEAD", cwd=repo)
    tree = subprocess.check_output(("git", "ls-tree", "-rz", "--full-tree", revision), cwd=repo)
    tracked = []
    for entry in tree.split(b"\0"):
        if not entry:
            continue
        record, path = entry.split(b"\t", 1)
        mode, _, object_id = record.decode("ascii").split()
        tracked.append((path.decode(), mode, object_id))
    if args.native_archive and not any(path.startswith("DRMD-6DOF/native/hl2/") for path, _, _ in tracked):
        parser.error("--native-archive requires tracked Flight Lab source in DRMD-6DOF/native/hl2/")
    args.out.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(prefix="abaddon-package-") as temporary:
        env = os.environ.copy()
        env.update(GOOS="windows", GOARCH="amd64", CGO_ENABLED="0")
        executable = Path(temporary) / "AbaddonLauncher.exe"
        try:
            native_content = read_native_archive(args.native_archive) if args.native_archive else None
            if args.launcher_exe:
                shutil.copyfile(args.launcher_exe, executable)
                go_version = prebuilt_launcher_version(args.go, executable)
            else:
                subprocess.run([args.go, "build", "-trimpath", "-buildvcs=false", "-ldflags=-H=windowsgui -s -w",
                                "-o", str(executable), "."], cwd=repo / "DRMD-6DOF/launcher", env=env, check=True)
                go_version = run(args.go, "version")
        except (OSError, ValueError) as error:
            parser.error(str(error))
        payload_root = "DRMD-6DOF/descent_scanner"
        planned = {"DRMD-6DOF/INSTALL_RU.md", "DRMD-6DOF/MAPS_RU.md", "DRMD-6DOF/SYNC_RESULT_RU.md",
                   "DRMD-6DOF/WINDOWS_LAUNCHER_HANDOFF_RU.md", "DRMD-6DOF/launcher/README_RU.md",
                   "DRMD-6DOF/tools/build_native_flightlab.py", "DRMD-6DOF/tools/build_episode.py"}
        channel = "agent2-integration" if run("git", "branch", "--show-current", cwd=repo).startswith("integration/") else "main-integration"
        manifest = {"schema": 1, "project": "raylight-abaddon", "revision": revision,
                    "channel": channel, "payload_root": payload_root, "files": []}
        provenance = {
            "revision": revision,
            "export": "runtime-only" if args.runtime_only else "full-tree",
            "go": go_version, "launcher_platform": "windows/amd64",
            "gmod": "addon", "hl2": "content-only", "hl2-native": "experimental-source-lab",
            "native_windows_game_dlls": "external-sdk-build",
        }
        if args.launcher_exe:
            provenance["launcher_source"] = "prebuilt"
        archive = args.out / ("Half-Life-Abaddon-Windows.zip" if args.runtime_only else "Half-Life-Abaddon-Full-Windows.zip")
        staged = archive.with_suffix(".tmp")
        sums = []
        handoff = b""
        with zipfile.ZipFile(staged, "w", zipfile.ZIP_DEFLATED, compresslevel=6) as z:
            def add(name, content):
                digest = hashlib.sha256(content).hexdigest()
                z.writestr("Half-Life-Abaddon/" + name, content)
                sums.append(f"{digest}  {name}")
                return digest

            for path, mode, object_id in tracked:
                if args.runtime_only and path not in planned and not path.startswith((payload_root + "/", "DRMD-6DOF/native/hl2/", "DRMD-6DOF/swep_construction_kit/")):
                    continue
                if not mode.startswith("100"):
                    raise SystemExit(f"Unsupported tracked entry: {path}")
                content = subprocess.check_output(("git", "cat-file", "blob", object_id), cwd=repo)
                digest = add(path, content)
                if path.startswith(payload_root + "/"):
                    manifest["files"].append({"path": path[len(payload_root)+1:], "sha256": digest, "size": len(content)})
                elif path == "DRMD-6DOF/launcher/README_RU.md":
                    add("START_HERE_RU.md", content)
                elif path == "DRMD-6DOF/WINDOWS_LAUNCHER_HANDOFF_RU.md":
                    handoff = content
            manifest_bytes = (json.dumps(manifest, ensure_ascii=False, indent=2) + "\n").encode()
            add("abaddon-build.json", manifest_bytes)
            if native_content is not None:
                if args.runtime_only:
                    with zipfile.ZipFile(io.BytesIO(native_content)) as native:
                        for entry in native.infolist():
                            if entry.is_dir() or not entry.filename.startswith("abaddon_native/"):
                                continue
                            parts = entry.filename.split("/")
                            if any(part in ("", ".", "..") for part in parts) or "\\" in entry.filename or ":" in entry.filename:
                                raise ValueError(f"Unsafe native archive path: {entry.filename}")
                            add(entry.filename, native.read(entry))
                    provenance["native_windows_game_dlls"] = "abaddon_native/bin"
                    provenance["hl2-native"] = "campaign-and-flight-lab"
                    provenance["native_archive_sha256"] = hashlib.sha256(native_content).hexdigest()
                else:
                    name = args.native_archive.name
                    provenance["native_windows_game_dlls"] = "included-as-native-archive"
                    provenance["native_archive"] = {"name": name, "sha256": add(name, native_content)}
            add("BUILD_INFO.json", (json.dumps(provenance, ensure_ascii=False, indent=2) + "\n").encode())
            add(executable.name, executable.read_bytes())
            go_license = Path(run(args.go, "env", "GOROOT", env=env)) / "LICENSE"
            add("GO_LICENSE.txt", go_license.read_bytes())
            z.writestr("Half-Life-Abaddon/SHA256SUMS", "\n".join(sorted(sums)) + "\n")
        staged.replace(archive)
        shutil.copy2(executable, args.out / executable.name)
        (args.out / "ABADDON_WINDOWS_LAUNCHER_HANDOFF.md").write_bytes(handoff)
        (args.out / "abaddon-build.json").write_bytes(manifest_bytes)
        (args.out / "SHA256SUMS.txt").write_text("\n".join(
            f"{sha256(args.out / name)}  {name}" for name in
            [archive.name, executable.name, "ABADDON_WINDOWS_LAUNCHER_HANDOFF.md", "abaddon-build.json"]) + "\n", encoding="utf-8")
        print(json.dumps({"revision": revision, "archive": str(archive.resolve()),
                          "bytes": archive.stat().st_size, "sha256": sha256(archive),
                          "payload_files": len(manifest["files"])}, indent=2))


if __name__ == "__main__":
    main()
