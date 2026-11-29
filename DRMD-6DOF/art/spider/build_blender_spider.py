"""Build editable Blender masters and contact-pose previews from the Spider SMDs."""
import argparse
import hashlib
import json
import math
from pathlib import Path
import sys
from tempfile import TemporaryDirectory

import bpy
from mathutils import Vector
from PIL import Image, ImageDraw, ImageFont

HERE = Path(__file__).resolve().parent
sys.dont_write_bytecode = True
sys.path.insert(0, str(HERE.parent / "hopper"))
from build_blender_master import (
    MaterialLibrary, add_attachment_markers, collection, create_action, create_mesh,
    create_rig, create_studio, look_at, qc_metadata, read_triangles, smd_frames, smd_nodes,
    smd_sections, world_pose,
)


MATERIAL_ROOT = HERE.parents[1] / "descent_scanner" / "materials"
FORMS = {"compact": "Spider · компактная", "heavy": "Spider · тяжёлая"}


def add_poses(source, form, rig, nodes, bind, sequences):
    return {
        name: create_action(rig, nodes, bind, source / "anims" / form / (name + ".smd"), fps, loop)
        for name, (fps, loop) in sequences.items()
    }


def ceiling_preview(scene, rig, cameras, scratch, path, title, manifest):
    floor = bpy.data.objects["Preview floor"]
    lamp_collection = bpy.data.collections["Studio · DCC review"]
    side = scene.render.resolution_x
    high = scene.render.resolution_y
    hero = cameras["Передний ¾"]
    aft = cameras["Задний ¾"]
    source = scratch / "floor.png"
    scene.camera = aft
    scene.render.filepath = str(source)
    bpy.ops.render.render(write_still=True)

    rig.rotation_euler.x = math.pi
    floor.location.z = manifest["ground_clearance"] + .25
    floor.rotation_euler.x = math.pi
    for light in lamp_collection.objects:
        if light.type == "LIGHT":
            light.location.z *= -1
            look_at(light, Vector((0., 0., 0.)))
    bounds = manifest["lods"][0]["bounds_su"]
    span = max(high - low for low, high in zip(bounds["min"], bounds["max"]))
    fill = bpy.data.lights.new("Articulated housings · soft key", "AREA")
    fill.energy = span ** 2 * 4.0
    fill.size = span * .82
    fixture = bpy.data.objects.new(fill.name, fill)
    lamp_collection.objects.link(fixture)
    fixture.location = Vector((.95, -.37, -.68)) * span
    look_at(fixture, Vector((0., 0., -4.)))
    hero.location = Vector((1.42, -.56, -.49)) * span
    look_at(hero, Vector((0., 0., 1.)))
    hero.data.ortho_scale *= 1.035
    scene.camera = hero
    scene.render.filepath = str(scratch / "ceiling.png")
    bpy.ops.render.render(write_still=True)

    margin = 18
    header = 76
    footer = 30
    sheet = Image.new("RGB", (side * 2 + margin * 3, high + header + footer + margin), "#192126")
    draw = ImageDraw.Draw(sheet)
    large = ImageFont.truetype("DejaVuSans-Bold.ttf", 28)
    small = ImageFont.truetype("DejaVuSans.ttf", 17)
    draw.text((margin, 13), title, font=large, fill="#edf3f6")
    count = len(manifest["contacts"])
    triangles = manifest["lods"][0]["triangles"]
    draw.text((margin, 48), f"{count} опоры · {triangles:,} треугольников · {len(manifest['sequences'])} клипов",
              font=small, fill="#aebec8")
    for i, (filename, caption) in enumerate((("ceiling.png", "Потолок · снизу ¾"), ("floor.png", "Пол · сзади"))):
        x = margin + i * (side + margin)
        with Image.open(scratch / filename) as panel:
            sheet.paste(panel.convert("RGB"), (x, header))
        draw.text((x, header + high + 8), caption, font=small, fill="#e1e8eb")
    sheet.save(path)


def build(source, materials, output, form, previews):
    stem = f"spider_{form}"
    title = FORMS[form]
    manifest = json.loads((source / f"{stem}_manifest.json").read_text())
    bpy.ops.wm.read_factory_settings(use_empty=True)
    scene = bpy.context.scene
    scene.name = title
    scene.world = bpy.data.worlds.new("Studio · ambient")
    scene.world.use_nodes = True
    scene.unit_settings.system = "METRIC"
    scene.unit_settings.scale_length = .0254
    scene.render.fps = 30

    reference = smd_sections(source / f"{stem}_ref.smd")
    nodes = smd_nodes(reference["nodes"])
    bind_local = smd_frames(reference["skeleton"])[0]
    bind = world_pose(nodes, bind_local)
    lod0 = collection(title + " · LOD0")
    sockets = collection("Крепления")
    rig = create_rig(nodes, bind, lod0)
    rig.name = title + " · Armature"
    rig.data.name = title + " · Skeleton"
    rig["Source axes"] = "+X forward · +Y left · +Z away from contact"
    rig["Ground clearance SU"] = manifest["ground_clearance"]
    sequences, markers = qc_metadata(source / f"{stem}.qc")
    with TemporaryDirectory(prefix="spider-dcc-") as temp:
        scratch = Path(temp)
        library = MaterialLibrary(materials, scratch, source / "materials")
        parts = create_mesh("LOD0", read_triangles(reference["triangles"]), rig, nodes, library, lod0)
        triangles = [sum(len(obj.data.polygons) for obj in parts)]
        for level in (1, 2):
            lod = smd_sections(source / f"{stem}_lod{level}.smd")
            if smd_nodes(lod["nodes"]) != nodes:
                raise ValueError(f"LOD{level} skeleton differs from {form}")
            reduced = create_mesh(f"LOD{level}", read_triangles(lod["triangles"]), rig, nodes, library,
                                  collection(f"LOD{level}", hidden=True))
            triangles.append(sum(len(obj.data.polygons) for obj in reduced))
        names = add_attachment_markers(rig, sockets, markers)
        for marker in sockets.objects:
            marker.empty_display_size = 5
        actions = add_poses(source, form, rig, nodes, bind_local, sequences)
        rig.animation_data.action = actions["idle_attach"]
        scene.frame_start = 1
        scene.frame_end = max(int(action.frame_range[1]) for action in actions.values())
        scene.frame_set(1)
        points = [vertex.co for obj in parts for vertex in obj.data.vertices]
        bounds = tuple(Vector(tuple(edge(p[i] for p in points) for i in range(3))) for edge in (min, max))
        cameras = create_studio(scene, bounds, points)
        scene["Source model"] = manifest["model"]
        scene["LOD triangles"] = triangles
        scene["Attachment names"] = ", ".join(names)
        scene["Animation clips"] = len(actions)
        source_files = [source / entry["input"] for entry in manifest["lods"]]
        source_files.extend([source / f"{stem}.qc", *(source / "anims" / form / (s + ".smd") for s in sequences)])
        scene["Source file SHA-256"] = {
            path.relative_to(source).as_posix(): hashlib.sha256(path.read_bytes()).hexdigest() for path in source_files
        }
        rig.select_set(False)
        parts[0].select_set(True)
        bpy.context.view_layer.objects.active = parts[0]
        bpy.context.preferences.filepaths.save_version = 0
        output.mkdir(parents=True, exist_ok=True)
        bpy.ops.wm.save_as_mainfile(filepath=str(output / f"{stem}.blend"), compress=True)
        print(f"{title}: {len(nodes)} bones, {len(actions)} Actions, {triangles} triangles, {len(names)} attachments", flush=True)
        if previews:
            ceiling_preview(scene, rig, cameras, scratch, output / f"{stem}_preview.png", title, manifest)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--source", type=Path, default=HERE)
    parser.add_argument("--materials", type=Path, default=MATERIAL_ROOT)
    parser.add_argument("--output", type=Path, default=HERE)
    parser.add_argument("--form", choices=("compact", "heavy", "both"), default="both")
    parser.add_argument("--preview", action="store_true")
    args = parser.parse_args(sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else [])
    forms = FORMS if args.form == "both" else (args.form,)
    for form in forms:
        build(args.source.resolve(), args.materials.resolve(), args.output.resolve(), form, args.preview)
