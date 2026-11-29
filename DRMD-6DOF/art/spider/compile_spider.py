#!/usr/bin/env python3
"""Compile both Spider QCs with StudioMDL++ and install the validated Source files."""
import argparse
import json
from pathlib import Path
import shutil
from struct import unpack_from
import subprocess
from tempfile import TemporaryDirectory


ART = Path(__file__).resolve().parent
ADDON = ART.parents[1] / "descent_scanner"
FORMS = ("spider_compact", "spider_heavy")
SUFFIXES = {
    ".mdl": (b"IDST", 48, 8), ".vvd": (b"IDSV", 4, 8),
    ".dx80.vtx": (None, 7, 16), ".dx90.vtx": (None, 7, 16),
}
GAMEINFO = '''"GameInfo" {
    game "Abaddon Spider Turret"
    FileSystem {
        SteamAppId 4000
        SearchPaths { Game "|gameinfo_path|." }
    }
}
'''


def compile_models(executable, source, addon):
    installed_materials = addon / "materials"
    model_dir = addon / "models" / "drmd"
    model_dir.mkdir(parents=True, exist_ok=True)
    with TemporaryDirectory(prefix="abaddon-spider-studio-") as name:
        game = Path(name)
        (game / "gameinfo.txt").write_text(GAMEINFO, encoding="ascii")
        models = game / "models" / "drmd"
        models.mkdir(parents=True)
        materials = set()
        for form in FORMS:
            config = json.loads((source / f"{form}_manifest.json").read_text())
            materials.update(name for lod in config["lods"] for name in lod["materials"])
        for material in sorted(materials):
            for relative in (f"models/drmd/{material}.vmt", f"drmd/drmd_finish_{material}.vtf"):
                destination = game / "materials" / relative
                destination.parent.mkdir(parents=True, exist_ok=True)
                shutil.copyfile(installed_materials / relative, destination)
        for form in FORMS:
            subprocess.run([str(executable), "-game", str(game), f"{form}.qc"], cwd=source, check=True)
            checksums = set()
            for suffix, (magic, version, offset) in SUFFIXES.items():
                path = models / (form + suffix)
                head = path.read_bytes()[:32]
                if len(head) != 32 or magic and head[:4] != magic:
                    raise ValueError(f"Invalid Source signature in {path.name}")
                if unpack_from("<I", head, 4 if magic else 0)[0] != version:
                    raise ValueError(f"Unsupported Source version in {path.name}")
                checksums.add(head[offset:offset + 4])
            if len(checksums) != 1:
                raise ValueError(f"Model and vertex data belong to different builds: {form}")
        for form in FORMS:
            for suffix in SUFFIXES:
                filename = form + suffix
                shutil.copyfile(models / filename, model_dir / filename)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("studiomdl", type=Path)
    parser.add_argument("--source", type=Path, default=ART)
    parser.add_argument("--addon", type=Path, default=ADDON)
    args = parser.parse_args()
    compile_models(args.studiomdl.resolve(strict=True), args.source.resolve(), args.addon.resolve())
