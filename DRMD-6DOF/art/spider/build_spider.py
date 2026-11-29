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
    texture_vtf, transpose, unit, paint_finish,
)

MATERIALS = {
    "spider_olive": ("siege_plate", (75, 87, 63), False),
    "spider_olive_shadow": ("arc_shell", (45, 53, 49), False),
    "spider_olive_edge": ("alloy", (106, 115, 91), False),
    "spider_blue": ("arc_shell", (76, 119, 145), False),
    "spider_blue_edge": ("alloy", (110, 145, 162), False),
    "spider_blue_shadow": ("siege_plate", (49, 74, 88), False),
    "spider_char": ("turned_steel", (27, 30, 33), False),
    "spider_frame": ("alloy", (49, 54, 56), False),
    "spider_bronze": ("siege_plate", (108, 79, 52), False),
    "spider_chrome": ("turned_steel", (130, 143, 146), False),
    "spider_amber": ("coating", (202, 143, 44), False),
    "spider_iris_lime": (None, (140, 249, 45), True),
    "spider_iris_dim": (None, (57, 118, 26), True),
    "spider_iris_cyan": (None, (31, 218, 250), True),
    "spider_iris_teal": (None, (21, 102, 124), True),
    "spider_iris_white": (None, (226, 255, 219), True),
    "spider_indicator": (None, (221, 84, 36), True),
}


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


def lens(mesh, form, body, x, radius):
    socket_at = Transform((x, 0., 2.))
    sides = (36, 24, 16)[mesh.lod]
    bright = "spider_iris_cyan" if form.heavy else "spider_iris_lime"
    dim = "spider_iris_teal" if form.heavy else "spider_iris_dim"
    mesh.lathe(body, ("spider_char", "spider_frame", form.edge, "spider_char", dim), socket_at,
               ((-4.3, radius * 1.16), (-2.5, radius * 1.24), (2.2, radius * 1.15),
                (3.6, radius * .93), (3.2, radius * .68), (.3, radius * .61)), sides)
    mesh.lathe(body, (dim, bright, bright, "spider_iris_white"), socket_at,
               ((.14, radius * .58), (1.36, radius * .54), (2.5, radius * .44),
                (2.8, radius * .30), (2.83, radius * .17)), sides, caps=True)
    if mesh.lod != 2:
        for slot in range(8):
            a = math.tau * slot / 8
            radial = (0., math.cos(a), math.sin(a))
            tangent = (0., -math.sin(a), math.cos(a))
            at = socket_at.at(add((3.3, 0., 0.), scale(radial, radius * .99)))
            mesh.box(body, form.edge, Transform(at, ((1., 0., 0.), radial, tangent)),
                     (.92, radius * .065, radius * .18), bevel=.4)


def compact_shell(mesh, form, body):
    core = Transform(ORIGIN)
    actual = (20.4, 20.8, 21.5)
    shell_grid(mesh, body, form.shadow, core, actual, .46, math.pi, 0., math.tau,
               (12, 8, 6)[mesh.lod], (24, 16, 12)[mesh.lod])
    boundaries = (.51, .87, 1.33, 1.81, 2.25, 2.72, 3.08)
    for i, (low, high) in enumerate(zip(boundaries, boundaries[1:])):
        stride = math.tau / 8
        for j in range(8):
            a = (j + (0.5 if i % 2 else 0)) * stride
            fill = form.edge if (i, j) in ((1, 0), (2, 3), (2, 4), (1, 7)) else form.paint
            shell_grid(mesh, body, fill, core, actual, low + .039, high - .04, a + .06, a + stride - .06,
                       (3, 2, 1)[mesh.lod], (3, 2, 1)[mesh.lod], bulge=1.8)
    mesh.rectangle_sweep(body, ("spider_char", "spider_frame", form.edge), Transform((1., 0., -17.)),
                         ((-16., 9., 5., 2.), (-10., 15., 6., 3.), (10., 15., 5., 3.), (18., 10., 4., 2.)))
    for y in (-1, 1):
        front = Transform((16., y * 13.5, -11.5))
        vent(mesh, body, front, 7., 4., 3)
        mesh.box(body, form.shadow, Transform((-9., y * 19.3, -6.)), (13., 5.3, 14.), bevel=2.)
        mesh.box(body, form.edge, Transform((14., y * 15.5, 10.)), (4., 8., 3.), bevel=.7)
    lens(mesh, form, body, 18.1, 11.3)
    # Contact-side crown. Its exposed sensors remain above the eye when hanging.
    crown = Transform((.5, 0., -24.4))
    mesh.rectangle_sweep(body, ("spider_frame", "spider_char", form.edge), crown,
                         ((-10., 6., 3.4, 1.6), (-5., 8.1, 5., 2.4),
                          (6.8, 8.4, 5.2, 2.5), (8.1, 7.5, 4.1, 2.1)))
    mesh.box(body, "spider_bronze", Transform((-1., 0., -19.)), (8., 4., 7.), bevel=1.)
    for y in (-1, 1):
        for z in (-1, 1):
            sensor = local(crown, (9., y * 3.2, z * 1.8))
            socket(mesh, body, sensor, 1.64, 1.44, "spider_frame", form.edge, "spider_char")
            if z == -1:
                mesh.lathe(body, "spider_indicator", local(sensor, (-1.0, 0, 0)), ((-.2, .58), (.17, .57)), 8, caps=True)
    rear = marker_frame((-1., 0., 0.), (0., -1., 0.), (-21., 0., -1.))
    mesh.box(body, "spider_char", rear, (3.2, 18.1, 15.2), bevel=1.)
    for y in (-1, 1):
        vent(mesh, body, local(rear, (2.1, y * 5.1, 1.)), 7., 9.6, 4)


def rounded_hull(mesh, bone, profiles, materials):
    sides = (24, 16, 12)[mesh.lod]
    rings = []
    for x, y, z in profiles:
        ring = []
        for i in range(sides):
            a = math.tau * i / sides
            c, s = math.cos(a), math.sin(a)
            ring.append((x, y * math.copysign(abs(c) ** .72, c), z * math.copysign(abs(s) ** .72, s)))
        rings.append(ring)
    for low, high, shade in zip(rings, rings[1:], materials):
        for i in range(sides):
            j = (i + 1) % sides
            mesh.quad(bone, shade, (low[i], low[j], high[j], high[i]))
    mesh.ngon(bone, materials[0], rings[0], flip=True)
    mesh.ngon(bone, materials[-1], rings[-1])


def heavy_shell(mesh, form, body):
    rounded_hull(mesh, body,
                 ((-28., 21., 20.), (-24., 25.9, 24.8), (-18., 29., 26.5),
                  (13., 29.4, 26.8), (21., 27., 24.4), (27.8, 18.9, 18.5)),
                 ("spider_char", form.shadow, form.paint, form.edge, form.paint))
    roof_paint = form.paint
    for x in (-13.3, 5., 18.):
        mesh.rectangle_sweep(body, (form.shadow, roof_paint, form.edge), Transform((x, 0., 19.)),
                             ((-4., 24., 4.5, 2.5), (-3., 25.4, 7., 3.3),
                              (2.6, 24.8, 7.5, 3.3), (4., 21., 5.5, 2.5)))
    for y in (-1, 1):
        slab = Transform((-7., y * 25.1, -5.))
        mesh.rectangle_sweep(body, (form.shadow, "spider_frame", form.edge), slab,
                             ((-17., 3.4, 11., 2.), (-12.5, 5.6, 14.5, 2.8),
                              (16.2, 5.4, 12.9, 2.7), (23., 4.1, 9.2, 1.9)))
        mesh.box(body, form.paint, Transform((-6., y * 25., 5.)), (35., 11., 11.), bevel=2.)
        flank = marker_frame((0., y, 0.), (-y, 0., 0.), (-9., y * 31., 3.5))
        vent(mesh, body, flank, 19.6, 6.3, 4)
        pipe(mesh, body, (-22., y * 17.3, -22.4), (14., y * 17.3, -26.), 3.7, "spider_frame")
    lens(mesh, form, body, 27.7, 13.9)
    belt = Transform((14.6, 0., -22.6))
    mesh.rectangle_sweep(body, (form.shadow, "spider_frame", form.edge), belt,
                         ((-26., 16., 3., 2.), (-19., 22., 4.9, 2.4),
                          (2.5, 20., 5., 2.4), (8., 13.1, 4.2, 2.2)))
    crown = Transform((-.7, 0., -33.2))
    mesh.lathe(body, ("spider_frame", form.shadow, form.paint, form.edge), crown,
               ((-11., 7.9), (-7.4, 9.3), (7., 9.9), (12.4, 10.2), (14., 9.7)),
               (24, 16, 12)[mesh.lod], caps=True)
    for tooth in range(6):
        a = math.tau * tooth / 6
        face = local(crown, (15.1, 5.7 * math.cos(a), 5.7 * math.sin(a)))
        socket(mesh, body, face, 2.67, 1.5, form.shadow, "spider_frame", "spider_char")
    aft = marker_frame((-1., 0., 0.), (0., -1., 0.), (-29.1, 0., -1.))
    mesh.box(body, form.shadow, aft, (4.1, 31., 24.7), bevel=3.)
    for y in (-1, 1):
        for z in (-1, 1):
            vent(mesh, body, local(aft, (2.8, y * 8.1, z * 6.6)), 10.7, 6., 3)


def weapon_mesh(mesh, form, bones, bind, side):
    yaw = bones[f"turret{side}_yaw"]
    pitch = bones[f"turret{side}_pitch"]
    rotor = bones[f"weapon{side}_rotor"]
    center = bind[pitch]
    rotor_axes = bind[rotor]
    base_length, barrel_length, radius = form.weapon(side)
    mount_scale = 1.0 if form.heavy else .72
    base = along_z(add(center.p, (0., 0., -3.0)))
    mesh.lathe(yaw, ("spider_char", form.shadow, "spider_frame", form.edge), base,
               ((-2.1, radius * .75), (-.4, radius * 1.04), (1.9, radius * 1.04),
                (3.4, radius * .89), (4.0, radius * .74)), (16, 12, 8)[mesh.lod], caps=True)
    brace = Transform((center.p[0] - 3.3, center.p[1] * .90, center.p[2] - radius * .55))
    mesh.box(yaw, form.shadow, brace, (radius * 1.15, radius * 1.6, radius * 1.2), bevel=1.4)
    cage = local(center, (base_length * .29, 0., 0.))
    mesh.rectangle_sweep(pitch, ("spider_char", form.shadow, form.paint, form.edge), cage,
                         ((-5.7 * mount_scale, radius * .47, radius * .56, radius * .2),
                          (-3.1 * mount_scale, radius * .93, radius * .86, radius * .3),
                          (base_length * .43, radius * 1.04, radius * .78, radius * .26),
                          (base_length * .62, radius * .86, radius * .62, radius * .2),
                          (base_length * .69, radius * .66, radius * .61, radius * .19)))
    if mesh.lod != 2:
        for y in (-1, 1):
            axis = marker_frame((0., y, 0.), (-y, 0., 0.), center.at((2., y * radius * .94, 0.)))
            mesh.lathe(pitch, "spider_frame", axis, ((-1., radius * .6), (1.6, radius * .57)),
                       (12, 8, 6)[mesh.lod], caps=True)
    if not form.heavy and side:
        for y in (-1, 1):
            t = local(rotor_axes, (0., y * 2.05, 0.))
            mesh.lathe(rotor, ("spider_char", "spider_frame", "spider_chrome", "spider_char"), t,
                       ((0., 2.13), (1.3, 2.26), (4.9, 1.64), (barrel_length - 2.1, 1.33),
                        (barrel_length, 1.6)), (12, 8, 6)[mesh.lod])
            socket(mesh, rotor, local(t, (barrel_length, 0., 0.)), 1.58, 1.6,
                   "spider_frame", "spider_chrome", "spider_char")
        mesh.box(rotor, "spider_frame", local(rotor_axes, (barrel_length * .56, 0., .04)),
                 (2.1, 7.1, 3.4), bevel=.6)
        return
    ring_radius = radius * .58
    pipe(mesh, rotor, rotor_axes.p, rotor_axes.at((barrel_length * .88, 0, 0)), radius * .2, "spider_frame")
    outer = (18, 12, 8)[mesh.lod]
    for at in (1.1, barrel_length * .39, barrel_length - (5.6 if form.heavy else 4.3)):
        width = 1.65 if form.heavy else .99
        mesh.lathe(rotor, ("spider_frame", "spider_char", form.edge), local(rotor_axes, (at, 0., 0.)),
                   ((-width, radius * .90), (-width * .59, radius * 1.0),
                    (width * .55, radius), (width, radius * .84)), outer, caps=True)
    for tooth in range(6):
        angle = tooth * math.tau / 6
        p = local(rotor_axes, (0., ring_radius * math.cos(angle), ring_radius * math.sin(angle)))
        r = radius * .28
        mesh.lathe(rotor, ("spider_frame", "spider_chrome", "spider_char"), p,
                   ((0., r * .89), (2.6, r * 1.03), (barrel_length - 1.1, r * .91),
                    (barrel_length, r)), (12, 8, 6)[mesh.lod])
        socket(mesh, rotor, local(p, (barrel_length + .2, 0., 0.)), r, 2.4 if form.heavy else 1.6,
               "spider_frame", "spider_chrome", "spider_char")


def plate_limb(mesh, form, bone, joint, span, downstream):
    thickness = (5.7 if form.heavy else 2.7) * (1.0 if not downstream else .90)
    depth = (5.9 if form.heavy else 3.1) * (1.0 if not downstream else .86)
    for side in (-1, 1):
        spar = local(joint, (0., side * thickness * .71, 0.))
        mesh.rectangle_sweep(bone, ("spider_char", form.paint, form.edge, form.shadow), spar,
                             ((0., thickness * .42, depth * .65, thickness * .25),
                              (span * .15, thickness * .54, depth * .82, thickness * .25),
                              (span * .61, thickness * .47, depth * .68, thickness * .22),
                              (span * .87, thickness * .37, depth * .51, thickness * .19),
                              (span, thickness * .32, depth * .43, thickness * .16)))
        # External tapered hydraulic channels occupy each side of the void between the levers.
        cylinder_start = joint.at((span * .11, side * thickness * .83, -depth * .79))
        rod_start = joint.at((span * .50, side * thickness * .83, -depth * .79))
        rod_end = joint.at((span * .92, side * thickness * .83, -depth * .76))
        radius = (1.72 if form.heavy else 1.05) * (1.0 if not downstream else .83)
        pipe(mesh, bone, cylinder_start, rod_start, radius * 1.42, "spider_frame")
        pipe(mesh, bone, rod_start, rod_end, radius, "spider_chrome")
        if mesh.lod == 0:
            for pos in (.23, .51, .76):
                fasten = joint.at((span * pos, side * thickness * 1.27, depth * .26))
                normal = scale(joint.axes[1], side)
                hinge = marker_frame(normal, scale(joint.axes[0], -side), fasten)
                mesh.lathe(bone, ("spider_char", form.edge), hinge,
                           ((-.4, radius * .72), (.4, radius * .84), (1., radius * .67)), 6, caps=True)
    if form.heavy:
        mesh.rectangle_sweep(bone, (form.shadow, form.paint, form.edge, form.paint), local(joint, (0., 0., depth * .62)),
                             ((span * .10, 3., 1.5, .8), (span * .22, 6.75, 2.3, 1.2),
                              (span * .56, 6.3, 2.2, 1.2), (span * .79, 4.3, 1.7, .7),
                              (span * .89, 2.3, 1.2, .6)))
    elif mesh.lod == 0:
        for ratio in (.24, .68):
            strap = local(joint, (span * ratio, 0., depth * .57))
            mesh.box(bone, "spider_bronze", strap, (3., thickness * 1.8, 1.2), bevel=.38)
    if mesh.lod < 2:
        strip = local(joint, (span * .40, 0., depth * (1.04 if form.heavy else .89)))
        mesh.surface_mark(bone, "spider_amber", strip, span * .10, thickness * .52)


def hinge(mesh, bone, where, radius, width, form):
    axis = marker_frame(where.axes[1], scale(where.axes[0], -1.), where.at((0., -width / 2, 0.)))
    mesh.lathe(bone, ("spider_char", form.shadow, "spider_frame", form.edge), axis,
               ((-.47, radius * .69), (0., radius), (width - .24, radius),
                (width, radius * .85), (width + .45, radius * .68)), (16, 12, 8)[mesh.lod], caps=True)
    if mesh.lod == 0:
        for delta in (-.7, width + .6):
            disk = local(axis, (delta, 0., 0.))
            mesh.lathe(bone, "spider_chrome", disk, ((-.34, radius * .39), (.34, radius * .39)), 8, caps=True)


def build_leg(mesh, form, bones, bind, label):
    hips, knees, ankles, toes = [bones[f"leg_{label}_{name}"] for name in ("hip", "knee", "ankle", "toe")]
    hip, knee, ankle, toe = [bind[index] for index in (hips, knees, ankles, toes)]
    radius = 5.5 if form.heavy else 3.52
    seam_span = 14.5 if form.heavy else 9.1
    hinge(mesh, hips, hip, radius * 1.24, seam_span, form)
    hinge(mesh, knees, knee, radius, seam_span * .85, form)
    ankle_axis = Transform(ankle.p, knee.axes)
    hinge(mesh, ankles, ankle_axis, radius * .76, seam_span * .64, form)
    upper = length(sub(knee.p, hip.p))
    lower = length(sub(ankle.p, knee.p))
    plate_limb(mesh, form, hips, hip, upper, False)
    plate_limb(mesh, form, knees, knee, lower, True)
    pipe(mesh, ankles, ankle.p, toe.p, radius * .55, form.shadow)
    if form.heavy:
        shoe = along_z(toe.p)
        mesh.rectangle_sweep(toes, ("spider_char", "spider_frame", form.shadow, form.edge), shoe,
                             ((-6., 9.3, 10.1, 3.3), (-4., 10.3, 10.9, 3.1),
                              (-2., 9.9, 10.4, 2.8), (.1, 7.1, 8., 2.7), (2.4, 6.5, 6.9, 2.6)))
        for i in (-1, 0, 1):
            grip = local(shoe, (-3.35, 9.45 if i else -9.58, i * 4.9))
            mesh.box(toes, "spider_char", grip, (3., 2.7, 3.35), bevel=.65)
    else:
        shoe = along_z(toe.p)
        mesh.rectangle_sweep(toes, ("spider_char", "spider_frame", form.shadow), shoe,
                             ((-4., 6.3, 5.8, 1.65), (-2.9, 7.1, 6.9, 1.8),
                              (-.2, 6.0, 5.5, 1.7), (1.1, 4.8, 4.4, 1.45)))
        for y in (-1, 1):
            prong = local(toe, (6.1, y * 3.6, -2.8))
            mesh.rectangle_sweep(toes, ("spider_char", "spider_bronze"), prong,
                                 ((-2.7, 1.41, 1.17, .43), (.6, 1.22, 1.12, .41),
                                  (2.2, .75, .76, .31)))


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


def write_materials(material_root):
    vmt_dir = material_root / "models" / "drmd"
    vtf_dir = material_root / "drmd"
    vmt_dir.mkdir(parents=True, exist_ok=True)
    vtf_dir.mkdir(parents=True, exist_ok=True)
    finishes = {name: read_finish(name) for name in sorted({f for f, _, _ in MATERIALS.values() if f})}
    for name, (finish, rgb, emissive) in MATERIALS.items():
        size = 256 if finish else 16
        color = paint_finish(finishes[finish], rgb) if finish else bytes((*rgb, 255)) * size * size
        texture = f"drmd_finish_{name}"
        (vtf_dir / f"{texture}.vtf").write_bytes(texture_vtf(color, size, rgb))
        shader = "UnlitGeneric" if emissive else "VertexLitGeneric"
        (vmt_dir / f"{name}.vmt").write_text(
            f'{shader}\n{{\n "$basetexture" "drmd/{texture}"\n "$model" "1"\n}}\n', encoding="ascii")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--out", type=Path, default=HERE)
    parser.add_argument("--materials", type=Path, help="Destination addon materials directory")
    args = parser.parse_args()
    for form in FORMS:
        export_form(args.out, form)
    if args.materials:
        write_materials(args.materials)
