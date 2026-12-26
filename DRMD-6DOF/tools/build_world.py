"""Author connected room families. The servers select, reflect and join chunks at map load."""
from itertools import product
from pathlib import Path
import random

from convert_geomod import BSP, MAPS, clear_interior, entity, shell_physics, tile
from build_geomod import vec

NAMES = ("world", "depths", "orbit")
# 4 x 1152-unit sectors, followed by an 1792-unit boss room.
# Each port is centred on Y=0. Heights are tile indices relative to -64.
PORTS = [(5,5,5,4,3), (10,8,5,2,1), (5,5,5,5,5)]
BASE = 128
BANK = MAPS.parent/"scripts/abaddon_world.txt"


def pick(seed, sector):
    # Positive integer arithmetic, exact in both Lua doubles and Source int64.
    h = (seed*48271 + (sector+7)*103993) % 2147483647
    h = (h*16807 + 37) % 2147483647
    return h % 8, (h//8)%2


def boxes(grid):
    # Greedy solid meshing. Never merge cavities into their surrounding rock.
    for x,y,z in sorted(grid):
        if (x,y,z) not in grid:
            continue
        mat = grid[x,y,z]
        u,v,w = x+1,y+1,z+1
        while grid.get((u,y,z)) == mat:
            u += 1
        while all(grid.get((i,v,z)) == mat for i in range(x,u)):
            v += 1
        while all(grid.get((i,j,w)) == mat for i in range(x,u) for j in range(y,v)):
            w += 1
        for key in product(range(x,u),range(y,v),range(z,w)):
            del grid[key]
        yield (128*x,128*y,128*z-64,128*u,128*v,128*w-64,mat,2 if z == 0 else 1,0)


def sector(theme, index, variant):
    rng = random.Random(907*theme + 73*index + variant)
    origin = BASE + 1152*index
    blocks = []
    def block(x,y,z,u,v,w,finish,role=0,circuit=0):
        assert 0 <= x < u <= (1792 if index == 4 else 1152) and -1088 <= y < v <= 1088 and -128 <= z < w <= 1536
        blocks.append((x,y,z,u,v,w,finish,role,circuit))

    if index == 4:
        # A clear axis for the boss hull and four optional destructible shields.
        block(0,-1024,-96,1792,1024,0,5,2)
        for x in (310,1360):
            for y in (-736,592):
                h = rng.randrange(3,7)*96
                block(x,y,0,x+144,y+144,h,2,1)
                block(x-48,y-48,h,x+192,y+192,h+32,1,1)
                block(x-8,y-8,h-50,x+152,y+152,h-34,7,1)
        block(1696,-192,160,1760,192,464,2)
        block(1664,-80,232,1696,80,392,12,0,3)
        for y in (-208,176):
            block(1668,y,128,1720,y+32,520,3)
    else:
        start, end = PORTS[theme][index:index+2]
        # Each room has a clear inlet and outlet even when adjacent rooms are
        # mirrored independently. A dogleg and a descending shaft meet the hub.
        side = rng.choice([-1,1])
        hub = side*rng.choice([2,3,4]) if index else 0
        level = 128*end-64
        grid = {}
        if theme != 2:
            for x in range(9):
                for y in range(-8,8):
                    h = 12 if theme else 6 + ((x//3 + (y+8)//4 + variant*3+index)%4)
                    for z in range(h):
                        grid[x,y,z] = 4 if z < 4 else (5 if theme else 2)
            def empty(a,b,c,d,e,f):
                for key in product(range(a,d),range(b,e),range(c,f)):
                    grid.pop(key,None)
            empty(0,-2,start,3,2,start+3)
            empty(1,min(hub,0)-2,start,4,max(hub,0)+2,start+3)
            empty(2,hub-2,end,7,hub+2,start+4)
            empty(5,min(hub,0)-2,end,8,max(hub,0)+2,end+3)
            empty(7,-2,end,9,2,end+3)
            # Parallel maintenance pocket with a mineral seam.
            branch = -5*side
            empty(2,min(0,branch)-1,end,4,max(0,branch)+1,end+2)
            empty(3,branch-1,end,6,branch+1,end+2)
            for x in range(3,6):
                grid[x,branch, end-1] = 14
            if index == 0:
                empty(0,-2,start,3,2,start+3)
            if not theme:
                for x in (1,4,7):
                    for y in (-7,6):
                        for z in range(12):
                            if (x,y,z) in grid and rng.randrange(5) == 0:
                                grid[x,y,z] = 14
            blocks.extend(boxes(grid))
        else:
            # Broken docking piers, octagonal navigation rings and asymmetric
            # satellite wings. The gap in the middle is open flight space.
            block(0,-224,level-48,416,224,level,5,2)
            for j,width in enumerate((112,216,296,352,352,296,216,112)):
                z=level-160+j*88
                for sign in (-1,1):
                    y=sign*width
                    block(812,y-38,z,876,y+38,z+88,3 if j%3==0 else 0)
            for y in (-860,740):
                z = rng.randint(240,720)
                block(196,y,z,820,y+120,z+96,2)
                for x in (236,436,636):
                    block(x,y+32,z-144,x+148,y+88,z+240,5)
                    block(x+14,y+26,z+48,x+134,y+94,z+64,1)
        h = hub*128
        if index == 0:
            # Observation glass in front of the spawn, with a side bypass.
            for a in (-232,0):
                block(462,a,level+8,470,a+230,level+296,8)
            block(442,-12,level,482,12,level+312,1)
            block(440,-242,level+296,484,242,level+320,2)
        if index in (1,2):
            # Independent circuits. Both the cover and gate can be breached.
            block(600,h+132,level,730,h+216,level+192,2)
            block(558,h+124,level+48,600,h+220,level+156,10,0,index)
            block(522,h+84,level+16,530,h+236,level+192,8)
            block(1060,-256,level,1092,256,level+384,9,0,index)
        if index == 3:
            for y in (-258,222):
                block(998,y,level,1080,y+36,level+388,7)
            block(998,-258,level+388,1080,258,level+420,1)
    return [(a+origin,b,c,d+origin,e,f,g,h,k) for a,b,c,d,e,f,g,h,k in blocks]


def layout(theme,seed):
    for i in range(5):
        variant, mirror = pick(seed,i)
        for x,y,z,u,v,w,mat,role,number in sector(theme,i,variant):
            yield (x,-v if mirror else y,z,u,-y if mirror else v,w,mat,role,number)


def build():
    rows = []
    for theme,name in enumerate(NAMES):
        for i in range(5):
            for variant in range(8):
                for part in sector(theme,i,variant):
                    rows.append(vec((theme,i,variant,*part)))
        # Only the six outer hulls remain in worldspawn. Delete unused brush
        # triggers from the entity list, leaving the original submodels inert.
        bsp = BSP((MAPS/"d6_reactor_escape.bsp").read_bytes())
        l = bsp.lumps
        l[29],n = shell_physics(l[29])
        bounds = [0,-1088,-128,6592,1088,1536]
        clear_interior(l,n,bounds)
        world = l[0].split(b"}",1)[0]+b"}\n"
        floor = PORTS[theme][0]*128-64
        spawn = ('{\n"classname" "info_player_start"\n"origin" "272 0 %d"\n"angles" "0 0 0"\n}\n' % (floor+24)).encode()
        entities = [world, spawn, b'{\n"classname" "d6_world"\n"origin" "256 0 640"\n}\n']
        # A connected launch apron supports the spawn before server activation.
        entities.append(entity([0,-192,floor-48,128,192,floor],5,2))
        for i in range(6):
            panel = bounds[:]
            if i<3:
                panel[i+3] = panel[i]+2
            else:
                panel[i-3] = panel[i]-2
            entities.extend(entity(p,13 if theme==2 else 6,3) for p in tile(panel))
        for x,y in ((364,142),(5260,-432),(6240,384)):
            pos = vec((x,y,floor+40 if x<1024 else 42))
            entities.append(('{'+'\n"classname" "prop_physics"\n"origin" "'+pos+'"\n"model" "models/props_c17/oildrum001_explosive.mdl"\n}\n').encode())
        l[0] = b"".join(entities)+b"\0"
        bsp.write(MAPS/f"d6_geo_{name}.bsp")
        print(name, len(list(layout(theme,73))), "blocks at seed 73")
    BANK.write_text("\n".join(rows)+"\n", encoding="ascii")


if __name__ == "__main__":
    build()
