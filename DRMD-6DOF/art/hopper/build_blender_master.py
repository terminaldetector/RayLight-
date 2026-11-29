"""Import the Hopper Source exports as an editable Blender master and optional studio preview.

blender -b --factory-startup -t 6 -P art/hopper/build_blender_master.py -- --preview
"""
import argparse
from collections import defaultdict
import hashlib
import math
from pathlib import Path
import re
import shlex
import struct
import sys
import tempfile

import bpy
from mathutils import Euler, Matrix, Vector
from PIL import Image, ImageDraw, ImageFont


HERE = Path(__file__).resolve().parent
MATERIALS = HERE.parent.parent / "descent_scanner" / "materials"
FPS = 30
DEGREES = math.pi / 180
CLIPS = (
    "ground_idle", "ground_fire", "windup", "takeoff", "jump_loop",
    "land", "recover", "hit", "destroy",
)
NODE = re.compile(r'^(\d+)\s+"([^"]+)"\s+(-?\d+)$')
VMT_VALUE = re.compile(r'^\s*"?\$(\w+)"?\s+(?:"([^"]*)"|(\S+))', re.MULTILINE)


def smd_sections(path):
    lines = (line.strip() for line in path.read_text(encoding="utf-8-sig").splitlines())
    sections = {}
    current = None
    version = False
    for line in lines:
        if not line or line.startswith("//"):
            continue
        if current is not None:
            if line == "end":
                current = None
            else:
                sections[current].append(line)
        elif line == "version 1":
            version = True
        elif line in {"nodes", "skeleton", "triangles"} and line not in sections:
            current = line
            sections[line] = []
        else:
            raise ValueError(f"{path.name}: unexpected section or version {line!r}")
    if not version or current is not None or not {"nodes", "skeleton"}.issubset(sections):
        raise ValueError(f"{path.name}: incomplete SMD")
    return sections


def smd_nodes(lines):
    nodes = {}
    for line in lines:
        match = NODE.fullmatch(line)
        if match is None:
            raise ValueError(f"Invalid bone declaration {line!r}")
        index, name, parent = match.groups()
        index, parent = int(index), int(parent)
        if index in nodes or (parent >= 0 and parent not in nodes):
            raise ValueError(f"Expected unique bones in parent-first order: {line!r}")
        nodes[index] = (name, parent)
    if len({name for name, _ in nodes.values()}) != len(nodes):
        raise ValueError("Bone names must be unique")
    return nodes


def local_transform(position, euler):
    return Matrix.Translation(Vector(position)) @ Euler(euler, "XYZ").to_matrix().to_4x4()


def smd_frames(lines, previous=None):
    frames = {}
    pose = None
    for line in lines:
        fields = line.split()
        if fields[0] == "time":
            frame = int(fields[1])
            if frames and frame <= next(reversed(frames)):
                raise ValueError("Animation frames must increase")
            pose = dict(previous or {})
            frames[frame] = previous = pose
        else:
            if pose is None or len(fields) != 7:
                raise ValueError(f"Invalid skeleton pose {line!r}")
            values = tuple(float(value) for value in fields[1:])
            pose[int(fields[0])] = local_transform(values[:3], values[3:])
    return frames


def world_pose(nodes, pose):
    if set(nodes) != set(pose):
        raise ValueError("Pose bones differ from the reference rig")
    matrices = {}
    for index, (_, parent) in nodes.items():
        matrices[index] = matrices[parent] @ pose[index] if parent >= 0 else pose[index]
    return matrices


def qc_metadata(path):
    sequences, attachments = {}, []
    for line in path.read_text(encoding="utf-8-sig").splitlines():
        tokens = shlex.split(line.partition("//")[0], posix=True)
        if not tokens:
            continue
        directive = tokens[0].lower()
        if directive == "$sequence":
            rate = float(tokens[tokens.index("fps") + 1]) if "fps" in tokens else FPS
            sequences[tokens[1]] = (rate, "loop" in tokens)
        elif directive == "$attachment":
            attachments.append(tokens[1:])
    return sequences, attachments


def collection(name, hidden=False):
    result = bpy.data.collections.new(name)
    bpy.context.scene.collection.children.link(result)
    result.hide_render = hidden
    result.hide_viewport = hidden
    return result


def create_rig(nodes, bind, model_collection):
    armature = bpy.data.armatures.new("Hopper V1 Skeleton")
    armature.display_type = "STICK"
    rig = bpy.data.objects.new("Hopper V1 · Rig", armature)
    model_collection.objects.link(rig)
    rig["Source axes"] = "+X forward · +Y left · +Z up"
    rig["Scale"] = "1 Blender unit = 1 Source unit"
    bpy.context.view_layer.objects.active = rig
    rig.select_set(True)
    bpy.ops.object.mode_set(mode="EDIT")
    edit = {}
    for index, (name, parent) in nodes.items():
        transform = bind[index]
        rotation = transform.to_3x3()
        distances = [
            (bind[child].translation - transform.translation).length
            for child, (_, ancestor) in nodes.items() if ancestor == index
        ]
        length = max(16, min(112, 0.38 * max(distances, default=84)))
        bone = armature.edit_bones.new(name)
        bone.head = transform.translation
        bone.tail = bone.head + rotation @ Vector((0, length, 0))
        bone.align_roll(rotation @ Vector((0, 0, 1)))
        if parent >= 0:
            bone.parent = edit[parent]
        edit[index] = bone
    bpy.ops.object.mode_set(mode="OBJECT")
    rig.show_in_front = False
    for index, (name, _) in nodes.items():
        actual = rig.data.bones[name].matrix_local
        if max(abs(actual[i][j] - bind[index][i][j]) for i in range(4) for j in range(4)) > 0.002:
            raise ValueError(f"Bind matrix differs for {name}")
        rig.pose.bones[name].rotation_mode = "QUATERNION"
    return rig


def smd_corner(line):
    fields = line.split()
    if len(fields) < 9:
        raise ValueError(f"Invalid triangle corner {line!r}")
    position = tuple(map(float, fields[1:4]))
    normal = tuple(map(float, fields[4:7]))
    uv = tuple(map(float, fields[7:9]))
    count = int(fields[9]) if len(fields) > 9 else 0
    if len(fields) > 9 and len(fields) != 10 + 2 * count:
        raise ValueError(f"Invalid triangle weights {line!r}")
    weights = [(int(fields[10 + i * 2]), float(fields[11 + i * 2])) for i in range(count)]
    if not weights:
        weights = [(int(fields[0]), 1.0)]
    if abs(sum(weight for _, weight in weights) - 1.0) > 0.001:
        raise ValueError(f"Non-normalized triangle weights {line!r}")
    return position, normal, uv, tuple(sorted(weights))


def read_triangles(lines):
    if not lines or len(lines) % 4:
        raise ValueError("Malformed SMD triangle section")
    parts = defaultdict(list)
    for offset in range(0, len(lines), 4):
        material = lines[offset].strip('"')
        corners = [smd_corner(line) for line in lines[offset + 1:offset + 4]]
        links = {corner[3] for corner in corners}
        assembly = None
        if len(links) == 1:
            (weights,) = links
            if len(weights) == 1:
                assembly = weights[0][0]
        parts[assembly].append((material, corners))
    return parts


def linear(channel):
    return channel / 12.92 if channel <= 0.04045 else ((channel + 0.055) / 1.055) ** 2.4


class MaterialLibrary:
    def __init__(self, directory, scratch, staging):
        self.directory = directory
        self.scratch = scratch
        self.staging = staging
        self.materials = {}
        self.images = {}

    def packed_image(self, texture, non_color=False):
        key = (texture, non_color)
        if key in self.images:
            return self.images[key]
        source = self.staging / (texture + ".vtf")
        if not source.is_file():
            source = self.directory / (texture + ".vtf")
        raw = source.read_bytes()
        if raw[:4] != b"VTF\x00" or struct.unpack_from("<II", raw, 4) != (7, 2):
            raise ValueError(f"{source}: expected the repository's VTF 7.2 texture")
        width, height = struct.unpack_from("<HH", raw, 16)
        image_format = struct.unpack_from("<I", raw, 52)[0]
        if image_format != 0 or raw[61:63] != b"\x00\x00":
            raise ValueError(f"{source}: expected RGBA8888 and no low-resolution thumbnail")
        size = width * height * 4
        path = self.scratch / (texture.replace("/", "_") + ".png")
        # The repository stores mipmaps smallest to largest and one RGBA frame.
        pixels = Image.frombytes("RGBA", (width, height), raw[-size:])
        pixels.save(path)
        image = bpy.data.images.load(str(path), check_existing=False)
        image.name = texture
        if non_color:
            image.colorspace_settings.name = "Non-Color"
        else:
            # The first texel belongs to the 1×1 mip. It is a usable Solid viewport color.
            header = struct.unpack_from("<I", raw, 12)[0]
            image["Albedo mip RGB"] = tuple(raw[header:header + 3])
            image["Uniform albedo"] = all(low == high for low, high in pixels.getextrema()[:3])
        image.pack()
        image.filepath = "//" + texture + ".png"
        self.images[key] = image
        return image

    def get(self, name):
        if name in self.materials:
            return self.materials[name]
        stem = Path(name).stem
        relative = (Path(str(Path(name).with_suffix("")) + ".vmt"), Path("models/drmd") / (stem + ".vmt"))
        source = next(
            ((root, root / path) for root in (self.staging, self.directory) for path in relative if (root / path).is_file()),
            None,
        )
        if source is None:
            raise FileNotFoundError(f"Missing VMT for SMD material {name}")
        root, path = source
        vmt = path.read_text(encoding="utf-8-sig")
        fields = {
            key.lower(): quoted or bare
            for key, quoted, bare in VMT_VALUE.findall(vmt)
        }
        color_raw = fields.get("color2", fields.get("color", "[1 1 1]"))
        channels = [float(value) for value in color_raw.strip("[]{}").split()]
        if color_raw.startswith("{"):
            channels = [channel / 255 for channel in channels]
        rgb = tuple(linear(min(1, max(0, channel))) for channel in channels[:3])

        material = bpy.data.materials.new(stem)
        material.diffuse_color = (*rgb, 1)
        material.use_nodes = True
        material["Source material"] = path.relative_to(root).as_posix()
        shader = material.node_tree.nodes.get("Principled BSDF")
        shader.inputs["Base Color"].default_value = material.diffuse_color
        shader.inputs["Roughness"].default_value = 0.48
        shader.inputs["Metallic"].default_value = 0.36
        nodes, links = material.node_tree.nodes, material.node_tree.links

        base = fields.get("basetexture", "").replace("\\", "/")
        tint = None
        uniform_albedo = False
        if base and base.lower() not in {"models/debug/debugwhite", "vgui/white", "color/white"}:
            image = nodes.new("ShaderNodeTexImage")
            image.image = self.packed_image(base)
            baked = image.image["Albedo mip RGB"]
            display_rgb = [linear(channel / 255) * multiplier for channel, multiplier in zip(baked, rgb)]
            material.diffuse_color = (*display_rgb, 1)
            uniform_albedo = image.image["Uniform albedo"]
            image.location = (-570, 90)
            tint = nodes.new("ShaderNodeMixRGB")
            tint.blend_type = "MULTIPLY"
            tint.inputs[0].default_value = 1
            tint.inputs[2].default_value = (*rgb, 1)
            tint.location = (-250, 90)
            links.new(image.outputs["Color"], tint.inputs[1])
            links.new(tint.outputs[0], shader.inputs["Base Color"])

        shader_name = vmt.partition("{")[0].strip().strip('"').lower()
        if shader_name == "unlitgeneric":
            emission = nodes.new("ShaderNodeEmission")
            emission.inputs["Color"].default_value = material.diffuse_color
            emission.inputs["Strength"].default_value = 1.5
            if tint is not None and not uniform_albedo:
                links.new(tint.outputs[0], emission.inputs["Color"])
            output = nodes.get("Material Output")
            links.new(emission.outputs[0], output.inputs["Surface"])
        elif fields.get("selfillum") == "1":
            shader.inputs["Emission Color"].default_value = material.diffuse_color
            shader.inputs["Emission Strength"].default_value = 2.5
            shader.inputs["Roughness"].default_value = 0.30
        bumpmap = fields.get("bumpmap")
        if bumpmap:
            bump = nodes.new("ShaderNodeTexImage")
            bump.image = self.packed_image(bumpmap.replace("\\", "/"), non_color=True)
            bump.location = (-570, -210)
            normal = nodes.new("ShaderNodeNormalMap")
            normal.location = (-250, -210)
            links.new(bump.outputs["Color"], normal.inputs["Color"])
            links.new(normal.outputs["Normal"], shader.inputs["Normal"])

        self.materials[name] = material
        return material


def create_mesh(tag, parts, rig, nodes, library, target_collection):
    objects = []
    for bone_id, triangles in parts.items():
        name = f"{tag} · " + (nodes[bone_id][0] if bone_id is not None else "Weighted")
        vertices, faces, corners, slots = [], [], [], {}
        vertex_index, vertex_weights = {}, []
        for material, triangle in triangles:
            slots.setdefault(material, len(slots))
            face = []
            for position, normal, uv, weights in triangle:
                key = (position, weights)
                if key not in vertex_index:
                    vertex_index[key] = len(vertices)
                    vertices.append(position)
                    vertex_weights.append(weights)
                face.append(vertex_index[key])
                corners.append((normal, uv))
            faces.append(face)
        mesh = bpy.data.meshes.new(name)
        mesh.from_pydata(vertices, [], faces)
        mesh.update()
        if len(mesh.polygons) != len(triangles):
            raise ValueError(f"Blender changed the face count of {name}")
        obj = bpy.data.objects.new(name, mesh)
        target_collection.objects.link(obj)
        obj.parent = rig
        modifier = obj.modifiers.new("SMD rig", "ARMATURE")
        modifier.object = rig
        for material in slots:
            mesh.materials.append(library.get(material))
        for polygon, (material, _) in zip(mesh.polygons, triangles):
            polygon.use_smooth = True
            polygon.material_index = slots[material]
        layer = mesh.uv_layers.new(name="SMD UV")
        for loop, (_, uv) in zip(layer.data, corners):
            loop.uv = uv
        mesh.normals_split_custom_set([normal for normal, _ in corners])
        groups = {}
        for vertex, weights in enumerate(vertex_weights):
            for bone, weight in weights:
                if bone not in groups:
                    groups[bone] = obj.vertex_groups.new(name=nodes[bone][0])
                groups[bone].add([vertex], weight, "REPLACE")
        objects.append(obj)
    return objects


def add_attachment_markers(rig, target_collection, records):
    names = []
    for record in records:
        name, bone, *transform = record
        position = tuple(map(float, transform[:3]))
        flags = transform[3:]
        rotation = (0, 0, 0)
        if "rotate" in flags:
            index = flags.index("rotate") + 1
            rotation = tuple(DEGREES * float(value) for value in flags[index:index + 3])
        if "absolute" in flags:
            raise ValueError(f"Absolute QC attachment needs an explicit transform: {name}")
        marker = bpy.data.objects.new(f"Socket · {name}", None)
        target_collection.objects.link(marker)
        marker.parent, marker.parent_type, marker.parent_bone = rig, "BONE", bone
        marker.empty_display_type = "ARROWS"
        marker.empty_display_size = 35
        # Blender bone parenting places the object origin at the bone tail.
        marker.matrix_basis = Matrix.Translation((0, -rig.data.bones[bone].length, 0)) @ local_transform(position, rotation)
        marker["QC attachment"] = name
        names.append(name)
    return names


def create_action(rig, nodes, bind_local, source, fps, loop):
    sections = smd_sections(source)
    if smd_nodes(sections["nodes"]) != nodes:
        raise ValueError(f"{source.name}: bone hierarchy differs from the reference")
    action = bpy.data.actions.new(source.stem)
    action.use_fake_user = True
    action.use_cyclic = loop
    animation = rig.animation_data_create()
    animation.action = action
    frames = smd_frames(sections["skeleton"], bind_local)
    if not frames:
        raise ValueError(f"{source.name}: no animation frames")
    first = min(frames)
    step = FPS / fps
    previous = {}
    for sample, pose in frames.items():
        frame = 1 + (sample - first) * step
        for index, (name, _) in nodes.items():
            location, rotation, _ = (bind_local[index].inverted() @ pose[index]).decompose()
            if index in previous:
                rotation.make_compatible(previous[index])
            previous[index] = rotation.copy()
            bone = rig.pose.bones[name]
            bone.location = location
            bone.rotation_quaternion = rotation
            bone.keyframe_insert("location", frame=frame, group=name)
            bone.keyframe_insert("rotation_quaternion", frame=frame, group=name)
    for curve in action.fcurves:
        for key in curve.keyframe_points:
            key.interpolation = "LINEAR"
    action["Source FPS"] = fps
    action["Source samples"] = len(frames)
    action["Sequence duration seconds"] = (max(frames) - first) / fps
    # Check a sampled pose in the evaluated Blender armature, not just imported keys.
    sample = list(frames)[len(frames) // 2]
    time = 1 + (sample - first) * step
    bpy.context.scene.frame_set(math.floor(time), subframe=time % 1)
    bpy.context.view_layer.update()
    reference = world_pose(nodes, frames[sample])
    for index, (name, _) in nodes.items():
        value = rig.pose.bones[name].matrix
        if max(abs(value[i][j] - reference[index][i][j]) for i in range(4) for j in range(4)) > 0.025:
            raise ValueError(f"Animation pose differs in {action.name} at frame {sample}, bone {name}")
    return action


def look_at(obj, target):
    obj.rotation_euler = (target - obj.location).to_track_quat("-Z", "Y").to_euler()


def create_studio(scene, limits, coordinates):
    studio = collection("Studio · DCC review")
    studio.hide_select = True
    minimum, maximum = limits
    center = (minimum + maximum) / 2
    span = max(maximum - minimum)
    colors = scene.world.node_tree.nodes.get("Background").inputs
    colors["Color"].default_value = (0.25, 0.30, 0.40, 1)
    colors["Strength"].default_value = 0.45

    side = 12 * span
    floor_data = bpy.data.meshes.new("Preview floor")
    floor_data.from_pydata([(-side, -side, 0), (side, -side, 0), (side, side, 0), (-side, side, 0)], [], [(0, 1, 2, 3)])
    floor = bpy.data.objects.new("Preview floor", floor_data)
    floor.location.z = minimum.z - 0.2
    studio.objects.link(floor)
    floor.hide_set(True)
    surface = bpy.data.materials.new("Studio · Graphite")
    surface.use_nodes = True
    shader = surface.node_tree.nodes.get("Principled BSDF")
    shader.inputs["Base Color"].default_value = (0.068, 0.075, 0.093, 1)
    shader.inputs["Roughness"].default_value = 0.76
    floor_data.materials.append(surface)

    light_settings = (
        ("Key", (0.75, -0.85, 1.05), 12.0, 0.78, (1.00, 0.93, 0.85)),
        ("Fill", (0.72, 0.92, 0.55), 7.0, 0.76, (0.80, 0.87, 1.00)),
        ("Rim", (-0.91, 0.45, 0.88), 15.0, 0.84, (0.93, 0.96, 1.00)),
        ("Top", (-0.14, -0.06, 1.55), 6.0, 0.85, (1.00, 0.99, 0.96)),
    )
    for title, direction, power, size, color in light_settings:
        data = bpy.data.lights.new(f"Studio · {title}", "AREA")
        data.energy = power * span ** 2
        data.size = size * span
        data.color = color
        obj = bpy.data.objects.new(data.name, data)
        studio.objects.link(obj)
        obj.location = center + Vector(direction) * span
        look_at(obj, center)

    scene.render.engine = "BLENDER_EEVEE_NEXT"
    scene.eevee.taa_render_samples = 12
    scene.render.resolution_x, scene.render.resolution_y = 760, 570
    scene.render.resolution_percentage = 100
    scene.render.image_settings.file_format = "PNG"
    scene.render.film_transparent = False
    scene.view_settings.view_transform = "AgX"
    directions = {
        "Передний ¾": (1.0, -0.48, 0.29),
        "Задний ¾": (-1.0, 0.69, 0.50),
        "Бок": (0.02, -1.0, 0.12),
        "Сверху": (0.36, -0.32, 1.0),
    }
    cameras = {}
    for name, direction in directions.items():
        data = bpy.data.cameras.new(f"Studio · {name}")
        data.type = "ORTHO"
        data.clip_start = 0.1
        data.clip_end = 10 * span
        data.ortho_scale = 1
        obj = bpy.data.objects.new(data.name, data)
        studio.objects.link(obj)
        obj.location = center + Vector(direction).normalized() * span * 2.7
        look_at(obj, center)
        axes = obj.rotation_euler.to_matrix()
        widths = []
        frame = data.view_frame(scene=scene)
        for axis in range(2):
            direction = axes.col[axis]
            projected = [point.dot(direction) for point in coordinates]
            low, high = min(projected), max(projected)
            extent = max(vertex[axis] for vertex in frame) - min(vertex[axis] for vertex in frame)
            widths.append((high - low) / extent)
            obj.location += direction * ((low + high) / 2 - obj.location.dot(direction))
        data.ortho_scale = 1.15 * max(widths)
        cameras[name] = obj

    scene.camera = next(iter(cameras.values()))
    for workspace in bpy.data.workspaces:
        for screen in workspace.screens:
            for area in screen.areas:
                if area.type == "VIEW_3D":
                    space = area.spaces.active
                    space.clip_end = 10 * span
                    space.region_3d.view_distance = span * 1.12
                    space.region_3d.view_location = center
                    space.region_3d.view_rotation = scene.camera.rotation_euler.to_quaternion()
                    space.overlay.show_floor = False
                    space.overlay.show_axis_x = False
                    space.overlay.show_axis_y = False
                    space.overlay.show_extras = False
                    space.shading.color_type = "MATERIAL"
                    space.shading.light = "STUDIO"
    return cameras


def preview_sheet(scene, cameras, path, scratch, details):
    path.parent.mkdir(parents=True, exist_ok=True)
    width, height = scene.render.resolution_x, scene.render.resolution_y
    gap, margin, header, caption = 8, 18, 72, 32
    sheet = Image.new("RGB", (2 * width + 2 * margin + gap, 2 * (height + caption) + header + 2 * margin + gap), "#182027")
    draw = ImageDraw.Draw(sheet)
    title = ImageFont.truetype("DejaVuSans-Bold.ttf", 28)
    small = ImageFont.truetype("DejaVuSans.ttf", 16)
    draw.text((margin, 14), "Hopper V1 · Blender", font=title, fill="#edf2f4")
    draw.text((margin, 49), details, font=small, fill="#b9c8d1")
    previous = scene.camera
    try:
        for index, (label, camera) in enumerate(cameras.items()):
            scene.camera = camera
            render = scratch / f"preview_{index}.png"
            scene.render.filepath = str(render)
            bpy.ops.render.render(write_still=True)
            x = margin + (index % 2) * (width + gap)
            y = header + margin + (index // 2) * (height + caption + gap)
            with Image.open(render) as image:
                sheet.paste(image.convert("RGB"), (x, y))
            draw.text((x + 3, y + height + 7), label, font=small, fill="#e0e8ee")
    finally:
        scene.camera = previous
    sheet.save(path, optimize=True)


def pose_sheet(scene, rig, actions, path, scratch):
    poses = (
        ("Низкая стойка", "ground_idle", 0.0),
        ("Подготовка", "windup", 0.88),
        ("Отрыв", "takeoff", 0.95),
        ("Поза полёта", "jump_loop", 0.40),
        ("Амортизация", "land", 0.55),
    )
    width, height, gap, margin, caption = 555, 416, 8, 18, 34
    sheet = Image.new("RGB", (3 * width + 2 * margin + 2 * gap, 2 * (height + caption) + 102), "#182027")
    draw = ImageDraw.Draw(sheet)
    title = ImageFont.truetype("DejaVuSans-Bold.ttf", 28)
    small = ImageFont.truetype("DejaVuSans.ttf", 17)
    draw.text((margin, 15), "Hopper V1 · позы рига в Blender", font=title, fill="#edf2f4")
    draw.text((margin, 53), "Кадры экспортированных SMD-клипов. Перемещение босса в игре задаёт сервер.", font=small, fill="#b9c8d1")
    scene.render.resolution_x, scene.render.resolution_y = width, height
    scene.eevee.taa_render_samples = 8
    original = rig.animation_data.action
    original_frame = scene.frame_current
    original_scale = scene.camera.data.ortho_scale
    scene.camera.data.ortho_scale *= 1.12
    try:
        for index, (label, name, progress) in enumerate(poses):
            action = actions[name]
            rig.animation_data.action = action
            start, end = action.frame_range
            frame = round(start + (end - start) * progress)
            scene.frame_set(frame)
            target = scratch / f"pose_{index}.png"
            scene.render.filepath = str(target)
            bpy.ops.render.render(write_still=True)
            x = margin + (index % 3) * (width + gap)
            y = 77 + (index // 3) * (height + caption + gap)
            if index >= 3:
                x += (width + gap) // 2
            with Image.open(target) as image:
                sheet.paste(image.convert("RGB"), (x, y))
            draw.text((x + 3, y + height + 6), f"{label} · {name} · кадр {frame}", font=small, fill="#e0e8ee")
    finally:
        rig.animation_data.action = original
        scene.camera.data.ortho_scale = original_scale
        scene.frame_set(original_frame)
    path.parent.mkdir(parents=True, exist_ok=True)
    sheet.save(path, optimize=True)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--source-dir", type=Path, default=HERE)
    parser.add_argument("--materials", type=Path, default=MATERIALS)
    parser.add_argument("--output", type=Path, default=HERE / "hopper_v1.blend")
    parser.add_argument("--preview", type=Path, nargs="?", const=HERE / "hopper_v1_preview.png")
    parser.add_argument("--poses", type=Path, help="Write a Blender sheet of five imported animation poses")
    args = parser.parse_args(sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else [])
    source_dir = args.source_dir.resolve()
    bpy.ops.wm.read_factory_settings(use_empty=True)
    scene = bpy.context.scene
    scene.name = "Hopper V1"
    scene.world = bpy.data.worlds.new("Studio · Ambient")
    scene.world.use_nodes = True
    scene.unit_settings.system = "METRIC"
    scene.unit_settings.scale_length = .0254
    scene.render.fps = FPS

    reference = smd_sections(source_dir / "hopper_v1_ref.smd")
    nodes = smd_nodes(reference["nodes"])
    bind_local = smd_frames(reference["skeleton"])[0]
    bind = world_pose(nodes, bind_local)
    model_collection = collection("Hopper V1 · LOD0")
    socket_collection = collection("Attachment markers")
    rig = create_rig(nodes, bind, model_collection)
    sequences, attachment_records = qc_metadata(source_dir / "hopper_v1.qc")

    with tempfile.TemporaryDirectory(prefix="hopper-dcc-") as temp:
        scratch = Path(temp)
        library = MaterialLibrary(args.materials.resolve(), scratch, source_dir / "materials")
        model = create_mesh("LOD0", read_triangles(reference["triangles"]), rig, nodes, library, model_collection)
        lod_counts = []
        for level in (1, 2):
            lod_name = f"LOD{level}"
            sections = smd_sections(source_dir / f"hopper_v1_lod{level}.smd")
            if smd_nodes(sections["nodes"]) != nodes:
                raise ValueError(f"{lod_name} bone hierarchy differs from the reference")
            objects = create_mesh(
                lod_name, read_triangles(sections["triangles"]), rig, nodes, library, collection(lod_name, hidden=True),
            )
            lod_counts.append(sum(len(obj.data.polygons) for obj in objects))

        names = add_attachment_markers(rig, socket_collection, attachment_records)
        actions = {}
        for name in CLIPS:
            fps, loop = sequences[name]
            source = source_dir / "anims" / (name + ".smd")
            actions[name] = create_action(rig, nodes, bind_local, source, fps, loop)
        rig.animation_data.action = actions["ground_idle"]
        scene.frame_start = 1
        scene.frame_end = math.ceil(max(action.frame_range[1] for action in actions.values()))
        scene.frame_set(1)

        coordinates = [vertex.co for obj in model for vertex in obj.data.vertices]
        limits = tuple(Vector([bound(vertex[axis] for vertex in coordinates) for axis in range(3)]) for bound in (min, max))
        dimensions = tuple(round(component, 1) for component in limits[1] - limits[0])
        triangles = sum(len(obj.data.polygons) for obj in model)
        cameras = create_studio(scene, limits, coordinates)
        scene["Bounds Source units"] = dimensions
        scene["Triangles LOD0/1/2"] = (triangles, *lod_counts)
        scene["Attachments"] = ", ".join(names)
        source_files = [source_dir / ("hopper_v1_" + suffix + ".smd") for suffix in ("ref", "lod1", "lod2")]
        source_files += [source_dir / "hopper_v1.qc", *(source_dir / "anims" / (name + ".smd") for name in CLIPS)]
        scene["Source file SHA-256"] = {
            path.relative_to(source_dir).as_posix(): hashlib.sha256(path.read_bytes()).hexdigest()
            for path in source_files
        }
        scene["Preview scope"] = "Blender lighting and VMT-derived materials. Source runtime appearance may differ."
        bpy.context.view_layer.objects.active = model[0]
        rig.select_set(False)
        model[0].select_set(True)
        output = args.output.resolve()
        output.parent.mkdir(parents=True, exist_ok=True)
        bpy.context.preferences.filepaths.save_version = 0
        bpy.ops.wm.save_as_mainfile(filepath=str(output), compress=True)
        print(f"Hopper V1: LOD triangles {(triangles, *lod_counts)}, bones {len(nodes)}, clips {len(actions)}, sockets {names}")
        print(f"Bounds {dimensions} Source units. Master: {output}", flush=True)
        if args.preview is not None:
            details = f"{' × '.join(str(round(d)) for d in dimensions)} Source units · {triangles:,} треугольников · {len(actions)} клипов"
            preview_sheet(scene, cameras, args.preview.resolve(), scratch, details)
        if args.poses is not None:
            pose_sheet(scene, rig, actions, args.poses.resolve(), scratch)


if __name__ == "__main__":
    main()
