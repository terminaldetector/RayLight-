"""Build playable GeoMod variants of Abaddon's LDR VBSP++ arenas.

The compiler contract here is deliberately narrow. Six exterior brushes, then
world brushes (boxes or vertical prisms), then entity submodels. Refuse other
layouts instead of publishing maps with mismatched physics and visuals.
"""
from pathlib import Path
import struct as st

MAPS = Path(__file__).resolve().parents[1] / "descent_scanner/maps"
TARGETS = {"d6_relay_vault": "d6_geo_vault", "d6_reactor_escape": "d6_geo_reactor"}


def require(ok, reason):
    if not ok:
        raise ValueError(reason)


class BSP:
    def __init__(self, raw):
        self.data = bytearray(raw)
        require(raw[:8] == b"VBSP\x14\0\0\0", "Expected Source BSP version 20")
        self.lumps = {}
        for i in (0, 1, 4, 5, 6, 7, 10, 14, 16, 17, 18, 19, 29, 43, 44, 52, 58):
            start, length, version, compressed = st.unpack_from("<4I", raw, 8+16*i)
            require(not compressed and start+length <= len(raw), f"Invalid or compressed lump {i}")
            if i == 10:
                require(version == 1, "Expected v1 leaves")
            self.lumps[i] = bytearray(raw[start:start+length])
        require(not self.lumps[58], "HDR faces require a second render pass")

    def write(self, path):
        # Keep absolute offsets in game lumps and the pak file intact.
        for i, lump in self.lumps.items():
            start, size = st.unpack_from("<II", self.data, 8+16*i)
            if len(lump) > size:
                self.data.extend(bytes(-len(self.data) % 4))
                start = len(self.data)
            self.data[start:start+len(lump)] = lump
            st.pack_into("<II", self.data, 8+16*i, start, len(lump))
        self.data.extend(bytes(-len(self.data) % 4))
        path.write_bytes(self.data)


def shell_physics(lump):
    """Prune the IVPS tree to the six original shell hulls. Child and hull
    pointers are relative to each 28-byte node. Keep the compiled hull data,
    conservative parent bounds, material table and all following models."""
    model, length, _, count, solid, magic, version, size = st.unpack_from("<5i4sII", lump)
    require((model, count, magic, version) == (0, 1, b"VPHY", 256)
            and length == size+32 and solid == size+28, "Unsupported world VPhysics header")
    src = lump[48:48+size]
    flags, root = st.unpack_from("<II", src, 28)
    require(src[44:48] == b"IVPS" and flags >> 8 == size and (root-48) % 336 == 0,
            "Expected independent eight-vertex world hulls")
    n = (root-48)//336
    require(n > 6 and root+(n*2-1)*28 == size, "Invalid hull count")
    for i in range(n):
        require(st.unpack_from("<iiiH", src, 48+336*i) == (208, i, 5380, 12),
                f"Unexpected IVPS hull for brush {i}")
    seen = set()
    hulls = set()

    def prune(pos):
        require(root <= pos <= size-28 and (pos-root) % 28 == 0 and pos not in seen,
                "Invalid collision tree")
        seen.add(pos)
        right, offset = st.unpack_from("<ii", src, pos)
        if not right:
            hull = pos+offset
            require(48 <= hull < root and (hull-48) % 336 == 0 and hull not in hulls,
                    "Invalid world hull reference")
            hulls.add(hull)
            return (pos, hull) if hull < 48+6*336 else None
        require(not offset and right > 28, "Invalid collision branch")
        a, b = prune(pos+28), prune(pos+right)
        return (pos, a, b) if a and b else a or b

    tree = prune(root)
    require(len(hulls) == n, "Missing collision leaves")
    out = src[:48+6*336]
    st.pack_into("<I", out, 32, len(out))

    def emit(node):
        pos, old = len(out), node[0]
        out.extend(src[old:old+28])
        if len(node) == 2:
            st.pack_into("<ii", out, pos, 0, node[1]-pos)
        else:
            emit(node[1])
            st.pack_into("<ii", out, pos, len(out)-pos, 0)
            emit(node[2])

    emit(tree)
    st.pack_into("<I", out, 28, (len(out) << 8) | (flags & 255))
    result = lump[:48] + out + lump[48+size:]
    for at in (4, 16, 28):
        st.pack_into("<I", result, at, st.unpack_from("<I", lump, at)[0] - size+len(out))
    return result, n


def world_boxes(lumps, count):
    planes = list(st.iter_unpack("<4fi", lumps[1]))
    sides = list(st.iter_unpack("<Hhhh", lumps[19]))
    brushes = list(st.iter_unpack("<iii", lumps[18]))
    require(len(brushes) >= count, "World brush count mismatch")
    for index, (first, n, contents) in enumerate(brushes[:count]):
        require(contents == 1, "Expected solid world brushes")
        bounds, extra = [None]*6, []
        for plane, _, _, bevel in sides[first:first+n]:
            x, y, z, d, axis = planes[plane]
            if axis <= 2:
                sign = (x,y,z)[axis]
                bounds[axis+(3 if sign > 0 else 0)] = round(d*sign)
            elif not bevel:
                require(abs(z) < 0.0001, "Only vertical extrusions are supported")
                extra.append((x,y,d))
        require(None not in bounds and all(bounds[i] < bounds[i+3] for i in range(3)),
                "Missing axial brush bounds")
        slot = sides[first][1]
        texdata = st.unpack_from("<i", lumps[6], slot*72+68)[0]
        name = st.unpack_from("<i", lumps[44], texdata*4)[0]
        texture = lumps[43][name:].split(b"\0",1)[0].decode()
        finish = {"lights/blue001":3, "lights/hazzardred001a":7,
                  "metal/metalcombine001":1, "metal/metalcombine002":5,
                  "metal/metalwall_combinecore03a":2}.get(texture, 4 if texture.startswith("concrete") else 0)
        yield bounds, extra, finish


def strips(box, planes):
    """Keep boxes exact. Approximate the sloping edges of reactor ring sectors
    by short horizontal strips instead of filling their entire bounding boxes."""
    x0,y0,z0,x1,y1,z1 = box
    if not planes:
        yield box
        return
    diagonal = any(abs(nx) > .01 and abs(ny) > .01 for nx,ny,d in planes)
    step = 40 if diagonal else y1-y0
    for y in range(y0, y1, step):
        end = min(y+step, y1)
        left, right = x0, x1
        for nx, ny, distance in planes:
            if abs(nx) < .0001:
                continue
            x = round((distance-ny*(y+end)/2)/nx)
            if nx > 0:
                right = min(right,x)
            else:
                left = max(left,x)
        if right-left >= 2:
            yield [left,y,z0,right,end,z1]


def clear_interior(lumps, count, room):
    """Unlink *world* faces and collision references. Entity submodels have
    independent headnodes, leaves and hulls and must keep their original I/O."""
    nodes, leaves = lumps[5], lumps[10]
    face_ids, brush_ids = lumps[16], lumps[17]
    for i in range(6, count):
        st.pack_into("<I", lumps[18], i*12+8, 0)
    # Keep original baked surfaces of the sealed room. Cover VRAD gaps behind
    # formerly opaque geometry with a recessed visual lining at runtime.
    planes = list(st.iter_unpack("<4fi", lumps[1]))
    def boundary(plane):
        *v, d, axis = planes[plane]
        return axis < 3 and d*v[axis] in (room[axis], room[axis+3])

    keep = {i for i, (plane,) in enumerate(st.iter_unpack("<H54x", lumps[7])) if boundary(plane)}
    # Converted partitions no longer occlude. A common cluster allows sight
    # and sound across arbitrary holes without stale per-room visibility.
    stack = [st.unpack_from("<i", lumps[14], 36)[0]]
    seen = set()
    while stack:
        index = stack.pop()
        require(index not in seen, "Unexpected shared BSP node")
        seen.add(index)
        if index >= 0:
            at = 32*index
            plane, left, right = st.unpack_from("<iii", nodes, at)
            if not boundary(plane):
                st.pack_into("<H", nodes, at+26, 0)
            st.pack_into("<h", nodes, at+28, -1)
            stack.extend((left,right))
            continue
        at = 32*(-1-index)
        face, nf, brush, nb = st.unpack_from("<4H", leaves, at+20)
        solid = st.unpack_from("<I", leaves, at)[0] & 1
        faces = st.unpack_from(f"<{nf}H", face_ids, face*2)
        brushes = st.unpack_from(f"<{nb}H", brush_ids, brush*2)
        require(all(b < count for b in brushes), "Submodel in world leaf")
        visible = [f for f in faces if f in keep]
        shell = [b for b in brushes if b < 6]
        st.pack_into(f"<{len(visible)}H", face_ids, face*2, *visible)
        st.pack_into(f"<{len(shell)}H", brush_ids, brush*2, *shell)
        st.pack_into("<H", leaves, at+22, len(visible))
        st.pack_into("<H", leaves, at+26, len(shell))
        if not solid or len(brushes) != len(shell):
            # A leaf can span both shell and removed brushes. Retain the
            # contents mask for exact CM brush traces at the outside boundary.
            st.pack_into("<ihh", leaves, at, int(bool(shell)), 0, 513)


def connected(a, b):
    overlap = [min(a[i+3],b[i+3])-max(a[i],b[i]) for i in range(3)]
    return min(overlap) >= 0 and overlap.count(0) < 2


def supports(pieces):
    # Mount each originally floating assembly once at its lowest platform.
    # Anchoring every original brush would leave pillar caps floating.
    todo = set(range(len(pieces)))
    roots = set()
    while todo:
        seed = min(todo, key=lambda i:(pieces[i][0][2],i))
        roots.add(seed)
        todo.remove(seed)
        queue = [seed]
        while queue:
            box = pieces[queue.pop()][0]
            neighbours = [j for j in todo if connected(box, pieces[j][0])]
            todo.difference_update(neighbours)
            queue.extend(neighbours)
    return roots


def entity(box, finish, support):
    def vec(values):
        return " ".join(f"{x:g}" for x in values)
    origin = vec((box[i]+box[i+3])/2 for i in range(3))
    size = vec(box[i+3]-box[i] for i in range(3))
    return ('{\n"classname" "d6_geomod"\n'
            f'"origin" "{origin}"\n"dimensions" "{size}"\n'
            f'"finish" "{finish}"\n"support" "{support}"\n}}\n').encode()


def tile(box):
    for x in range(box[0],box[3],2048):
        for y in range(box[1],box[4],2048):
            yield [x,y,box[2],min(x+2048,box[3]),min(y+2048,box[4]),box[5]]


def convert(source, destination):
    bsp = BSP(source.read_bytes())
    lumps = bsp.lumps
    lumps[29], count = shell_physics(lumps[29])
    boxes = list(world_boxes(lumps,count))
    room = [boxes[i][0][k] for i,k in ((2,3),(4,4),(0,5),(3,0),(5,1),(1,2))]
    require(all(room[i] < room[i+3] for i in range(3)), "Unexpected shell")
    clear_interior(lumps,count,room)
    pieces = []
    for box, planes, finish in boxes[6:]:
        require(all(room[i]<=box[i] and box[i+3]<=room[i+3] for i in range(3)), "Out-of-room brush")
        parts = list(strips(box,planes))
        require(parts, "Empty sector")
        pieces.extend((part,finish) for part in parts)
    roots = supports(pieces)
    entities = []
    for i,(box,finish) in enumerate(pieces):
        for block in tile(box):
            entities.append(entity(block,finish,2 if i in roots else 1))
    if source.stem == "d6_relay_vault":
        for y in range(-512, 512, 256):
            entities.append(entity([1510,y,197,1518,y+256,506],8,0))
    if source.stem == "d6_reactor_escape":
        for y in (-184,0):
            entities.append(entity([920,y,128,928,y+184,448],8,0))
    dynamic = len(entities)
    # Exterior backing is visual only. BSP/IVPS already contain the sealed shell.
    for i in range(6):
        block = room[:]
        if i < 3:
            block[i+3],block[i] = room[i]-1,room[i]-3
        else:
            block[i-3],block[i] = room[i]+1,room[i]+3
        entities.extend(entity(part,6,3) for part in tile(block))
    require(len(entities) <= 512, "Insufficient entity budget left for splits")
    original = lumps[0].rstrip(b"\0")
    lumps[0] = original + b"".join(entities) + b"\0"
    bsp.write(destination)
    print(f"{destination.stem}: {count-6} brushes -> {dynamic} solids, {len(roots)} bases")


if __name__ == "__main__":
    for source, target in TARGETS.items():
        convert(MAPS/(source+".bsp"),MAPS/(target+".bsp"))
