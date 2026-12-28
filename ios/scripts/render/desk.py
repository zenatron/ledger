"""The desk's own things: the pencil that marks a statement, the bank plug in
its three states, the sign-in still life (Harmony on a closed ledger) and the
coin dish the widget shows.

python desk.py <out> [names] [size] [samples]
then: desk-catalog.sh <out> to file them in the app and the widget."""
import os, random, sys
here = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, here)

out = sys.argv[1]
want = sys.argv[2].split(',') if len(sys.argv) > 2 and sys.argv[2] else ['pencil', 'plug', 'signin', 'dish']
size = int(sys.argv[3]) if len(sys.argv) > 3 else 720
samples = int(sys.argv[4]) if len(sys.argv) > 4 else 160

# Harmony as harmony.py builds her: everything up to where it starts posing and shooting.
argv, sys.argv, mine = sys.argv, [sys.argv[0], out], (want, size, samples)
exec(open(os.path.join(here, 'harmony.py')).read().split('POSES = {')[0])
sys.argv = argv
want, size, samples = mine
from mathutils import Matrix, Vector
harmony = list(sc.collection.objects)


def group(name, parent=None):
    o = bpy.data.objects.new(name, None); link(o, parent=parent); return o


def box(dims, loc, mat, bevel=.03, parent=None):
    bpy.ops.mesh.primitive_cube_add(size=1, location=loc); o = bpy.context.object; o.scale = dims
    bpy.ops.object.transform_apply(location=False, rotation=False, scale=True)
    m = o.modifiers.new('b', 'BEVEL'); m.width = bevel; m.segments = 5
    o.data.materials.append(mat)
    for p in o.data.polygons: p.use_smooth = True
    o.modifiers.new('n', 'WEIGHTED_NORMAL')
    if parent: o.parent = parent
    return o


def turned(profile, mat, parent=None, seg=96, smooth=True):
    o = lathe('turned', profile, seg=seg, smooth=smooth, closed=False); o.data.materials.append(mat)
    if parent: o.parent = parent
    return o


def mat(name, colour, rough=.35, metal=0, coat=0, **kw):
    return material(name, **{'Base Color': srgb(colour), 'Roughness': rough, 'Metallic': metal, 'Coat Weight': coat}, **kw)[0]


brass = mat('brass', '#D9B062', .22, 1)
dullbrass = mat('dullbrass', '#A8854A', .36, 1)
lacquer = mat('lacquer', '#1E5E3A', .24, coat=1)
cedar = mat('cedar', '#C98F5E', .6)
graphite = mat('graphite', '#3A3B40', .28, .8)
eraser = mat('eraser', '#B4503C', .7)
bakelite = mat('bakelite', '#24201E', .2, coat=1)
cloth = mat('cord', '#3B2A20', .75)
hole = mat('hole', '#0B0908', .9)
board = mat('board', '#2F4A38', .55)
leather = mat('leather', '#6E2A1E', .4, coat=.4)
leaves = mat('leaves', '#EFE6D2', .8)
silk = mat('silk', '#A3271F', .45, coat=.5)


def pencil(parent=None, length=4.2):
    """Lying along x, point to the left."""
    g = group('pencil', parent); r = .15
    def along(o): o.data.transform(Matrix.Rotation(math.radians(30), 4, 'Z')); o.rotation_euler = (0, math.radians(90), 0); o.parent = g
    x0 = -length/2
    for o in (turned([(.045, x0+.16), (r*.98, x0+.62)], cedar, seg=6, smooth=False),
              turned([(E, x0), (.045, x0+.16)], graphite, seg=24),
              turned([(r, x0+.6), (r, length/2-.55), (E, length/2-.55)], lacquer, seg=6, smooth=False),
              turned([(r*1.04, length/2-.56), (r*1.04, length/2-.2)], steel, seg=48),
              turned([(r*.98, length/2-.2)] + arc((0, length/2-.07), r*.95, 0, math.pi/2, 8), eraser, seg=48)):
        along(o)
    for z in (length/2-.5, length/2-.42, length/2-.28):
        t = ring(r*1.05, z, .012, brass); along(t)
    return g


def plug(state):
    g = group('plug-' + state); H = .62
    # The socket: a walnut block, a brass face with two holes, and a lamp on top.
    box((.7, 1.0, 1.24), (.8, 0, .62), walnut, .09, g)
    box((.08, .74, .86), (.43, 0, H), brass, .03, g)
    for y in (-.14, .14): box((.02, .07, .2), (.386, y, H), hole, .008, g)
    for y, z in ((-.27, H+.33), (.27, H+.33), (-.27, H-.33), (.27, H-.33)):
        ball((.385, y, z), (.02, .035, .035), steel, g)
    lit = {'on': ('#0B8F34', 2.2), 'off': ('#4A453E', 0), 'attention': ('#D86F00', 2.6)}[state]
    lamp = material('lamp-' + state, **{'Base Color': srgb(lit[0]), 'Roughness': .08, 'Coat Weight': 1,
                                        'Emission Color': srgb(lit[0]), 'Emission Strength': lit[1]*.4})[0]
    turned([(.21, 1.24), (.21, 1.31), (.15, 1.33)], brass, g).location = (.74, 0, 0)
    turned([(.15, 1.32)] + arc((0, 1.38), .15, 0, math.pi/2, 10), lamp, g).location = (.74, 0, 0)
    # The plug: a bakelite barrel with brass collar and two prongs, on a cloth cord.
    front, z, tip = {'on': (.385, H, 0), 'attention': (.16, H-.02, 4), 'off': (-.22, .29, 9)}[state]
    p = group('barrel', g); p.location = (front, -.0 if state != 'off' else -.12, z); p.rotation_euler = (0, math.radians(tip), math.radians(0 if state != 'off' else 12))
    body = turned([(E, -.03), (.25, -.03), (.29, .02), (.29, .34), (.24, .4), (.2, .62), (.11, .7), (.09, .86), (E, .86)], bakelite, p)
    body.rotation_euler = (0, math.radians(-90), 0)
    for zz, rr in ((.03, .292), (.33, .292)):
        t = ring(rr, zz, .022, brass); t.rotation_euler = (0, math.radians(-90), 0); t.parent = p
    for y in (-.14, .14): box((.34, .05, .15), (0, 0, 0), brass, .012, p).location = (.17, y, 0)
    bpy.context.view_layer.update()
    a = p.matrix_world @ Vector((-.84, 0, 0))
    pts = []
    c1 = Vector((a.x-.55, a.y, a.z)); c2 = Vector((-1.2, -.3, .02)); end = Vector((-2.9, .25, .06))
    for i in range(33):
        t = i/32; q = (1-t)**3*a + 3*(1-t)**2*t*c1 + 3*(1-t)*t*t*c2 + t**3*end; q.z = max(q.z, .07); pts.append(tuple(q))
    tube(pts, .065, cloth, parent=g)
    g.rotation_euler = (0, 0, math.radians(-4))
    return g


def ledger():
    """A closed account book: cloth boards, leather spine, brass corners, a ribbon."""
    g = group('ledger'); w, d, h = 2.7, 2.05, .5
    box((w, d, .085), (0, 0, .043), board, .03, g)
    box((w, d, .085), (0, 0, h-.043), board, .03, g)
    box((w-.14, d-.1, h-.14), (.02, 0, h/2), leaves, .015, g)
    for i in range(7):
        z = .1+i*(h-.2)/6
        tube([(-w/2+.2, -d/2+.048, z), (w/2-.05, -d/2+.048, z)], .004, dullbrass, parent=g)
    box((.3, d+.02, h+.02), (-w/2+.1, 0, h/2), leather, .12, g)
    for x in (-w/2+.16, -w/2+.23): box((.022, d+.03, h+.03), (x, 0, h/2), brass, .008, g)
    for sx in (1,):
        for sy in (-1, 1):
            v = [(sx*w/2+sx*.012, sy*(d/2+.012)), (sx*(w/2-.34), sy*(d/2+.012)), (sx*w/2+sx*.012, sy*(d/2-.34))]
            me = bpy.data.meshes.new('corner'); me.from_pydata([(x, y, h+.006) for x, y in v], [], [(0, 1, 2)])
            o = link(bpy.data.objects.new('corner', me), brass, g); s = o.modifiers.new('s', 'SOLIDIFY'); s.thickness = .02; s.offset = 0
    tube([(.55, -.2, .3), (.62, -d/2-.04, .28), (.68, -d/2-.16, .12), (.8, -d/2-.3, .012)], .03, silk, [3, 3, 3, 2], g)
    g.rotation_euler = (0, 0, math.radians(-12))
    return g


def signin():
    g = group('signin'); book = ledger(); book.parent = g
    top = .5
    perch = group('perch', g); perch.location = (-.22, .12, top)
    for o in harmony:
        if o.parent is None: o.parent = perch
    rnd = random.Random(5); s = 1.25
    for x, y, n in ((.78, .22, 7), (1.02, -.26, 3)):
        for i in range(n): add_coin((x+rnd.uniform(-.02, .02), y+rnd.uniform(-.02, .02), top+COIN_T*s*(i+.5)), rot=(0, 0, rnd.uniform(0, 6)), parent=g, scale=s)
    add_coin((-1.45, -1.05, COIN_T*.7), rot=(0, 0, 1), parent=g, scale=1.25)
    p = pencil(g, 2.3); p.location = (.45, -1.45, .13); p.rotation_euler = (0, 0, math.radians(-13)); p.scale = (.85,)*3
    return g


def dish(state):
    """What's left, in a walnut dish: plenty, a little, or nothing."""
    g = group('dish-' + state)
    turned([(E, .02), (1.1, .02), (1.18, .09), (1.2, .26), (1.14, .3), (1.07, .27), (1.0, .14), (E, .12)], walnut, g, seg=128)
    ring(1.17, .29, .022, brass).parent = g
    rnd = random.Random(2); s = 1.6; th = COIN_T*s
    stacks = {'clear': ((-.5, .18, 8), (.08, .36, 12), (.5, -.04, 6), (-.12, -.3, 3)), 'tight': ((-.05, .08, 2),), 'over': ()}[state]
    for x, y, n in stacks:
        for i in range(n): add_coin((x+rnd.uniform(-.025, .025), y+rnd.uniform(-.025, .025), .13+th*(i+.5)), rot=(0, 0, rnd.uniform(0, 6)), parent=g, scale=s)
    return g


builds = {}
if 'pencil' in want: builds['pencil'] = pencil()
for n in ('on', 'off', 'attention'):
    if 'plug' in want: builds['plug-' + n] = plug(n)
if 'signin' in want:
    builds['signin'] = signin()
else:
    for o in harmony: o.hide_render = True
for n in ('clear', 'tight', 'over'):
    if 'dish' in want: builds['coins-' + n] = dish(n)


def only(g):
    for k, h in builds.items():
        for o in h.children_recursive: o.hide_render = k != g
    if 'signin' not in builds or g != 'signin':
        for o in harmony: o.hide_render = True


# The coin's own mesh stays out of the picture.
def camera(target, lens, width, aspect, elevation, swing=0, ground=True):
    for o in [o for o in sc.collection.objects if o.type in ('LIGHT', 'CAMERA') or o.name.startswith('Plane')]:
        bpy.data.objects.remove(o)
    stage(target, lens, width, samples, aspect=aspect, elevation=elevation, swing=swing, ground=ground)


for name in builds:
    only(name)
    if name == 'pencil':
        builds[name].location = (0, 0, .15)
        camera((0, 0, .12), 66, size, .14, 62)
        shoot(f'{out}/pencil.png', foot=(.5, .3), pool=(.52, .5))
    elif name.startswith('plug'):
        camera((-.12, 0, .68), 84, size, .66, 17, -.62)
        shoot(f'{out}/{name}.png', foot=(.56, .24), pool=(.5, .26))
    elif name == 'signin':
        camera((-.08, -.2, 1.13), 74, size, .96, 19, -.12)
        head = bpy.data.objects['head']
        for pose, (pitch, tilt, turn), shut, carry in (('signin', (3, 4, -30), False, False), ('signin-blink', (3, 4, -30), True, False), ('signin-found', (4, -6, -26), False, True)):
            head.rotation_euler = (math.radians(pitch), math.radians(tilt), math.radians(turn))
            for o in eyes: o.hide_render = shut
            for o in lids: o.hide_render = not shut
            prize.hide_render = not carry
            shoot(f'{out}/{pose}.png', foot=(.5, .17), pool=(.5, .2))
    else:
        camera((0, 0, .46), 104, size//2, .82, 30)
        shoot(f'{out}/{name}.png', foot=(.5, .3), pool=(.48, .26))
