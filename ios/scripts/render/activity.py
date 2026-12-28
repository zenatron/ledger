"""Activity's objects: the brass balance that weighs who's owed what (stand,
beam and a pan per coin count, layered and tilted on the phone), the coin tubes
that gauge budgets, the map's enamel pins, the line's brass cursor and the
statement's clip.

    python activity.py <out> [sets: scale,tubes,pins,cursor,clip] [quality 0..1]

Then, to put them in the catalog:  python activity.py --install <out>"""
import glob, json, os, subprocess, sys

CATALOG = os.path.join(os.path.dirname(os.path.abspath(__file__)), '../../Ledger/Resources/Objects.xcassets')

if sys.argv[1] == '--install':
    for f in glob.glob(f'{sys.argv[2]}/*.png'):
        n = os.path.basename(f)[:-4]
        d = f'{CATALOG}/{n}.imageset'; os.makedirs(d, exist_ok=True)
        subprocess.run(['sips', '-s', 'format', 'heic', '-s', 'formatOptions', '75', f, '--out', f'{d}/{n}.heic'], check=True, stdout=subprocess.DEVNULL)
        json.dump({'images': [{'filename': f'{n}.heic', 'idiom': 'universal'}], 'info': {'author': 'xcode', 'version': 1}}, open(f'{d}/Contents.json', 'w'))
    sys.exit()

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import random
from studio import *

out = sys.argv[1]
want = sys.argv[2].split(',')
q = float(sys.argv[3]) if len(sys.argv) > 3 else 1
TINTS = ['C9700A', 'FF375F', '0D9E3A', '0A84FF', 'BF5AF2', 'FF453A', '1795A9', 'A0860C', 'B4472B', '6E6A61']

brass, _ = material('brass', **{'Base Color': srgb('#C79A45'), 'Metallic': 1, 'Roughness': .22})
dark_brass, _ = material('darkbrass', **{'Base Color': srgb('#5C4320'), 'Metallic': 1, 'Roughness': .4})

cam = stage((0, 0, 1), 92, 100, int(160*q) or 8, elevation=14, swing=0)
plane = next(o for o in sc.collection.objects if o.type == 'MESH' and o.is_shadow_catcher)


def view(target, width, height, px, elevation, swing=0, ground=True):
    """A flat (orthographic) view `width` world units across, so layers line up exactly."""
    el = math.radians(elevation); t = Vector(target); d = 20
    cam.location = t+Vector((d*math.sin(swing)*math.cos(el), -d*math.cos(swing)*math.cos(el), d*math.sin(el)))
    cam.rotation_euler = (t-cam.location).to_track_quat('-Z', 'Y').to_euler()
    cam.data.type = 'ORTHO'; cam.data.ortho_scale = max(width, height)
    sc.render.resolution_x = int(px*q); sc.render.resolution_y = int(px*q*height/width)
    cam.data.sensor_fit = 'AUTO'; plane.hide_render = not ground


def empty(name):
    o = bpy.data.objects.new(name, None); link(o); return o


def box(dims, loc, mat, bevel=.03, parent=None):
    bpy.ops.mesh.primitive_cube_add(size=1, location=loc); o = bpy.context.object
    o.scale = dims; bpy.ops.object.transform_apply(location=False, rotation=False, scale=True)
    m = o.modifiers.new('b', 'BEVEL'); m.width = bevel; m.segments = 5
    for p in o.data.polygons: p.use_smooth = True
    o.modifiers.new('n', 'WEIGHTED_NORMAL'); o.data.materials.append(mat)
    if parent: o.parent = parent
    return o


def show(group, groups):
    for g in groups:
        for o in g.children_recursive: o.hide_render = g is not group


# ---- the balance
# World units; the phone needs these: the frame is WIDE x TALL about CENTRE, the
# pivot is at PIVOT, the beam's ends HALF either side of it.
WIDE, TALL, CENTRE, PIVOT, HALF, ELEV = 5.8, 3.9, 1.78, 2.95, 1.95, 12


def scale():
    stand, beam = empty('stand'), empty('beam')
    pans = []
    # Walnut foot, a turned brass column, the fork the beam rides in, and its graduated arc.
    box((2.1, .9, .2), (0, 0, .1), walnut, .06, stand)
    box((1.7, .72, .1), (0, 0, .25), walnut, .03, stand)
    col = lathe('column', [(E, .3), (.3, .3), (.31, .36), (.17, .46), (.11, .7), (.085, 1.9), (.1, 2.55), (.14, 2.62), (.09, 2.72), (.07, PIVOT), (E, PIVOT)], closed=False)
    col.data.materials.append(brass); col.parent = stand
    ring(.31, .33, .035, brass).parent = stand
    R = .72
    arc_pts = [(R*math.sin(a), .16, PIVOT+R*math.cos(a)) for a in [math.radians(-24+48*i/32) for i in range(33)]]
    tube(arc_pts, .028, brass, parent=stand)
    for d in range(-20, 21, 5):
        a = math.radians(d); inner = R-(.17 if d == 0 else .09)
        tube([(inner*math.sin(a), .16, PIVOT+inner*math.cos(a)), (R*math.sin(a), .16, PIVOT+R*math.cos(a))], .02 if d == 0 else .012, dark_brass, parent=stand)
    for s in (-24, 24):
        a = math.radians(s); tube([(0, .16, PIVOT), (R*math.sin(a), .16, PIVOT+R*math.cos(a))], .016, brass, parent=stand)
    # Beam: a tapered bar with a knob at each end, the needle standing on the middle.
    n = 40
    pts = [(-HALF+2*HALF*i/n, 0, PIVOT) for i in range(n+1)]
    tube(pts, .075, brass, [.55+.75*(1-abs(i/n*2-1))**1.4 for i in range(n+1)], parent=beam)
    for s in (-1, 1): ball((s*HALF, 0, PIVOT), (.09, .09, .09), brass, beam)
    tube([(0, -.02, PIVOT), (0, -.02, PIVOT+.8)], .034, steel, [1, .2], parent=beam)
    ball((0, -.04, PIVOT), (.16, .16, .16), brass, beam)
    ball((0, -.19, PIVOT), (.06, .04, .06), steel, beam)
    # A pan hangs from a hook at the pivot; the phone slides it to the beam's end.
    drop, rad = 1.75, .82
    for count in range(11):
        g = empty(f'pan{count}'); pans.append(g)
        zp = PIVOT-drop
        dish = lathe('dish', [(E, zp), (rad*.6, zp+.01), (rad*.9, zp+.07), (rad, zp+.19), (rad+.02, zp+.2), (rad-.02, zp+.165), (rad*.86, zp+.09), (rad*.6, zp+.05), (E, zp+.04)], closed=False)
        dish.data.materials.append(brass); dish.parent = g
        ring(rad, zp+.195, .028, brass).parent = g
        for a in (math.radians(x) for x in (-90+55, -90-55, 90)):
            end = Vector((rad*math.cos(a), rad*math.sin(a), zp+.2)); top = Vector((0, 0, PIVOT-.14))
            k = int((top-end).length/.085)
            for i in range(k+1): ball(tuple(end.lerp(top, i/k)), (.026, .026, .036), brass, g)
        tube([(0, 0, PIVOT-.14), (0, 0, PIVOT-.04)], .022, brass, parent=g)
        # The heap: two coins a step, in three stacks and then leaning on them.
        rnd = random.Random(11); s = 1.12; th = COIN_T*s*1.5
        spots = [(0, .4), (-.34, -.12), (.34, -.12)]  # clear of each other: overlaps leave black slivers
        for i in range(count*2):
            x, y = spots[i % 3]
            o = add_coin((x+rnd.uniform(-.012, .012), y+rnd.uniform(-.012, .012), zp+.05+th*(i//3+.5)), rot=(0, 0, rnd.uniform(0, 6)), parent=g, scale=s)
            o.scale = (s, s, s*1.5)
    groups = [stand, beam]+pans
    for name, g in [('act-scale-stand', stand), ('act-scale-beam', beam)]+[(f'act-scale-pan-{i}', p) for i, p in enumerate(pans)]:
        show(g, groups); view((0, 0, CENTRE), WIDE, TALL, 1100, ELEV, ground=g is stand)
        shoot(f'{out}/{name}.png', foot=(.5, .056) if g is stand else None, pool=(.25, .075))
    show(None, groups)


# ---- the coin tube

N, PITCH, THICK = 44, .15, .128


def acetate():
    """The pails' clear tinted stuff, laid on its side."""
    glass = bpy.data.materials.new('acetate'); glass.use_nodes = True
    nt = glass.node_tree; nt.nodes.clear(); N_ = nt.nodes.new; L = nt.links.new
    clear, body, gloss = N_('ShaderNodeBsdfTransparent'), N_('ShaderNodeBsdfPrincipled'), N_('ShaderNodeBsdfGlossy')
    body.inputs['Roughness'].default_value = .25; gloss.inputs['Roughness'].default_value = .06
    m1, m2, fr, end = N_('ShaderNodeMixShader'), N_('ShaderNodeMixShader'), N_('ShaderNodeFresnel'), N_('ShaderNodeOutputMaterial')
    fr.inputs['IOR'].default_value = 1.45
    geo, inv, mul = N_('ShaderNodeNewGeometry'), N_('ShaderNodeMath'), N_('ShaderNodeMath')
    inv.operation = 'SUBTRACT'; inv.inputs[0].default_value = 1; mul.operation = 'MULTIPLY'
    L(geo.outputs['Backfacing'], inv.inputs[1]); L(inv.outputs[0], mul.inputs[0]); L(fr.outputs[0], mul.inputs[1]); L(mul.outputs[0], m2.inputs[0])
    L(clear.outputs[0], m1.inputs[1]); L(body.outputs[0], m1.inputs[2]); L(m1.outputs[0], m2.inputs[1]); L(gloss.outputs[0], m2.inputs[2]); L(m2.outputs[0], end.inputs[0])

    def tint(h, strength):
        c = srgb(h)[:3]; top = max(c)
        clear.inputs[0].default_value = tuple(.76+.24*(x/top)**.5 for x in c)+(1,)
        body.inputs['Base Color'].default_value = (*c, 1); m1.inputs[0].default_value = strength
    return glass, tint


def tubes():
    g, coins = empty('tube'), empty('coins')
    length = N*PITCH; R = .34
    glass, tint = acetate()
    shell = lathe('shell', [(R, -length/2-.02), (R, length/2+.02)], closed=False, smooth=True)
    shell.data.materials.append(glass); shell.parent = g; shell.rotation_euler = (0, math.pi/2, 0)
    caps = []
    for s in (-1, 1):
        cap = lathe('cap', [(E, -.1), (R+.02, -.1), (R+.05, -.07), (R+.05, .07), (R+.02, .1), (E, .1)], closed=False, smooth=False)
        cap.data.materials.append(steel); caps.append(cap); cap.parent = g; cap.rotation_euler = (0, math.pi/2, 0); cap.location = (s*(length/2+.11), 0, 0)
    rnd = random.Random(5)
    for i in range(N):
        o = add_coin((-length/2+PITCH*(i+.5), rnd.uniform(-.008, .008), rnd.uniform(-.012, .004)), parent=coins)
        o.rotation_mode = 'ZYX'; o.rotation_euler = (0, math.pi/2+rnd.uniform(-.04, .04), rnd.uniform(0, 6))  # spun on its own axis, then stood on edge
        o.scale = (1.14, 1.14, THICK/COIN_T)
    wide, tall = length+.5, .84
    # The phone needs: the first coin starts this far in, and each takes this share of the width.
    print(f'tube: left {(wide-length)/2/wide:.5f} step {PITCH/wide:.5f} aspect {wide/tall:.4f}')
    view((0, 0, 0), wide, tall, 1140, 12, ground=False)
    area((0, -3, 1.2), (0, 0, 0), 9, 1.5, 90)
    front = sc.collection.objects[-1]
    cap_metal, cm = material('capmetal', **{'Metallic': .85, 'Roughness': .24})
    for name, h, strength in [(t, t, .045) for t in TINTS]+[('over', 'D81E18', .32)]:
        cm.inputs['Base Color'].default_value = srgb('#'+h)
        for c in caps: c.data.materials[0] = cap_metal
        for full in (False, True):
            tint('#'+h, strength if not full or name == 'over' else .004)
            for o in g.children_recursive: o.hide_render = False
            for o in coins.children_recursive: o.hide_render = not full
            shoot(f'{out}/act-tube-{name}-{"full" if full else "empty"}.png', foot=None)
    for o in [*g.children_recursive, *coins.children_recursive]: o.hide_render = True
    bpy.data.objects.remove(front)


# ---- map pins: an enamel disc in a brass bezel, seen almost from above, flat enough to print on

def pins():
    g = empty('pin')
    enamel, eb = material('enamel', **{'Roughness': .16, 'Coat Weight': .8, 'Coat Roughness': .05})
    bez = lathe('bezel', [(E, 0), (.94, 0), (1.0, .05), (1.0, .14), (.95, .2), (.87, .2), (.83, .15), (.83, .1), (E, .1)], closed=False)
    bez.data.materials.append(brass); bez.parent = g
    face = lathe('face', [(E, .1), (.83, .1), (.83, .14), (.78, .165), (.5, .19), (E, .2)], closed=False); face.data.materials.append(enamel); face.parent = g
    ring(.755, .17, .014, brass).parent = g
    view((0, 0, .1), 2.16, 2.16, 264, 76, ground=False)
    for t in TINTS:
        eb.inputs['Base Color'].default_value = tuple(x*.5 for x in srgb('#'+t)[:3])+(1,)
        for o in g.children_recursive: o.hide_render = False
        shoot(f'{out}/act-pin-{t}.png', foot=None)
    for o in g.children_recursive: o.hide_render = True


# ---- the line's cursor: a slide rule's glass runner, brass top and bottom, a hairline between

def cursor():
    g = empty('cursor'); H = 3.4
    for s in (-1, 1): box((.05, .08, H-.28), (s*.31, 0, H/2), brass, .02, g)
    for z in (.1, H-.1):
        box((.78, .16, .2), (0, 0, z), brass, .05, g)
        for x in (-.27, .27): ball((x, -.09, z), (.04, .02, .04), steel, g)
    box((.014, .01, H-.36), (0, -.025, H/2), material('hair', **{'Base Color': srgb('#A3271F'), 'Roughness': .4})[0], .002, g)
    view((0, 0, H/2), .86, H+.06, 172, 4, ground=False)
    shoot(f'{out}/act-cursor.png', foot=None)
    for o in g.children_recursive: o.hide_render = True


# ---- the chrome clip that holds the statement's sheets

def clip():
    g = empty('clip')
    prof = [(-.12, -.24), (-.2, -.1)]+arc((0, .08), .22, math.pi*1.05, math.pi*.2, 12)+[(.2, -.02)]
    n = len(prof); v = [(x, y, z) for x in (-.9, .9) for y, z in prof]
    me = bpy.data.meshes.new('jaw'); me.from_pydata(v, [], [(i, i+1, n+i+1, n+i) for i in range(n-1)])
    o = link(bpy.data.objects.new('jaw', me), steel, g)
    m1 = o.modifiers.new('s', 'SOLIDIFY'); m1.thickness = .06; m2 = o.modifiers.new('b', 'BEVEL'); m2.width = .03; m2.segments = 4
    for p in me.polygons: p.use_smooth = True
    loop = [(.3*math.cos(a), -.2-.05*math.sin(a), .48+.26*math.sin(a)) for a in [math.pi*i/24 for i in range(25)]]
    tube([(.42, -.19, .02)]+loop+[(-.42, -.19, .02)], .04, steel, parent=g)
    for x in (-.42, .42): ball((x, -.19, .02), (.06, .05, .06), steel, g)
    dark = box((4, .1, .9), (0, -3, -.5), material('card', **{'Base Color': (.02, .02, .02, 1), 'Roughness': 1})[0])
    dark.visible_camera = dark.visible_shadow = False
    view((0, 0, .24), 2.0, 1.15, 420, 16, ground=False)
    shoot(f'{out}/act-clip.png', foot=None)
    bpy.data.objects.remove(dark)
    for o in g.children_recursive: o.hide_render = True


for s in want: globals()[s]()
