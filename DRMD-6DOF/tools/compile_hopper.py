"""Compile the animated Hopper QC into the GMod addon with StudioMDL++."""
import argparse
from pathlib import Path
import shutil
import struct
import subprocess
import tempfile


ROOT = Path(__file__).resolve().parents[1]
ADDON = ROOT / "descent_scanner"
ART = ROOT / "art" / "hopper"
GAMEINFO = '''"GameInfo" {
    game "Abaddon Hopper"
    FileSystem {
        SteamAppId 4000
        SearchPaths { Game "|gameinfo_path|." }
    }
}
'''


def compile_model(compiler):
    with tempfile.TemporaryDirectory(prefix="abaddon-studio-") as tmp:
        game = Path(tmp)
        (game / "gameinfo.txt").write_text(GAMEINFO, encoding="ascii")
        shutil.copytree(ADDON / "materials", game / "materials")
        models = game / "models" / "drmd"
        models.mkdir(parents=True)
        subprocess.run([compiler, "-game", str(game), "hopper_v1.qc"], cwd=ART, check=True)

        # Source binds vertex and strip data to the studio model with one checksum.
        headers = {".mdl": (b"IDST", 8), ".vvd": (b"IDSV", 8),
                   ".dx80.vtx": (struct.pack("<I", 7), 16),
                   ".dx90.vtx": (struct.pack("<I", 7), 16)}
        checksums = set()
        for suffix, (magic, offset) in headers.items():
            with (models / ("hopper_v1" + suffix)).open("rb") as file:
                header = file.read(32)
            if len(header) < 32 or header[:4] != magic:
                raise ValueError(f"Invalid studio header in {suffix}")
            checksums.add(header[offset:offset + 4])
        if len(checksums) != 1:
            raise ValueError("Model and vertex data belong to different builds")
        for suffix in headers:
            name = "hopper_v1" + suffix
            shutil.copyfile(models / name, ADDON / "models" / "drmd" / name)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("studiomdl", type=Path, help="Path to the StudioMDL++ executable")
    args = parser.parse_args()
    compile_model(str(args.studiomdl.resolve(strict=True)))
