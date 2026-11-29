#!/usr/bin/env python3
"""Build the original Hopper V1 mesh, rigid poses and vanilla Source inputs."""
from __future__ import annotations

import argparse
from dataclasses import dataclass
import json
import math
from pathlib import Path
from struct import pack_into, unpack_from


FLOOR_Z = 0.
CENTER = (0., 0., 645.)
ORIGIN = (0., 0., 0.)
UP = (0., 0., 1.)
IDENTITY = ((1., 0., 0.), (0., 1., 0.), (0., 0., 1.))
RADIUS = (321., 328., 324.)
EMITTER = (307., 0., CENTER[2])
LEGS = (
    ("fl", +1, +1),
    ("fr", +1, -1),
    ("rl", -1, +1),
    ("rr", -1, -1),
)
MATERIALS = {
    # Granada establishes the violet/red/amber relationships. D6 finish maps supply only wear.
    "hopper_shell": ("siege_plate", (80, 23, 154), False),
    "hopper_shell_alt": ("arc_shell", (64, 17, 126), False),
    "hopper_shell_lip": ("siege_plate", (41, 17, 78), False),
    "hopper_red": ("siege_plate", (166, 24, 24), False),
    "hopper_red_lip": ("siege_plate", (104, 15, 23), False),
    "hopper_amber": ("coating", (224, 157, 23), False),
    "hopper_char": ("turned_steel", (24, 21, 28), False),
    "hopper_black_steel": ("turned_steel", (40, 37, 46), False),
    "hopper_edge": ("alloy", (89, 83, 94), False),
    "hopper_frame": ("alloy", (47, 42, 51), False),
    "hopper_steel": ("alloy", (69, 65, 76), False),
    "hopper_turned_steel": ("turned_steel", (104, 98, 113), False),
    "hopper_emitter_red": (None, (247, 23, 13), True),
    "hopper_emitter_dark": (None, (114, 10, 15), True),
    "hopper_emitter_hot": (None, (243, 119, 23), True),
    "hopper_emitter_lens": (None, (255, 231, 177), True),
}
MATERIAL_ALIASES = {
    "black_steel": "hopper_black_steel",
    "edge": "hopper_edge",
    "frame": "hopper_frame",
    "hot": "hopper_emitter_hot",
    "steel": "hopper_steel",
    "turned_steel": "hopper_turned_steel",
}
BONES = [("root", -1), ("shell", 0), ("emitter", 1)]
for label, _, _ in LEGS:
    idx = len(BONES)
    BONES.extend(((f"{label}_hip", 1), (f"{label}_knee", idx), (f"{label}_foot", idx + 1),
                  (f"{label}_cylinder", 1), (f"{label}_rod", 1)))


def add(a, b):
    return tuple(x + y for x, y in zip(a, b))


def sub(a, b):
    return tuple(x - y for x, y in zip(a, b))


def scale(a, factor):
    return tuple(x * factor for x in a)


def dot(a, b):
    return sum(x * y for x, y in zip(a, b))


def cross(a, b):
    return (a[1] * b[2] - a[2] * b[1], a[2] * b[0] - a[0] * b[2], a[0] * b[1] - a[1] * b[0])


def length(a):
    return math.sqrt(dot(a, a))


def unit(a):
    size = length(a)
    if size < 1e-8:
        raise ValueError("Degenerate axis")
    return scale(a, 1 / size)


def lerp(a, b, t):
    return add(a, scale(sub(b, a), t))


def transpose(m):
    return tuple(zip(*m))


def rotate(matrix, vector):
    return tuple(dot(row, vector) for row in transpose(matrix))


def compose(first, second):
    return tuple(rotate(first, column) for column in second)


def axis_rotation(pitch=0., roll=0., yaw=0.):
    x, y, z = map(math.radians, (roll, pitch, yaw))
    cx, cy, cz = map(math.cos, (x, y, z))
    sx, sy, sz = map(math.sin, (x, y, z))
    return ((cy * cz, cy * sz, -sy),
            (cz * sy * sx - sz * cx, sz * sy * sx + cz * cx, cy * sx),
            (cz * sy * cx + sz * sx, sz * sy * cx - cz * sx, cy * cx))


def euler(m):
    # Source SMD RadianEuler uses X then Y then Z about the parent axes.
    return (math.atan2(m[1][2], m[2][2]),
            math.atan2(-m[0][2], math.hypot(m[0][0], m[0][1])),
            math.atan2(m[0][1], m[0][0]))


def direction(a, b):
    forward = unit(sub(b, a))
    reference = UP if abs(dot(forward, UP)) < .96 else (0., 1., 0.)
    left = unit(cross(reference, forward))
    return (forward, left, cross(forward, left))


@dataclass(frozen=True)
class Transform:
    p: tuple
    axes: tuple = IDENTITY

    def at(self, offset):
        return add(self.p, rotate(self.axes, offset))


@dataclass(frozen=True)
class Motion:
    lift: float = 0.
    shove: float = 0.
    pitch: float = 0.
    roll: float = 0.
    yaw: float = 0.
    tuck: float = 0.
    foot_lift: float = 0.
    recoil: float = 0.
    twist: float = 0.


REST = Motion()
CROUCH = Motion(lift=-69, pitch=2.7, roll=-.7, shove=-19)
AIR = Motion(lift=27, pitch=-4.0, tuck=.145, foot_lift=86, twist=7)
CONTACT = Motion(lift=-6, pitch=2.0, tuck=.023, foot_lift=8, twist=1.8)
IMPACT = Motion(lift=-91, pitch=3.5, roll=1.5, shove=19)
CLIPS = {
    "ground_idle": (1.2, True, (
        (0., REST), (.25, Motion(lift=2)), (.5, REST),
        (.75, Motion(lift=-3, pitch=.4, roll=-.3)), (1., REST))),
    "ground_fire": (.367, False, (
        (0., REST), (.26, Motion(lift=-7, shove=-6, recoil=-10)),
        (.44, Motion(lift=-15, shove=-30, pitch=-1.9, recoil=-36)),
        (.64, Motion(lift=-5, shove=-12, pitch=1.6, recoil=-15)),
        (.84, Motion(lift=2, shove=3, recoil=3)), (1., REST))),
    "windup": (.333, False, (
        (0., REST), (.23, Motion(lift=-9, shove=2)),
        (.58, Motion(lift=-50, shove=-11, pitch=1.3, roll=-.5)), (1., CROUCH))),
    "takeoff": (.167, False, (
        (0., CROUCH), (.35, Motion(lift=-41, shove=-7, foot_lift=5, tuck=.016)),
        (.65, Motion(lift=5, pitch=-3, foot_lift=41, tuck=.07, twist=4)), (1., AIR))),
    "jump_loop": (1.067, True, (
        (0., AIR), (.30, Motion(lift=34, pitch=-2, roll=.7, tuck=.174, foot_lift=106, twist=12)),
        (.62, Motion(lift=29, pitch=-3, roll=-.8, tuck=.156, foot_lift=98, twist=9)), (1., AIR))),
    "land": (.233, False, (
        (0., CONTACT), (.28, Motion(lift=-24, pitch=1.6)),
        (.68, Motion(lift=-68, pitch=3, roll=1, shove=10)), (1., IMPACT))),
    "recover": (.333, False, (
        (0., IMPACT), (.25, Motion(lift=-68, pitch=2.9, shove=15)),
        (.65, Motion(lift=-15, pitch=-1.0, shove=5, roll=-.6)), (1., REST))),
    "hit": (.267, False, (
        (0., REST), (.27, Motion(lift=-16, shove=-13, roll=-2.4, yaw=2.2)),
        (.56, Motion(lift=-8, shove=-4, roll=1.5, yaw=-.8)), (1., REST))),
    "destroy": (1.1, False, (
        (0., REST), (.17, Motion(lift=-41, pitch=3, roll=3, shove=-16)),
        (.45, Motion(lift=-107, pitch=13, roll=-8, yaw=5, shove=-35)),
        (.71, Motion(lift=-138, pitch=10, roll=-5, yaw=4, shove=-38)),
        (1., Motion(lift=-147, pitch=11, roll=-7, yaw=4, shove=-42)))),
}


def interpolate(poses, t):
    for (start, a), (end, b) in zip(poses, poses[1:]):
        if t <= end + 1e-8:
            f = min(1., (t - start) / (end - start))
            f = f * f * (3 - 2 * f)
            return Motion(*(x + (y - x) * f for x, y in zip(vars(a).values(), vars(b).values())))
    return poses[-1][1]


def resting_chain(sx, sy):
    return ((sx * 143., sy * 205., 515.),
            (sx * 440., sy * 530., 272.),
            (sx * 506., sy * 646., 96.))


def solve_leg(hip, foot, knee_bias, upper_length, lower_length):
    delta = sub(foot, hip)
    span = length(delta)
    if span >= upper_length + lower_length or span <= abs(upper_length - lower_length):
        raise ValueError(f"Unreachable foot span {span:.3f} for {upper_length:.3f}/{lower_length:.3f}")
    axis = unit(delta)
    pull = unit(sub(knee_bias, scale(axis, dot(knee_bias, axis))))
    projected = (upper_length * upper_length - lower_length * lower_length + span * span) / (2 * span)
    rise = math.sqrt(max(0., upper_length * upper_length - projected * projected))
    return add(hip, add(scale(axis, projected), scale(pull, rise)))


def pose(motion):
    attitude = axis_rotation(motion.pitch, motion.roll, motion.yaw)
    shell = Transform(add(CENTER, (motion.shove, 0., motion.lift)), attitude)
    emitter = Transform(shell.at(add(sub(EMITTER, CENTER), (motion.recoil, 0., 0.))), attitude)
    result = [Transform(ORIGIN), shell, emitter]
    for label, sx, sy in LEGS:
        hip0, knee0, foot0 = resting_chain(sx, sy)
        hip = shell.at(sub(hip0, CENTER))
        foot = (foot0[0] * (1 - motion.tuck), foot0[1] * (1 - motion.tuck), foot0[2] + motion.foot_lift)
        knee = solve_leg(hip, foot, rotate(attitude, sub(knee0, hip0)),
                          length(sub(knee0, hip0)), length(sub(foot0, knee0)))
        upper = Transform(hip, direction(hip, knee))
        lower = Transform(knee, direction(knee, foot))
        sole = Transform(foot, axis_rotation(pitch=motion.twist * sx, roll=-motion.twist * sy * .38))
        # Same point and tangent on both pieces of the telescope, with rigid unscaled metal.
        pin_a = upper.at((length(sub(knee, hip)) * .62, 0., -40.))
        pin_b = lower.at((length(sub(foot, knee)) * .72, 0., -23.))
        hydraulic_axis = direction(pin_a, pin_b)
        result.extend((upper, lower, sole, Transform(pin_a, hydraulic_axis), Transform(pin_b, hydraulic_axis)))
    return result


BIND = pose(REST)


def frames():
    for name, (seconds, loop, control) in CLIPS.items():
        count = round(seconds * 30)
        yield name, loop, [pose(interpolate(control, i / count)) for i in range(count + 1)]


@dataclass(frozen=True)
class Face:
    material: str
    bone: int
    points: tuple
    normals: tuple
    uv: tuple


class Mesh:
    def __init__(self, lod):
        self.lod = lod
        self.faces = []

    def triangle(self, part, material, positions, normals=None, uv=None):
        delta = cross(sub(positions[1], positions[0]), sub(positions[2], positions[0]))
        if length(delta) < 1e-5:
            return
        normal = unit(delta)
        normals = normals or (normal,) * 3
        if uv is None and (material.startswith("hopper_emitter_") or material == "hot"):
            uv = ((0., 0.),) * 3
        if uv is None:
            axis = max(range(3), key=lambda i: abs(normal[i]))
            u, v = ((1, 2), (0, 2), (0, 1))[axis]
            uv = tuple((p[u] / 92, -p[v] / 92) for p in positions)
        self.faces.append(Face(MATERIAL_ALIASES.get(material, material), part, tuple(positions), tuple(normals), tuple(uv)))

    def quad(self, part, material, positions, normals=None, uv=None):
        for indices in ((0, 1, 2), (0, 2, 3)):
            self.triangle(part, material, [positions[i] for i in indices],
                          [normals[i] for i in indices] if normals else None,
                          [uv[i] for i in indices] if uv else None)

    def ngon(self, part, material, ring, flip=False):
        ordered = list(reversed(ring)) if flip else ring
        for i in range(1, len(ordered) - 1):
            self.triangle(part, material, (ordered[0], ordered[i], ordered[i + 1]))

    def rectangle_sweep(self, part, material, transform, profiles, caps=True):
        rings = []
        chamfered = any(p[3] > 0. for p in profiles)
        for x, width, tall, bevel in profiles:
            corners = (((width - bevel, -tall), (width, -tall + bevel),
                        (width, tall - bevel), (width - bevel, tall),
                        (-width + bevel, tall), (-width, tall - bevel),
                        (-width, -tall + bevel), (-width + bevel, -tall)) if chamfered else
                       ((width, -tall), (width, tall), (-width, tall), (-width, -tall)))
            rings.append([transform.at((x, y, z)) for y, z in corners])
        for j, (left, right) in enumerate(zip(rings, rings[1:])):
            shade = material[j] if isinstance(material, (list, tuple)) else material
            for i in range(len(left)):
                n = (i + 1) % len(left)
                self.quad(part, shade, (left[i], left[n], right[n], right[i]))
        if caps:
            self.ngon(part, material[0] if isinstance(material, (list, tuple)) else material, rings[0], flip=True)
            self.ngon(part, material[-1] if isinstance(material, (list, tuple)) else material, rings[-1])

    def box(self, part, material, transform, size, bevel=3.):
        w, h, d = (x / 2 for x in size)
        cut = min(bevel, w * .4, h * .4, d * .4)
        shoulder = min(max(cut, min(h, d) * .13), min(h, d) * .28)
        if min(size) < 19.:
            profiles = ((-w, h, d, 0.), (w, h, d, 0.))
        else:
            profiles = ((-w, h, d, shoulder), (w, h, d, shoulder))
        self.rectangle_sweep(part, material, transform, profiles)

    def panel(self, part, material, transform, width, height):
        y, z = width / 2, height / 2
        self.quad(part, material, [transform.at((0., u, v)) for u, v in ((y, -z), (y, z), (-y, z), (-y, -z))])

    def surface_mark(self, part, material, transform, length, width):
        x, y, z = transform.axes
        self.panel(part, material, Transform(transform.p, (z, x, y)), length, width)

    def lathe(self, part, material, transform, profile, sides, close=False, caps=False):
        angles = [math.tau * j / sides for j in range(sides)]
        polar = [(math.cos(a), math.sin(a)) for a in angles]
        rings = [[transform.at((x, r * c, r * s)) for c, s in polar] for x, r in profile]
        segments = list(zip(range(len(profile) - 1), range(1, len(profile))))
        if close:
            segments.append((len(profile) - 1, 0))
        for k, (i, j) in enumerate(segments):
            x0, r0 = profile[i]
            x1, r1 = profile[j]
            dx, dr = x1 - x0, r1 - r0
            if abs(dx) + abs(dr) <= 1e-6:
                continue
            shade = material[k] if isinstance(material, (list, tuple)) else material
            normals = [rotate(transform.axes, unit((-dr, dx * c, dx * s))) for c, s in polar]
            for t in range(sides):
                n = (t + 1) % sides
                self.quad(part, shade, (rings[i][t], rings[i][n], rings[j][n], rings[j][t]),
                          (normals[t], normals[n], normals[n], normals[t]))
        if caps:
            self.ngon(part, material[0] if isinstance(material, (list, tuple)) else material, rings[0], flip=True)
            self.ngon(part, material[-1] if isinstance(material, (list, tuple)) else material, rings[-1])


def surface(transform, radii, a, b, bulge=0.):
    s, c = math.sin(a), math.cos(a)
    radial = (c, s * math.cos(b), s * math.sin(b))
    point = transform.at(tuple((r + bulge) * t for r, t in zip(radii, radial)))
    normal = rotate(transform.axes, unit(tuple(t / r for r, t in zip(radii, radial))))
    return point, normal


def shell_grid(mesh, bone, material, transform, radii, a0, a1, b0, b1, count_a, count_b, bulge=0.):
    grid, uvs = [], []
    for i in range(count_a + 1):
        a = a0 + (a1 - a0) * i / count_a
        grid.append([surface(transform, radii, a, b0 + (b1 - b0) * j / count_b, bulge) for j in range(count_b + 1)])
        uvs.append([(a * radii[0] / 92, (b0 + (b1 - b0) * j / count_b) * radii[1] / 92)
                    for j in range(count_b + 1)])
    for i in range(count_a):
        for j in range(count_b):
            corners = ((i, j), (i + 1, j), (i + 1, j + 1), (i, j + 1))
            mesh.quad(bone, material, [grid[x][y][0] for x, y in corners],
                      [grid[x][y][1] for x, y in corners], [uvs[x][y] for x, y in corners])


def armor_tile(mesh, bone, material, transform, radii, a0, a1, b0, b1, cuts=3, thickness=9.):
    trim = .014
    inset = .018
    outer = (a0 + trim, a1 - trim, b0 + trim, b1 - trim)
    inner = (outer[0] + inset, outer[1] - inset, outer[2] + inset, outer[3] - inset)
    shell_grid(mesh, bone, material, transform, radii, *inner, cuts, cuts, thickness)
    if mesh.lod > 0:
        return
    for i in range(cuts):
        for side in range(4):
            def edge(bounds, t):
                alo, ahi, blo, bhi = bounds
                return ((alo, bhi - (bhi - blo) * t), (alo + (ahi - alo) * t, blo),
                        (ahi, blo + (bhi - blo) * t), (ahi - (ahi - alo) * t, bhi))[side]
            a = edge(outer, i / cuts)
            b = edge(outer, (i + 1) / cuts)
            c = edge(inner, (i + 1) / cuts)
            d = edge(inner, i / cuts)
            points = [surface(transform, radii, *p, h)[0]
                      for p, h in ((a, 0.), (b, 0.), (c, thickness), (d, thickness))]
            mesh.quad(bone, "hopper_shell_lip", points)


def polar_mount(transform, radii, a, b, bulge=0.):
    point, normal = surface(transform, radii, a, b, bulge)
    hoop = rotate(transform.axes, (0., -math.sin(b), math.cos(b)))
    side = unit(cross(hoop, normal))
    return Transform(point, (normal, side, cross(normal, side)))


def spindle(mesh, bone, point_a, point_b, radius, materials=("frame", "turned_steel")):
    axis = Transform(point_a, direction(point_a, point_b))
    span = length(sub(point_b, point_a))
    rim = min(radius * .19, span * .2)
    mesh.lathe(bone, (materials[0], materials[1], materials[0]), axis,
               ((0., radius - rim), (rim, radius), (span - rim, radius), (span, radius - rim)),
               ((12, 8, 6) if radius >= 30. else (8, 4, 4))[mesh.lod], caps=True)


def vent(mesh, bone, transform, width, height, louvers=4):
    mesh.box(bone, "hopper_char", transform, (8., width, height), bevel=2.)
    count = min(louvers, (5, 3, 1)[mesh.lod])
    for i in range(count):
        p = transform.at((5.25, 0., height * (.8 * (i + .5) / count - .4)))
        mesh.panel(bone, "hopper_emitter_red" if i in (0, count - 1) else "hopper_emitter_dark",
                   Transform(p, transform.axes), width * .78, height * .42 / count)


def add_body(mesh):
    core = Transform(CENTER)
    a_cut = .68
    shell_grid(mesh, 1, "hopper_char", core, RADIUS, a_cut, math.pi, 0., math.tau,
               (16, 8, 4)[mesh.lod], (40, 20, 10)[mesh.lod], bulge=-3.)
    rings = (.68, .92, 1.17, 1.44, 1.71, 2., 2.29, 2.56, 2.81, math.pi - .034)
    for band, (low, high) in enumerate(zip(rings, rings[1:])):
        segments = 12 if band < len(rings) - 3 else 10
        sector = math.tau / segments
        # Align the four front breaks with the horizontal and vertical cross arms.
        phase = 0. if band <= 1 else sector * (0.5 if band % 2 else 0.)
        for section in range(segments):
            b0 = phase + section * sector
            shade = "hopper_shell_alt" if (section + 3 * band) % 7 in (0, 1) else "hopper_shell"
            thickness = (9., 13., 10., 9.)[(3 * band + section) % 4]
            armor_tile(mesh, 1, shade, core, RADIUS, low, high, b0, b0 + sector,
                       cuts=(2, 1, 1)[mesh.lod], thickness=thickness)
            if mesh.lod == 0 and band < 7 and section % 3 == 0:
                for k in (.19, .83):
                    mount = polar_mount(core, RADIUS, low + (high - low) * .30, b0 + sector * k, thickness + .5)
                    mesh.lathe(1, "black_steel", mount, ((0., 4.3), (2., 3.3)), 6, caps=True)
                    if (section + band) % 3 == 0:
                        mark = Transform(mount.at((1., 0., 11.)), mount.axes)
                        mesh.box(1, "hopper_amber", mark, (1.5, 11., 2.2), bevel=.25)

    aft = ( (-1., 0., 0.), (0., -1., 0.), UP )
    for z, width, height in ((655., 255., 81.), (763., 107., 112.), (500., 162., 89.)):
        carrier = Transform((-323., 0., z), aft)
        mesh.box(1, "frame", carrier, (68., width, height), bevel=8.)
        mesh.box(1, "steel", Transform(carrier.at((35., 0., 0.)), aft), (11., width * .79, height * .61), bevel=3.)
        for sy in (-1, 1):
            vent(mesh, 1, Transform(carrier.at((39., sy * width * .29, 0.)), aft), width * .21, height * .44)
    for sy in (-1, 1):
        mesh.box(1, "hopper_shell_lip", Transform((-280., sy * 161., 687.), aft), (40., 45., 195.), bevel=7.)
        vent(mesh, 1, Transform((-296., sy * 162., 655.), aft), 43., 58.)
        lamp = Transform((194., sy * 276., 648.), direction((194., sy * 276., 648.), (304., sy * 355., 648.)))
        mesh.box(1, "hopper_char", lamp, (28., 67., 58.), bevel=5.)
        vent(mesh, 1, Transform(lamp.at((14.5, 0., 0.)), lamp.axes), 37., 47.)

    # Lower assembly, visible in flight and from below.
    belly = Transform((-31., 0., 330.))
    mesh.rectangle_sweep(1, ("hopper_char", "frame", "black_steel"), belly,
                         ((-176., 71., 44., 18.), (-139., 139., 56., 24.),
                          (86., 138., 57., 26.), (147., 84., 45., 17.)))
    for sy in (-1, 1):
        mesh.box(1, "hopper_shell_lip", Transform((0., sy * 116., 363.)), (279., 49., 65.), bevel=8.)
        vent(mesh, 1, Transform((118., sy * 65., 311.)), 100., 27.)
        spindle(mesh, 1, (-135., sy * 99., 293.), (65., sy * 99., 291.), 12.)
    lathe_axis = ( (0., 0., -1.), (1., 0., 0.), (0., -1., 0.) )
    mesh.lathe(1, ("frame", "hopper_char", "steel"), Transform((-23., 0., 324.), lathe_axis),
               ((0., 81.), (38., 81.), (70., 56.), (73., 49.)), (20, 14, 10)[mesh.lod], caps=True)
    mesh.lathe(1, "hopper_emitter_dark", Transform((-23., 0., 324.), lathe_axis),
               ((74., 40.), (76., 38.)), (20, 14, 10)[mesh.lod], caps=True)

    for sy in (-1, 1):
        for x, z in ((-127., 923.), (38., 960.), (124., 924.)):
            transform = Transform((x, sy * (74 if x == 38. else 112.), z), axis_rotation(pitch=15 if x > 0 else -15))
            mesh.box(1, "hopper_char", transform, (63., 56., 35.), bevel=6.)
            mesh.box(1, "hopper_shell_lip", Transform(transform.at((0., 0., 17.)), transform.axes),
                     (61., 50., 14.), bevel=4.)
            if x > 0:
                vent(mesh, 1, Transform(transform.at((32., 0., 0.)), transform.axes), 37., 25., 3)
    for y, z in ((0., 1059.), (-39., 1036.), (40., 1044.)):
        base = (-58., y, 963.)
        spindle(mesh, 1, base, (-58., y, 990.), 11.)
        spindle(mesh, 1, (-58., y, 990.), (-58., y, z), 2.8 if not y else 2.3)
        if mesh.lod == 0:
            mesh.box(1, "hopper_amber", Transform((-58., y, z - 9)), (5.6, 5.6, 7.), bevel=.6)


def add_emitter(mesh):
    transform = BIND[2]
    sides = (48, 24, 12)[mesh.lod]
    profile = ((-38., 211.), (-25., 222.), (-12., 221.), (5., 210.), (15., 200.),
               (12., 191.), (5., 188.), (-13., 200.))
    mesh.lathe(2, ("frame", "hopper_shell_lip", "frame", "hopper_char", "edge", "hopper_char", "black_steel",
                   "hopper_char"), transform, profile, sides, close=True)
    mesh.lathe(2, "hopper_emitter_dark", transform, ((-14., 193.), (3., 190.)), sides, caps=True)
    bands = 21
    for i in range(0, bands, (1, 2, 4)[mesh.lod]):
        width = (182. - 32.) / bands
        r = 32. + i * width
        dx = 7.8 + 6.5 * (r / 190.) ** 2
        # The visible ridges descend into a machined pocket instead of a painted stripe.
        top = r + width * (.74 if i % 4 == 0 else .52)
        arc = ((dx - 2., top + 1.1), (dx + 1.4, top), (dx + 1.4, r + 1.1)) if i % 4 == 0 else (
            (dx + 1.4, top), (dx + 1.4, r + 1.1))
        materials = ("hopper_emitter_dark", "hopper_emitter_red") if len(arc) > 2 else "hopper_emitter_red"
        mesh.lathe(2, materials, transform, arc, (40, 20, 10)[mesh.lod])

    for i in range(0, 16, (1, 2, 4)[mesh.lod]):
        a = math.tau * i / 16
        tangent = (0., -math.sin(a), math.cos(a))
        radial = (0., math.cos(a), math.sin(a))
        p = transform.at((7., radial[1] * 205, radial[2] * 205))
        mesh.box(2, "hopper_shell_lip", Transform(p, ((1., 0., 0.), radial, tangent)),
                 (36., 24., 22.), bevel=4.)
        if mesh.lod == 0:
            mesh.lathe(2, "edge", Transform(add(p, (19., 0., 0.))), ((0., 4.6), (2.7, 4.)), 6, caps=True)

    for theta in (0., math.pi * .5, math.pi, math.pi * 1.5):
        radial = (0., math.cos(theta), math.sin(theta))
        tangent = (0., -math.sin(theta), math.cos(theta))
        p = transform.at((26., radial[1] * 99, radial[2] * 99))
        arm = Transform(p, ((1., 0., 0.), radial, tangent))
        mesh.rectangle_sweep(2, ("black_steel", "hopper_char", "hopper_char"), arm,
                             ((-13., 82., 27., 7.), (-8., 84., 33., 9.),
                              (6., 84., 33., 9.), (11., 80., 29., 7.)))
    mesh.lathe(2, ("hopper_char", "hot", "hopper_emitter_dark"), transform,
               ((19., 43.), (31., 41.), (39., 34.), (40., 27.)), sides // 2)
    mesh.lathe(2, ("hot", "hopper_emitter_lens", "hopper_emitter_lens"), transform,
               ((40., 26.), (47., 24.), (53., 17.), (57., 3.)), sides // 2, caps=True)


def add_pods(mesh):
    # Both six-cell units are visually present, without wiring a secondary attack.
    for sy in (-1, 1):
        y = sy * 379.
        mount = Transform((28., sy * 319., 781.))
        mesh.rectangle_sweep(1, ("hopper_char", "black_steel", "steel"), mount,
                             ((-111., 41., 43., 16.), (-58., 64., 74., 15.),
                              (68., 64., 76., 16.), (115., 38., 52., 12.)))
        case = Transform((86., y, 808.))
        mesh.rectangle_sweep(1, ("frame", "black_steel", "steel"), case,
                             ((-100., 91., 60., 18.), (-68., 111., 71., 20.),
                              (40., 113., 70., 18.), (67., 103., 61., 15.)))
        for x in (-57., -13., 32.):
            mesh.rectangle_sweep(1, "frame", Transform(case.at((x, 0., 0.))),
                                 ((-5., 115., 70., 16.), (5., 115., 70., 16.)), caps=False)
        mesh.box(1, "hopper_char", Transform(case.at((69., 0., 0.))), (14., 201., 119.), bevel=4.)
        for j in (-1, 0, 1):
            for row in (-1, 1):
                p = case.at((75., j * 64., row * 31.))
                profile = ((-3., 28.), (14., 28.), (21., 24.), (22., 20.), (17., 17.), (2., 17.))
                # Six thick ceramic funnels keep recessed dark bores at every LOD.
                mesh.lathe(1, ("black_steel", "edge", "hopper_red", "hopper_red_lip", "hopper_char", "hopper_char"),
                           Transform(p), profile, (12, 6, 6)[mesh.lod], close=True)
                mesh.lathe(1, "hopper_char", Transform(p), ((0., 16.8), (1., 16.8)),
                           (12, 6, 6)[mesh.lod], caps=True)
        # Sight housing, mechanical support and cabled plug under each cassette.
        upright = Transform(case.at((-30., sy * 48., 79.)))
        mesh.box(1, "black_steel", upright, (69., 60., 53.), bevel=6.)
        mesh.box(1, "frame", Transform(upright.at((27., 0., 0.))), (22., 53., 45.), bevel=4.)
        mesh.box(1, "hopper_char", Transform(upright.at((40., 0., 0.))), (5., 38., 32.), bevel=2.)
        if mesh.lod == 0:
            mesh.box(1, "hopper_amber", Transform(upright.at((43., 0., -4.))), (1.5, 15., 3.), bevel=.5)
        spindle(mesh, 1, (42., sy * 293., 704.), (42., sy * 450., 702.), 17.)
        mesh.box(1, "frame", Transform((43., sy * 441., 699.)), (59., 35., 48.), bevel=5.)
        vent(mesh, 1, Transform((73., sy * 440., 699.)), 22., 26., 3)
        vent(mesh, 1, Transform((-23., y, 808.), ((-1., 0., 0.), (0., -1., 0.), UP)), 73., 36., 4)


def add_leg(mesh, part, sx, sy):
    shoulder, shin, foot, barrel, rod = BIND[part:part + 5]
    upper = length(sub(shin.p, shoulder.p))
    lower = length(sub(foot.p, shin.p))
    bottom = ((shoulder.p[0] * .85), shoulder.p[1] * .83, shoulder.p[2] + 7.)
    spindle(mesh, 1, bottom, shoulder.at((52., 0., 0.)), 63., ("frame", "black_steel"))
    mesh.rectangle_sweep(part, ("frame", "black_steel", "black_steel", "frame"), shoulder,
                         ((-16., 28., 31., 9.), (upper * .10, 56., 52., 15.),
                          (upper * .23, 55., 54., 15.), (upper * .84, 50., 43., 14.),
                          (upper * .98, 32., 25., 9.)))
    for side in (-1, 1):
        spindle(mesh, part, shoulder.at((upper * .06, side * 43, 30.)),
                shoulder.at((upper * .9, side * 43, 31.)), 13., ("black_steel", "turned_steel"))
        if mesh.lod == 0:
            spindle(mesh, part, shoulder.at((upper * .13, side * 55, -21.)),
                    shoulder.at((upper * .82, side * 53, -21.)), 11., ("frame", "steel"))
        mesh.box(part, "hopper_red", Transform(shoulder.at((upper * .49, side * 36, 44.)), shoulder.axes),
                 (upper * .67, 45., 33.), bevel=8.)
        red_tiles = 6
        span = upper * .50 / red_tiles
        for tile in range(0, red_tiles, (1, 2, 3)[mesh.lod]):
            p = shoulder.at((upper * .20 + (tile + .5) * span, side * 36., 60.))
            transform = Transform(p, shoulder.axes)
            mesh.box(part, "hopper_red_lip" if tile % 3 == 0 else "hopper_red",
                     transform, (span - 4.5, 40., 15.), bevel=4.4)
            if mesh.lod == 0 and tile % 2 == 0:
                mesh.surface_mark(part, "black_steel", Transform(transform.at((-.28 * span, side * 13, 7.6)), shoulder.axes),
                                  5., 5.)
        guard = Transform(shoulder.at((upper * .78, side * 34., 52.)), shoulder.axes)
        mesh.box(part, "hopper_char", guard, (upper * .203, 45., 18.), bevel=5.)
        for offset in (-.072, .003, .073):
            stripe = Transform(guard.at((upper * offset, 0., 9.25)), shoulder.axes)
            mesh.surface_mark(part, "hopper_amber", stripe, upper * .038, 43.)

    # Hinge cylinders run across the two independent articulated red links.
    for bone, transform, radius, span in ((part, shoulder, 47., 54.), (part + 1, shin, 37., 39.)):
        spindle(mesh, bone, transform.at((0., -span, 0.)), transform.at((0., span, 0.)),
                radius, ("hopper_char", "black_steel"))
        for side in (-1, 1):
            spindle(mesh, bone, transform.at((0., side * span, 0.)), transform.at((0., side * (span + 10), 0.)),
                    radius * .64, ("frame", "edge"))
    mesh.rectangle_sweep(part + 1, ("black_steel", "hopper_red_lip", "black_steel"), shin,
                         ((-11., 28., 21., 8.), (lower * .16, 39., 32., 9.),
                          (lower * .64, 34., 32., 10.), (lower * .98, 21., 24., 8.)))
    for side in (-1, 1):
        reinforcement = Transform(shin.at((lower * .38, side * 31., 22.)), shin.axes)
        mesh.box(part + 1, "hopper_red", reinforcement, (lower * .54, 24., 22.), bevel=5.)
    mesh.lathe(part + 3, ("black_steel", "frame", "black_steel", "edge"), barrel,
               ((-6., 13.), (7., 21.), (33., 20.), (174., 16.), (190., 13.)),
               (12, 6, 6)[mesh.lod], caps=True)
    mesh.lathe(part + 4, ("turned_steel", "frame", "black_steel"), rod,
               ((-174., 10.), (-29., 10.), (-17., 15.), (3., 15.)), (12, 6, 6)[mesh.lod], caps=True)
    spindle(mesh, part + 4, rod.at((0., -17., 0.)), rod.at((0., 17., 0.)), 15.)
    spindle(mesh, part + 3, barrel.at((0., -23., 0.)), barrel.at((0., 23., 0.)), 19.)
    add_foot(mesh, part + 2, foot, sx, sy)


def add_foot(mesh, part, foot, sx, sy):
    radial = unit((sx * .57, sy * .82, 0.))
    tangent = cross(UP, radial)
    axes = (radial, tangent, UP)
    sphere = Transform(foot.at((0., 0., 55.)), axes)
    radii = (117., 139., 112.)
    shell_grid(mesh, part, "hopper_char", sphere, radii, 0., math.pi, 0., math.tau, (10, 5, 5)[mesh.lod],
               (24, 12, 8)[mesh.lod], bulge=-4.)
    rings = (.60, 1.02, 1.50, 2.00, 2.47, math.pi - .04)
    sectors = 8
    for i, (low, high) in enumerate(zip(rings, rings[1:])):
        for j in range(sectors):
            gap = math.tau / sectors
            shade = "hopper_shell_alt" if (i + j) % 5 == 0 else "hopper_shell"
            a = gap * (j + .5 * (i % 2))
            armor_tile(mesh, part, shade, sphere, radii, low, high, a, a + gap,
                       cuts=(2, 1, 1)[mesh.lod], thickness=6.5)
            if mesh.lod == 0 and i == 0 and j % 2 == 0:
                mount = polar_mount(sphere, radii, low + .23, a + gap * .3, 7.)
                mesh.lathe(part, "edge", mount, ((0., 4.), (2., 3.1)), 6, caps=True)

    floor_transform = Transform(foot.at((0., 0., -96.)), (UP, radial, tangent))
    mesh.rectangle_sweep(part, ("hopper_char", "black_steel", "frame", "black_steel"), floor_transform,
                         ((FLOOR_Z, 122., 114., 33.), (10., 132., 126., 27.), (34., 119., 115., 27.),
                          (46., 101., 94., 26.), (55., 92., 82., 23.)))
    slots = 12
    for i in range(0, slots, (1, 2, 4)[mesh.lod]):
        theta = math.tau * i / slots
        outward = add(scale(radial, math.cos(theta)), scale(tangent, math.sin(theta)))
        edge_axis = cross(UP, outward)
        point = add(foot.p, add(scale(outward, 117.), (0., 0., -79.)))
        boot = Transform(point, (edge_axis, scale(outward, -1), UP))
        mesh.box(part, "frame" if i % 2 else "black_steel", boot, (37., 34., 28.), bevel=5.)
        if mesh.lod == 0 and i % 3 == 1:
            mesh.box(part, "hopper_amber", Transform(boot.at((0., -18., 2.)), boot.axes),
                     (20., 2., 4.), bevel=.5)

    nose_base = add(sphere.p, add(scale(radial, 66.), (0., 0., -19.)))
    nose_tip = add(nose_base, add(scale(radial, 78.), (0., 0., -83.)))
    nose = Transform(nose_base, direction(nose_base, nose_tip))
    sides = (24, 12, 8)[mesh.lod]
    mesh.lathe(part, ("hopper_shell_lip", "black_steel", "frame", "hopper_char"), nose,
               ((-19., 75.), (-3., 82.), (24., 77.), (29., 66.), (31., 59.)), sides)
    mesh.lathe(part, ("hopper_red_lip", "hopper_red", "hopper_red", "hopper_red_lip", "black_steel"), nose,
               ((12., 62.), (34., 59.), (71., 45.), (99., 32.), (112., 26.), (119., 23.)), sides, caps=True)
    if mesh.lod == 0:
        for where, radius in ((51., 53.), (81., 40.)):
            mesh.lathe(part, "hopper_red_lip", nose, ((where - 2., radius + 1.4), (where + 2., radius)),
                       sides, caps=False)

    stack = Transform(add(sphere.p, (0., 0., 78.)), (UP, radial, tangent))
    mesh.lathe(part, ("hopper_char", "turned_steel", "hopper_red_lip", "hopper_red", "hopper_red", "hopper_red_lip"), stack,
               ((-2., 51.), (10., 50.), (16., 42.), (23., 43.), (66., 35.), (95., 29.), (101., 23.)),
               sides, caps=True)
    for side in (-1, 1):
        shaft = scale(tangent, side)
        start = add(sphere.p, add(scale(shaft, 91.), (0., 0., -18.)))
        sidepod = Transform(start, direction(start, add(start, shaft)))
        mesh.lathe(part, ("hopper_shell_lip", "black_steel", "hopper_red", "hopper_red_lip"), sidepod,
                   ((-7., 36.), (8., 36.), (13., 29.), (51., 23.), (61., 18.)),
                   (16, 8, 8)[mesh.lod], caps=True)


def build_mesh(lod):
    mesh = Mesh(lod)
    add_body(mesh)
    add_emitter(mesh)
    add_pods(mesh)
    for i, (_, sx, sy) in enumerate(LEGS):
        add_leg(mesh, 3 + i * 5, sx, sy)
    return mesh


def write_smd(path, animation, faces=None):
    with path.open("w", encoding="ascii", newline="\n") as stream:
        stream.write("version 1\nnodes\n")
        for i, (name, parent) in enumerate(BONES):
            stream.write(f'{i} "{name}" {parent}\n')
        stream.write("end\nskeleton\n")
        for frame, transforms in enumerate(animation):
            stream.write(f"time {frame}\n")
            for i, ((_, parent), current) in enumerate(zip(BONES, transforms)):
                if parent >= 0:
                    relative = transpose(transforms[parent].axes)
                    p = rotate(relative, sub(current.p, transforms[parent].p))
                    axes = compose(relative, current.axes)
                else:
                    p, axes = current.p, current.axes
                stream.write(f"{i} " + " ".join(f"{x:.6f}" for x in (*p, *euler(axes))) + "\n")
        stream.write("end\n")
        if faces is not None:
            stream.write("triangles\n")
            for face in sorted(faces, key=lambda f: f.material):
                stream.write(f"{face.material}.vmt\n")
                for p, n, uv in zip(face.points, face.normals, face.uv):
                    stream.write(f'{face.bone} ' + ' '.join(f'{x:.5f}' for x in (*p, *n, *uv)) + "\n")
            stream.write("end\n")


ATTACHMENTS = [
    ("muzzle", "emitter", (64., 0., 0.)),
    ("emitter", "emitter", (58., 0., 0.)),
    ("pod_l", "shell", (187., 379., 164.)),
    ("pod_r", "shell", (187., -379., 164.)),
]
ATTACHMENTS.extend((f"landing_{label}", f"{label}_foot", (0., 0., -96.)) for label, _, _ in LEGS)


def write_qc(path):
    lines = [
        '$modelname "drmd/hopper_v1.mdl"',
        '$cdmaterials "models/drmd"',
        '$origin 0 0 0 -90',
        '$body "hopper" "hopper_v1_ref.smd"',
        '$surfaceprop "metal"',
        '$illumposition 0 0 564',
        '$hboxset "default"',
        '$hbox 0 "shell" -263 -268 -257 263 268 257',
        '$lod 88 {\n replacemodel "hopper_v1_ref.smd" "hopper_v1_lod1.smd"\n}',
        '$lod 178 {\n replacemodel "hopper_v1_ref.smd" "hopper_v1_lod2.smd"\n}',
    ]
    lines.extend(f'$attachment "{name}" "{bone}" {p[0]:g} {p[1]:g} {p[2]:g} rotate 0 0 0'
                 for name, bone, p in ATTACHMENTS)
    lines.extend(f'$sequence "{name}" "anims/{name}.smd" fps 30{" loop" if loop else ""}'
                 for name, (_, loop, _) in CLIPS.items())
    path.write_text("\n".join(lines) + "\n", encoding="ascii")


TEXTURE_SIZE = 256
FINISHES = Path(__file__).resolve().parents[2] / "descent_scanner" / "materials" / "drmd"


def half_mip(pixels, size):
    """Downsample one square RGBA8888 mip without introducing a neutral alternate color."""
    step = size * 4
    mip = bytearray(size * size)
    dst = 0
    for y in range(0, size, 2):
        row = y * step
        for x in range(0, step, 8):
            i = row + x
            for channel in range(4):
                j = i + channel
                mip[dst] = (pixels[j] + pixels[j + 4] + pixels[j + step] + pixels[j + step + 4] + 2) // 4
                dst += 1
    return bytes(mip)


def read_finish(finish):
    path = FINISHES / f"drmd_finish_{finish}.vtf"
    raw = path.read_bytes()
    signature, major, minor, header, size, height, _, frames, _ = unpack_from("<4sIIIHHIHH", raw)
    encoding, _, _, thumb_w, thumb_h, depth = unpack_from("<IBIBBH", raw, 52)
    if (signature, major, minor, size, frames, encoding, thumb_w, thumb_h, depth) != (
        b"VTF\0", 7, 2, height, 1, 0, 0, 0, 1,
    ) or size not in (TEXTURE_SIZE, TEXTURE_SIZE * 2) or len(raw) < header + size * size * 4:
        raise ValueError(f"Invalid D6 finish {path.name}")
    pixels = raw[-size * size * 4:]
    return half_mip(pixels, size) if size != TEXTURE_SIZE else pixels


def paint_finish(neutral, pigment):
    """Borrow D6 scratches and pits, while the pigments live in the actual albedo."""
    rgba = bytearray(len(neutral))
    for i in range(0, len(neutral), 4):
        r, g, b = neutral[i:i + 3]
        luma = (r * 54 + g * 183 + b * 19) / 256
        contrast = max(.62, min(1.09, .98 + (luma - 210) / 255))
        wear = min(.17, max(0., (r - b - 16) / 240))
        for c, chip in enumerate((92, 61, 51)):
            rgba[i + c] = round(pigment[c] * contrast * (1 - wear) + chip * wear)
        rgba[i + 3] = 255
    return bytes(rgba)


def texture_vtf(rgba, size, rgb):
    """The existing D6 runtime format, VTF 7.2 RGBA8888, with one full mip chain."""
    levels = size.bit_length()
    header = bytearray(80)
    pack_into("<4sIIIHHIHH", header, 0, b"VTF\0", 7, 2, len(header), size, size, 0, 1, 0)
    pack_into("<3f", header, 32, *(x / 255 for x in rgb))
    pack_into("<fIBIBBH", header, 48, 1., 0, levels, 0xffffffff, 0, 0, 1)
    mips = [rgba]
    while size > 1:
        mips.append(half_mip(mips[-1], size))
        size //= 2
    return bytes(header) + b"".join(reversed(mips))


def write_materials(path, textures):
    path.mkdir(parents=True, exist_ok=True)
    textures.mkdir(parents=True, exist_ok=True)
    finishes = {finish: read_finish(finish) for finish in sorted({f for f, _, _ in MATERIALS.values() if f})}
    for name, (finish, rgb, emissive) in MATERIALS.items():
        base = f"drmd_finish_{name}"
        size = TEXTURE_SIZE if finish else 16
        rgba = paint_finish(finishes[finish], rgb) if finish else bytes((*rgb, 255)) * (size * size)
        (textures / f"{base}.vtf").write_bytes(texture_vtf(rgba, size, rgb))
        shader = "UnlitGeneric" if emissive else "VertexLitGeneric"
        (path / f"{name}.vmt").write_text(
            f'{shader}\n{{\n "$basetexture" "drmd/{base}"\n "$model" "1"\n}}\n', encoding="ascii")


def point_bounds(points):
    columns = list(zip(*points))
    return {"min": [round(min(column), 3) for column in columns],
            "max": [round(max(column), 3) for column in columns]}


def build(out, material_dir, texture_dir):
    out.mkdir(parents=True, exist_ok=True)
    (out / "anims").mkdir(exist_ok=True)
    if material_dir is not None:
        write_materials(material_dir, texture_dir)
    animation = list(frames())
    for name, _, poses in animation:
        write_smd(out / "anims" / f"{name}.smd", poses)

    lod_info = []
    for lod, suffix in enumerate(("ref", "lod1", "lod2")):
        mesh = build_mesh(lod)
        file = f"hopper_v1_{suffix}.smd"
        write_smd(out / file, (BIND,), mesh.faces)
        lod_info.append({"input": file, "triangles": len(mesh.faces),
                         "materials": sorted({f.material for f in mesh.faces}),
                         "bounds_su": point_bounds(p for f in mesh.faces for p in f.points)})
    write_qc(out / "hopper_v1.qc")
    bind = dict(zip((name for name, _ in BONES), BIND))
    manifest = {
        "model": "models/drmd/hopper_v1.mdl", "coordinates": "+X forward, +Y left, +Z up, origin at ground",
        "bones": [{"name": name, "parent": BONES[parent][0] if parent >= 0 else None}
                  for name, parent in BONES],
        "attachment_bind_su": {name: bind[bone].at(offset) for name, bone, offset in ATTACHMENTS},
        "shell_center_bind_su": CENTER,
        "lods": lod_info,
        "sequences": {name: {"frames": len(poses), "fps": 30,
                             "seconds_between_endpoints": round((len(poses) - 1) / 30, 4), "loop": loop}
                      for name, loop, poses in animation},
    }
    (out / "hopper_v1_manifest.json").write_text(json.dumps(manifest, indent=2) + "\n", encoding="ascii")
    print(json.dumps({"lods": lod_info, "bone_count": len(BONES), "clip_count": len(animation)}, indent=2))


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--out", type=Path, default=Path(__file__).parent)
    parser.add_argument("--material-dir", type=Path, help="Write Hopper VMTs to this directory")
    parser.add_argument("--texture-dir", type=Path, help="Write Hopper VTFs here instead of inferring the addon path")
    args = parser.parse_args()
    if args.material_dir and not args.texture_dir:
        if args.material_dir.name != "drmd" or args.material_dir.parent.name != "models":
            parser.error("Use --texture-dir when --material-dir does not end in models/drmd")
        args.texture_dir = args.material_dir.parent.parent / "drmd"
    if args.texture_dir and not args.material_dir:
        parser.error("--texture-dir also requires --material-dir")
    build(args.out, args.material_dir, args.texture_dir)
