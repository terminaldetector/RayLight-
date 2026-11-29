"""Render the authored destroy Actions from the packed Hopper and Spider masters.

blender -b -t 5 --python-exit-code 1 --python art/render_actor_destruction.py
"""

import argparse
from functools import lru_cache
from pathlib import Path
import subprocess
import sys
from tempfile import TemporaryDirectory

import _cycles
import bpy
from mathutils import Vector
from PIL import Image, ImageDraw, ImageFont


HERE = Path(__file__).resolve().parent
ACTORS = (
    ("Hopper", "hopper/hopper_v1.blend", "ground_idle"),
    ("Spider · компактный", "spider/spider_compact.blend", "idle_attach"),
    ("Spider · тяжёлый", "spider/spider_heavy.blend", "idle_attach"),
)
WIDTH, HEIGHT = 1280, 476
PANEL_WIDTH, PANEL_HEIGHT = 400, 328
FPS = 30
POSE_FPS = 15


def frame_camera(scene, rig, idle, destroy):
    """Use one fixed frame around every rendered pose in the panel."""
    camera = bpy.data.objects["Studio · Передний ¾"]
    scene.camera = camera
    axes = [camera.rotation_euler.to_matrix().col[i] for i in range(2)]
    camera.data.ortho_scale = 1
    span = camera.data.view_frame(scene=scene)
    limits = [[float("inf"), float("-inf")] for _ in axes]
    meshes = [obj for obj in rig.children if obj.type == "MESH" and obj.name.startswith("LOD0 · ")]
    if not meshes:
        raise ValueError(f"{rig.name} has no visible LOD0 parts")
    last = round(destroy.frame_range[1])
    for action, frame in [(idle, 1), *((destroy, key) for key in range(1, last + 1, 4)), (destroy, last)]:
        rig.animation_data.action = action
        scene.frame_set(frame)
        graph = bpy.context.evaluated_depsgraph_get()
        for mesh in meshes:
            posed = mesh.evaluated_get(graph)
            world = posed.matrix_world
            for axis, direction in enumerate(axes):
                values = [(world @ vertex.co).dot(direction) for vertex in posed.data.vertices]
                limits[axis][0] = min(limits[axis][0], min(values))
                limits[axis][1] = max(limits[axis][1], max(values))
    fit = []
    for i, (direction, (low, high)) in enumerate(zip(axes, limits)):
        camera.location += direction * ((low + high) * 0.5 - camera.location.dot(direction))
        fit.append((high - low) / (max(corner[i] for corner in span) - min(corner[i] for corner in span)))
    camera.data.ortho_scale = 1.18 * max(fit)


def render_actor(source, idle_name, output, samples):
    bpy.ops.wm.open_mainfile(filepath=str(HERE / source))
    scene = bpy.context.scene
    rig = next(obj for obj in scene.objects if obj.type == "ARMATURE")
    idle, destroy = (bpy.data.actions[name] for name in (idle_name, "destroy"))
    scene.render.engine = "CYCLES"
    scene.cycles.device = "CPU"
    scene.cycles.samples = samples
    scene.cycles.use_denoising = _cycles.with_openimagedenoise
    scene.render.resolution_x, scene.render.resolution_y = PANEL_WIDTH, PANEL_HEIGHT
    scene.render.resolution_percentage = 100
    scene.render.image_settings.file_format = "PNG"
    scene.render.image_settings.color_mode = "RGB"
    frame_camera(scene, rig, idle, destroy)
    length = float(destroy["Sequence duration seconds"])
    poses = round(length * POSE_FPS)
    first, last = map(float, destroy.frame_range)
    files = []
    for index in range(-1, poses + 1):
        if index < 0:
            rig.animation_data.action = idle
            scene.frame_set(int(idle.frame_range[0]))
        else:
            rig.animation_data.action = destroy
            time = first + (last - first) * index / poses
            scene.frame_set(int(time), subframe=time % 1)
        scene.render.filepath = str(output / f"pose_{index + 1:03}.png")
        bpy.ops.render.render(write_still=True)
        files.append(Path(scene.render.filepath))
    return length, files


@lru_cache(maxsize=18)
def pixels(path):
    with Image.open(path) as image:
        return image.convert("RGB")


def assemble(actors, output):
    heading = ImageFont.truetype("DejaVuSans-Bold.ttf", 29)
    caption = ImageFont.truetype("DejaVuSans-Bold.ttf", 17)
    info = ImageFont.truetype("DejaVuSans.ttf", 16)
    duration = max(length for _, length, _ in actors)
    output.parent.mkdir(parents=True, exist_ok=True)
    command = ["ffmpeg", "-hide_banner", "-loglevel", "error", "-y", "-f", "rawvideo", "-pixel_format", "rgb24",
               "-video_size", f"{WIDTH}x{HEIGHT}", "-framerate", str(FPS), "-i", "-", "-an", "-c:v", "libx264",
               "-crf", "20", "-pix_fmt", "yuv420p", "-movflags", "+faststart", str(output)]
    with subprocess.Popen(command, stdin=subprocess.PIPE) as encoder:
        for rate, starting, ending in ((1, .65, .70), (.45, .45, .95)):
            for frame in range(round((starting + duration / rate + ending) * FPS)):
                elapsed = (frame / FPS - starting) * rate
                page = Image.new("RGB", (WIDTH, HEIGHT), "#161e24")
                draw = ImageDraw.Draw(page)
                draw.text((24, 14), "Уничтожение машин", font=heading, fill="#f2f7fb")
                playback = "1×" if rate == 1 else "0,45×"
                draw.text((24, 52), f"Blender · авторские клипы · {playback}", font=info, fill="#a8bac6")
                for i, (name, length, files) in enumerate(actors):
                    x = 24 + i * (PANEL_WIDTH + 16)
                    progress = max(0, min(1, elapsed / length))
                    pose = 0 if elapsed < 0 else 1 + round(progress * (len(files) - 2))
                    page.paste(pixels(files[pose]), (x, 105))
                    draw.text((x, 80), name, font=caption, fill="#e2ebf2")
                    draw.rectangle((x, 437, x + PANEL_WIDTH - 1, 441), fill="#33434d")
                    if progress:
                        draw.rectangle((x, 437, x + round((PANEL_WIDTH - 1) * progress), 441), fill="#edaa65")
                    stage = "До попадания" if elapsed < 0 else ("Последняя поза" if progress == 1 else "Разрушение")
                    draw.text((x, 450), stage, font=info, fill="#b7c9d5")
                encoder.stdin.write(page.tobytes())
        encoder.stdin.close()
        if encoder.wait():
            raise subprocess.CalledProcessError(encoder.returncode, command)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--output", type=Path, default=HERE / "actor_destruction.mp4")
    parser.add_argument("--samples", type=int, default=40)
    options = parser.parse_args(sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else [])
    with TemporaryDirectory(prefix="drmd-destruction-") as directory:
        actor_frames = []
        for i, (name, source, idle) in enumerate(ACTORS):
            target = Path(directory) / str(i)
            target.mkdir()
            actor_frames.append((name, *render_actor(source, idle, target, options.samples)))
        assemble(actor_frames, options.output)


if __name__ == "__main__":
    main()
