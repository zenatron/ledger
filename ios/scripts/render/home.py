"""The Ledger and purchase pages' things: a wrapped gift for a sealed purchase,
an hourglass for one being slept on, a paperclip for a photo and the walnut of
the till.

python home.py <out> [names] [size] [samples]"""
import os, sys
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from studio import *

out = sys.argv[1]
names = ['gift', 'hourglass-0', 'hourglass-25', 'hourglass-50', 'hourglass-75', 'hourglass-100', 'paperclip', 'till-walnut']
want = sys.argv[2].split(',') if len(sys.argv) > 2 and sys.argv[2] else names
size = int(sys.argv[3]) if len(sys.argv) > 3 else 540
samples = int(sys.argv[4]) if len(sys.argv) > 4 else 192
cam = stage((0, 0, .8), 92, size, samples, aspect=1.0, elevation=22)
sc.render.use_persistent_data = False


def group(name):
    o = bpy.data.objects.new(name, None); link(o); return o


def block(dims, loc, mat, parent, bevel=.05):
    bpy.ops.mesh.primitive_cube_add(size=1, location=loc); o = bpy.context.object; o.scale = dims
    bpy.ops.object.transform_apply(location=False, rotation=False, scale=True)
    m = o.modifiers.new('b', 'BEVEL'); m.width = bevel; m.segments = 6; o.data.materials.append(mat); o.parent = parent
    for q in o.data.polygons: q.use_smooth = True
    o.modifiers.new('n', 'WEIGHTED_NORMAL')
    return o


def strip(points, width, mat, parent, axis=(0, 1, 0)):
    """A flat ribbon along the points, as wide along `axis`."""
    a = Vector(axis)*width/2; v = []
    for p in points: v += [tuple(Vector(p)-a), tuple(Vector(p)+a)]
    f = [(2*i, 2*i+1, 2*i+3, 2*i+2) for i in range(len(points)-1)]
    me = bpy.data.meshes.new('ribbon'); me.from_pydata(v, [], f)
    for p in me.polygons: p.use_smooth = True
    o = link(bpy.data.objects.new('ribbon', me), mat, parent)
    s = o.modifiers.new('s', 'SOLIDIFY'); s.thickness = .022; s.offset = 0
    return o


def gift():
    g = group('gift')
    wrap, _ = material('wrap', **{'Base Color': srgb('#54207F'), 'Roughness': .34, 'Coat Weight': .4})
    silk, _ = material('silk', **{'Base Color': srgb('#E9B44C'), 'Roughness': .24, 'Metallic': .75})
    w, d, h = 1.34, 1.34, .9
    block((w, d, h), (0, 0, h/2), wrap, g, .035)
    block((w+.09, d+.09, .28), (0, 0, h+.1), wrap, g, .035)
    top = h+.24
    # The ribbon goes under and over, both ways.
    for dims in ((.24, d+.11, .02), (w+.11, .24, .02)):
        block(dims, (0, 0, top+.004), silk, g, .006)
    for s in (-1, 1):
        block((.24, .02, h), (0, s*(d/2+.006), h/2), silk, g, .004); block((.24, .02, .29), (0, s*(d/2+.052), h+.1), silk, g, .004)
        block((.02, .24, h), (s*(w/2+.006), 0, h/2), silk, g, .004); block((.02, .24, .29), (s*(w/2+.052), 0, h+.1), silk, g, .004)
    # A bow: two loops, two tails and the knot.
    for s in (-1, 1):
        pts = []
        for i in range(41):
            t = i/40*2*math.pi
            x = .31*(1-math.cos(t)); z = .17*math.sin(t)+.13*(1-math.cos(t))*.9
            pts.append((s*x, -.02*s*math.sin(t), top+.05+z))
        o = strip(pts, .23, silk, g)
        tail = [(s*(.05+.5*u), -.55*u, top+.06-.02*u+.05*math.sin(u*math.pi)) for u in [i/16 for i in range(17)]]
        strip(tail, .2, silk, g, axis=(.75, s*.66, 0))
    ball((0, 0, top+.1), (.14, .17, .11), silk, g)
    g.rotation_euler = (0, 0, math.radians(28)); g.scale = (.92,)*3
    return g


def glass():
    m = bpy.data.materials.new('glass'); m.use_nodes = True; t = m.node_tree; t.nodes.clear(); N, L = t.nodes.new, t.links.new
    lw, clear, shine, mix, o = N('ShaderNodeLayerWeight'), N('ShaderNodeBsdfTransparent'), N('ShaderNodeBsdfGlossy'), N('ShaderNodeMixShader'), N('ShaderNodeOutputMaterial')
    lw.inputs['Blend'].default_value = .5; shine.inputs['Color'].default_value = (.82, .9, .93, 1); shine.inputs['Roughness'].default_value = .06
    ramp = N('ShaderNodeValToRGB'); e = ramp.color_ramp.elements; e[0].position, e[1].position = .1, 1; e[0].color, e[1].color = (.05, .05, .05, 1), (.85, .85, .85, 1)
    L(lw.outputs['Facing'], ramp.inputs[0]); L(ramp.outputs[0], mix.inputs[0]); L(clear.outputs[0], mix.inputs[1]); L(shine.outputs[0], mix.inputs[2]); L(mix.outputs[0], o.inputs[0])
    return m


def hourglass(passed):
    g = group(f'hourglass-{passed}'); f = passed/100
    sand, _ = material(f'sand{passed}', **{'Base Color': srgb('#D08A24'), 'Roughness': .85})
    lo, mid, hi = .2, 1.02, 1.84
    half = mid-lo
    # Inner radius against height above the lower plate.
    def radius(z):
        u = abs(z-mid)/half  # 0 at the neck, 1 at a plate
        return .05+.5*math.sin(min(u/.72, 1)*math.pi/2)**1.6 if u < .72 else .55-.2*((u-.72)/.28)**2
    zs = [lo+(hi-lo)*i/90 for i in range(91)]
    o = lathe('bulbs', [(radius(z), z) for z in zs], closed=False); o.data.materials.append(glass()); o.parent = g
    # Above: what is left, sunk in the middle where it runs out.
    left = 1-f
    if left > .01:
        top = mid+.62*left**.8
        prof = [(E, mid+.02)] + [(radius(z)-.02, z) for z in [mid+.02+(top-mid-.02)*i/30 for i in range(31)]]
        r = prof[-1][0]; dip = min(.14, (top-mid)*.45)
        prof += [(r*k, top-dip*(1-k*k)) for k in (.85, .65, .45, .25, .1)] + [(E, top-dip)]
        o = lathe('above', prof, closed=False); o.data.materials.append(sand); o.parent = g
    # Below: a heap that rises and spreads.
    if f > .01:
        base = lo+.02; fill = .34*f**.9; peak = .2*min(1, f*3)
        prof = [(E, base)] + [(radius(z)-.02, z) for z in [base+fill*i/20 for i in range(21)]]
        r = prof[-1][0]
        prof += [(r*k, base+fill+peak*(1-k)) for k in (.8, .6, .4, .2)] + [(E, base+fill+peak)]
        o = lathe('below', prof, closed=False); o.data.materials.append(sand); o.parent = g
    if 0 < f < 1:
        tube([(0, 0, mid+.02), (0, 0, lo+.34*f**.9+.2*min(1, f*3))], .014, sand, parent=g)
    ring(.085, mid, .032, gold).parent = g
    matte = walnut.copy()  # the glaze would mirror the lights as a white disc
    b = next(n for n in matte.node_tree.nodes if n.type == 'BSDF_PRINCIPLED'); b.inputs['Roughness'].default_value = .5; b.inputs['Coat Weight'].default_value = .08
    for z0, z1 in ((0, lo), (hi, hi+.2)):
        d = lathe('plate', [(E, z0)] + arc((.7, z0+.05), .05, -math.pi/2, 0) + arc((.7, z1-.05), .05, 0, math.pi/2) + [(E, z1)], closed=False)
        d.data.materials.append(matte); d.parent = g
        ring(.66, z1 if z0 == 0 else z0, .022, gold).parent = g
    for k in range(3):
        a = math.radians(90+120*k+8); x, y = .64*math.cos(a), .64*math.sin(a)
        tube([(x, y, lo-.02), (x, y, hi+.02)], .045, gold, parent=g)
        for z in (lo+.14, mid, hi-.14): ball((x, y, z), (.075, .075, .05), gold, g)
    g.scale = (.86,)*3
    return g


def paperclip():
    g = group('paperclip')
    def turn(cx, cz, r, a0, a1): return [(cx+r*math.cos(a0+(a1-a0)*i/24), 0, cz+r*math.sin(a0+(a1-a0)*i/24)) for i in range(25)]
    path = [(-.13, 0, 1.25)] + [(-.13, 0, .42)] + turn(.05, .42, .18, math.pi, 2*math.pi) + turn(-.04, 1.4, .27, 0, math.pi) + turn(.01, .25, .32, math.pi, 2*math.pi) + [(.33, 0, 1.18)]
    tube(path, .04, steel, parent=g)
    return g


made = {'gift': gift, 'paperclip': paperclip} | {f'hourglass-{p}': (lambda p=p: hourglass(p)) for p in (0, 25, 50, 75, 100)}
groups = {n: made[n]() for n in names if n in made}
ground = next(o for o in sc.collection.objects if o.type == 'MESH' and o.is_shadow_catcher)
for n in want:
    for k, g in groups.items():
        for o in g.children_recursive: o.hide_render = k != n
    ground.hide_render = n in ('paperclip', 'till-walnut')
    c = sc.camera
    if n == 'till-walnut':
        for o in groups.values():
            for x in o.children_recursive: x.hide_render = True
        bpy.ops.mesh.primitive_plane_add(size=1, location=(0, 0, 0)); o = bpy.context.object; o.scale = (8, 5, 1); o.data.materials.append(walnut)
        c.data.type = 'ORTHO'; c.data.ortho_scale = 3.6; c.location = (0, 0, 9); c.rotation_euler = (0, 0, 0)
        sc.render.resolution_x, sc.render.resolution_y = size*2, size
        shoot(f'{out}/{n}.png', foot=None)
    elif n == 'paperclip':
        c.data.type = 'ORTHO'; c.data.ortho_scale = 1.9; c.location = (0, -9, .8); c.rotation_euler = (math.pi/2, 0, 0)
        sc.render.resolution_x, sc.render.resolution_y = size//2, size
        shoot(f'{out}/{n}.png', foot=None)
    elif n == 'gift':
        sc.render.resolution_x = sc.render.resolution_y = size
        c.data.lens = 122; c.data.shift_y = 0
        shoot(f'{out}/{n}.png', foot=(.5, .15), pool=(.5, .14))
    else:
        sc.render.resolution_x = sc.render.resolution_y = size
        c.data.lens = 108; c.data.shift_y = .03
        shoot(f'{out}/{n}.png', foot=(.5, .08), pool=(.4, .09))
