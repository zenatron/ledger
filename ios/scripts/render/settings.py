"""The small things Settings is made of: a miniature for each room, the banker's
lamp, the desk bell, tins of paint for the accent, a key and a brass nameplate.

python settings.py <out> [names] [size] [samples]

Each has its own size, for where it's shown; a size given overrides them all."""
import os, sys
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from studio import *
import bmesh

out = sys.argv[1]
names = sys.argv[2].split(',') if len(sys.argv) > 2 and sys.argv[2] else None
size = int(sys.argv[3]) if len(sys.argv) > 3 and sys.argv[3] else 0
samples = int(sys.argv[4]) if len(sys.argv) > 4 else 128
BIG = {'lamp-on': 660, 'lamp-off': 660, 'bell': 540, 'bell-down': 540, 'key': 360, 'lock': 360, 'plate': 1200}
cam = stage((0, 0, .8), 112, 200, samples, aspect=1.0, elevation=22)

# The accents of ColorSwatches.accents.
ACCENTS = ['C9700A', 'FF375F', '0D9E3A', '0A84FF', 'BF5AF2', 'FF453A', '1795A9', 'A0860C', 'B4472B', '6E6A61']


def mat(name, hexa, rough=.45, metal=0, coat=0, **kw):
    return material(name, **{'Base Color': srgb(hexa), 'Roughness': rough, 'Metallic': metal, 'Coat Weight': coat, **kw})[0]


brass = mat('brass', '#E2B054', .22, 1)
dull = mat('dull', '#B98C3E', .42, 1)
paper = mat('paper', '#F6F0E2', .75)
manila = mat('manila', '#E3B877', .62)
ink = mat('ink', '#2E251D', .55)
pale = mat('pale', '#8E8376', .7)
red = mat('red', '#B7342A', .3, coat=.6)
green = mat('green', '#16803F', .3, coat=.6)
blue = mat('blue', '#2467A8', .35, coat=.5)
oxblood = mat('oxblood', '#6E2420', .42, coat=.25)
cardface = mat('card', '#1D4B45', .26, coat=.8)
black = mat('black', '#171310', .3, coat=.5)
pencil = mat('pencil', '#F0AE1E', .3, coat=.6)
wood = mat('wood', '#D9A873', .7)
pink = mat('pink', '#E58B8B', .6)


def group(name):
    o = bpy.data.objects.new(name, None); link(o); return o


def smooth(o, width, seg=5):
    if width:
        m = o.modifiers.new('b', 'BEVEL'); m.width = width; m.segments = seg; m.limit_method = 'ANGLE'
    for p in o.data.polygons: p.use_smooth = True
    n = o.modifiers.new('n', 'WEIGHTED_NORMAL'); n.keep_sharp = True
    return o


def box(g, dims, loc, m, bevel=.04, rot=(0, 0, 0)):
    bpy.ops.mesh.primitive_cube_add(size=1); o = bpy.context.object
    o.scale = dims; bpy.ops.object.transform_apply(location=False, rotation=False, scale=True)
    o.location, o.rotation_euler = loc, rot; o.data.materials.append(m); o.parent = g
    return smooth(o, min(bevel, min(dims)*.45))


def prism(g, pts, depth, m, y=0, bevel=.02):
    """A flat shape cut from stock: (x, z) points facing you, `depth` thick, its front at y."""
    b = bmesh.new()
    front = [b.verts.new((x, y, z)) for x, z in pts]
    f = b.faces.new(front)
    r = bmesh.ops.extrude_face_region(b, geom=[f])
    bmesh.ops.translate(b, vec=(0, depth, 0), verts=[v for v in r['geom'] if isinstance(v, bmesh.types.BMVert)])
    bmesh.ops.recalc_face_normals(b, faces=b.faces)
    me = bpy.data.meshes.new('p'); b.to_mesh(me); b.free()
    o = link(bpy.data.objects.new('p', me), m, g)
    return smooth(o, bevel, 3)


def rounded(x, z, w, h, r, n=8):
    pts = []
    for cx, cz, a in ((x+w/2-r, z+h/2-r, 0), (x-w/2+r, z+h/2-r, 1), (x-w/2+r, z-h/2+r, 2), (x+w/2-r, z-h/2+r, 3)):
        pts += arc((cx, cz), r, a*math.pi/2, (a+1)*math.pi/2, n)
    return pts


def circle(x, z, r, n=64):
    return [(x+r*math.cos(2*math.pi*i/n), z+r*math.sin(2*math.pi*i/n)) for i in range(n)]


def turned(g, prof, m, loc=(0, 0, 0), rot=(0, 0, 0), seg=96):
    o = lathe('t', prof, seg=seg, closed=False); o.data.materials.append(m); o.parent = g
    o.location, o.rotation_euler = loc, rot
    e = o.modifiers.new('e', 'EDGE_SPLIT'); e.split_angle = math.radians(35)
    return o


def disc(g, x, z, r, depth, m, y=0, bevel=.02):
    return prism(g, circle(x, z, r), depth, m, y, bevel)


# ---- the rooms


def members():
    g = group('members')
    for k, (x, z, y, tilt, band) in enumerate([(.36, .98, .12, -.13, green), (-.24, .74, -.12, .08, blue)]):
        b = group('badge'); b.parent = g
        prism(b, rounded(0, 0, 1.36, 1.56, .14), .09, paper, 0)
        prism(b, [(-.68, .36), (.68, .36)] + arc((.54, .64), .14, 0, math.pi/2) + arc((-.54, .64), .14, math.pi/2, math.pi), .03, band, -.028, .008)
        disc(b, 0, .06, .23, .03, ink, -.03)
        prism(b, [(-.41, -.52)] + arc((0, -.52), .41, math.pi, 0, 24)[1:-1] + [(.41, -.52)], .03, ink, -.03)
        box(b, (.34, .1, .14), (0, 0, .82), steel, .04)
        tube([(-.1, -.02, .86), (-.1, -.02, 1.0), (.1, -.02, 1.0), (.1, -.02, .86)], .032, steel, parent=b)
        b.location = (x, y, z); b.rotation_euler = (0, tilt, 0)
    g.scale = (.98,)*3; g.location = (0, 0, -.02)
    return g


def categories():
    g = group('categories')
    for k, (z, tab, col) in enumerate([(1.02, .46, blue), (.78, 0, red), (.52, -.46, green)]):
        y = .42-k*.42
        prism(g, rounded(0, z, 1.86, 1.0, .07), .06, manila if k < 2 else paper, y)
        prism(g, [(tab-.34, z+.46), (tab+.34, z+.46), (tab+.28, z+.86), (tab-.28, z+.86)], .065, col, y-.003, .03)
    for i, w in enumerate((1.3, 1.0)):
        box(g, (w, .03, .1), (-.66+w/2, -.445, .68-i*.27), pale, .01)
    g.rotation_euler = (0, 0, math.radians(-8))
    return g


def advanced():
    g = group('advanced')
    # A walnut plate with its scale, and a knurled brass knob set to a mark.
    b = group('dial'); b.parent = g
    disc(b, 0, 0, 1.12, .2, walnut, .02, .06)
    for i in range(9):
        a = math.radians(225-i*33.75)
        o = box(b, (.08, .05, .2), (.93*math.cos(a), 0, .93*math.sin(a)), paper, .02, (0, math.pi/2-a, 0))
    turned(b, [(E, 0), (.72, 0), (.72, .06), (.62, .1), (.62, .12), (E, .12)], dull, rot=(math.pi/2, 0, 0))
    knurl = lathe('knurl', [(E, .12), (.55, .12), (.55, .44), (.49, .5), (E, .5)], seg=144, closed=False)
    me = knurl.data; n = 5
    for i in range(144):
        if i % 4 < 2:
            for j in (1, 2): v = me.vertices[i*n+j]; v.co.x *= .94; v.co.y *= .94
    for p in me.polygons: p.use_smooth = False
    me.materials.append(brass); knurl.parent = b; knurl.rotation_euler = (math.pi/2, 0, 0)
    box(b, (.11, .04, .42), (.14, -.51, .22), ink, .02, (0, math.radians(33), 0))
    b.location = (0, 0, .86)
    return g


def security():
    g = group('security')
    w, h = 1.42, 1.86
    box(g, (w, .1, h), (0, -.22, h/2+.02), oxblood, .04)
    box(g, (w-.1, .36, h-.12), (.05, 0, h/2+.02), paper, .02)
    box(g, (w, .1, h), (0, .22, h/2+.02), oxblood, .04)
    box(g, (.16, .54, h), (-w/2+.04, 0, h/2+.02), oxblood, .07)
    # Brass corners and a clasp on a strap.
    for z, s in ((.02, 1), (h+.02, -1)):
        prism(g, [(w/2+.015, z-.015*s), (w/2-.34, z-.015*s), (w/2+.015, z+.34*s)], .04, brass, -.3, .01)
    box(g, (.46, .08, .3), (w/2-.14, -.3, 1.0), black, .03)
    box(g, (.22, .08, .38), (w/2-.36, -.34, 1.0), brass, .04)
    disc(g, w/2-.36, 1.0, .045, .02, black, -.39, .005)
    for i in range(3):
        box(g, (.1, .06, .08), (-w/2+.04, -.26, .4+i*.56), brass, .02)
    prism(g, [(-.28, .06), (-.12, .06), (-.12, -.26), (-.2, -.18), (-.28, -.26)], .03, red, -.02, .005)
    g.rotation_euler = (0, 0, math.radians(-20)); g.location = (0, 0, .1)
    return g


def reconcile():
    g = group('reconcile')
    s = group('sheet'); s.parent = g
    prism(s, rounded(0, 0, 1.54, 1.9, .06), .06, paper, 0)
    box(s, (.72, .03, .14), (-.28, -.02, .66), ink, .01)
    for i, wd in enumerate((1.14, .92, 1.14)):
        z = .32-i*.3
        box(s, (wd*.66, .03, .08), (-.57+wd*.33, -.02, z), pale, .01)
    prism(s, [(-.5, -.52), (-.28, -.34), (-.1, -.54), (.5, .14), (.7, -.06), (-.09, -.92)], .1, green, -.11, .035)
    s.location = (-.12, .1, .98); s.rotation_euler = (math.radians(-8), 0, 0)
    p = group('pencil'); p.parent = g
    def hexa(z0, z1, r0, r1, m, sg=6):
        turned(p, [(E, z0), (r0, z0), (r1, z1), (E, z1)], m, seg=sg)
    hexa(-.6, .62, .13, .13, pencil); hexa(.62, .9, .13, .04, wood); hexa(.9, 1.0, .04, .002, ink, 24)
    hexa(-.76, -.6, .136, .136, steel, 48); hexa(-.94, -.76, .128, .128, pink, 48)
    p.location = (.7, -.32, .94); p.rotation_euler = (0, math.radians(28), 0)
    return g


def bank():
    g = group('bank')
    c = group('c'); c.parent = g
    w, h = 2.24, 1.42
    prism(c, rounded(0, 0, w, h, .14), .08, cardface, 0, .025)
    prism(c, rounded(-.66, .14, .46, .36, .07), .04, brass, -.035, .012)
    for dz in (-.07, .07): box(c, (.46, .01, .018), (-.66, -.038, .14+dz), dull, .002)
    box(c, (.018, .01, .36), (-.66, -.039, .14), dull, .002)
    for i in range(3):
        for j in range(4): disc(c, -.88+i*.56+j*.11, -.26, .042, .03, paper, -.028, .01)
    box(c, (.76, .03, .09), (-.5, -.02, -.5), paper, .01)
    for x, m in ((.62, brass), (.84, steel)): disc(c, x, -.45, .17, .03, m, -.025-(x > .7)*.012, .008)
    c.location = (0, 0, .86); c.rotation_euler = (math.radians(-10), math.radians(-12), 0)
    return g


def key_shape(g):
    """A brass key lying flat to the eye, bow to the left, pointing right."""
    k = group('key'); k.parent = g
    ringpts = [(-.82+.36*math.cos(2*math.pi*i/48), 0, .36*math.sin(2*math.pi*i/48)) for i in range(49)]
    tube(ringpts, .12, brass, parent=k)
    turned(k, [(E, -.5), (.2, -.5), (.2, -.36), (.13, -.34), (.115, 1.12), (.08, 1.18), (E, 1.18)], brass, rot=(0, math.pi/2, 0))
    prism(k, [(.52, 0), (1.06, 0), (1.06, -.46), (.9, -.46), (.9, -.26), (.76, -.26), (.76, -.42), (.62, -.42), (.62, -.2), (.52, -.2)], .12, brass, -.06, .03)
    return k


def key():
    g = group('key_')
    k = key_shape(g); k.location = (-.02, 0, .95); k.rotation_euler = (0, math.radians(-4), 0)
    g.scale = (.98,)*3
    return g


def api():
    g = group('api')
    k = key_shape(g); k.scale = (.95,)*3; k.location = (.2, -.16, .9); k.rotation_euler = (0, math.radians(34), 0)
    t = group('tag'); t.parent = g
    prism(t, [(-.52, -.66), (.52, -.66), (.52, .34), (.24, .66), (-.24, .66), (-.52, .34)], .07, manila, 0, .025)
    disc(t, 0, .4, .12, .02, brass, -.022, .005); disc(t, 0, .4, .06, .02, black, -.03, .004)
    for i, wd in enumerate((.7, .5)): box(t, (wd, .02, .09), (-.35+wd/2, -.01, -.1-i*.26), pale, .008)
    t.location = (.42, .28, .68); t.rotation_euler = (0, math.radians(14), 0)
    tube([(.42+.09, .24, 1.08), (.1, .16, 1.52), (-.4, -.1, 1.6), (-.5, -.2, 1.34)], .022, red, parent=g)
    return g


def bell_(down):
    g = group('bell' + ('down' if down else ''))
    turned(g, [(E, 0), (1.02, 0), (1.05, .07), (.98, .2), (.9, .23), (E, .23)], walnut)
    dome = [(E, .22)] + [(.86, .22), (.9, .27), (.87, .31), (.82, .36)] + [(.8*math.cos(a), .36+.78*math.sin(a)) for a in [math.pi/2*i/20 for i in range(1, 20)]] + [(E, 1.14)]
    turned(g, dome, steel)
    drop = .11 if down else 0
    turned(g, [(E, 1.1), (.13, 1.1), (.11, 1.17), (E, 1.17)], brass)
    turned(g, [(E, 1.15), (.055, 1.15), (.055, 1.38-drop), (E, 1.38-drop)], steel)
    turned(g, [(E, 1.34-drop), (.19, 1.36-drop), (.21, 1.43-drop), (.16, 1.5-drop), (E, 1.53-drop)], brass)
    g.location = (0, 0, .04)
    return g


def bell(): return bell_(False)
def bell_down(): return bell_(True)


def lamp_(on):
    """A banker's lamp: brass foot and stem, a green glass shade, a pull chain."""
    g = group('lamp' + ('on' if on else 'off'))
    turned(g, [(E, 0), (.66, 0), (.68, .06), (.56, .13), (.22, .17), (.11, .24), (E, .24)], brass)
    tube([(0, .1, .2), (0, .14, .8), (0, .12, 1.3), (0, .02, 1.5)], .06, brass, parent=g)
    glass = mat('shade'+str(on), '#12805A' if on else '#06301F', .07 if on else .18, coat=1 if on else .4, **({'Emission Color': srgb('#4FE08F'), 'Emission Strength': .35} if on else {}))
    r, L_, n, m = .46, 1.82, 32, 48
    v, f = [], []
    for j in range(m+1):
        u = j/m*2-1; k = max(0, 1-abs(u)**10)**.5*.45+.55
        for i in range(n+1):
            a = math.pi*i/n
            v.append((u*L_/2, -.02-r*k*math.cos(a)*1.0, 1.42+r*.82*k*math.sin(a)))
    for j in range(m):
        for i in range(n): q = j*(n+1)+i; f.append((q, q+1, q+n+2, q+n+1))
    me = bpy.data.meshes.new('shade'); me.from_pydata(v, [], f)
    for p in me.polygons: p.use_smooth = True
    # Tipped back, so the bulb shows under its front edge.
    head = group('head'+str(on)); head.parent = g
    head.location = (0, -.02, 1.45); head.rotation_euler = (math.radians(-24), 0, 0)
    for q in me.vertices: q.co.y += .02; q.co.z -= 1.45
    o = link(bpy.data.objects.new('shade', me), glass, head); s = o.modifiers.new('s', 'SOLIDIFY'); s.thickness = .045; s.offset = 0
    for y in (-.02-r*.55, -.02+r*.55): tube([(-L_/2, y+.02, -.03), (L_/2, y+.02, -.03)], .032, brass, parent=head)
    for x in (-L_/2, L_/2):
        ball((x, 0, .01), (.06, .2, .2), brass, parent=head)
    glow, gb = material('glow'+str(on), **({'Base Color': (1, .8, .45, 1), 'Emission Color': (1, .72, .34, 1), 'Emission Strength': 9} if on else {'Base Color': srgb('#D8D2C4'), 'Roughness': .25}))
    bulb = turned(head, [(E, -.7), (.13, -.7), (.15, -.6), (.15, .6), (.13, .7), (E, .7)], glow, loc=(0, -.05, -.03), rot=(0, math.pi/2, 0))
    for i in range(9): ball((.4, -.5, 1.36-i*.075), (.028,)*3, brass, parent=g)
    ball((.4, -.5, .66), (.065, .065, .09), brass, parent=g)
    if on:
        l = bpy.data.lights.new('warm', 'AREA'); l.shape = 'RECTANGLE'; l.size, l.size_y, l.energy, l.color = 1.4, .5, 34, (1, .66, .28)
        lo = link(bpy.data.objects.new('warm', l), parent=g); lo.location = (0, -.05, 1.3)
    g.rotation_euler = (0, 0, math.radians(-8))
    return g


def lamp_on(): return lamp_(True)
def lamp_off(): return lamp_(False)


def lock():
    g = group('lock')
    prism(g, rounded(0, .6, 1.5, 1.16, .2), .46, brass, -.23, .09)
    tube([(-.45, 0, 1.0)] + [(.45*math.cos(a), 0, 1.5+.45*math.sin(a)) for a in [math.pi-math.pi*i/24 for i in range(25)]] + [(.45, 0, 1.0)], .14, steel, parent=g)
    disc(g, 0, .68, .17, .06, black, -.26, .015)
    prism(g, [(-.07, .66), (.07, .66), (.12, .32), (-.12, .32)], .06, black, -.261, .012)
    g.rotation_euler = (0, 0, math.radians(-10))
    return g


def helpbook():
    g = group('helpbook')
    w, h = 1.16, 1.5
    for s in (-1, 1):
        prism(g, [(s*.02, .1), (s*(w+.1), .2), (s*(w+.1), .2+h+.1), (s*.02, .1+h+.1)][::s], .08, blue, .1, .03)
        # A page fanning up from the gutter.
        nx = 16; v = []; f = []
        for i in range(nx+1):
            u = i/nx; y = -.2*math.sin(min(1, u*1.25)*math.pi*.8)*(1-u*.35)+.04; z0 = .16+.09*u
            v += [(s*u*w, y, z0), (s*u*w, y, z0+h)]
        for i in range(nx): q = i*2; f.append((q, q+2, q+3, q+1) if s > 0 else (q, q+1, q+3, q+2))
        me = bpy.data.meshes.new('page'); me.from_pydata(v, [], f)
        for p in me.polygons: p.use_smooth = True
        o = link(bpy.data.objects.new('page', me), paper, g); so = o.modifiers.new('s', 'SOLIDIFY'); so.thickness = .05; so.offset = 0
        for k in range(5):
            wd = .78 if k % 3 else .56
            tube([(s*(.2+wd*i/10), -.2*math.sin(min(1, (.2+wd*i/10)/w*1.25)*math.pi*.8)*(1-(.2+wd*i/10)/w*.35)-.006, .16+.09*(.2+wd*i/10)/w+h-.3-k*.24) for i in range(11)], .022, ink if k == 0 else pale, parent=g)
    prism(g, [(.02, .3), (.16, .3), (.16, -.14), (.09, -.04), (.02, -.14)], .025, red, -.05, .004)
    g.rotation_euler = (math.radians(-14), 0, math.radians(-8)); g.location = (0, 0, .02)
    return g


def tin_(h, on):
    """An open tin of paint. The one in use has the brush resting across it."""
    g = group(f'tin-{h}{"-on" if on else ""}')
    # The studio's tone mapping pales a flat colour; mix it deeper than it should look.
    deep = tuple((c**1.45)*.8 for c in srgb(h)[:3])+(1,)
    paint = material('paint'+h, **{'Base Color': deep, 'Roughness': .3, 'Specular IOR Level': .12})[0]
    R, H = .8, 1.08
    turned(g, [(R-.07, H-.02), (R-.07, H+.02), (R, H+.04), (R+.035, H-.01), (R, H-.06), (R, .12), (R+.03, .08), (R, .02), (E, .02)], steel)
    turned(g, [(R+.006, .2), (R+.006, .86), (R-.01, .86)], paint)
    turned(g, [(R+.012, .7), (R+.012, .76), (R, .76)], paper)
    wet = material('wet'+h, **{'Base Color': deep, 'Roughness': .7, 'Specular IOR Level': 0})[0]
    turned(g, [(E, H-.06), (R-.06, H-.06)], wet)
    # One run of paint over the lip.
    a = -math.pi/2-.55
    at = lambda z, da=0, r=R+.035: (r*math.cos(a+da), r*math.sin(a+da), z)
    tube([at(H+.03, 0, R-.04), at(H+.03), at(H-.14), at(H-.34), at(H-.46)], .09, paint, [1.5, 1.2, .8, .7, 1.05], parent=g)
    if on:
        b = group('brush'); b.parent = g
        turned(b, [(E, -1.0), (.08, -1.0), (.1, -.86), (.07, -.2), (.1, .06), (E, .06)], walnut, rot=(0, math.pi/2, 0))
        box(b, (.3, .34, .14), (.2, 0, 0), steel, .04)
        box(b, (.38, .32, .12), (.52, 0, 0), paint, .06)
        b.location = (.05, -.1, H+.16); b.rotation_euler = (0, 0, math.radians(20))
    g.scale = (1.06,)*3
    return g


def clip():
    """The clip a name badge hangs by."""
    g = group('clip')
    box(g, (1.5, .14, .56), (0, 0, .62), steel, .1)
    box(g, (1.1, .05, .12), (0, -.09, .62), black, .02)
    prism(g, rounded(0, 1.12, .7, .62, .16), .06, steel, -.02, .02)
    disc(g, 0, 1.14, .13, .03, black, -.04, .006)
    return g


MAKE = {n.__name__.replace('_', '-'): n for n in (members, categories, advanced, security, reconcile, bank, key, api, bell, bell_down, lamp_on, lamp_off, lock, helpbook, clip)}
for h in ACCENTS:
    MAKE[f'tin-{h}'] = (lambda h=h: tin_(h, False)); MAKE[f'tin-{h}-on'] = (lambda h=h: tin_(h, True))


def plate():
    """A brass nameplate, seen square on, to be engraved on the phone. Cut into three across, its ends don't stretch."""
    g = group('plate')
    face = mat('plateface', '#D9A94F', .34, 1)
    prism(g, rounded(0, .8, 3.0, .96, .09), .1, face, 0, .045)
    # A screw in each corner, inside the parts that never stretch.
    for x, z, a in ((-1.32, 1.08, .7), (1.32, 1.08, -.4), (-1.32, .52, -.9), (1.32, .52, .3)):
        disc(g, x, z, .07, .04, dull, -.04, .018)
        box(g, (.09, .012, .02), (x, -.045, z), black, .004, (0, a, 0))
    return g


wanted = names or [*MAKE, 'plate']
for n in wanted:
    for o in list(sc.collection.objects):
        if o.type not in ('CAMERA',) and not (o.type == 'LIGHT' and o.name.startswith('a')) and not (o.type == 'MESH' and o.is_shadow_catcher):
            bpy.data.objects.remove(o)
    name = 'set-' + n
    px = size or BIG.get(n, 200)
    sc.render.resolution_x = sc.render.resolution_y = px
    if n == 'plate':
        plate()
        sc.render.resolution_y = int(px*.34)
        cam.location = (0, -12, .8); cam.rotation_euler = (math.pi/2, 0, 0); cam.data.lens = 36*12/3.04; cam.data.shift_y = 0
        for o in sc.collection.objects:
            if o.type == 'MESH' and o.is_shadow_catcher: o.hide_render = True
        shoot(f'{out}/{name}.png', foot=None)
        continue
    MAKE[n]()
    # What hangs has no floor to shadow.
    aloft = n in ('key', 'clip')
    for o in sc.collection.objects:
        if o.type == 'MESH' and o.is_shadow_catcher: o.hide_render = aloft
    shoot(f'{out}/{name}.png', foot=None if aloft else (.5, .215), pool=(.46, .105))
