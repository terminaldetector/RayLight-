"""Reproduce the local handoff using the released campaign and its matching helper."""
from pathlib import Path
from zipfile import ZipFile, ZipInfo, ZIP_DEFLATED

base = "Half-Life-Abaddon-HL2-Campaign/"
files = {}
with ZipFile("Half-Life-Abaddon-HL2-Campaign-Windows.zip") as original:
    for item in original.namelist():
        name = item.removeprefix(base)
        if name.startswith("abaddon_campaign/") or name in {"BUILD_INFO.json", "abaddon-build.json", "GO_LICENSE.txt"}:
            files[name] = original.read(item)

for name in ("Abaddon-Local.exe", "README_RU.txt", "source/local_windows.go"):
    files[name] = Path(name).read_bytes()

# Match the timestamps and file modes of the handoff the user received.
stamp = {"source/local_windows.go": (52, 50), "README_RU.txt": (53, 32), "START_HERE_TZ_RU.md": (55, 24)}
with ZipFile("Abaddon-Local-Handoff-f67fae0.zip", "w") as archive:
    for name in sorted(files) + ["START_HERE_TZ_RU.md"]:
        minute, second = stamp.get(name, (52, 52))
        entry = ZipInfo("Abaddon-Local/" + name, (2026, 12, 20, 16, minute, second))
        entry.external_attr = (0o100700 if name == "Abaddon-Local.exe" else 0o100600) << 16
        data = files[name] if name in files else Path(name).read_bytes()
        archive.writestr(entry, data, compress_type=ZIP_DEFLATED, compresslevel=6)
