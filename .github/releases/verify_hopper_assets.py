"""Verify every installed or downloadable file against the locally tested release."""
import hashlib
import json
from pathlib import Path
import sys
import zipfile

root = Path(sys.argv[1])
reference = Path(__file__).with_name("hopper-2026-11-29.json")
names = [
    "Half-Life-Abaddon-Full-Windows.zip",
    "Abaddon-Hopper-V1-GMod.zip",
    "AbaddonLauncher.exe",
    "Abaddon-Native-FlightLab-Win32.zip",
    "hopper_v1_flatgrass.dem",
    "HOPPER_FLATGRASS_RESULTS.txt",
    "abaddon-build.json",
]

def sha(data):
    return hashlib.sha256(data).hexdigest()

def zip_contents(path):
    with zipfile.ZipFile(path) as z:
        files = sorted(i.filename for i in z.infolist() if not i.is_dir())
        if len(files) != len(set(files)):
            raise ValueError(f"Duplicate filename in {path.name}")
        entries = [[name, sha(z.read(name))] for name in files]
    return sha(json.dumps(entries, separators=(",", ":")).encode())

raw = {name: sha((root/name).read_bytes()) for name in names}
contents = dict(raw)
for name in names[:2]:
    contents[name] = zip_contents(root/name)

if sys.argv[2:] == ["--record-local"]:
    reference.write_text(json.dumps(contents, indent=2) + "\n")
elif contents != json.loads(reference.read_text()):
    raise SystemExit("Release differs from the installation-tested files")
(root/"SHA256SUMS.txt").write_text("".join(f"{digest}  {name}\n" for name, digest in raw.items()))
print(json.dumps(raw, indent=2))
