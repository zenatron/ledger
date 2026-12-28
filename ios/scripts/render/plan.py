"""Plan's own objects: the allowance piggy bank (clear, tinted, coins inside), the
lid a paused pail wears, the coin that drops in, and the calendar's binding ring.

python plan.py <out> [what,...] [size] [samples]     what: pig, lid, coin, ring
Then `plan.py <out> --catalog` turns the PNGs in <out> into Resources/Objects.xcassets.
"""
import os, random, sys
HERE = os.path.dirname(os.path.abspath(__file__))
out = os.path.abspath(sys.argv[1])
if '--catalog' in sys.argv:
    import subprocess, glob
    cat = os.path.join(HERE, '../../Ledger/Resources/Objects.xcassets')
    for f in glob.glob(f'{out}/*.png'):
        n = os.path.basename(f)[:-4]; d = f'{cat}/{n}.imageset'; os.makedirs(d, exist_ok=True)
        subprocess.run(['sips', '-s', 'format', 'heic', '-s', 'formatOptions', '60', f, '--out', f'{d}/{n}.heic'], check=True, capture_output=True)
        open(f'{d}/Contents.json', 'w').write('{"images":[{"filename":"%s.heic","idiom":"universal"}],"info":{"author":"xcode","version":1}}\n' % n)
    sys.exit()

sys.path.insert(0, HERE)
from studio import *

want = sys.argv[2].split(',') if len(sys.argv) > 2 and sys.argv[2] else ['pig', 'lid', 'coin', 'ring']
size = int(sys.argv[3]) if len(sys.argv) > 3 else 0
samples = int(sys.argv[4]) if len(sys.argv) > 4 else 128
COLORS = ['C9700A', 'FF375F', '0D9E3A', '0A84FF', 'BF5AF2', 'FF453A', '1795A9', 'A0860C', 'B4472B', '6E6A61']
LEVELS = [0, 25, 50, 75, 100]


def glass_mat():
    """The pails' tinted acetate."""
    m = bpy.data.materials.new('glass'); m.use_nodes = True
    nt = m.node_tree; nt.nodes.clear(); N, L = nt.nodes.new, nt.links.new
    clear, body, gloss = N('ShaderNodeBsdfTransparent'), N('ShaderNodeBsdfPrincipled'), N('ShaderNodeBsdfGlossy')
    body.inputs['Roughness'].default_value = .25; gloss.inputs['Roughness'].default_value = .04
    m1, m2, fr, end = N('ShaderNodeMixShader'), N('ShaderNodeMixShader'), N('ShaderNodeFresnel'), N('ShaderNodeOutputMaterial')
    fr.inputs['IOR'].default_value = 1.5; m1.inputs[0].default_value = .13
    geo, inv, mul = N('ShaderNodeNewGeometry'), N('ShaderNodeMath'), N('ShaderNodeMath')
    inv.operation = 'SUBTRACT'; inv.inputs[0].default_value = 1; mul.operation = 'MULTIPLY'
    L(clear.outputs[0], m1.inputs[1]); L(body.outputs[0], m1.inputs[2])
    L(geo.outputs['Backfacing'], inv.inputs[1]); L(inv.outputs[0], mul.inputs[0]); L(fr.outputs[0], mul.inputs[1]); L(mul.outputs[0], m2.inputs[0])
    L(m1.outputs[0], m2.inputs[1]); L(gloss.outputs[0], m2.inputs[2]); L(m2.outputs[0], end.inputs[0])

    def tint(h, pale=.80):
        c = srgb(h)[:3]; top = max(c)
        clear.inputs[0].default_value = tuple(pale+(1-pale)*(x/top)**.6 for x in c)+(1,)
        body.inputs['Base Color'].default_value = (*c, 1)
    return m, tint


def only(objs):
    for o in sc.collection.objects:
        if o.type in ('MESH', 'CURVE'): o.hide_render = o not in objs and not o.is_shadow_catcher


def snapshot():
    return set(sc.collection.objects)


def pig():
    before = snapshot()
    glass, tint = glass_mat(); trim, trim_tint = glass_mat()
    black, _ = material('eye', **{'Base Color': (.015, .01, .008, 1), 'Roughness': .08})
    g = bpy.data.objects.new('pig', None); link(g)
    A, B, C, Z = 1.04, .83, .82, 1.06  # half length, half width, half height, middle
    ball((0, 0, Z), (A, B, C), glass, g)
    # Snout: a short flared barrel with two nostrils, on the -x end.
    sn = lathe('snout', [(E, -.17), (.30, -.17), (.35, -.12), (.33, .2), (E, .2)], closed=False)
    sn.data.materials.append(trim); sn.parent = g; sn.location = (-A-.06, 0, Z-.02); sn.rotation_euler = (0, math.radians(90), 0)
    for y in (-.11, .11): ball((-A-.235, y, Z-.02), (.025, .055, .085), black, g)
    for y in (-.36, .36): ball((-A*.80, y, Z+.30), (.05, .075, .09), black, g)
    for s in (-1, 1):
        ear = lathe('ear', [(E, 0), (.24, 0), (.19, .16), (.09, .34), (E, .43)], closed=False)
        ear.data.materials.append(trim); ear.parent = g; ear.location = (-.5, s*.45, Z+.58)
        ear.rotation_euler = (math.radians(-s*30), math.radians(-28), 0); ear.scale = (.55, 1, 1)
    for x in (-.55, .55):
        for y in (-.42, .42):
            leg = lathe('leg', [(E, 0), (.17, 0), (.2, .05), (.19, .2), (.23, .46), (E, .46)], closed=False)
            leg.data.materials.append(trim); leg.parent = g; leg.location = (x, y, 0)
    tail = [(A-.04+.012*i+.14*math.sin(i*.42)*.6, .02*math.sin(i*.42), Z+.12+.15*(1-math.cos(i*.42))) for i in range(22)]
    tube(tail, .045, trim, parent=g, res=6)
    # The slot: a chrome plate let into the back, with a dark slit.
    top = Z+C
    for (w, d, h, z), mat in (((.66, .2, .05, top-.008), steel), ((.5, .055, .02, top+.02), black)):
        bpy.ops.mesh.primitive_cube_add(size=1, location=(.02, 0, z)); o = bpy.context.object; o.scale = (w, d, h)
        bpy.ops.object.transform_apply(location=False, rotation=False, scale=True)
        m = o.modifiers.new('b', 'BEVEL'); m.width = min(.02, h*.45); m.segments = 4; o.data.materials.append(mat); o.parent = g
    # Coins stand leaning every way but mostly showing a face: lying flat they're seen
    # edge-on and read as threads. Filled from the bottom, so a lower level is the same heap with the top gone.
    rnd = random.Random(5); spots = []
    for _ in range(6000):
        x, y, z = rnd.uniform(-1, 1)*(A-.24), rnd.uniform(-1, 1)*(B-.2), rnd.uniform(-1, .9)*(C-.18)
        if (x/(A-.24))**2+(y/(B-.2))**2+(z/(C-.18))**2 > 1: continue
        if all((x-p)**2+(y-q)**2+(z-r)**2 > .33**2 for p, q, r in spots): spots.append((x, y, z))
    spots.sort(key=lambda p: p[2])
    heap = [add_coin((x, y, Z+z), rot=(math.radians(rnd.uniform(58, 82)), math.radians(rnd.uniform(-20, 20)), math.radians(rnd.uniform(-34, 34)-20)),
                     parent=g, scale=1.06) for x, y, z in spots]
    g.rotation_euler = (0, 0, math.radians(24)); g.location = (.04, 0, 0)
    mine = snapshot()-before
    only(mine)
    print('pig coins', len(heap))
    for lv in LEVELS:
        # By height, so a quarter looks a quarter of the way up.
        low, high = spots[0][2], spots[-1][2]
        n = 0 if lv == 0 else max(5, sum(z <= low+(high-low)*lv/100 for _, _, z in spots))
        for i, o in enumerate(heap): o.hide_render = i >= n
        for col in COLORS:
            tint(col); trim_tint(col, .55)
            shoot(f'{out}/pig-{col}-{lv}.png', foot=(.5, .11), pool=(.44, .085))


def lid():
    """A walnut lid with a chrome knob, alone in the pail's frame; the rim and handle cut it where they pass in front."""
    before = snapshot()
    TOP, H = 1.0, 1.55
    d = lathe('lid', [(E, H+.03), (1.075, H+.03), (1.09, H+.07), (1.075, H+.12), (1.0, H+.15), (.62, H+.19), (E, H+.2)], closed=False)
    d.data.materials.append(walnut)
    ring(.82, H+.172, .018, steel)
    knob = lathe('knob', [(E, H+.19), (.13, H+.2), (.09, H+.26), (.17, H+.34), (.14, H+.42), (E, H+.45)], closed=False)
    knob.data.materials.append(steel)
    N = 60; lean = math.radians(38); zc = H-.1; hr = 1.075
    pts = [Vector((hr*math.cos(math.pi*i/N), 1.04*math.sin(math.pi*i/N)*math.sin(lean), zc+1.02*math.sin(math.pi*i/N)*math.cos(lean))) for i in range(N+1)]
    t = tube(pts, .03, steel); sel = pts[N//2-7:N//2+8]
    grip = tube(sel, .085, walnut, [1-.3*abs(i/(len(sel)-1)*2-1)**4 for i in range(len(sel))])
    only(snapshot()-before)
    shoot(f'{out}/pail-lid.png', foot=None)


def coin_art():
    o = add_coin((0, 0, .6), rot=(math.radians(56), math.radians(-14), 0), scale=2)
    only({o})
    shoot(f'{out}/coin.png', foot=None)


def binding():
    """One double loop of wire-o, over the top edge of a sheet; the sheet itself is a holdout."""
    before = snapshot()
    bpy.ops.mesh.primitive_cube_add(size=1, location=(0, .1, -1)); paper = bpy.context.object
    paper.scale = (3, .2, 2); paper.is_holdout = True
    chrome, _ = material('chrome', **{'Base Color': (.55, .55, .57, 1), 'Metallic': 1, 'Roughness': .08})
    for x in (-.085, .085):
        # From the hole in the front of the sheet, out, over the edge and away behind.
        pts = [(x, .04, -.25)] + [(x, -.22*math.sin(a), .29*math.cos(a)) for a in [math.radians(132-i*4) for i in range(0, 60)]]
        tube(pts, .052, chrome, res=6)
    only(snapshot()-before)
    shoot(f'{out}/ring.png', foot=None)


if 'pig' in want:
    stage((0, 0, .86), 108, size or 400, samples, ground=True)
    pig()
if 'lid' in want:
    # The pails' own camera.
    stage((.03, 0, 1.08), 102, size or 480, samples, ground=False)
    lid()
if 'coin' in want:
    stage((0, 0, .6), 270, size or 160, samples, aspect=1.0, ground=False)
    coin_art()
if 'ring' in want:
    cam = stage((0, 0, .02), 420, size or 120, samples, aspect=1.7, swing=0, elevation=14, ground=False)
    binding()
