#!/usr/bin/env python3
"""Build the two original Spider Turret hard-surface models for Source."""
from __future__ import annotations

import argparse
from dataclasses import dataclass
import json
import math
from pathlib import Path
import sys

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE.parent / "hopper"))
from build_hopper import (  # Reuse the established Source geometry and VTF 7.2 writer.
    IDENTITY, ORIGIN, UP, Mesh, Transform, add, axis_rotation, compose, cross, direction,
    dot, euler, length, point_bounds, read_finish, rotate, scale, shell_grid, sub,
    texture_vtf, transpose, unit,
)

MATERIALS = {
    "spider_olive": ("siege_plate", (70, 81, 62), False),
    "spider_olive_shadow": ("arc_shell", (43, 50, 43), False),
    "spider_olive_edge": ("alloy", (110, 120, 99), False),
    "spider_blue": ("arc_shell", (88, 101, 110), False),
    "spider_blue_edge": ("alloy", (136, 148, 154), False),
    "spider_blue_shadow": ("siege_plate", (50, 59, 68), False),
    "spider_char": ("turned_steel", (28, 32, 35), False),
    "spider_frame": ("alloy", (51, 58, 60), False),
    "spider_bronze": ("siege_plate", (108, 86, 62), False),
    "spider_chrome": ("turned_steel", (133, 143, 147), False),
    "spider_amber": ("coating", (182, 132, 60), False),
    "spider_iris_lime": (None, (140, 249, 45), True),
    "spider_iris_dim": (None, (57, 118, 26), True),
    "spider_iris_cyan": (None, (31, 218, 250), True),
    "spider_iris_teal": (None, (21, 102, 124), True),
    "spider_iris_white": (None, (226, 255, 219), True),
    "spider_indicator": (None, (221, 84, 36), True),
    "spider_optic_lime": (None, (24, 47, 16), False),
    "spider_optic_cyan": (None, (14, 40, 53), False),
    "spider_pupil_lime": (None, (154, 247, 48), True),
    "spider_pupil_cyan": (None, (34, 206, 241), True),
}

OPTIC_RADIUS = .66
PUPIL_RADIUS = .47


@dataclass(frozen=True)
class Form:
    id: str
    clearance: int
    center: tuple
    flank: tuple
    barrel: tuple
    front: tuple
    middle: tuple | None = None

    @property
    def heavy(self):
        return self.middle is not None

    @property
    def paint(self):
        return "spider_blue" if self.heavy else "spider_olive"

    @property
    def edge(self):
        return "spider_blue_edge" if self.heavy else "spider_olive_edge"

    @property
    def shadow(self):
        return "spider_blue_shadow" if self.heavy else "spider_olive_shadow"

    @property
    def legs(self):
        return ("fl", "fr", "ml", "mr", "rl", "rr") if self.heavy else ("fl", "fr", "rl", "rr")

    def leg(self, name):
        sign_x = {"f": 1, "m": 0, "r": -1}[name[0]]
        sign_y = 1 if name[-1] == "l" else -1
        chain = self.middle if sign_x == 0 else self.front
        return tuple((x * sign_x, y * sign_y, z) for x, y, z in chain)

    def mount(self, side):
        return self.center if not side else (self.flank[0], self.flank[1] * (1 if side == "_l" else -1), self.flank[2])

    def weapon(self, side):
        return self.barrel[0] if not side else self.barrel[1]


FORMS = (
    Form("compact", 43, (5.5, 0., 25.), (3., 23., 15.),
         ((11., 19., 4.4), (9., 18., 4.6)),
         ((15., 19., -1.), (35., 43., 3.), (62., 60., -37.), (65., 63., -39.))),
    Form("heavy", 52, (7.5, 0., 31.), (4., 33., 22.),
         ((17., 26., 7.4), (14., 23., 6.1)),
         ((25., 22., -2.), (63., 56., -5.), (91., 83., -43.), (98., 88., -46.)),
         ((0., 29., 0.), (0., 84., -6.), (0., 105., -43.), (0., 109., -46.))),
)
SEQUENCES = {
    "idle_attach": (36, True), "crawl": (30, True), "transfer": (17, False),
    "corner_inside": (23, False), "corner_outside": (25, False), "halt": (12, False),
    "aim": (28, False), "fire": (16, False), "detach": (12, False), "fall": (24, True),
    "recover": (20, False), "destroy": (35, False),
}
SIDES = ("", "_l", "_r")


def bones_for(form):
    bones = [("root", -1), ("body", 0)]
    for name in form.legs:
        previous = 1
        for end in ("hip", "knee", "ankle", "toe"):
            index = len(bones)
            bones.append((f"leg_{name}_{end}", previous))
            previous = index
    for side in SIDES:
        index = len(bones)
        bones.extend(((f"turret{side}_yaw", 1), (f"turret{side}_pitch", index), (f"weapon{side}_rotor", index + 1)))
    return bones


@dataclass(frozen=True)
class Motion:
    shift: tuple = ORIGIN
    pitch: float = 0.
    roll: float = 0.
    aim_yaw: float = 0.
    aim_pitch: float = 0.
    recoil: float = 0.
    rotor: float = 0.


def motion(clip, t):
    s = math.sin(math.pi * t)
    w = math.sin(math.tau * t)
    if clip == "idle_attach":
        return Motion((0., 0., w * .6), roll=w * .35)
    if clip == "crawl":
        return Motion((0., 0., math.sin(math.tau * 2 * t) * 1.4), pitch=w * 1.4, roll=w * .8)
    if clip == "transfer":
        return Motion((-1.4 * s, -1.0 * s, -.8 * s), pitch=1.6 * s, roll=-1.8 * s)
    if clip in ("corner_inside", "corner_outside"):
        direction_sign = -1 if clip == "corner_inside" else 1
        return Motion((0., 0., -3.5 * s), pitch=direction_sign * 7 * s, roll=w * 1.5)
    if clip == "halt":
        return Motion((-1.5 * s, 0., -1.4 * s), pitch=2.4 * s)
    if clip == "aim":
        return Motion(aim_yaw=21 * w, aim_pitch=-14 * s)
    if clip == "fire":
        pulse = math.sin(math.pi * min(1., t * 2))
        return Motion((-1.0 * pulse, 0., -.8 * pulse), pitch=-2.2 * pulse,
                      recoil=4.5 * pulse, rotor=720 * t)
    if clip == "detach":
        return Motion((0., 0., 3 * t), pitch=4 * t, roll=-3 * t, aim_pitch=8 * t)
    if clip == "fall":
        return Motion((0., 0., 3.), pitch=4+3*w, roll=-3+4*w, aim_pitch=8)
    if clip == "recover":
        return Motion((0., 0., -6.5 * (1 - t) + 1.4 * s), pitch=4 * (1 - t))
    if clip == "destroy":
        e = t * t * (3 - 2 * t)
        return Motion((-3 * e, 0., -7 * e), pitch=7 * e, roll=8 * e, aim_yaw=-15 * e, aim_pitch=-8 * e)
    return Motion()


def contact_motion(form, name, clip, t):
    group = (name in ("fl", "mr", "rl")) if form.heavy else (name in ("fl", "rr"))
    reach_x, reach_y, lift, tilt = 0., 0., 0., 0.
    amplitude = math.sin(math.pi * t)
    if clip == "crawl":
        stride = math.sin(math.tau * t)
        stride = stride if group else -stride
        reach_x, lift = stride * (4 if form.heavy else 5), max(0., stride) * (7 if form.heavy else 9)
    elif clip == "transfer" and name == "fl":
        reach_x, lift, tilt = 4 * amplitude, 9 * amplitude, -14 * amplitude
    elif clip in ("corner_inside", "corner_outside"):
        wave = amplitude * (1 if name.startswith("f") else .62)
        reach_x = -2 * wave
        lift = wave * (9 if clip == "corner_inside" else 13)
        tilt = (18 if clip == "corner_inside" else -26) * wave
    elif clip in ("detach", "fall"):
        progress = t if clip == "detach" else 1.
        reach_x = (-6 if name.startswith("f") else 6 if name.startswith("r") else 0) * progress
        reach_y = (-8 if name.endswith("l") else 8) * progress
        lift = progress * 11 + (2 * math.sin(math.tau * t) if clip == "fall" else 0.)
        tilt = -16 * progress
    elif clip == "destroy":
        reach_x = -3 * t if name.startswith("f") else 3 * t if name.startswith("r") else 0
        reach_y = -3 * t if name.endswith("l") else 3 * t
    return (reach_x, reach_y, lift), axis_rotation(pitch=tilt)


def solve_leg(hip, target, knee_hint, length1, length2):
    delta = sub(target, hip)
    axis = unit(delta)
    reach = min(max(length(delta), abs(length1 - length2) + .002), length1 + length2 - .002)
    knee_direction = unit(sub(knee_hint, scale(axis, dot(knee_hint, axis))))
    base = (length1 * length1 - length2 * length2 + reach * reach) / (2 * reach)
    offset = math.sqrt(max(0., length1 * length1 - base * base))
    return add(hip, add(scale(axis, base), scale(knee_direction, offset))), add(hip, scale(axis, reach))


def pose_for(form, clip="", t=0.):
    key = motion(clip, t)
    body = Transform(key.shift, axis_rotation(pitch=key.pitch, roll=key.roll))
    poses = [Transform(ORIGIN), body]
    for label in form.legs:
        hip0, knee0, ankle0, toe0 = form.leg(label)
        slide, foot_axes = contact_motion(form, label, clip, t)
        hip = body.at(hip0)
        toes = add(toe0, slide)
        shoe_span = rotate(foot_axes, sub(toe0, ankle0))
        ankle_target = sub(toes, shoe_span)
        # Keep the rest bend plane across the full range of body compression and foot placement.
        rest_axis = unit(sub(ankle0, hip0))
        rest_upper = sub(knee0, hip0)
        rest_pole = sub(rest_upper, scale(rest_axis, dot(rest_upper, rest_axis)))
        bias = rotate(body.axes, rest_pole)
        knee, ankle = solve_leg(hip, ankle_target, bias, length(sub(knee0, hip0)), length(sub(ankle0, knee0)))
        poses.extend((Transform(hip, direction(hip, knee)), Transform(knee, direction(knee, ankle)),
                      Transform(ankle, foot_axes), Transform(add(ankle, shoe_span), foot_axes)))
    for side in SIDES:
        anchor = body.at(form.mount(side))
        sign = 0 if not side else 1 if side == "_l" else -1
        yaw = compose(body.axes, axis_rotation(yaw=key.aim_yaw * (1 - abs(sign) * .22) + sign * key.aim_yaw * .14))
        pitch = compose(yaw, axis_rotation(pitch=key.aim_pitch * (1 + abs(sign) * .13)))
        recoil = scale(pitch[0], -key.recoil * (1 - abs(sign) * .2))
        pitch_at = add(anchor, recoil)
        mount, _, _ = form.weapon(side)
        rotor_at = add(pitch_at, scale(pitch[0], mount))
        rotation = key.rotor * (1 if sign >= 0 else -1) if form.heavy or not side else 0.
        rotor = compose(pitch, axis_rotation(roll=rotation))
        poses.extend((Transform(anchor, yaw), Transform(pitch_at, pitch), Transform(rotor_at, rotor)))
    return poses


def local(transform, at, axes=None):
    return Transform(transform.at(at), transform.axes if axes is None else compose(transform.axes, axes))


def along_z(point):
    return Transform(point, (UP, (1., 0., 0.), (0., 1., 0.)))


def pipe(mesh, bone, start, end, radius, wall="spider_chrome", rim="spider_char"):
    span = length(sub(end, start))
    taper = min(radius * .23, span * .22)
    mesh.lathe(bone, (rim, wall, rim), Transform(start, direction(start, end)),
               ((0., radius - taper), (taper, radius), (span - taper, radius), (span, radius - taper)),
               (12, 8, 6)[mesh.lod], caps=True)


def socket(mesh, bone, t, radius, depth, wall, rim, bore):
    sides = (20, 12, 8)[mesh.lod]
    mesh.lathe(bone, (wall, rim, rim, bore, bore), t,
               ((-depth, radius * .91), (-depth * .45, radius), (0., radius), (0., radius * .74),
                (-depth * .72, radius * .64), (-depth * .9, radius * .57)), sides)
    mesh.lathe(bone, bore, t,
               ((-depth, radius * .63), (-depth * .9, radius * .62)), sides, caps=True)


def vent(mesh, bone, where, width, high, size=4):
    mesh.box(bone, "spider_char", where, (1.8, width, high), bevel=.5)
    count = min(size, (6, 4, 2)[mesh.lod])
    for i in range(count):
        level = high * ((i + .5) / count - .5)
        shade = "spider_indicator" if i in (0, count - 1) and size == 3 else "spider_chrome"
        mesh.panel(bone, shade, local(where, (1., 0., level)), width * .8, high * .34 / count)


def marker_frame(normal, left, point):
    return Transform(point, (normal, left, cross(normal, left)))


def lens_glass(mesh, bone, transform, radius, sides, tint):
    # Convex coated glass shares its profile and UV frame with the front of the iris.
    curvature = 2.27 / OPTIC_RADIUS ** 2
    ambient = f"spider_optic_{tint}"
    iris = f"spider_pupil_{tint}"
    angles = [math.tau * i / sides for i in range(sides)]
    polar = [(math.cos(angle), math.sin(angle)) for angle in angles]
    rings = []
    for r in (OPTIC_RADIUS, .57, PUPIL_RADIUS, .35, .22, .095):
        rings.append([
            (transform.at((2.9 - curvature * r * r, radius * r * c, radius * r * s)),
             unit((1., 2 * curvature * r * c / radius, 2 * curvature * r * s / radius)),
             (.5 + .5 * r * c / OPTIC_RADIUS, .5 + .5 * r * s / OPTIC_RADIUS))
            for c, s in polar
        ])
    center = (transform.at((2.9, 0., 0.)), (1., 0., 0.), (.5, .5))
    for i, (outer, inner) in enumerate(zip(rings, rings[1:])):
        material = ambient if i < 2 else iris
        for j in range(sides):
            nxt = (j + 1) % sides
            points, normals, uvs = zip(outer[j], outer[nxt], inner[nxt], inner[j])
            mesh.quad(bone, material, points, normals, uvs)
    for j in range(sides):
        points, normals, uvs = zip(rings[-1][j], rings[-1][(j + 1) % sides], center)
        mesh.triangle(bone, iris, points, normals, uvs)


def lens(mesh, form, body, x, radius):
    socket_at = Transform((x, 0., 2.))
    sides = (36, 24, 16)[mesh.lod]
    profile = ((-4.6, .98), (-3.1, 1.13), (1.60, 1.13), (2.55, 1.10), (2.55, .93),
               (3.65, .83), (3.60, .75), (2.18, .74), (1.02, .69), (.63, OPTIC_RADIUS), (-3.5, OPTIC_RADIUS))
    shades = ("spider_char", form.shadow, "spider_frame", form.edge, "spider_frame",
              "spider_chrome", "spider_char", "spider_frame", "spider_char", "spider_char", form.shadow)
    mesh.lathe(body, shades, socket_at, tuple((depth, r * radius) for depth, r in profile), sides, close=True)
    lens_glass(mesh, body, socket_at, radius, sides, "cyan" if form.heavy else "lime")
    bolts = (8, 4, 0)[mesh.lod]
    for slot in range(bolts):
        angle = math.tau * (slot + .5) / bolts
        radial = (0., math.cos(angle), math.sin(angle))
        tangent = (0., -math.sin(angle), math.cos(angle))
        at = socket_at.at(scale(radial, radius * 1.015))
        spindle = Transform(at, ((1., 0., 0.), radial, tangent))
        mesh.lathe(body, ("spider_char", "spider_frame", "spider_chrome"), spindle,
                   ((2.55, radius * .066), (2.66, radius * .066), (2.76, radius * .051),
                    (3.10, radius * .046)), 8 if mesh.lod == 0 else 6, caps=True)
        mesh.panel(body, "spider_char", local(spindle, (3.105, 0., 0.)), radius * .070, radius * .015)


def compact_collar(mesh, form, body):
    # The sloped armor shoulder is separate from the replaceable optical cartridge.
    center = Transform((0., 0., 2.))
    mesh.lathe(body, ("spider_frame", form.shadow, "spider_char"), center,
               ((13.1, 16.1), (15.5, 15.75), (18.6, 14.15), (20.1, 11.9)),
               (40, 28, 16)[mesh.lod])
    panels = (
        (.04, 1.22, form.paint), (1.26, 3.10, form.shadow),
        (3.17, 4.67, form.paint), (4.72, 6.24, form.paint),
    )
    profile = ((14.5, 16.0), (15.8, 15.85), (18.5, 14.30), (19.9, 12.65))
    for start, end, paint in panels:
        sides = max(3, round((end - start) / math.tau * (40, 28, 16)[mesh.lod]))
        angles = [start + (end - start) * i / sides for i in range(sides + 1)]
        for (x0, r0), (x1, r1), shade in zip(profile, profile[1:], (form.edge, paint, form.paint)):
            for a, b in zip(angles, angles[1:]):
                samples = ((x0, r0, a), (x0, r0, b), (x1, r1, b), (x1, r1, a))
                points = [center.at((x, radius * math.cos(angle), radius * math.sin(angle)))
                          for x, radius, angle in samples]
                normals = [unit((r0-r1, (x1-x0)*math.cos(angle), (x1-x0)*math.sin(angle)))
                           for _, _, angle in samples]
                mesh.quad(body, shade, points, normals)
    if mesh.lod < 2:
        for a in (.38, 1.68, 2.74, 3.57, 5.06, 5.94):
            radial = (0., math.cos(a), math.sin(a))
            tangent = (0., -math.sin(a), math.cos(a))
            at = center.at(add((17.9, 0., 0.), scale(radial, 14.9)))
            fastening = Transform(at, ((1., 0., 0.), radial, tangent))
            socket(mesh, body, fastening, .85, .56, form.edge, "spider_frame", "spider_char")


def compact_mounting_ear(mesh, form, body, side):
    ear = marker_frame((0., side, 0.), (-side, 0., 0.), (7.8, side * 17.9, -.5))
    mesh.rectangle_sweep(body, ("spider_char", form.shadow, form.paint, "spider_frame"), ear,
                         ((-1.8, 6.8, 5.5, 2.), (.8, 7., 5.6, 2.),
                          (3.8, 5.55, 4.55, 1.8), (5.45, 4.7, 4., 1.5),
                          (6.05, 4., 3.55, 1.2)))
    shoulder = local(ear, (6.4, -.8, .18))
    socket(mesh, body, shoulder, 3.10, 1.45, "spider_frame", form.edge, "spider_char")
    mesh.lathe(body, "spider_chrome", local(shoulder, (-1.14, 0., 0.)),
               ((-.1, 1.1), (.38, 1.30), (.55, 1.03)), (12, 8, 6)[mesh.lod], caps=True)
    # Keep the hinge ear and the belly weapon bearing visually distinct.
    yoke = Transform((-1.5, side*18.25, 11.5), axis_rotation(roll=side*12))
    mesh.rectangle_sweep(body, (form.shadow, "spider_frame", form.edge), yoke,
                         ((-8., 2.6, 3.1, 1.1), (-4.8, 3.8, 4.1, 1.6),
                          (6.8, 3.55, 3.65, 1.55), (11., 2.4, 2., .9)))
    if mesh.lod < 2:
        pipe(mesh, body, (-11., side*16.5, -8.), (1.8, side*21.2, -5.2), 1.28,
             "spider_frame", "spider_bronze")
        flank = marker_frame((0., side, 0.), (-side, 0., 0.), (-10., side*18.6, -3.7))
        vent(mesh, body, flank, 6.5, 3.7, 4)


def compact_sensor_crown(mesh, form, body):
    # A narrow neck leaves open gaps on each side of the four-bore pod.
    neck = along_z((1.2, 0., -23.))
    mesh.rectangle_sweep(body, ("spider_frame", form.shadow, "spider_char"), neck,
                         ((-7.1, 3.0, 4.0, 1.1), (-4.8, 3.75, 4.65, 1.25),
                          (2.3, 3.5, 4.1, 1.15), (4.9, 3., 3.8, 1.)))
    # The top edge (negative local Z when hung) is narrower than the lower edge.
    housing = Transform((3., 0., -30.))
    cross_section = ((4.8, -5.7), (6.45, -4.6), (8.55, 2.7), (7.45, 5.0),
                     (-7.45, 5.0), (-8.55, 2.7), (-6.45, -4.6), (-4.8, -5.7))
    rings = [[housing.at((x, y*width, z*width)) for y, z in cross_section]
             for x, width in ((-8., .63), (-4.6, .86), (6.7, 1.),
                              (8.55, 1.), (9.25, .88))]
    for index, shade in enumerate((form.shadow, form.paint, form.edge, "spider_frame")):
        rear, front = rings[index:index+2]
        for k in range(len(rear)):
            j = (k + 1) % len(rear)
            mesh.quad(body, shade, (rear[k], rear[j], front[j], front[k]))
    mesh.ngon(body, form.shadow, rings[0], flip=True)
    mesh.ngon(body, "spider_char", rings[-1])
    for y in (-1, 1):
        for height, radius, depth in ((-2.7, 1.42, 1.8), (1.6, 2.11, 2.25)):
            sensor = local(housing, (11.7, y*3.45, height))
            socket(mesh, body, sensor, radius, depth, "spider_frame", form.shadow, "spider_char")
            optic = "spider_indicator" if height < 0 else "spider_olive_shadow"
            mesh.lathe(body, optic, local(sensor, (-depth*.70, 0., 0.)),
                       ((-.1, radius*.44), (.08, radius*.33)), (12, 8, 6)[mesh.lod], caps=True)


def compact_shell(mesh, form, body):
    core = Transform((-.65, 0., 0.))
    radii = (21., 21.7, 22.05)
    shell_grid(mesh, body, form.shadow, core, radii, .54, math.pi, 0., math.tau,
               (18, 12, 8)[mesh.lod], (36, 24, 16)[mesh.lod])
    courses = (
        (.54, 1.20, (0., .74, 1.70, math.pi, 4.58, 5.48, math.tau)),
        (1.20, 2.02, (-.13, 1.41, 2.84, 4.31, math.tau-.13)),
        (2.02, 2.91, (.07, 1.16, 2.58, 3.84, 5.06, math.tau+.07)),
    )
    for band, (low, high, seams) in enumerate(courses):
        for index, (a, b) in enumerate(zip(seams, seams[1:])):
            paint = form.edge if (band, index) in ((0, 4), (1, 0)) else form.paint
            shell_grid(mesh, body, paint, core, radii, low+.018, high-.022,
                       a+.022, b-.027, (6, 4, 2)[mesh.lod], (5, 4, 2)[mesh.lod], bulge=.63)
    compact_collar(mesh, form, body)
    lens(mesh, form, body, 18.1, 11.3)
    compact_sensor_crown(mesh, form, body)

    # The exposed suspension under the globe reads as hardware rather than a second hull.
    for side in (-1, 1):
        compact_mounting_ear(mesh, form, body, side)
        cradle = Transform((2.5, side*10.0, 18.3), axis_rotation(roll=side*12))
        mesh.rectangle_sweep(body, (form.shadow, "spider_frame", form.edge), cradle,
                             ((-15., 2.4, 2., 1.), (-9., 4.2, 3.45, 1.4),
                              (10., 4.05, 3.6, 1.6), (14., 2.75, 2.0, 1.)))
        if mesh.lod < 2:
            vent(mesh, body, local(cradle, (13.95, 0., .1)), 5.05, 3.4, 4)
            pipe(mesh, body, (-10., side*13.2, 17.6), (9.6, side*12.3, 21.3), 1.3,
                 "spider_bronze", "spider_char")
    suspender = along_z((3.3, 0., 19.0))
    mesh.lathe(body, ("spider_char", form.edge, "spider_frame"), suspender,
               ((-1.4, 7.), (.4, 7.3), (2.5, 5.5), (4.6, 4.0)),
               (20, 12, 8)[mesh.lod], caps=True)

    rear = marker_frame((-1., 0., 0.), (0., -1., 0.), (-20., 0., -.5))
    mesh.lathe(body, (form.shadow, "spider_frame", form.edge), rear,
               ((-.8, 9.9), (1.15, 10.5), (2.68, 9.15), (3.1, 7.55)),
               (24, 16, 10)[mesh.lod], caps=True)
    for side in (-1, 1):
        vent(mesh, body, local(rear, (3., side*3.55, 0.)), 4.5, 8., 4)


def armor_ring(profile, sides, exponent=.72, center_z=0.):
    x, width, height = profile
    ring = []
    for index in range(sides):
        angle = math.tau * index / sides
        c, s = math.cos(angle), math.sin(angle)
        ring.append((x, width * math.copysign(abs(c) ** exponent, c),
                     center_z + height * math.copysign(abs(s) ** exponent, s)))
    return ring


def armor_strip(mesh, bone, material, first, last):
    sides = len(first)
    normals = []
    for index in range(sides):
        before, after = (index - 1) % sides, (index + 1) % sides
        tangent = add(sub(first[after], first[before]), sub(last[after], last[before]))
        normals.append(unit(cross(tangent, sub(last[index], first[index]))))
    for index in range(sides):
        following = (index + 1) % sides
        mesh.quad(bone, material, (first[index], first[following], last[following], last[index]),
                  (normals[index], normals[following], normals[following], normals[index]))


def rounded_hull(mesh, bone, profiles, materials, exponent=.72, caps=True):
    sides = (32, 20, 12)[mesh.lod]
    rings = [armor_ring(profile, sides, exponent) for profile in profiles]
    for first, last, material in zip(rings, rings[1:], materials):
        armor_strip(mesh, bone, material, first, last)
    if caps:
        mesh.ngon(bone, materials[0], rings[0], flip=True)
        mesh.ngon(bone, materials[-1], rings[-1])


def heavy_fascia(mesh, form, body):
    sides = (36, 24, 12)[mesh.lod]
    # This hollow bezel is a separate casting seated in the rolled shell.
    seat = armor_ring((23.4, 22.3, 24.9), sides, .53)
    seam = armor_ring((27.0, 22.0, 24.1), sides, .49)
    shoulder = armor_ring((29.6, 21.1, 23.7), sides, .43)
    face = armor_ring((30.8, 19.7, 22.3), sides, .43)
    lip = armor_ring((30.8, 15.3, 15.3), sides, 1., 2.)
    bore = armor_ring((28.35, 14.0, 14.0), sides, 1., 2.)
    for first, last, material in (
        (seat, seam, form.shadow), (seam, shoulder, form.paint), (shoulder, face, form.edge),
        (face, lip, form.paint), (lip, bore, "spider_frame"),
    ):
        armor_strip(mesh, body, material, first, last)
    lens(mesh, form, body, 27.7, 13.9)
    # A removable lower latch and its fasteners interrupt the otherwise plain casting.
    latch = Transform((30.2, 0., 20.1))
    mesh.rectangle_sweep(body, ("spider_frame", form.edge, form.paint), latch,
                         ((-1.8, 6.5, 2.4, 1.), (.2, 6.2, 2.7, 1.),
                          (1.3, 5.1, 2.35, .9), (1.65, 4.4, 1.9, .8)))
    if mesh.lod == 0:
        for sign in (-1, 1):
            pin = Transform((30.81, 18.1 * sign, 14.))
            mesh.lathe(body, ("spider_frame", "spider_chrome"), pin,
                       ((-.36, .71), (.34, .79), (.48, .52)), 8, caps=True)


def heavy_cheek(mesh, form, body, sign):
    # The shoulders seat the fixed side frames and leave the live hip joints exposed.
    cheek = Transform((-2.2, sign * 25.0, -.4))
    mesh.rectangle_sweep(body, ("spider_char", form.shadow, form.edge, form.paint, form.shadow), cheek,
                         ((-22., 3.0, 9.0, 1.4), (-17., 5.1, 12.1, 2.3),
                          (-8.3, 7.3, 15.6, 3.3), (6.8, 7.5, 14.0, 2.9),
                          (17.1, 6.4, 12.3, 2.8), (23.0, 4.3, 9.6, 1.9)))
    axis = marker_frame((0., sign, 0.), (-sign, 0., 0.), (12.0, sign * 29.2, -3.2))
    mesh.lathe(body, ("spider_frame", form.shadow, form.edge, "spider_char"), axis,
               ((-2.8, 7.7), (.0, 8.0), (2.5, 7.7), (3.4, 6.4), (3.9, 4.8)),
               (20, 12, 8)[mesh.lod], caps=True)
    panel = marker_frame((0., sign, 0.), (-sign, 0., 0.), (-12., sign * 32.1, 2.5))
    vent(mesh, body, panel, 9.9, 8.7, 4)
    if mesh.lod < 2:
        for offset in (-2.9, 3.5):
            pin = local(panel, (.45, offset, -5.4))
            mesh.lathe(body, ("spider_frame", form.edge), pin,
                       ((-.75, .9), (.2, 1.0), (.4, .67)), 8, caps=True)
    battery = Transform((2.7, sign * 26.3, 18.1))
    mesh.rectangle_sweep(body, (form.shadow, "spider_frame", form.shadow), battery,
                         ((-12.3, 4.4, 2.7, 1.2), (-7.7, 7.2, 4.6, 1.9),
                          (4.1, 9.2, 4.35, 2.4), (6.0, 6.4, 3.55, 1.5)))


def heavy_crown(mesh, form, body):
    support = Transform((4.6, 0., -26.7))
    mesh.rectangle_sweep(body, ("spider_frame", form.shadow, form.paint), support,
                         ((-14.3, 6.9, 4.1, 2.), (-7.7, 9.7, 6.1, 2.3),
                          (3.9, 10.1, 5.8, 2.45), (7.8, 7.1, 4.35, 2.1)))
    crown = Transform((17.9, 0., -35.4), axis_rotation(pitch=5.))
    sectors = 6
    subdivisions = (6, 4, 2)[mesh.lod]
    side_count = sectors * subdivisions
    edge_radius, hub_radius, port_center, port_radius = 11.65, 2.55, 6.62, 2.56
    mesh.lathe(body, ("spider_frame", form.shadow, form.paint, form.edge, form.shadow), crown,
               ((-21.4, 7.6), (-17.8, 9.7), (-13., 11.9), (-3.2, 12.2),
                (-.75, 12.1), (0., edge_radius)), side_count)
    rear = [crown.at((-21.4, 7.6 * math.cos(math.tau * i / side_count),
                      7.6 * math.sin(math.tau * i / side_count))) for i in range(side_count)]
    mesh.ngon(body, "spider_frame", rear, flip=True)

    # Six scalloped sectors share the faceplate, leaving real holes through it.
    hub = []
    for sector in range(sectors):
        center = math.tau * sector / sectors
        angles = [center + (index / subdivisions - .5) * math.tau / sectors
                  for index in range(subdivisions + 1)]
        across = (2 / 3, 1 / 3)
        outer_arc = [(edge_radius, a) for a in angles]
        inner_arc = [(hub_radius, a) for a in reversed(angles)]
        boundary = outer_arc + [(hub_radius + (edge_radius - hub_radius) * t, angles[-1]) for t in across]
        boundary += inner_arc + [(hub_radius + (edge_radius - hub_radius) * t, angles[0]) for t in reversed(across)]
        hub.extend(crown.at((0., hub_radius * math.cos(a), hub_radius * math.sin(a))) for a in angles[:-1])
        port = (0., port_center * math.cos(center), port_center * math.sin(center))
        flat_face, opening, bevel, bottom = [], [], [], []
        for radius, angle in boundary:
            edge = (0., radius * math.cos(angle), radius * math.sin(angle))
            radial = unit(sub(edge, port))
            flat_face.append(crown.at(edge))
            opening.append(crown.at(add(port, scale(radial, port_radius))))
            bevel.append(crown.at(add(add(port, scale(radial, port_radius * .84)), (-.9, 0., 0.))))
            bottom.append(crown.at(add(add(port, scale(radial, port_radius * .78)), (-4., 0., 0.))))
        for first, last, material in (
            (flat_face, opening, form.edge), (opening, bevel, form.shadow), (bevel, bottom, "spider_char"),
        ):
            for index in range(len(first)):
                following = (index + 1) % len(first)
                mesh.quad(body, material, (first[index], first[following], last[following], last[index]))
        mesh.ngon(body, "spider_char", bottom)
    mesh.ngon(body, form.edge, hub)


def heavy_shell(mesh, form, body):
    rounded_hull(mesh, body,
                 ((-33.5, 16.6, 17.2), (-31.2, 20.5, 20.9), (-26.1, 24.1, 23.7),
                  (-19.8, 26.5, 25.6), (-8.6, 26.8, 26.3), (9.2, 27.0, 26.4),
                  (15.7, 26.8, 26.1), (21.1, 25.1, 25.0), (25.7, 21.5, 23.2)),
                 ("spider_char", form.shadow, form.paint, form.paint, form.paint, form.paint,
                  form.edge, form.paint))
    # Cast ribs wrap the entire capsule instead of lying flat on top of it.
    for x, width, height in ((-18., 26.55, 25.65), (13.6, 26.85, 26.25)):
        rounded_hull(mesh, body,
                     ((x - 4.1, width - 1.7, height - 1.5), (x - 2.8, width + 1.2, height + 1.5),
                      (x - 1.25, width + 2.05, height + 2.35), (x + 1.45, width + 2.05, height + 2.35),
                      (x + 2.8, width + 1.4, height + 1.65), (x + 4.1, width - 1.4, height - 1.25)),
                     (form.shadow, form.paint, form.edge, form.paint, form.shadow), caps=False)
    for sign in (-1, 1):
        heavy_cheek(mesh, form, body, sign)
    heavy_fascia(mesh, form, body)
    heavy_crown(mesh, form, body)
    collar = along_z((7.5, 0., 25.7))
    mesh.lathe(body, (form.shadow, "spider_frame", form.edge, "spider_char"), collar,
               ((-3.2, 6.7), (-.8, 9.65), (.9, 9.9), (2.4, 8.2), (3.4, 7.0)),
               (24, 16, 12)[mesh.lod], caps=True)
    aft = marker_frame((-1., 0., 0.), (0., -1., 0.), (-33.1, 0., -1.))
    mesh.rectangle_sweep(body, ("spider_char", "spider_frame", form.shadow), aft,
                         ((-1.5, 14.1, 13.3, 4.), (-.25, 14., 13.1, 3.8),
                          (1.4, 12.35, 11.5, 3.6), (2.1, 11.9, 11.1, 3.1)))
    for sign in (-1, 1):
        vent(mesh, body, local(aft, (2.2, sign * 5.7, 1.)), 8.5, 12.6, 4)


def gun_tube(mesh, bone, axis, span, radius, sleeve, deep):
    # A continuous tube gives each muzzle one machined lip and a real inner wall.
    sides = (12, 8, 6)[mesh.lod]
    inner = .64 if deep else .68
    mesh.lathe(bone, ("spider_char", "spider_frame", sleeve, "spider_frame",
                      "spider_chrome", "spider_char", "spider_char"),
               axis, ((0., radius * 1.15), (span * .12, radius * 1.15), (span * .24, radius),
                      (span - .8, radius), (span - .18, radius * 1.10), (span, radius * 1.09),
                      (span, radius * inner), (span - radius * (1.55 if deep else 1.17), radius * (inner - .05))),
               sides, caps=True)


def rotary_battery(mesh, bone, axis, form, span, radius):
    sides = (18, 12, 8)[mesh.lod]
    mesh.lathe(bone, "spider_char", axis,
               ((0., radius * .21), (span * .80, radius * .25)), sides, caps=True)
    stations = ((1.5, 1.75, 1.), (span * .43, 1.08, .87), (span - 4.2, .8, .86)) if form.heavy else (
        (1.1, 1.1, 1.), (span * .55, .73, .85))
    for x, width, ratio in stations:
        collar = radius * ratio
        mesh.lathe(bone, ("spider_frame", "spider_char", "spider_frame"),
                   local(axis, (x, 0., 0.)), ((-width, collar * .88), (-width * .55, collar),
                                              (width * .54, collar), (width, collar * .91)),
                   sides, caps=True)
    for index in range(6):
        angle = index * math.tau / 6
        ring = radius * .59
        barrel = local(axis, (0., ring * math.cos(angle), ring * math.sin(angle)))
        gun_tube(mesh, bone, barrel, span, radius * .255, "spider_frame", form.heavy)


def weapon_mesh(mesh, form, bones, bind, side):
    yaw = bones[f"turret{side}_yaw"]
    pitch = bones[f"turret{side}_pitch"]
    rotor = bones[f"weapon{side}_rotor"]
    center, rotor_axes = bind[pitch], bind[rotor]
    base_length, barrel_length, radius = form.weapon(side)
    base = along_z(add(center.p, (0., 0., -4.)))
    sides = (16, 12, 8)[mesh.lod]
    mesh.lathe(yaw, ("spider_char", "spider_frame", "spider_char", form.shadow), base,
               ((-2.5, radius * .68), (-1.4, radius * .94), (1.3, radius * .94),
                (2.2, radius * .76), (4.7, radius * .70)), sides, caps=True)
    brace = local(center, (-2.8, 0., -radius * .42))
    mesh.rectangle_sweep(yaw, (form.shadow, "spider_frame"), brace,
                         ((-radius, radius * .60, radius * .62, radius * .19),
                          (-radius * .37, radius * .84, radius * .63, radius * .20),
                          (radius * .83, radius * .71, radius * .4, radius * .16)))
    mesh.rectangle_sweep(pitch, ("spider_char", "spider_frame", form.shadow, "spider_char"), center,
                         ((-radius * .95, radius * .58, radius * .57, radius * .19),
                          (-radius * .55, radius * .93, radius * .80, radius * .24),
                          (base_length * .59, radius * .94, radius * .72, radius * .23),
                          (base_length * .77, radius * .73, radius * .53, radius * .17),
                          (base_length, radius * .62, radius * .48, radius * .13)))
    if form.heavy:
        # A separate motor casing feeds each rotary cluster.
        motor = local(center, (base_length * .32, 0., radius * .48))
        mesh.rectangle_sweep(pitch, (form.shadow, "spider_frame", "spider_char"), motor,
                             ((-base_length * .72, radius * .57, radius * .28, radius * .12),
                              (-base_length * .5, radius * .78, radius * .49, radius * .14),
                              (base_length * .12, radius * .81, radius * .51, radius * .14),
                              (base_length * .28, radius * .60, radius * .29, radius * .10)))
        neck = local(center, (base_length - 1., 0., 0.))
        mesh.lathe(pitch, ("spider_frame", form.shadow, "spider_char"), neck,
                   ((-2.6, radius * .72), (-1.5, radius * .91), (.65, radius * .91),
                    (1.4, radius * .82)), sides, caps=True)
    if mesh.lod < 2:
        for sign in (-1, 1):
            outward = scale(center.axes[1], sign)
            trunnion = marker_frame(outward, scale(center.axes[0], -sign),
                                    center.at((2., sign * radius * .87, 0.)))
            mesh.lathe(pitch, ("spider_char", "spider_frame", "spider_chrome"), trunnion,
                       ((-.5, radius * .62), (.5, radius * .67), (1.4, radius * .58),
                        (1.6, radius * .49)), (12, 8)[mesh.lod], caps=True)
    if not form.heavy and side:
        for sign in (-1, 1):
            barrel = local(rotor_axes, (0., sign * 2.05, 0.))
            gun_tube(mesh, rotor, barrel, barrel_length, 1.54, "spider_frame", False)
        bridge = local(rotor_axes, (barrel_length * .17, 0., 0.))
        mesh.box(rotor, "spider_char", bridge, (2.4, 7.4, 2.8))
        return
    rotary_battery(mesh, rotor, rotor_axes, form, barrel_length, radius)


def piston(mesh, bone, joint, span, y, z, radius):
    sides = (10, 8, 6)[mesh.lod]
    cylinder = local(joint, (span * .13, y, z))
    case = span * .37
    mesh.lathe(bone, ("spider_char", "spider_frame", "spider_char"), cylinder,
               ((0., radius * .80), (.85, radius), (case - .75, radius), (case, radius * .84)),
               sides, caps=True)
    shaft = local(joint, (span * .48, y, z))
    mesh.lathe(bone, ("spider_chrome", "spider_frame"), shaft,
               ((0., radius * .51), (span * .35, radius * .51), (span * .38, radius * .68)),
               sides, caps=True)


def web_strut(mesh, bone, joint, start, end, half_width, half_depth, material):
    p, q = joint.at(start), joint.at(end)
    forward = unit(sub(q, p))
    left = joint.axes[1]
    axis = Transform(p, (forward, left, cross(forward, left)))
    size = length(sub(q, p))
    bevel = min(half_depth, half_width) * .34 if mesh.lod == 0 else 0.
    mesh.rectangle_sweep(bone, material, axis,
                         ((0., half_width, half_depth, bevel), (size, half_width, half_depth, bevel)))


def limb_cable(mesh, bone, joint, offsets, radius):
    points = [joint.at(offset) for offset in offsets]
    for start, end in zip(points, points[1:]):
        axis = Transform(start, direction(start, end))
        mesh.lathe(bone, "spider_char", axis, ((0., radius), (length(sub(end, start)), radius)), 6)


def link_sweep(mesh, bone, material, axis, profiles):
    # Keep the hollow profiles at distance while collapsing their bevel strips.
    if mesh.lod > 0:
        profiles = tuple((x, width, depth, 0.) for x, width, depth, _ in profiles)
    mesh.rectangle_sweep(bone, material, axis, profiles)


def plate_limb(mesh, form, bone, joint, span, downstream):
    taper = .88 if downstream else 1.
    if form.heavy:
        flange = local(joint, (0., 0., 5.9 * taper))
        # The thick upper flange sits on two open truss sides instead of a solid rectangular sleeve.
        link_sweep(mesh, bone, (form.shadow, form.paint, form.edge, form.shadow), flange,
                   ((span * .08, 3.4 * taper, 1.24, .54),
                    (span * .23, 7.45 * taper, 1.83, .91),
                    (span * .64, 6.9 * taper, 1.72, .86),
                    (span * .81, 4.95 * taper, 1.38, .63),
                    (span * .94, 2.6 * taper, 1.02, .5)))
        for sign in (-1, 1):
            y = sign * 4.85 * taper
            rail = local(joint, (0., y, -3.7 * taper))
            link_sweep(mesh, bone, (form.shadow, "spider_frame", form.edge), rail,
                       ((span * .06, 1.23, .92, .30),
                        (span * .24, 1.66, 1.32, .51),
                        (span * .74, 1.46, 1.11, .42),
                        (span * .96, .83, .81, .28)))
            for start, end in ((.13, .31), (.80, .66)):
                web_strut(mesh, bone, joint, (span * start, y, 4.8 * taper),
                          (span * end, y, -3.75 * taper), 1.39 * taper, 1.16 * taper, form.shadow)
            piston(mesh, bone, joint, span, sign * 5.95 * taper, -6.25 * taper, 2.45 * taper)
            if mesh.lod == 0:
                cable_y = sign * 6.75 * taper
                limb_cable(mesh, bone, joint,
                           ((span * .11, cable_y, -1.6), (span * .24, cable_y, -2.7),
                            (span * .36, cable_y, -6.9 * taper), (span * .57, cable_y, -6.9 * taper)),
                           .58 * taper)
        if mesh.lod < 2:
            mark = local(flange, (span * .44, 0., 1.84))
            mesh.surface_mark(bone, "spider_amber", mark, span * .088, 2.3 * taper)
        return

    # Thin forked rails leave a clear gap between the leg structure and the actuators.
    for sign in (-1, 1):
        y = sign * 2.67 * taper
        beam = local(joint, (0., y, 1.35 * taper))
        link_sweep(mesh, bone, (form.shadow, form.paint, "spider_frame"), beam,
                   ((span * .06, .85, 1.02, .36),
                    (span * .24, 1.17, 1.51, .50),
                    (span * .73, 1.05, 1.27, .43),
                    (span * .96, .68, .83, .29)))
        piston(mesh, bone, joint, span, y, -2.25 * taper, 1.18 * taper)
        if mesh.lod < 2:
            web_strut(mesh, bone, joint, (span * .16, y, 1.58 * taper),
                      (span * .26, y, -2.2 * taper), .7 * taper, .63 * taper, form.shadow)
            web_strut(mesh, bone, joint, (span * .84, y, -2.2 * taper),
                      (span * .93, y, 1.45 * taper), .67 * taper, .57 * taper, "spider_frame")
    for ratio in (.19, .77):
        bridge = local(joint, (span * ratio, 0., 1.35 * taper))
        mesh.box(bone, "spider_bronze" if mesh.lod == 0 else form.shadow, bridge, (2.25, 6.0 * taper, 1.6))


def hinge(mesh, bone, where, radius, width, form):
    axis = marker_frame(where.axes[1], scale(where.axes[0], -1.), where.at((0., -width / 2, 0.)))
    sides = (16, 12, 8)[mesh.lod]
    if mesh.lod == 2:
        mesh.lathe(bone, ("spider_frame", form.shadow, "spider_frame"), axis,
                   ((-.72, radius * .77), (.64, radius), (width - .64, radius),
                    (width + .72, radius * .77)), sides, caps=True)
        return
    mesh.lathe(bone, ("spider_char", "spider_frame", "spider_char", form.shadow, "spider_frame"),
               axis, ((-.41, radius * .86), (.36, radius), (width * .21, radius),
                      (width * .79, radius * .86), (width - .32, radius), (width + .4, radius * .86)),
               sides, caps=True)
    for sign in (-1, 1):
        hub = local(axis, ((width + 1.13) if sign == 1 else -1.13, 0., 0.))
        rim = radius * (.73 if form.heavy else .64)
        if mesh.lod == 1:
            mesh.lathe(bone, "spider_chrome", hub, ((-.78, rim), (.78, rim)), 8, caps=True)
            continue
        mesh.lathe(bone, ("spider_frame", "spider_chrome", "spider_frame"), hub,
                   ((-.92, rim * .86), (-.48, rim), (.48, rim), (.92, rim * .86)),
                   12, caps=True)
        cap = local(hub, (sign * .88, 0., 0.))
        mesh.lathe(bone, "spider_char", cap,
                   ((-.55, radius * .36), (.55, radius * .36)), 6, caps=True)


def build_leg(mesh, form, bones, bind, label):
    hips, knees, ankles, toes = [bones[f"leg_{label}_{name}"] for name in ("hip", "knee", "ankle", "toe")]
    hip, knee, ankle, toe = [bind[index] for index in (hips, knees, ankles, toes)]
    radius = 6.15 if form.heavy else 3.47
    seam_span = 14.5 if form.heavy else 9.1
    hinge(mesh, hips, hip, radius * 1.24, seam_span, form)
    hinge(mesh, knees, knee, radius, seam_span * .85, form)
    ankle_axis = Transform(ankle.p, knee.axes)
    hinge(mesh, ankles, ankle_axis, radius * .76, seam_span * .64, form)
    upper = length(sub(knee.p, hip.p))
    lower = length(sub(ankle.p, knee.p))
    plate_limb(mesh, form, hips, hip, upper, False)
    plate_limb(mesh, form, knees, knee, lower, True)
    pipe(mesh, ankles, ankle.p, toe.p, radius * .51, "spider_frame")
    shoe = along_z(toe.p)
    if form.heavy:
        link_sweep(mesh, toes, ("spider_char", "spider_frame"), shoe,
                   ((-6., 9.8, 10.4, 2.85), (-4.9, 10.55, 11.2, 3.08),
                    (-3.95, 9.16, 9.7, 2.5)))
        link_sweep(mesh, toes, ("spider_char", form.shadow, form.edge), shoe,
                   ((-4.12, 7.5, 8.2, 2.55), (-2.62, 7.9, 8.8, 2.72),
                    (-.72, 6.3, 7.15, 2.0), (2.2, 4.35, 5.55, 1.68)))
        if mesh.lod < 2:
            for sign in (-1, 1):
                grip = local(toe, (.7, sign * 7.8, -3.72))
                link_sweep(mesh, toes, ("spider_frame", "spider_char"), grip,
                           ((-6.7, 1.55, .66, .36), (1.85, 1.86, .98, .41),
                            (7.15, 1.39, .71, .30)))
    else:
        link_sweep(mesh, toes, ("spider_char", "spider_frame", form.shadow), shoe,
                   ((-4., 4.4, 4.95, 1.22), (-3.14, 5.2, 5.60, 1.34),
                    (-1.52, 4.0, 4.5, 1.17), (.98, 3.1, 3.6, .87)))
        for sign in (-1, 1):
            prong = local(toe, (1.15, sign * 3.38, -2.59))
            link_sweep(mesh, toes, ("spider_char", form.shadow, "spider_bronze"), prong,
                       ((-.9, 1.36, 1.03, .42), (1.15, 1.65, 1.30, .57),
                        (4.63, 1.12, 1.22, .32), (7.3, .56, .53, .21)))


def attachments_for(form):
    attachments = [("eye", "body", (31.6 if form.heavy else 21.4, 0., 2.))]
    for side in SIDES:
        base, barrel, _ = form.weapon(side)
        y = (2.05 if side == "_l" else -2.05) if side and not form.heavy else 0.
        attachments.append((f"muzzle{side}", f"turret{side}_pitch", (base + barrel + 1.25, y, 0.)))
    for tag in form.legs:
        height = form.leg(tag)[-1][2]
        attachments.append((f"foot_{tag}", f"leg_{tag}_toe", (0., 0., -form.clearance - height)))
    return attachments


def build_mesh(form, bones, bind, lod):
    mesh = Mesh(lod)
    body = bones["body"]
    if form.heavy:
        heavy_shell(mesh, form, body)
    else:
        compact_shell(mesh, form, body)
    for side in SIDES:
        weapon_mesh(mesh, form, bones, bind, side)
    for tag in form.legs:
        build_leg(mesh, form, bones, bind, tag)
    return mesh


def write_smd(file, skeleton, frames, faces=None):
    with file.open("w", encoding="ascii", newline="\n") as out:
        out.write("version 1\nnodes\n")
        for i, (label, parent) in enumerate(skeleton):
            out.write(f'{i} "{label}" {parent}\n')
        out.write("end\nskeleton\n")
        for i, poses in enumerate(frames):
            out.write(f"time {i}\n")
            for n, ((_, parent), matrix) in enumerate(zip(skeleton, poses)):
                if parent < 0:
                    p, axes = matrix.p, matrix.axes
                else:
                    relative = transpose(poses[parent].axes)
                    p = rotate(relative, sub(matrix.p, poses[parent].p))
                    axes = compose(relative, matrix.axes)
                out.write(f"{n} " + " ".join(f"{x:.6f}" for x in (*p, *euler(axes))) + "\n")
        out.write("end\n")
        if faces is not None:
            out.write("triangles\n")
            for face in sorted(faces, key=lambda x: x.material):
                out.write(f"{face.material}.vmt\n")
                for p, n, uv in zip(face.points, face.normals, face.uv):
                    out.write(f"{face.bone} " + " ".join(f"{x:.5f}" for x in (*p, *n, *uv)) + "\n")
            out.write("end\n")


def write_qc(out, form):
    stem = "spider_" + form.id
    size = 29 if form.heavy else 21
    lines = [f'$modelname "drmd/{stem}.mdl"', '$cdmaterials "models/drmd"', '$origin 0 0 0 -90',
             f'$body "chassis" "{stem}_ref.smd"', '$surfaceprop "metal"', '$illumposition 0 0 0',
             '$hboxset "default"', f'$hbox 0 "body" {-size} {-size} {-size} {size} {size} {size}']
    for switch, level in ((28, 1), (64, 2)):
        lines.append(f'$lod {switch} {{\n replacemodel "{stem}_ref.smd" "{stem}_lod{level}.smd"\n}}')
    for name, bone, (x, y, z) in attachments_for(form):
        lines.append(f'$attachment "{name}" "{bone}" {x:g} {y:g} {z:g} rotate 0 0 0')
    for name, (_, loop) in SEQUENCES.items():
        lines.append(f'$sequence "{name}" "anims/{form.id}/{name}.smd" fps 30{" loop" if loop else ""}')
    (out / f"{stem}.qc").write_text("\n".join(lines) + "\n", encoding="ascii")


def export_form(out, form):
    stem = "spider_" + form.id
    skeleton = bones_for(form)
    bind = pose_for(form)
    bones = {name: i for i, (name, _) in enumerate(skeleton)}
    anim_out = out / "anims" / form.id
    anim_out.mkdir(parents=True, exist_ok=True)
    for clip, (intervals, _) in SEQUENCES.items():
        write_smd(anim_out / f"{clip}.smd", skeleton,
                  (pose_for(form, clip, j / intervals) for j in range(intervals + 1)))
    lods = []
    for lod, suffix in enumerate(("ref", "lod1", "lod2")):
        mesh = build_mesh(form, bones, bind, lod)
        file = f"{stem}_{suffix}.smd"
        write_smd(out / file, skeleton, (bind,), mesh.faces)
        lods.append({"input": file, "triangles": len(mesh.faces),
                     "bounds_su": point_bounds(p for f in mesh.faces for p in f.points),
                     "materials": sorted({f.material for f in mesh.faces})})
    write_qc(out, form)
    manifest = {
        "model": f"models/drmd/{stem}.mdl",
        "axes": "+X forward, +Y left, +Z away from the contact surface",
        "ground_clearance": form.clearance,
        "bones": [{"name": name, "parent": skeleton[parent][0] if parent >= 0 else None,
                   "world_origin_su": [round(value, 6) for value in bind[i].p]}
                  for i, (name, parent) in enumerate(skeleton)],
        "attachments": {name: {"bone": bone, "world_origin_su": bind[bones[bone]].at(local)}
                        for name, bone, local in attachments_for(form)},
        "contacts": {tag: {"pivots_su": form.leg(tag),
                           "upper_length_su": round(length(sub(form.leg(tag)[1], form.leg(tag)[0])), 6),
                           "lower_length_su": round(length(sub(form.leg(tag)[2], form.leg(tag)[1])), 6)}
                     for tag in form.legs},
        "sequences": {name: {"frames": n + 1, "fps": 30, "loop": loop} for name, (n, loop) in SEQUENCES.items()},
        "lods": lods,
    }
    (out / f"{stem}_manifest.json").write_text(json.dumps(manifest, indent=2) + "\n", encoding="ascii")
    print(f"{stem} · {len(skeleton)} bones, {len(SEQUENCES)} clips, LODs {[entry['triangles'] for entry in lods]}")


def steel_finish(neutral, pigment, finish, size):
    """Use the existing D6 wear maps for pits and scuffs with a restrained steel albedo."""
    tones = {"siege_plate": (216, .20), "arc_shell": (225, .23), "alloy": (220, .24),
             "turned_steel": (224, .24), "coating": (228, .19)}
    reference, response = tones[finish]
    machined = finish in ("turned_steel", "alloy")
    rgba = bytearray(len(neutral))
    turn = [math.tau * i / size for i in range(size)]
    for y, v in enumerate(turn):
        for x, u in enumerate(turn):
            i = (y * size + x) * 4
            r, g, b = neutral[i:i + 3]
            grey = (54 * r + 183 * g + 19 * b) / 256
            cloudy = 1.7 * math.sin(2 * u + v) + 1.2 * math.cos(u - 3 * v)
            grain = .9 * math.sin(29 * u + 2 * v) + .55 * math.sin(47 * u - v) if machined else 0.
            # Chips desaturate the pigment locally, preserving the original pits without rust banding.
            chip = min(1., max(0., (r - b - 15) / 35))
            tone = max(-18., min(9., (grey - reference) * response)) + cloudy + grain
            for channel, bare_steel in enumerate((118, 121, 119)):
                worn = pigment[channel] + tone + (bare_steel - pigment[channel]) * .13 * chip
                rgba[i + channel] = round(max(0., min(255., worn)))
            rgba[i + 3] = 255
    return bytes(rgba)


def optical_finish(size, pigment, tint, pupil):
    """Bake a radial coating or luminous iris into a texture aligned with lens_glass."""
    rgba = bytearray(size * size * 4)
    cyan = tint == "cyan"
    dark = (9, 28, 37) if cyan else (17, 33, 11)
    reflection = (40, 101, 126) if cyan else (73, 105, 49)
    hot = (185, 250, 255) if cyan else (222, 255, 162)
    pupil_edge = PUPIL_RADIUS / OPTIC_RADIUS
    uv = [(2 * i + 1) / size - 1 for i in range(size)]
    for y, v in enumerate(uv):
        for x, u in enumerate(uv):
            r = math.hypot(u, v)
            i = (y * size + x) * 4
            if pupil:
                fade = max(0., min(1., (pupil_edge - r) / .22))
                halo = fade * fade * (3 - 2 * fade) * (.78 + .22 * math.exp(-2.6 * r * r))
                hotspot = .83 * math.exp(-((u + .045) ** 2 + (v - .07) ** 2) / .089)
                for channel in range(3):
                    light = pigment[channel] + (hot[channel] - pigment[channel]) * hotspot
                    rgba[i + channel] = round(dark[channel] + (light - dark[channel]) * halo)
            else:
                coating = .64 + .31 * math.exp(-((r - .86) / .14) ** 2)
                glint = math.exp(-((u + .34) / .36) ** 2 - ((v - .66) / .23) ** 2)
                for channel in range(3):
                    rgba[i + channel] = round(pigment[channel] * coating + reflection[channel] * .49 * glint)
            rgba[i + 3] = 255
    return bytes(rgba)


def write_materials(material_root):
    vmt_dir = material_root / "models" / "drmd"
    vtf_dir = material_root / "drmd"
    vmt_dir.mkdir(parents=True, exist_ok=True)
    vtf_dir.mkdir(parents=True, exist_ok=True)
    finishes = {name: read_finish(name) for name in sorted({f for f, _, _ in MATERIALS.values() if f})}
    gloss = {"siege_plate": (18, .12), "arc_shell": (20, .13), "alloy": (29, .19),
             "turned_steel": (36, .23), "coating": (14, .10)}
    for name, (finish, rgb, emissive) in MATERIALS.items():
        specular = gloss.get(finish)
        if finish:
            size = 256
            color = steel_finish(finishes[finish], rgb, finish, size)
        elif name.startswith(("spider_optic_", "spider_pupil_")):
            size = 128
            color = optical_finish(size, rgb, name.rsplit("_", 1)[-1], emissive)
            if not emissive:
                specular = (33, .18)
        else:
            size = 16
            color = bytes((*rgb, 255)) * size * size
        texture = f"drmd_finish_{name}"
        (vtf_dir / f"{texture}.vtf").write_bytes(texture_vtf(color, size, rgb))
        shader = "UnlitGeneric" if emissive else "VertexLitGeneric"
        properties = [f' "$basetexture" "drmd/{texture}"', ' "$model" "1"']
        if specular:
            exponent, boost = specular
            properties.extend((' "$phong" "1"', ' "$basemapalphaphongmask" "1"',
                               f' "$phongexponent" "{exponent}"', f' "$phongboost" "{boost}"',
                               ' "$phongfresnelranges" "[0.08 0.4 0.8]"'))
        (vmt_dir / f"{name}.vmt").write_text("\n".join((shader, "{", *properties, "}", "")), encoding="ascii")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--out", type=Path, default=HERE)
    parser.add_argument("--materials", type=Path, help="Destination addon materials directory")
    args = parser.parse_args()
    for form in FORMS:
        export_form(args.out, form)
    if args.materials:
        write_materials(args.materials)
