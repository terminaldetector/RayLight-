"""Compile the exported DRMD geometry to Source studio models for Hammer and the native map fallback."""
import argparse
import concurrent.futures
import json
import pathlib
import subprocess
import tempfile


METAL_GLOSS = {
    'alloy': (28, 0.14), 'turned_steel': (38, 0.19),
    'arc_shell': (23, 0.12), 'siege_plate': (18, 0.09),
}


def write_materials(game, palette, finishes):
    paths = game / 'materials/models/drmd'
    paths.mkdir(parents=True, exist_ok=True)
    for name, color in palette.items():
        finish = finishes.get(name)
        basetexture = f'drmd/drmd_finish_{finish}' if finish else 'vgui/white'
        shader = 'UnlitGeneric' if name in {'emit', 'hot', 'lamp', 'siege_eye'} else 'VertexLitGeneric'
        if name == 'emit':
            color = [133, 201, 216]
        tint = ' '.join(f'{component / 255:.4f}' for component in color)
        properties = [f' "$basetexture" "{basetexture}"', f' "$color" "[{tint}]"']
        if shader == 'VertexLitGeneric':
            # The same material is used by the compiled MDLs and the procedural IMesh bodies.
            properties.extend((' "$model" "1"', ' "$nocull" "1"'))
        if finish in METAL_GLOSS:
            exponent, boost = METAL_GLOSS[finish]
            properties.extend((' "$phong" "1"', ' "$basemapalphaphongmask" "1"',
                               f' "$phongexponent" "{exponent}"', f' "$phongboost" "{boost}"',
                               ' "$phongfresnelranges" "[0.08 0.4 0.8]"'))
        (paths / f'{name}.vmt').write_text('\n'.join((shader, '{', *properties, '}', '')), encoding='ascii')


SKELETON = 'version 1\nnodes\n0 "root" -1\nend\nskeleton\ntime 0\n0 0 0 0 0 0 0\nend\n'


def uv(p, n):
    x,y,z = map(abs,n)
    if x >= y and x >= z:
        return p[1]/24,-p[2]/24
    if y >= z:
        return p[0]/24,-p[2]/24
    return p[0]/24,-p[1]/24


def compile_one(work, exe, game, name, parts, attachments):
    mesh = work / (name+'.smd')
    with mesh.open('w') as stream:
        stream.write(SKELETON + 'triangles\n')
        for finish, faces in parts.items():
            for face in faces:
                stream.write(f'{finish}.vmt\n')
                normal = face[3]
                for vertex in face[:3]:
                    fields = (*vertex,*normal,*uv(vertex,normal))
                    stream.write('0 ' + ' '.join(f'{x:.5f}' for x in fields) + '\n')
        stream.write('end\n')
    qc = work / (name+'.qc')
    sockets = ''.join(
        f'$attachment "{socket}" "root" {x:g} {y:g} {z:g} rotate 0 0 0\n'
        for socket, (x, y, z) in attachments.items()
    )
    # Socket-bearing meshes use the gameplay +X forward basis.
    orientation = '$origin 0 0 0 -90\n' if attachments else ''
    qc.write_text(f'$modelname "drmd/{name}.mdl"\n$staticprop\n$cdmaterials "models/drmd"\n'
                  f'$surfaceprop "metal"\n{orientation}$body "body" "{mesh.name}"\n'
                  f'{sockets}$sequence "idle" "idle.smd" fps 1\n')
    out=subprocess.run([str(exe),'-game',str(game),str(qc)],cwd=work,capture_output=True,text=True)
    if out.returncode or not (game/'models/drmd'/f'{name}.mdl').exists():
        raise RuntimeError(f'{name}: {out.stdout}\n{out.stderr}')
    return name


def main():
    parser=argparse.ArgumentParser()
    parser.add_argument('geometry',type=pathlib.Path)
    parser.add_argument('compiler',type=pathlib.Path)
    parser.add_argument('game',type=pathlib.Path)
    args=parser.parse_args()
    manifest=json.loads(args.geometry.read_text())
    game=args.game.resolve()
    (game/'models/drmd').mkdir(parents=True,exist_ok=True)
    write_materials(game,manifest['palette'],manifest['finishes'])
    attachments = manifest.get('attachments', {})
    with tempfile.TemporaryDirectory(prefix='drmd-smd-') as tmp, concurrent.futures.ThreadPoolExecutor(max_workers=5) as pool:
        work=pathlib.Path(tmp)
        (work/'idle.smd').write_text(SKELETON)
        jobs = [pool.submit(compile_one, work, args.compiler.resolve(), game, name, parts, attachments.get(name, {}))
                for name, parts in manifest['models'].items()]
        for job in concurrent.futures.as_completed(jobs): print('PASS | MDL | '+job.result(),flush=True)
    print(f'Compiled {len(jobs)} original Source models')


if __name__=='__main__':
    main()
