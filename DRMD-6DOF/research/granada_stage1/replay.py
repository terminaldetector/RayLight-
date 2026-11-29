"""Run a short deterministic Granada trace with a user-provided Mega Drive ROM."""

import argparse
import gzip
import hashlib
import json
from pathlib import Path
import tempfile
from zipfile import BadZipFile, ZipFile


ROM_SIZE = 524_288
ROM_REVISIONS = {
    "7c5a7feaf69c1f177cc3515a2f514eeff9327bcc2745ecc951052b62cf0d910e": "handoff",
    "75d47feae6e52ca4d64eb78bb4be0f2b53f9be7c1d64e83dddc8654762217d37": "Rev A",
}
STATE_SIZE = 1_036_288
# Hash the uncompressed state so repacking it as gzip does not change its identity.
HANDOFF_STATES = {
    "fd7b4286b3132d0cf463d9ac21f66a3e0443cf2f7e51a14235f946a8689aa2e3",
    "02490532e196d30206e46423d794b046a4e4259db64c5bed80aa68cbadcde9fc",
    "cbe4b9f2feabedec7ac59e7a4fb7c936bafe20d7ae3ed7a9bbc5368c97234192",
    "917a5a3556a190290813e4352aaa37b31df96ced611de745348a9474479d0130",
}

RAM_FIELDS = {
    "lives": (0xFFB457, "|i1"),
    "score": (0xFFB41A, ">u4"),
    "shield": (0xFFB455, "|u1"),
    "targets": (0xFFB432, ">u4"),
    "px": (0xFFAB18, ">i4"),
    "py": (0xFFAB1C, ">i4"),
    "hopper_type": (0xFF87A0, ">u4"),
    "hopper_x": (0xFF87A4, ">i4"),
    "hopper_y": (0xFF87A8, ">i4"),
    "hopper_vx": (0xFF87AC, ">i2"),
    "hopper_vy": (0xFF87AE, ">i2"),
    "hopper_height": (0xFF87B0, "|i1"),
    "hopper_timer": (0xFF87B2, "|u1"),
    "hopper_phase": (0xFF87B9, "|u1"),
    "hopper_hp": (0xFF87BC, ">i4"),
}


def read_rom(path):
    extensions = {".md", ".bin"}
    suffix = path.suffix.lower()
    if suffix in extensions:
        with path.open("rb") as source:
            image = source.read(ROM_SIZE + 1)
        if len(image) != ROM_SIZE:
            raise ValueError("Granada ROM должен занимать 524288 байт.")
        digest = hashlib.sha256(image).hexdigest()
        if digest in ROM_REVISIONS:
            return image, digest
    elif suffix == ".zip":
        with ZipFile(path) as archive:
            for member in archive.infolist():
                if Path(member.filename).suffix.lower() not in extensions or member.file_size != ROM_SIZE:
                    continue
                image = archive.read(member)
                digest = hashlib.sha256(image).hexdigest()
                if digest in ROM_REVISIONS:
                    return image, digest
    else:
        raise ValueError("Укажите ROM в формате .md, .bin или .zip.")
    raise ValueError("SHA-256 ROM не совпадает ни с ревизией handoff, ни с Rev A.")


def read_state(path, revision):
    if path is None:
        return None, None
    with path.open("rb") as source:
        signature = source.read(2)
        source.seek(0)
        if signature == b"\x1f\x8b":
            with gzip.GzipFile(fileobj=source) as compressed:
                state = compressed.read(STATE_SIZE + 1)
        else:
            state = source.read(STATE_SIZE + 1)
    if len(state) != STATE_SIZE or not state.startswith(b"GENPLUS-GX 1.7.5"):
        raise ValueError("Ожидается сохранение Genesis Plus GX 1.7.5 из Stable Retro 1.0.1.")
    digest = hashlib.sha256(state).hexdigest()
    if revision == "Rev A" and digest in HANDOFF_STATES:
        raise ValueError("Этот сейв handoff останавливает ход игры в Rev A. Запустите Rev A с холодной загрузки или используйте ROM handoff.")
    return state, digest


def make_plan(raw_plan, frames):
    plan = json.loads(raw_plan) if raw_plan is not None else [{"frames": frames, "buttons": []}]
    if not isinstance(plan, list) or not plan:
        raise ValueError("План должен содержать хотя бы один сегмент.")
    for segment in plan:
        if not isinstance(segment, dict) or type(segment.get("frames")) is not int or segment["frames"] < 1:
            raise ValueError("Поле frames в каждом сегменте должно быть положительным целым.")
        buttons = segment.get("buttons", [])
        if not isinstance(buttons, list) or not all(isinstance(button, str) for button in buttons):
            raise ValueError("Поле buttons должно содержать список названий кнопок.")
        segment["buttons"] = [button.upper() for button in buttons]
    return plan


def replay(rom_path, state, plan, screenshot):
    try:
        import numpy as np
        from PIL import Image
        import stable_retro as retro
    except ImportError as error:
        raise RuntimeError("Установите зависимости командой python3 -m pip install stable-retro==1.0.1 Pillow.") from error

    buttons = retro.get_system_info("Genesis")["buttons"]
    inputs = []
    for segment in plan:
        pressed = set(segment["buttons"])
        unknown = pressed.difference(buttons)
        if unknown:
            raise ValueError("Неизвестные кнопки " + ", ".join(sorted(unknown)))
        inputs.append((segment["frames"], np.array([button in pressed for button in buttons], dtype=np.uint8)))

    emulator = retro.RetroEmulator(str(rom_path))
    data = retro.data.GameData()
    emulator.configure_data(data)
    for name, (address, field_type) in RAM_FIELDS.items():
        data.set_variable(name, {"address": address, "type": field_type})
    if state is not None:
        emulator.step()
        if not emulator.set_state(state):
            raise ValueError("Эмулятор отклонил сохранение.")

    trace = []
    for frames, mask in inputs:
        emulator.set_button_mask(mask, 0)
        for _ in range(frames):
            emulator.step()
            data.update_ram()
            values = data.lookup_all()
            if values["hopper_type"] != 0x25:
                values = {key: value for key, value in values.items() if not key.startswith("hopper_") or key == "hopper_type"}
            trace.append({"frame": len(trace) + 1, **values})
    pixels = emulator.get_screen()
    if screenshot is not None:
        with screenshot.open("xb") as output:
            Image.fromarray(pixels).save(output, format="PNG")
    return {
        "emulator": f"stable-retro {retro.__version__.strip()} / Genesis Plus GX",
        "fps": emulator.get_screen_rate(),
        "rgb_shape": list(pixels.shape),
        "plan": plan,
        "trace": trace,
    }


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("rom", type=Path)
    parser.add_argument("--state", type=Path, help="Сохранение .state или холодная загрузка без этого параметра")
    plan = parser.add_mutually_exclusive_group()
    plan.add_argument("--frames", type=int, default=67, help="Число кадров без ввода (по умолчанию 67)")
    plan.add_argument("--plan", help='JSON-сегменты ввода, например [{"frames":30,"buttons":["UP"]}]')
    parser.add_argument("--screenshot", type=Path, help="Путь к новому PNG финального кадра")
    args = parser.parse_args()
    try:
        rom, rom_digest = read_rom(args.rom)
        revision = ROM_REVISIONS[rom_digest]
        state, state_digest = read_state(args.state, revision)
        inputs = make_plan(args.plan, args.frames)
        with tempfile.TemporaryDirectory(prefix="granada-replay-") as staging:
            rom_path = Path(staging) / "rom.md"
            rom_path.write_bytes(rom)
            run = replay(rom_path, state, inputs, args.screenshot)
    except (OSError, EOFError, BadZipFile, ValueError, RuntimeError) as error:
        parser.exit(2, f"{error}\n")
    record = {"rom_sha256": rom_digest, "rom_revision": revision, "state_sha256": state_digest, **run}
    print(json.dumps(record, ensure_ascii=False, sort_keys=True))


if __name__ == "__main__":
    main()
