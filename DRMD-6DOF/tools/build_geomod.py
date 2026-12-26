"""Rebuild the GeoMod deck, reusing only the compiled Relay Vault static shell."""

from pathlib import Path
import struct

ART = Path(__file__).resolve().parents[1] / "descent_scanner"


def vec(v):
    return " ".join(map(str, v))


def build_map():
    data = bytearray((ART / "maps/d6_relay_vault.bsp").read_bytes())
    offset, size, _, compressed = struct.unpack_from("<4I", data, 8)
    if data[:4] != b"VBSP" or compressed or data[offset] != ord("{"):
        raise ValueError("Expected the uncompressed Relay Vault entity lump")
    world = data[offset:offset+size].decode("ascii").split("}", 1)[0] + "}\n"
    entities = [world]
    boxes = []

    def entity(name, pos, **keys):
        fields = {"classname": name, "origin": vec(pos), **keys}
        entities.append("{\n" + "".join(f'"{k}" "{v}"\n' for k, v in fields.items()) + "}\n")

    def block(lo, hi, finish=0):
        # Safe envelope above the two static piers in the first vault.
        assert all(a <= b < c <= d and b % 16 == c % 16 == 0
                   for a, b, c, d in zip((0, -1152, 608), lo, hi, (1500, 1152, 1536)))
        for lower, upper in boxes:
            assert any(b <= c or d <= a for a, b, c, d in zip(lower, upper, lo, hi))
        boxes.append((lo, hi))
        entity("d6_geomod", [(a+b)//2 for a, b in zip(lo, hi)],
               dimensions=vec(b-a for a, b in zip(lo, hi)), finish=finish, support=2 if lo[2]==656 else 1)

    # Completely excavatable envelope. Space above, below and around it lets
    # a pilot who cuts through the hull fly outside and breach back in.
    for z, finish in [(656, 2), (880, 0), (1344, 2)]:
        block((128, -1024, z), (1376, 1024, z+64), finish)
    for x in (128, 1312):
        for bottom, top in ((720, 880), (944, 1344)):
            block((x, -1024, bottom), (x+64, 1024, top), 2)
    for y in (-1024, 960):
        for bottom, top in ((720, 880), (944, 1344)):
            block((192, y, bottom), (1312, y+64, top))
    # First bulkhead is one rocket deep. The second contains two spaced skins.
    for y in (-352, 256, 448):
        block((192, y, 944), (1312, y+64, 1344), 0 if y != 448 else 2)
        for z in (960, 1216):
            block((192, y-16, z), (1312, y, z+32), 1)
        for x in (320, 1088):
            block((x, y-64, 944), (x+96, y-16, 1344), 2)
    for x in (320, 1088):
        block((x, -192, 720), (x+96, 160, 880), 1)
        block((x, 576, 944), (x+96, 896, 1056), 0)
    # A cyan cross marks the far skin and remains visible through aligned holes.
    block((688, 928, 944), (816, 960, 1344), 3)
    for left, right in ((464, 688), (816, 1040)):
        block((left, 928, 1040), (right, 960, 1168), 3)
    # Twin piers in the second bay. Cutting just one leaves a second load path.
    for y in (-176,96):
        block((416,y,944),(480,y+64,1168),1)
    block((352,-208,1168),(544,192,1216),3)
    block((352,-208,1216),(368,192,1296),8)
    entity("info_player_start", (752, -800, 976), angles="0 90 0")
    for x, y in ((704, -64), (1008, 80), (576, 720), (928, 720)):
        entity("prop_physics", (x, y, 987), model="models/props_c17/oildrum001_explosive.mdl")
    for i, weapon in enumerate(("weapon_rpg", "item_rpg_round", "item_rpg_round", "weapon_frag")):
        entity(weapon, (576+i*48, -672, 970))
    # Append rather than moving the game lump (its child offsets are absolute).
    lump = "".join(entities).encode("ascii") + b"\0"
    data.extend(bytes(-len(data) % 4))
    struct.pack_into("<II", data, 8, len(data), len(lump))
    data.extend(lump)
    data.extend(bytes(-len(data) % 4))
    (ART / "maps/d6_geomod.bsp").write_bytes(data)
    print(f"GeoMod: {len(boxes)} volumes, {len(data)} bytes")


def build_panel():
    pixels = []
    for y in range(128):
        for x in range(128):
            u, v = min(x, 127-x), min(y, 127-y)
            edge = min(u, v)
            value = 218 + (x*47 + y*83 + x*y*11) % 13
            if edge < 4:
                value = (60, 98, 248, 207)[edge]
            elif (u-10)**2 + (v-10)**2 <= 10:
                value = 89 if (u-10)**2 + (v-10)**2 >= 4 else 166
            elif v in (16, 17) and 30 <= u <= 50:
                value = 148
            pixels.append(value)
    write_tile("panel", pixels)


def build_fracture():
    # Periodic cellular cracks with a pale lip on the light-facing side.
    from random import Random
    rng = Random(1673)
    seeds = {(x,y):(rng.randint(2,14),rng.randint(2,14),rng.randint(105,181))
             for x in range(8) for y in range(8)}
    pixels = []
    for y in range(128):
        for x in range(128):
            distances = []
            for j in range(y//16-1, y//16+2):
                for i in range(x//16-1, x//16+2):
                    u,v,shade = seeds[i%8,j%8]
                    dx,dy = x-16*i-u, y-16*j-v
                    distances.append(((dx*dx+dy*dy)**.5, dx+dy, shade))
            distances.sort()
            d, slope, value = distances[0]
            edge = distances[1][0]-d
            if edge < 1.2:
                value = 45
            elif edge < 3.3:
                value += 42 if slope < 0 else -39
            pixels.append(value+rng.randint(-21,21))
    write_tile("fracture", pixels)


def write_tile(name, pixels):
    # VTF 7.2 RGBA8888, complete mip chain. 128-unit tiles.
    header = bytearray(80)
    struct.pack_into("<4sIIIHHIHH", header, 0, b"VTF\0", 7, 2, 80, 128, 128, 0, 1, 0)
    struct.pack_into("<3f", header, 32, .62, .62, .62)
    struct.pack_into("<fIBIBBH", header, 48, 1., 0, 8, 0xffffffff, 0, 0, 1)
    levels = []
    n = 128
    while n:
        levels.append(b"".join(bytes((v, v, v, 255)) for v in pixels))
        pixels = [sum(pixels[(y+j)*n+x+i] for i in (0, 1) for j in (0, 1))//4
                  for y in range(0, n-1, 2) for x in range(0, n-1, 2)]
        n //= 2
    (ART / f"materials/drmd/geomod_{name}.vtf").write_bytes(header + b"".join(reversed(levels)))


if __name__ == "__main__":
    build_map()
    build_panel()
    build_fracture()
