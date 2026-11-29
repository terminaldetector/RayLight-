#!/usr/bin/env python3
"""Package a pinned release with its tested Windows binaries."""

import argparse
from datetime import datetime, timezone
import hashlib
import io
import json
from pathlib import Path, PurePosixPath
import re
import shutil
import struct
import subprocess
import zipfile


FULL = "Half-Life-Abaddon-Full-Windows.zip"
ADDON = "Abaddon-Hopper-V1-GMod.zip"
ART = "Abaddon-Granada-Hopper-Blender.zip"
NATIVE = "Abaddon-Native-FlightLab-Win32.zip"
LAUNCHER = "AbaddonLauncher.exe"
BUILD = "abaddon-build.json"
DEMO = "hopper_v1_flatgrass.dem"
QA = "HOPPER_FLATGRASS_RESULTS.txt"
SUPPORT_QA = "SUPPORTS_FLATGRASS_RESULTS.txt"
HANDOFF = "ABADDON_WINDOWS_LAUNCHER_HANDOFF.md"
ROOT = "DRMD-6DOF/"
PAYLOAD = ROOT + "descent_scanner/"
ART_ROOT = ROOT + "art/hopper/"
MATERIALS = PAYLOAD + "materials/models/drmd/hopper_"
ORIGINAL_ROM_SHA = {
    "7c5a7feaf69c1f177cc3515a2f514eeff9327bcc2745ecc951052b62cf0d910e",
    "75d47feae6e52ca4d64eb78bb4be0f2b53f9be7c1d64e83dddc8654762217d37",
}


def check(passed, reason):
    if not passed:
        raise ValueError(reason)


def digest(data):
    return hashlib.sha256(data).hexdigest()


def git(source, *args):
    return subprocess.check_output(("git", "-C", source, *args))


def git_object(data):
    return hashlib.sha1(b"blob " + str(len(data)).encode() + b"\0" + data).hexdigest()


def git_files(source):
    files = {}
    for item in git(source, "ls-tree", "-rz", "--full-tree", "HEAD").rstrip(b"\0").split(b"\0"):
        metadata, name = item.split(b"\t", 1)
        mode, kind, oid = metadata.decode("ascii").split()
        name = name.decode()
        check(kind == "blob" and mode.startswith("100"), f"Unsupported Git entry: {name}")
        files[name] = oid
    return files


def entries(archive):
    names = sorted(item.filename for item in archive.infolist() if not item.is_dir())
    check(len(names) == len({name.casefold() for name in names}), "ZIP has duplicate paths")
    for name in names:
        path = PurePosixPath(name)
        check(
            name == path.as_posix() and not path.is_absolute()
            and ".." not in path.parts and "\\" not in name and ":" not in name,
            f"Invalid archive path: {name}",
        )
    return names


def unpack_input(config, source, inputs):
    for item in (config["launcher"], config["native"]):
        for path, expected in item["input_git_objects"].items():
            actual = git(source, "rev-parse", f"HEAD:{path}").decode().strip()
            check(actual == expected, f"CI reuse invalid for changed input {path}")
    launcher_zip = inputs / "launcher.zip"
    native = inputs / NATIVE
    check(digest(launcher_zip.read_bytes()) == config["launcher"]["input_zip_sha256"], "Launcher CI ZIP changed")
    check(digest(native.read_bytes()) == config["native"]["input_zip_sha256"], "Native CI ZIP changed")
    with zipfile.ZipFile(launcher_zip) as archive:
        check(entries(archive) == [LAUNCHER], "Launcher CI ZIP must contain just the EXE")
        data = archive.read(LAUNCHER)
    check(digest(data) == config["launcher"]["exe_sha256"], "Launcher executable changed")
    executable = inputs / LAUNCHER
    executable.write_bytes(data)
    with zipfile.ZipFile(native) as archive:
        model_paths = [
            f"models/drmd/{model}{extension}"
            for model in ("shot_kinetic", "shot_arcpulse", "mine_plasma", "mine_gravity", "supply")
            for extension in (".mdl", ".vvd", ".dx80.vtx", ".dx90.vtx")
        ]
        material_paths = [
            f"materials/models/drmd/{name}.vmt"
            for name in ("armor", "canvas", "copper", "dark", "edge", "emit", "frame", "glass", "hazard", "hot", "steel")
        ] + [f"materials/drmd/drmd_finish_{name}.vtf" for name in ("alloy", "coating", "glass", "polymer")]
        source_paths = ["gameinfo.txt", "maps/d6_native_flightlab.bsp", "LICENSE", "thirdpartylegalnotices.txt"]
        dll_paths = ["bin/client.dll", "bin/server.dll"]
        expected = {"BUILD_INFO.json"} | {
            f"abaddon_native/{name}" for name in model_paths + material_paths + source_paths + dll_paths
        }
        check(set(entries(archive)) == expected, "Native CI ZIP composition changed")
        metadata = json.loads(archive.read("BUILD_INFO.json").decode("utf-8-sig"))
        checks = {"PE32 DLL", "i386", "CreateInterface export", "AbaddonMountShot"}
        check(
            metadata["revision"] == config["native"]["build_revision"]
            and metadata["source_sdk_revision"] == config["native"]["sdk_revision"]
            and metadata["platform"] == "windows-i386" and metadata["toolset"] == "v143"
            and checks <= set(metadata["checks"]),
            "Native CI ZIP provenance changed",
        )
        for name in model_paths + material_paths:
            check(archive.read(f"abaddon_native/{name}") == (source / PAYLOAD / name).read_bytes(),
                  f"Native CI ZIP has a changed shared resource: {name}")
        for name in source_paths:
            check(archive.read(f"abaddon_native/{name}") == (source / ROOT / "native/hl2" / name).read_bytes(),
                  f"Native CI ZIP has a changed native resource: {name}")
        for name in dll_paths:
            content = archive.read(f"abaddon_native/{name}")
            offset = struct.unpack_from("<I", content, 0x3C)[0]
            signature, machine = struct.unpack_from("<4sH", content, offset)
            characteristics = struct.unpack_from("<H", content, offset + 22)[0]
            optional = struct.unpack_from("<H", content, offset + 24)[0]
            check(
                content[:2] == b"MZ" and signature == b"PE\0\0" and machine == 0x14C and optional == 0x10B
                and characteristics & 0x2000 and b"CreateInterface" in content,
                f"Expected i386 Source DLL: {name}",
            )
    return executable, native


def create_zip(path, source_date, names_and_contents):
    with zipfile.ZipFile(path, "w", compression=zipfile.ZIP_DEFLATED, compresslevel=6) as archive:
        for name, data in names_and_contents:
            info = zipfile.ZipInfo(name, source_date)
            info.create_system = 3
            info.external_attr = 0o100644 << 16
            archive.writestr(info, data, compress_type=zipfile.ZIP_DEFLATED, compresslevel=6)


def reject_original_rom(data, name):
    if len(data) == 524288:
        check(digest(data) not in ORIGINAL_ROM_SHA, f"Original Granada ROM found in {name}")
    if name.casefold().endswith(".zip"):
        with zipfile.ZipFile(io.BytesIO(data)) as archive:
            for item in archive.infolist():
                if item.file_size == 524288:
                    check(digest(archive.read(item)) not in ORIGINAL_ROM_SHA, f"Original Granada ROM found in {name}")


def validate_zip(path, source_entries, generated=None):
    generated = generated or {}
    with zipfile.ZipFile(path) as archive:
        names = entries(archive)
        check(set(names) == set(source_entries) | set(generated), f"Unexpected files in {path.name}")
        hashes = {}
        for name in names:
            data = archive.read(name)
            hashes[name] = digest(data)
            reject_original_rom(data, name)
            if name in source_entries:
                check(git_object(data) == source_entries[name], f"Archive content differs from Git: {name}")
            elif generated[name] is not None:
                check(data == generated[name], f"Generated content differs: {name}")
    return hashes


def default_evidence(config):
    return [
        {"path": config["demo_path"], "name": DEMO, "kind": "demo", "map": "gm_flatgrass"},
        {"path": config["qa_path"], "name": QA, "kind": "qa",
         "label": "D6 Hopper QA", "checks": config["hopper_checks"]},
        {"path": config["support_qa_path"], "name": SUPPORT_QA, "kind": "qa",
         "label": "D6 Autonomous Support QA", "checks": config.get("support_checks")},
    ]


def copy_evidence(evidence, source, tracked, out):
    for item in evidence:
        path, name, kind = item["path"], item["name"], item["kind"]
        check(path in tracked, f"Evidence has no Git entry: {path}")
        data = (source / path).read_bytes()
        check(git_object(data) == tracked[path], f"Evidence changed: {path}")
        if kind == "demo":
            check(len(data) >= 1072 and data[:8] == b"GMODEMO\0", f"Invalid SourceTV demo: {path}")
            map_name = data[536:796].split(b"\0", 1)[0].decode("ascii")
            duration, ticks, frames, _ = struct.unpack_from("<fiii", data, 1056)
            check(map_name == item["map"] and duration > 0 and ticks > 0 and frames > 0,
                  f"Demo did not record an encounter in {item['map']}")
        elif kind == "qa":
            qa = data.decode("utf-8")
            prefix = re.escape(f"[{item['label']}]")
            match = re.search(rf"^{prefix} COMPLETE \| ([1-9][0-9]*) checks \| 0 failures$", qa, re.MULTILINE)
            count = item.get("checks")
            check(match and (count is None or int(match.group(1)) == count)
                  and not re.search(rf"^{prefix} FAIL\b", qa, re.MULTILINE), f"QA is incomplete or failed: {name}")
        elif kind == "png":
            check(data.startswith(b"\x89PNG\r\n\x1a\n") and data[12:16] == b"IHDR",
                  f"Invalid preview image: {path}")
            check(all(dimension > 0 for dimension in struct.unpack_from(">II", data, 16)), f"Empty preview: {path}")
        elif kind == "jpeg":
            check(data.startswith(b"\xff\xd8\xff") and data.endswith(b"\xff\xd9"),
                  f"Invalid JPEG preview: {path}")
        elif kind == "blend":
            check(data.startswith((b"BLENDER", b"\x28\xb5\x2f\xfd", b"\x1f\x8b")),
                  f"Invalid Blender master: {path}")
        elif kind == "mp4":
            check(len(data) > 32 and data[4:8] == b"ftyp", f"Invalid MP4: {path}")
        else:
            raise ValueError(f"Invalid evidence type: {kind}")
        (out / name).write_bytes(data)


def compose(config, source, inputs, out, go):
    revision = config["revision"]
    check(re.fullmatch(r"[0-9a-f]{40}", revision), "Set revision to the final merged main commit")
    check(git(source, "rev-parse", "HEAD").decode().strip() == revision, "Source checkout does not match final commit")
    addon_name = config.get("addon_archive", ADDON)
    art_name = config.get("art_archive", ART)
    evidence = config["evidence"] if "evidence" in config else default_evidence(config)
    files = (FULL, addon_name, art_name, NATIVE, LAUNCHER, BUILD, *(x["name"] for x in evidence), HANDOFF)
    check(len(files) == len(set(files))
          and all(re.fullmatch(r"[A-Za-z0-9_][A-Za-z0-9_.-]*", name) for name in files),
          "Release asset names must be unique plain filenames")
    readme = (source / "README.md").read_text(encoding="utf-8")
    download_root = f"https://github.com/terminaldetector/RayLight-/releases/download/{config['release_tag']}/"
    linked_assets = set(re.findall(re.escape(download_root) + r"([A-Za-z0-9_][A-Za-z0-9_.-]*)", readme))
    check({FULL, addon_name} <= linked_assets and linked_assets <= set(files) | {"SHA256SUMS.txt"},
          "README download links do not match the versioned release assets")
    executable, native = unpack_input(config, source, inputs)
    if config["launcher"].get("require_pinned_vcs"):
        launcher_revision = config["launcher"]["head_revision"]
        metadata = subprocess.check_output((go, "version", "-m", executable), text=True)
        check(f"\tbuild\tvcs.revision={launcher_revision}" in metadata.splitlines()
              and "\tbuild\tvcs.modified=false" in metadata.splitlines(),
              "Launcher executable does not identify the clean pinned launcher revision")
    out.mkdir(parents=True, exist_ok=True)
    subprocess.run(
        ("python3", source / ROOT / "tools/package_windows.py", "--out", out, "--go", go,
         "--launcher-exe", executable, "--native-archive", native),
        check=True,
    )
    tracked = git_files(source)
    timestamp = int(git(source, "show", "-s", "--format=%ct", revision))
    source_date = datetime.fromtimestamp(timestamp, tz=timezone.utc).timetuple()[:6]
    check(1980 <= source_date[0] <= 2107, "Revision timestamp cannot appear in a ZIP")
    with zipfile.ZipFile(out / FULL) as archive:
        names = entries(archive)
        temp = out / "normalized.zip"
        create_zip(temp, source_date, ((name, archive.read(name)) for name in names))
    temp.replace(out / FULL)
    payload_paths = {name: oid for name, oid in tracked.items() if name.startswith(PAYLOAD)}
    check(bool(payload_paths), "The GMod addon is empty")
    create_zip(out / addon_name, source_date,
               (("descent_scanner/" + path.removeprefix(PAYLOAD), (source / path).read_bytes())
                for path in sorted(payload_paths)))
    art_root = config.get("art_root", ART_ROOT)
    art_keyword = config.get("art_keyword", "hopper")
    include_compiled = config.get("include_compiled_art", False)
    art_paths = {
        path: oid for path, oid in tracked.items()
        if path.startswith(art_root)
        or (path.startswith(PAYLOAD + "materials/") and art_keyword in PurePosixPath(path).name.casefold())
        or (include_compiled and path.startswith(PAYLOAD + "models/")
            and art_keyword in PurePosixPath(path).name.casefold())
    }
    for path in config.get("art_dependencies", []):
        check(path in tracked, f"Missing model generator dependency: {path}")
        art_paths[path] = tracked[path]
    if config.get("include_material_textures", False):
        for path in tuple(art_paths):
            if path.startswith(PAYLOAD + "materials/") and path.endswith(".vmt"):
                material = (source / path).read_text(encoding="utf-8")
                for texture in re.findall(
                    r'"?\$(?:basetexture|bumpmap|normalmap|detail|envmapmask|selfillummask|'
                    r'phongexponenttexture|lightwarptexture)2?"?\s+"?((?:models/)?drmd/[A-Za-z0-9_./-]+)"?',
                    material,
                    flags=re.IGNORECASE,
                ):
                    dependency = PAYLOAD + f"materials/{texture.removesuffix('.vtf')}.vtf"
                    check(dependency in tracked and (source / dependency).read_bytes().startswith(b"VTF\0"),
                          f"Invalid texture {texture} referenced by {path}")
                    art_paths[dependency] = tracked[dependency]
    required_art = set(config.get("required_art", {
        ART_ROOT + "hopper_v1.blend", ART_ROOT + "hopper_v1.qc",
        ART_ROOT + "hopper_v1_ref.smd", ART_ROOT + "hopper_v1_manifest.json",
        MATERIALS + "shell.vmt", MATERIALS + "emitter_red.vmt",
    }))
    check(required_art <= set(art_paths) and any(path.endswith(".blend") for path in art_paths),
          "Missing Blender assets, compile sources or materials")
    if include_compiled:
        models = [path for path in art_paths if path.startswith(PAYLOAD + "models/") and path.endswith(".mdl")]
        check(models and all((source / path).read_bytes().startswith(b"IDST") for path in models),
              "Missing compiled Source models in the art archive")
    create_zip(out / art_name, source_date, ((path, (source / path).read_bytes()) for path in sorted(art_paths)))

    shutil.copyfile(native, out / NATIVE)
    copy_evidence(evidence, source, tracked, out)

    full_source = {f"Half-Life-Abaddon/{path}": oid for path, oid in tracked.items()}
    full_source["Half-Life-Abaddon/START_HERE_RU.md"] = tracked[ROOT + "launcher/README_RU.md"]
    full_generated = {
        f"Half-Life-Abaddon/{name}": (out / name).read_bytes() for name in (NATIVE, LAUNCHER, BUILD)
    } | {f"Half-Life-Abaddon/{name}": None for name in ("BUILD_INFO.json", "GO_LICENSE.txt", "SHA256SUMS")}
    full_hashes = validate_zip(out / FULL, full_source, full_generated)
    addon_hashes = validate_zip(
        out / addon_name, {"descent_scanner/" + path.removeprefix(PAYLOAD): oid for path, oid in payload_paths.items()},
    )
    art_hashes = validate_zip(out / art_name, art_paths)
    install = json.loads((out / BUILD).read_text(encoding="utf-8"))
    installer_payload = {
        f"descent_scanner/{item['path']}": item["sha256"] for item in install["files"]
    }
    check(install["revision"] == revision and install["payload_root"] == PAYLOAD.rstrip("/")
          and len(install["files"]) == len(installer_payload) and installer_payload == addon_hashes
          and all(item["size"] == (source / PAYLOAD / item["path"]).stat().st_size for item in install["files"]),
          "Installer manifest does not match the pinned addon")
    with zipfile.ZipFile(out / FULL) as archive:
        checksums = archive.read("Half-Life-Abaddon/SHA256SUMS").decode().splitlines()
        zip_manifest = {}
        for item in checksums:
            sha, path = item.split("  ", 1)
            check(path not in zip_manifest, f"Duplicate ZIP checksum: {path}")
            zip_manifest[path] = sha
        prefix = "Half-Life-Abaddon/"
        full_hashes_without_sums = {name.removeprefix(prefix): sha for name, sha in full_hashes.items()
                                   if name != prefix + "SHA256SUMS"}
        check(zip_manifest == full_hashes_without_sums, "Full ZIP internal checksums do not match its contents")
        provenance = json.loads(archive.read(prefix + "BUILD_INFO.json"))
        check(provenance["revision"] == revision and provenance["launcher_source"] == "prebuilt"
              and provenance["native_archive"] == {"name": NATIVE, "sha256": config["native"]["input_zip_sha256"]},
              "Full ZIP provenance does not match pinned CI inputs")
    check(git_object((out / HANDOFF).read_bytes()) == tracked[ROOT + "WINDOWS_LAUNCHER_HANDOFF_RU.md"],
          "Handoff differs from the shipped source")
    raw = {name: digest((out / name).read_bytes()) for name in files}
    fingerprints = dict(raw)
    for name, hashes in ((FULL, full_hashes), (addon_name, addon_hashes), (art_name, art_hashes)):
        fingerprints[name] = digest(json.dumps(hashes, sort_keys=True, separators=(",", ":")).encode())
    (out / "SHA256SUMS.txt").write_text(
        "".join(f"{raw[name]}  {name}\n" for name in files), encoding="utf-8",
    )
    return fingerprints


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--pin", required=True, type=Path)
    parser.add_argument("--source", required=True, type=Path)
    parser.add_argument("--inputs", required=True, type=Path)
    parser.add_argument("--out", required=True, type=Path)
    parser.add_argument("--go", default="go")
    parser.add_argument("--reference", required=True, type=Path)
    parser.add_argument("--record-local", action="store_true",
                        help="Record this local package's validated contents for the CI comparison")
    args = parser.parse_args()
    config = json.loads(args.pin.read_text(encoding="utf-8"))
    fingerprints = compose(config, args.source.resolve(), args.inputs.resolve(), args.out.resolve(), args.go)
    report = {"revision": config["revision"], "assets": fingerprints}
    if args.record_local:
        args.reference.write_text(json.dumps(report, indent=2) + "\n", encoding="utf-8")
    else:
        check(json.loads(args.reference.read_text(encoding="utf-8")) == report,
              "CI output differs from the locally verified release")
    print(json.dumps(report, indent=2))


if __name__ == "__main__":
    main()
