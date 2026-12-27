"""The desk things: a walnut approval stamp, statements in a chrome clip, a
few stacks of coins, and the pay envelope, sealed and open.

python objects.py <out> [names] [size] [samples]"""
import os, random, sys
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from studio import *

out = sys.argv[1]
want = sys.argv[2].split(',') if len(sys.argv) > 2 and sys.argv[2] else ['stamp', 'statements', 'stacks', 'envelope-sealed', 'envelope-open']
size = int(sys.argv[3]) if len(sys.argv) > 3 else 560
samples = int(sys.argv[4]) if len(sys.argv) > 4 else 160
stage((0, 0, .8), 92, size, samples, aspect=1.0, elevation=22)

rubber, _ = material('rubber', **{'Base Color': srgb('#1E5E3A'), 'Roughness': .6})


def group(name):
    o = bpy.data.objects.new(name, None); link(o); return o


def stamp():
    g = group('stamp')
    # A turned handle: ball, neck, skirt; a chrome collar; a round base with its rubber.
    prof = [(E, 1.98)] + arc((0, 1.62), .36, math.pi/2, -.75, 16) + [(.17, 1.2), (.15, 1.05), (.17, .9), (.27, .72), (.42, .58), (.5, .5), (.5, .44), (E, .44)]
    h = lathe('handle', prof, closed=False); h.data.materials.append(walnut); h.parent = g
    for r, z, t in ((.52, .44, .035), (.185, 1.13, .028)): ring(r, z, t, steel).parent = g
    # An oblong block, the shape of the mark it leaves, with its rubber beneath.
    for (w, d, h, z), mat, r in (((2.1, 1.12, .28, .29), walnut, .07), ((2.0, 1.02, .13, .085), rubber, .025)):
        bpy.ops.mesh.primitive_cube_add(size=1, location=(0, 0, z)); o = bpy.context.object; o.scale = (w, d, h)
        bpy.ops.object.transform_apply(location=False, rotation=False, scale=True)
        m = o.modifiers.new('b', 'BEVEL'); m.width = r; m.segments = 6; o.data.materials.append(mat); o.parent = g
        for q in o.data.polygons: q.use_smooth = True
        o.modifiers.new('n', 'WEIGHTED_NORMAL')
    g.rotation_euler = (0, 0, math.radians(-14))
    g.scale = (.95,)*3
    return g


def page_texture():
    """A bank statement seen from arm's length: a heading, then ruled lines of figures."""
    n, m = 700, 900; a = np.ones((m, n, 3), np.float32)*np.array(srgb('#FBF7EE')[:3], np.float32); ink = np.array(srgb('#3A322A')[:3]); green = np.array(srgb('#0D7A3A')[:3])
    rnd = random.Random(4)
    def bar(x0, x1, y, h, c): a[m-y-h:m-y, x0:x1] = c
    bar(70, 300, 215, 30, ink); bar(70, 210, 262, 12, ink*.5+.35)
    for i in range(12):
        y = 330+i*44
        bar(70, 70+rnd.randint(130, 290), y, 13, ink*.7+.2); w = rnd.randint(55, 105); bar(630-w, 630, y, 13, green if i in (2, 8) else ink); bar(70, 630, y+28, 2, np.array([.55, .52, .46]))
    im = bpy.data.images.new('page', n, m); im.pixels = np.dstack([a**(1/2.2), np.ones((m, n), np.float32)]).ravel(); im.pack(); return im


def statements():
    g = group('statements'); im = page_texture()
    plain, _ = material('plain', **{'Base Color': srgb('#EFE8DA'), 'Roughness': .7})
    face, fb = material('face', **{'Roughness': .7}); t = face.node_tree; ti = t.nodes.new('ShaderNodeTexImage'); ti.image = im; t.links.new(ti.outputs[0], fb.inputs['Base Color'])
    w, h = 1.3, 1.67
    for k, (rot, dx) in enumerate([(-.1, -.03), (.06, .03), (-.015, 0)]):
        # Each sheet bows a little, its foot curling towards you.
        nx, ny = 12, 24; v = []; f = []
        for j in range(ny+1):
            for i in range(nx+1):
                u, s = i/nx-.5, j/ny; y = -.05*k-.16*(1-s)**2.4*(1+.25*k)-.03*math.cos(u*math.pi); v.append((u*w, y, s*h+.05))
        for j in range(ny):
            for i in range(nx): q = j*(nx+1)+i; f.append((q, q+1, q+nx+2, q+nx+1))
        me = bpy.data.meshes.new('sheet'); me.from_pydata(v, [], f); uv = me.uv_layers.new()
        for l in me.loops: q = l.vertex_index; uv.data[l.index].uv = ((q % (nx+1))/nx, (q//(nx+1))/ny)
        for p in me.polygons: p.use_smooth = True
        o = link(bpy.data.objects.new('sheet', me), face if k == 2 else plain, g); s = o.modifiers.new('s', 'SOLIDIFY'); s.thickness = .008
        o.rotation_euler = (0, rot, 0); o.location = (dx, 0, 0)
    # Bulldog clip: a folded chrome jaw and two wire arms.
    top = h+.05
    jaw = [(-.36, y, z) for y, z in ()]
    prof = [(-.17, top-.2), (-.13, top+.12), (0, top+.17), (.1, top+.12), (.07, top-.2)]
    v = [(x, y, z) for x in (-.36, .36) for y, z in prof]; n = len(prof); f = [(i, i+1, n+i+1, n+i) for i in range(n-1)]
    me = bpy.data.meshes.new('jaw'); me.from_pydata(v, [], f); o = link(bpy.data.objects.new('jaw', me), steel, g)
    m1 = o.modifiers.new('s', 'SOLIDIFY'); m1.thickness = .035; m2 = o.modifiers.new('b', 'BEVEL'); m2.width = .02; m2.segments = 4
    for q in (o,): 
        for p in q.data.polygons: p.use_smooth = True
    for y in (-.13, .1):
        k = -1 if y < 0 else 1
        loop = [(.16*math.cos(a), y+k*(.1+.05*math.sin(a)), top+.38+.17*math.sin(a)) for a in [math.pi*i/20 for i in range(21)]]
        tube([(.2, y, top+.1)]+loop+[(-.2, y, top+.1)], .024, steel, parent=g)
    g.rotation_euler = (math.radians(-9), 0, math.radians(-14)); g.location = (0, .1, 0)
    return g


def stacks():
    g = group('stacks'); rnd = random.Random(3); s = 1.35; th = COIN_T*s
    for x, y, n in ((-.72, .16, 5), (0, .3, 10), (.7, .1, 16)):
        for i in range(n): add_coin((x+rnd.uniform(-.02, .02), y+rnd.uniform(-.02, .02), th*(i+.5)), rot=(0, 0, rnd.uniform(0, 6)), parent=g, scale=s)
    # One more on its way, leaning on the shortest.
    add_coin((-.3, -.42, .345), rot=(math.radians(74), 0, math.radians(-16)), parent=g, scale=s)
    return g


def envelope(opened):
    """A manila pay envelope, leaning back a little. Big and plain: it's seen at 44 points."""
    g = group('envelope'); w, h, d = 1.9, 1.28, .16
    paper, pb = material('manila', **{'Base Color': srgb('#E3B877'), 'Roughness': .62})
    inner, _ = material('lining', **{'Base Color': srgb('#A87B42'), 'Roughness': .8})
    wax, _ = material('wax', **{'Base Color': srgb('#A3271F'), 'Roughness': .3, 'Coat Weight': .7})
    def sheet(pts, mat, thick=.022, bevel=.01):
        me = bpy.data.meshes.new('sheet'); me.from_pydata(pts, [], [tuple(range(len(pts)))]); o = link(bpy.data.objects.new('sheet', me), mat, g)
        s = o.modifiers.new('s', 'SOLIDIFY'); s.thickness = thick; s.offset = 0; b = o.modifiers.new('b', 'BEVEL'); b.width = bevel; b.segments = 3
    x = w/2
    sheet([(-x, d/2, 0), (x, d/2, 0), (x, d/2, h), (-x, d/2, h)], inner if opened else paper)
    # The front dips in a shallow V where the flap would sit.
    dip = .3 if opened else 0
    sheet([(-x, -d/2, 0), (x, -d/2, 0), (x, -d/2, h), (0, -d/2-.03, h-dip), (-x, -d/2, h)], paper)
    for s in (-1, 1): sheet([(s*x, -d/2, 0), (s*x, d/2, 0), (s*x, d/2, h), (s*x, -d/2, h)], paper)
    if opened:
        sheet([(-x, d/2, h), (x, d/2, h), (.12, d/2+.16, h+.72), (-.12, d/2+.16, h+.72)], inner)
        for cx, cz, a, k in ((-.42, h+.02, .3, 1.5), (.44, h-.02, -.35, 1.5), (.02, h+.1, .08, 1.7)):
            add_coin((cx, 0, cz), rot=(math.radians(84), a, 0), parent=g, scale=k)
    else:
        sheet([(-x, -d/2-.03, h), (x, -d/2-.03, h), (.14, -d/2-.07, h-.74), (-.14, -d/2-.07, h-.74)], paper)
        o = lathe('seal', [(E, -.05), (.2, -.05), (.235, 0), (.2, .05), (.15, .05), (.14, .03), (E, .03)], closed=False); o.data.materials.append(wax); o.parent = g
        o.location = (0, -d/2-.1, h-.68); o.rotation_euler = (math.radians(90), 0, 0)
    g.rotation_euler = (math.radians(-10), 0, math.radians(-10)); g.location = (0, 0, .02)
    return g


groups = {n: globals()[n]() for n in ('stamp', 'statements', 'stacks')}
groups |= {'envelope-sealed': envelope(False), 'envelope-open': envelope(True)}
for n in want:
    for k, g in groups.items():
        for o in g.children_recursive: o.hide_render = k != n
    # The envelopes are only ever small, so they fill their frame.
    small = n.startswith('envelope'); sc.camera.data.lens, sc.camera.data.shift_y = (135, .11) if small else (92, 0)
    shoot(f'{out}/{n}.png', foot=(.5, .06) if small else (.52, .235), pool=(.46, .075) if small else (.44, .13))
