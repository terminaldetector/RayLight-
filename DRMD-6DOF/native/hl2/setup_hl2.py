"""Apply the Abaddon HL2 overlay or stage built libraries for the SDK and campaign."""

import argparse
import filecmp
from pathlib import Path
import re
import shutil
import struct
import subprocess
import tempfile


HERE = Path(__file__).resolve().parent
HEADERS = {
    "abaddon_geo_trace.h": "src/game/shared/hl2/abaddon_geo_trace.h",
    "abaddon_geo_groups.h": "src/game/server/hl2/abaddon_geo_groups.h",
    "abaddon_geo_live.h": "src/game/server/hl2/abaddon_geo_live.h",

    "abaddon_geo_cells.h": "src/game/shared/hl2/abaddon_geo_cells.h",
    "abaddon_world.h": "src/game/server/hl2/abaddon_world.h",
    "abaddon_structure.h": "src/game/server/hl2/abaddon_structure.h",
    "abaddon_geomod_cut.h": "src/game/server/hl2/abaddon_geomod_cut.h",
    "abaddon_geomod_server.h": "src/game/server/hl2/abaddon_geomod_server.h",
    "abaddon_geomod_client.h": "src/game/client/hl2/abaddon_geomod_client.h",
    "abaddon_skip_window.h": "src/game/server/hl2/abaddon_skip_window.h",
    "abaddon_scene_skip.h": "src/game/server/hl2/abaddon_scene_skip.h",
    "abaddon_breakup.h": "src/game/client/hl2/abaddon_breakup.h",
    "abaddon_campaign.h": "src/game/server/hl2/abaddon_campaign.h",
    "abaddon_campaign_drones.h": "src/game/server/hl2/abaddon_campaign_drones.h",
    "abaddon_phasegate.h": "src/game/server/hl2/abaddon_phasegate.h",
    "abaddon_gate_view.h": "src/game/client/hl2/abaddon_gate_view.h",
    "abaddon_enemy_server.h": "src/game/server/hl2/abaddon_enemy_server.h",
    "abaddon_enemy_frame.h": "src/game/server/hl2/abaddon_enemy_frame.h",
    "abaddon_support_api.h": "src/game/server/hl2/abaddon_support_api.h",
    "abaddon_support_server.h": "src/game/server/hl2/abaddon_support_server.h",
    "abaddon_flight_view.h": "src/game/client/hl2/abaddon_flight_view.h",
    "abaddon_machine.h": "src/game/server/hl2/abaddon_machine.h",
    "abaddon_machine_server.h": "src/game/server/hl2/abaddon_machine_server.h",
    "abaddon_reactor_pattern.h": "src/game/server/hl2/abaddon_reactor_pattern.h",
    "abaddon_reactor_server.h": "src/game/server/hl2/abaddon_reactor_server.h",
    "abaddon_pilot.h": "src/game/client/hl2/abaddon_pilot.h",
    "abaddon_debug_menu.h": "src/game/client/hl2/abaddon_debug_menu.h",
    "abaddon_flight_input.h": "src/game/client/hl2/abaddon_flight_input.h",
    "abaddon_flight_math.h": "src/game/shared/hl2/abaddon_flight_math.h",
    "abaddon_mounts.h": "src/game/shared/hl2/abaddon_mounts.h",
    "abaddon_projectile_server.h": "src/game/server/hl2/abaddon_projectile_server.h",
    "abaddon_recovery.h": "src/game/shared/hl2/abaddon_recovery.h",
    "abaddon_recovery_server.h": "src/game/server/hl2/abaddon_recovery_server.h",
    "abaddon_mine_bay.h": "src/game/shared/hl2/abaddon_mine_bay.h",
    "abaddon_mine_server.h": "src/game/server/hl2/abaddon_mine_server.h",
    "abaddon_arsenal_hud.h": "src/game/client/hl2/abaddon_arsenal_hud.h",
}


def overlay_patch():
    patch = (HERE / "source-2013-sp.patch").read_bytes()
    patch += (HERE / "hud-desktop.patch").read_bytes()
    patch += (HERE / "geomod-live.patch").read_bytes()
    for name, target in HEADERS.items():
        lines = (HERE / name).read_bytes().splitlines(keepends=True)
        header = (
            f"diff --git a/{target} b/{target}\n"
            "new file mode 100644\n"
            "--- /dev/null\n"
            f"+++ b/{target}\n"
            f"@@ -0,0 +1,{len(lines)} @@\n"
        ).encode("ascii")
        patch += header + b"".join(b"+" + line for line in lines)
    return patch


def patch_sdk(sdk, check_only):
    sdk = sdk.resolve()
    if not (sdk / "src/game/shared/hl2/hl_gamemovement.cpp").is_file():
        raise SystemExit("Choose the root of the Valve Source SDK 2013 singleplayer checkout.")
    patch = overlay_patch()

    def git_apply(*options):
        return subprocess.run(
            ["git", "apply", *options, "-"], cwd=sdk, input=patch,
            stdout=subprocess.PIPE, stderr=subprocess.PIPE,
        )

    if git_apply("--check", "--reverse").returncode == 0:
        print("Abaddon overlay is already applied.")
        return
    result = git_apply("--check")
    if result.returncode:
        raise SystemExit(result.stderr.decode(errors="replace"))
    if not check_only:
        result = git_apply()
        if result.returncode:
            raise SystemExit(result.stderr.decode(errors="replace"))
    print("Abaddon overlay applies cleanly." if check_only else "Abaddon overlay applied.")


# Compiled Source models used by the native factories and cockpit. Derive their
# material slots from the studio header so a paint/skin change follows the model.
ARENA_MAPS = ("d6_geo_bsp_city17_drain", "d6_geo_bsp_relay_vault", "d6_geo_bsp_native_flightlab",
              "d6_geo_bsp_reactor_escape", "d6_geo_bsp_rogue_reactor", "d6_geo_world", "d6_geo_depths",
              "d6_geo_orbit", "d6_geo_vault", "d6_geo_reactor",
              "d6_geomod", "d6_rogue_reactor", "d6_reactor_escape")
NATIVE_MODELS = (
    "shot_kinetic", "shot_arcpulse", "mine_plasma", "mine_gravity", "supply",
    "mount_pulse", "mount_arc", "mount_joint", "mine_hatch",
    "interceptor", "assault", "combine_elite", "combine_arc_elite", "shot_rocket",
    "node_dark", "support_reflector", "mount_field", "hopper_v1", "spider_compact", "spider_heavy",
)


def native_art(art):
    payload = {}
    materials = {m.relative_to(art) for m in (art / "materials/drmd").glob("geomod_*.vmt")}
    models = set(NATIVE_MODELS)
    # Include map-only props (regulator cages, reactor) as well as C++ entities.
    for arena in ARENA_MAPS:
        bsp = (art / "maps" / (arena + ".bsp")).read_bytes()
        models.update(name.decode("ascii").lower()
                      for name in re.findall(rb"models/drmd/([a-z0-9_]+)\.mdl", bsp, re.I))
    for model in sorted(models):
        base = Path("models/drmd") / model
        mdl = (art / base.with_suffix(".mdl")).read_bytes()
        if mdl[:4] != b"IDST" or struct.unpack_from("<I", mdl, 4)[0] != 48:
            raise ValueError(f"{model}: expected Source 2013 studio model v48")
        for suffix, checksum_offset in ((".mdl", 8), (".vvd", 8), (".dx80.vtx", 16), (".dx90.vtx", 16)):
            path = base.with_suffix(suffix)
            with (art / path).open("rb") as stream:
                stream.seek(checksum_offset)
                if stream.read(4) != mdl[8:12]:
                    raise ValueError(f"{path}: does not belong to this model")
            payload[path] = art / path
        count, table, dirs, directory_table = struct.unpack_from("<4I", mdl, 204)
        def string_at(offset):
            return mdl[offset:mdl.index(b"\0", offset)].decode("ascii").replace("\\", "/")
        directories = [string_at(struct.unpack_from("<I", mdl, directory_table + 4*i)[0])
                       for i in range(dirs)]
        for index in range(count):
            entry = table + 64 * index
            name = string_at(entry + struct.unpack_from("<I", mdl, entry)[0])
            candidates = [Path("materials") / directory / (name + ".vmt") for directory in directories]
            material = next((path for path in candidates if (art / path).is_file()), None)
            if material is None:
                raise ValueError(f"{model}: missing studio material {name}")
            materials.add(material)

    for path in sorted(materials):
        payload[path] = art / path
        content = (art / path).read_text()
        for name in re.findall(r'"\$(?:basetexture|bumpmap|detail|envmapmask)"\s+"([^"]+)"', content, re.I):
            if name.lower().startswith("drmd/"):
                texture = Path("materials") / (name + ".vtf")
                if not (art / texture).is_file():
                    raise ValueError(f"{path}: missing texture {name}")
                payload[texture] = art / texture
    return payload


def deploy(bins, destination, profile="sdk"):
    payload = {
        Path("gameinfo.txt"): HERE / ("gameinfo_campaign.txt" if profile == "campaign" else "gameinfo.txt"),
        Path("maps/d6_native_flightlab.bsp"): HERE / "maps/d6_native_flightlab.bsp",
        Path("LICENSE"): HERE / "LICENSE",
        Path("thirdpartylegalnotices.txt"): HERE / "thirdpartylegalnotices.txt",
    }
    art = HERE.parents[1] / "descent_scanner"
    payload.update(native_art(art))
    payload[Path("scripts/abaddon_world.txt")] = art / "scripts/abaddon_world.txt"
    for arena in ARENA_MAPS:
        path = Path("maps") / (arena + ".bsp")
        payload[path] = art / path
    for name in ("scripts/weapon_d6_phasegate.txt", "scripts/abaddon_hudlayout.res", "materials/vgui/abaddon_rear_view.vmt"):
        payload[Path(name)] = HERE / name
    # VGUI asks for the game directory name at startup. The flight panel also
    # loads its shared abaddon_native tokens explicitly in both profiles.
    for language in ("english", "russian"):
        resource = Path(f"resource/abaddon_native_{language}.txt")
        payload[resource] = HERE / resource
        if profile == "campaign":
            payload[Path(f"resource/abaddon_campaign_{language}.txt")] = HERE / resource
    available = {}
    for extension in ("so", "dll"):
        modules = tuple(f"{name}.{extension}" for name in ("client", "server"))
        if all((bins / name).is_file() for name in modules):
            available.update({Path("bin") / name: bins / name for name in modules})
    if not available:
        raise SystemExit("Choose the directory containing built SP client/server binaries (.so or .dll).")
    payload.update(available)

    destination = destination.absolute()
    if destination.exists():
        if all((destination / name).is_file()
               and filecmp.cmp(source, destination / name, shallow=False)
               for name, source in payload.items()):
            print(f"Abaddon is already deployed to {destination}.")
            return
        raise SystemExit(f"The destination contains a different installation: {destination}")

    destination.parent.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(prefix=".abaddon-", dir=destination.parent) as staging:
        mod = Path(staging) / "mod"
        for name, source in payload.items():
            target = mod / name
            target.parent.mkdir(parents=True, exist_ok=True)
            shutil.copy2(source, target)
        mod.rename(destination)
    print(f"Abaddon deployed to {destination}.")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    commands = parser.add_subparsers(dest="command", required=True)
    patch = commands.add_parser("patch", help="Apply the overlay to a Source SDK checkout")
    patch.add_argument("sdk", type=Path)
    patch.add_argument("--check", action="store_true")
    package = commands.add_parser("deploy", help="Stage a separate native mod directory")
    package.add_argument("bins", type=Path, help="Directory with the built client and server binaries")
    package.add_argument("destination", type=Path, help="New mod directory for the chosen profile")
    package.add_argument("--profile", choices=("sdk", "campaign"), default="sdk")
    args = parser.parse_args()
    if args.command == "patch":
        patch_sdk(args.sdk, args.check)
    else:
        deploy(args.bins, args.destination, args.profile)


if __name__ == "__main__":
    main()
