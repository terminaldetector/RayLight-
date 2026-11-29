"""Render the two editable Spider masters from the same low front camera in a maintenance bay."""

import argparse
import math
import subprocess
import sys
from pathlib import Path
from tempfile import TemporaryDirectory

import bpy
import numpy as np
from mathutils import Matrix, Vector
from PIL import Image, ImageDraw, ImageFont

HERE = Path(__file__).resolve().parent
UP = Vector((0.0, 0.0, 1.0))


def orient_segment(start, end):
    axis = (end - start).normalized()
    pole = UP if abs(axis.dot(UP)) < 0.96 else Vector((0.0, 1.0, 0.0))
    left = pole.cross(axis).normalized()
    matrix = Matrix((axis, left, axis.cross(left))).transposed().to_4x4()
    matrix.translation = start
    return matrix


def wall_stance(rig, wall):
    """Brace the heavy front feet against opposite walls, keeping the other four on the ceiling."""
    for leg, sign in (("fl", 1), ("fr", -1)):
        chain = [rig.pose.bones[f"leg_{leg}_{name}"] for name in ("hip", "knee", "ankle", "toe")]
        hip, knee, ankle, toe = [p.bone.matrix_local.translation.copy() for p in chain]
        sole = Matrix.Rotation(sign * math.pi / 2, 3, "X")
        pad_depth = 6.0
        desired_toe = Vector((50.0, sign * (wall - pad_depth), 47.0))
        desired_ankle = desired_toe - sole @ (toe - ankle)
        ray = desired_ankle - hip
        axis, distance = ray.normalized(), ray.length
        upper, lower = (knee - hip).length, (ankle - knee).length
        if not abs(upper - lower) < distance < upper + lower:
            raise ValueError("Front foot cannot reach the wall")
        pole = Vector((0.33, sign * 0.38, -1.0))
        bend = (pole - axis * pole.dot(axis)).normalized()
        along = (upper * upper - lower * lower + distance * distance) / (2 * distance)
        joint = hip + axis * along + bend * math.sqrt(upper * upper - along * along)
        transforms = [orient_segment(hip, joint), orient_segment(joint, desired_ankle)]
        for position in (desired_ankle, desired_toe):
            pose = sole.to_4x4()
            pose.translation = position
            transforms.append(pose)
        for bone, matrix in zip(chain, transforms):
            bone.matrix = matrix
            bpy.context.view_layer.update()


def material(name, color, metallic, roughness):
    mat = bpy.data.materials.new(name)
    mat.use_nodes = True
    shader = mat.node_tree.nodes.get("Principled BSDF")
    shader.inputs["Base Color"].default_value = (*color, 1.0)
    shader.inputs["Metallic"].default_value = metallic
    shader.inputs["Roughness"].default_value = roughness
    return mat


def panel(name, pos, dims, mat, bevel=0.0):
    bpy.ops.mesh.primitive_cube_add(size=1, location=pos)
    obj = bpy.context.object
    obj.name = name
    for vert in obj.data.vertices:
        for i in range(3):
            vert.co[i] *= dims[i]
    obj.data.materials.append(mat)
    if bevel:
        edge = obj.modifiers.new("Panel edges", "BEVEL")
        edge.width, edge.segments = bevel, 2
        obj.modifiers.new("Planar highlights", "WEIGHTED_NORMAL")
    return obj


def bay(span, ceiling, wall):
    plate = material("Bay steel", (0.045, 0.063, 0.072), 0.38, 0.55)
    beam = material("Bay ribs", (0.025, 0.037, 0.043), 0.62, 0.39)
    lining = material("Service panel", (0.072, 0.085, 0.088), 0.52, 0.46)
    lamp = material("Bay practical diffuser", (0.38, 0.24, 0.12), 0.1, 0.45)
    lamp_shader = lamp.node_tree.nodes.get("Principled BSDF")
    lamp_shader.inputs["Emission Color"].default_value = (0.9, 0.44, 0.22, 1.0)
    lamp_shader.inputs["Emission Strength"].default_value = 2.5
    panel("Ceiling backer", (0, 0, ceiling + 2.6), (span * 5, wall * 2 + 5, 4.0), beam)
    for index in range(-5, 5):
        x = index * span * 0.48
        for side in (-1, 1):
            panel(
                "Ceiling plate",
                (x, side * wall * 0.50, ceiling + 0.81),
                (span * 0.48 - 0.8, wall - 0.9, 1.5),
                plate,
                0.5,
            )
            panel(
                "Side panel",
                (x, side * (wall + 1.0), ceiling - span * 0.6),
                (span * 0.48 - 0.8, 2.0, span * 1.21),
                plate,
                0.6,
            )
            panel(
                "Cable duct",
                (x, side * (wall - 1.2), ceiling - span * 0.65),
                (span * 0.475, 2.4, span * 0.031),
                lining,
                0.55,
            )
            if index % 2 == 0:
                panel(
                    "Rib",
                    (x, side * (wall - 0.7), ceiling - span * 0.13),
                    (span * 0.016, 2.0, span * 0.26),
                    lining,
                    0.55,
                )
                panel(
                    "Recessed luminaire",
                    (x, side * (wall - 1.0), ceiling - span * 0.26),
                    (span * 0.21, 2.5, span * 0.045),
                    beam,
                    0.5,
                )
                panel(
                    "Practical",
                    (x, side * (wall - 2.4), ceiling - span * 0.26),
                    (span * 0.16, 0.5, span * 0.012),
                    lamp,
                    0.12,
                )
    panel("Bulkhead", (-span * 2.25, 0, -span * 0.30), (span * 0.02, wall * 2, span * 1.8), lining)
    for level in range(6):
        panel(
            "Vent opening",
            (-span * 2.23, 0, (level - 3) * span * 0.072),
            (span * 0.019, wall * 0.83, span * 0.024),
            beam,
            0.5,
        )
    panel("Deck", (0, 0, -span * 0.98), (span * 5, wall * 2 + 5, 4), beam)


def aim(obj, at):
    obj.rotation_euler = (Vector(at) - obj.location).to_track_quat("-Z", "Y").to_euler()


def illuminate(scene, span):
    scene.world.use_nodes = True
    bg = scene.world.node_tree.nodes.get("Background")
    bg.inputs["Color"].default_value = (0.30, 0.36, 0.40, 1.0)
    bg.inputs["Strength"].default_value = 0.22
    for name, position, power, size, tint in (
        ("Softbox", (0.63, -0.36, -0.30), 8.0, 0.68, (1.0, 0.91, 0.77)),
        ("Overhead bounce", (0.08, 0.31, 0.13), 5.0, 0.42, (0.67, 0.86, 1.0)),
        ("Service light", (-0.50, -0.33, -0.08), 7.0, 0.36, (0.39, 0.72, 1.0)),
        ("Low fill", (0.04, 0.19, -0.65), 2.5, 0.48, (0.71, 0.83, 1.0)),
        ("Aft practical", (-1.5, 0.1, -0.30), 2.0, 0.36, (0.43, 0.72, 0.78)),
    ):
        light = bpy.data.lights.new(name, "AREA")
        light.energy, light.shape, light.size, light.color = span * span * power, "DISK", span * size, tint
        obj = bpy.data.objects.new(name, light)
        scene.collection.objects.link(obj)
        obj.location = Vector(position) * span
        aim(obj, (0, 0, 0) if name != "Aft practical" else (-span * 2.25, 0, -span * 0.15))


def denoised_image(path, executable):
    with Image.open(path) as image:
        frame = image.convert("RGB")
    if executable is None:
        return frame
    w, h = frame.size
    source, target = path.with_suffix(".pfm"), path.with_name("clean.pfm")
    pixels = np.asarray(frame, dtype="<f4") / 255.0
    with source.open("wb") as handle:
        handle.write(f"PF\n{w} {h}\n-1.0\n".encode("ascii"))
        pixels[::-1].tofile(handle)
    subprocess.run(
        [str(executable), "--device", "cpu", "--srgb", "--ldr", str(source), "-o", str(target)], check=True
    )
    with target.open("rb") as handle:
        if handle.readline().strip() != b"PF" or tuple(map(int, handle.readline().split())) != (w, h):
            raise ValueError("Unexpected denoised panel format")
        scale = float(handle.readline())
        pixels = np.fromfile(handle, dtype="<f4" if scale < 0 else ">f4").reshape(h, w, 3)[::-1]
    return Image.fromarray(np.uint8(np.clip(pixels * abs(scale), 0.0, 1.0) * 255.0 + 0.5))


def render_form(source, form, path, width, samples):
    bpy.ops.wm.open_mainfile(filepath=str(source / f"spider_{form}.blend"))
    scene = bpy.context.scene
    bpy.data.collections["Studio · DCC review"].hide_render = True
    rig = next(obj for obj in scene.objects if obj.type == "ARMATURE")
    rig.animation_data_clear()
    for bone in rig.pose.bones:
        bone.matrix_basis = Matrix.Identity(4)
    bpy.context.view_layer.update()
    heavy = form == "heavy"
    span, wall = (222.0, 120.0) if heavy else (140.0, 87.0)
    if heavy:
        wall_stance(rig, wall)
    for suffix, yaw, pitch in (("_l", 26.0, -14.0), ("_r", -25.0, -12.0), ("", -23.0, -6.0)):
        for joint, axis, degrees in (("yaw", "Z", yaw), ("pitch", "Y", pitch)):
            bone = rig.pose.bones["turret" + suffix + "_" + joint]
            bone.matrix_basis = Matrix.Rotation(math.radians(degrees), 4, axis)
    rig.rotation_euler.x = math.pi
    bpy.context.view_layer.update()

    bay(span, rig["Ground clearance SU"], wall)
    illuminate(scene, span)
    data = bpy.data.cameras.new("Front inspection")
    camera = bpy.data.objects.new(data.name, data)
    scene.collection.objects.link(camera)
    scene.camera = camera
    data.lens = 41
    data.clip_end = span * 12
    camera.location = Vector((1.64, -0.16, -0.30)) * span
    aim(camera, (0, 0, 12.0))
    scene.render.engine = "CYCLES"
    scene.cycles.samples = samples
    scene.cycles.use_denoising = False
    scene.render.resolution_percentage = 100
    scene.render.resolution_x, scene.render.resolution_y = width, round(width * 0.77)
    scene.render.film_transparent = False
    scene.render.image_settings.file_format = "PNG"
    scene.render.image_settings.color_mode = "RGB"
    scene.render.filepath = str(path)
    bpy.ops.render.render(write_still=True)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--source", type=Path, default=HERE)
    parser.add_argument("--output", type=Path, default=HERE / "spider_reference_pair.jpg")
    parser.add_argument("--width", type=int, default=1280, help="Pixels per panel")
    parser.add_argument("--samples", type=int, default=48)
    parser.add_argument("--denoiser", type=Path, help="Optional Intel Open Image Denoise CLI")
    args = parser.parse_args(sys.argv[sys.argv.index("--") + 1 :] if "--" in sys.argv else [])
    with TemporaryDirectory(prefix="abaddon-spider-portrait-") as scratch:
        images = []
        for form in ("compact", "heavy"):
            path = Path(scratch) / f"{form}.png"
            render_form(args.source.resolve(), form, path, args.width, args.samples)
            images.append(denoised_image(path, args.denoiser))
        w, h = images[0].size
        margin, footer = max(2, round(w * 0.003)), round(w * 0.080)
        sheet = Image.new("RGB", (2 * w + margin, h + footer), "#192025")
        draw = ImageDraw.Draw(sheet)
        font = ImageFont.truetype("DejaVuSans.ttf", round(w * 0.032))
        for i, (frame, caption) in enumerate(zip(images, ("Засадник", "Заградитель"))):
            left = i * (w + margin)
            sheet.paste(frame, (left, 0))
            draw.text((left + w * 0.035, h + footer * 0.49), caption, font=font, anchor="lm", fill="#e1e8e8")
        sheet.save(args.output.resolve(), quality=92, subsampling=0)


if __name__ == "__main__":
    main()
