"""Original procedural RGBA textures for the Abaddon expedition renderer."""
from pathlib import Path
import struct
import numpy as np

OUT = Path(__file__).resolve().parents[1]/"descent_scanner/materials/drmd"


def write(name, pixels, glass=False, clamp=False):
    name = "geomod_"+name
    h,w = pixels.shape[:2]
    header = bytearray(80)
    flags = (0x2000 if glass else 0) | (12 if clamp else 0)
    struct.pack_into("<4sIIIHHIHH",header,0,b"VTF\0",7,2,80,w,h,flags,1,0)
    struct.pack_into("<3f",header,32,.45,.45,.45)
    levels = []
    src = np.clip(pixels,0,255).astype(np.uint8)
    while True:
        levels.append(src.tobytes())
        y,x = src.shape[:2]
        if x == y == 1:
            break
        src = src.reshape(max(1,y//2),min(2,y),max(1,x//2),min(2,x),4).mean(axis=(1,3)).astype(np.uint8)
    struct.pack_into("<fIBIBBH",header,48,1.,0,len(levels),0xffffffff,0,0,1)
    (OUT/(name+".vtf")).write_bytes(header + b"".join(reversed(levels)))
    options = '    "$translucent" "1"\n' if glass else ''
    (OUT/(name+".vmt")).write_text('"UnlitGeneric"\n{\n    "$basetexture" "drmd/'+name+
        '"\n    "$vertexcolor" "1"\n    "$nocull" "1"\n'+options+'}\n')


def surface():
    y,x = np.mgrid[0:256,0:256]
    rng = np.random.default_rng(2048)
    edge = np.minimum.reduce((x,y,255-x,255-y))
    rock = np.full(x.shape,155.)
    for s,amount in ((4,32),(8,22),(16,14),(32,10),(64,7),(128,6),(256,5)):
        a = rng.normal(0,amount,(s,s))
        rock += a[y*s//256,x*s//256]
    rock -= 35*(abs(np.sin((x+17*np.sin(y/23)+y*.55)/23))<.09)
    write("strata",np.stack((rock,rock*.96,rock*.90,np.full_like(x,255)),axis=2))
    mist = np.clip(34+25*np.cos((x+y)*.02)**16+24*(y%64<2)+14*(x%64<2),20,128)
    mist[edge<5]=212
    write("glass",np.stack((np.full_like(x,110),np.full_like(x,204),np.full_like(x,238),mist),axis=2),True)
    r = np.hypot(x-128,y-132)
    icon = ((r>60)&(r<78)&((y>116)|(abs(x-128)>26))) | ((abs(x-128)<10)&(y>38)&(y<134))
    panel = np.where(icon | (edge<6),255,np.where(edge<16,85,np.where(r<97,30,58)))
    write("switch",np.stack((panel,panel,panel,np.full_like(x,255)),axis=2))
    hazard = np.where((x+y)%64<30,245,45)
    hazard[(y%128)<10] = 138
    write("gate",np.stack((hazard,hazard,hazard,np.full_like(x,255)),axis=2))


def space(face):
    axis,positive = divmod(face,2)
    w,h = [(512,512),(512,1024),(1024,512)][axis]
    y,x = np.mgrid[0:h,0:w]
    p = np.empty((3,h,w))
    p[axis] = 2*positive-1
    p[(axis+1)%3] = 2*(x+.5)/w-1
    p[(axis+2)%3] = 2*(y+.5)/h-1
    p *= np.array([3296,1088,832])[:,None,None]
    a,b,c = p/np.linalg.norm(p,axis=0)
    dust = np.zeros_like(a)
    for freq in (7,14,28,56,112,224):
        dust += np.sin(freq*(a+.62*c)+np.sin(freq*b))*np.cos(freq*(b-c*.22))*(7/freq)**.55
    nebula = np.exp(-abs(c-.22*b+.08*a+dust*.16)*6)
    rgb = np.array([5+nebula*(32+20*b),9+nebula*(41-18*b),22+nebula*75])
    rng = np.random.default_rng(face+361)
    stars = np.where(rng.random(a.shape)>.995,rng.uniform(55,245,a.shape),0)
    rgb += stars[None,:,:]*np.array([.85,.91,1.])[:,None,None]
    # A sphere on the celestial dome and a shallow, inclined ring plane.
    u,v = b+.21,c-.10
    r = np.hypot(u,v)
    z = np.sqrt(np.maximum(0,.26**2-r*r))
    shade = np.clip((.83*v-.49*u-.14*z)/.26,0,1)
    band = .8+.12*np.sin((v+u*.24)*140+dust*4)+.09*dust
    glow = np.exp(-abs(r-.26)*100)*(a>0)
    ring = np.hypot(u,(v+.26*u)*6)
    for i, (color,sky) in enumerate(zip((242,136,76),(60,159,255))):
        inside = (r<.26)&(a>0)
        rgb[i] = np.where(inside, (9+6*i)+color*shade**.6*band,rgb[i])
        rgb[i] += glow*sky*.85
        rgb[i] += ((a>0)&(ring>.33)&(ring<.54)&(~inside | (v+.26*u<0)))*(72+23*np.cos(320*ring)+18*dust)
    write("stars"+str(face),np.dstack((*rgb,np.full_like(x,255))),clamp=True)


if __name__ == "__main__":
    surface()
    for side in range(6):
        space(side)
