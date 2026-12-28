"""The one studio every rendered object in the app is made in: the same
materials (chrome, walnut, gold, glazed ceramic), the same coin and the same
lights, so the pails, Harmony and the rest read as one set of things."""
import bpy, math, os, tempfile
import numpy as np
from mathutils import Vector

E = 1e-4
bpy.ops.wm.read_factory_settings(use_empty=True)
sc = bpy.context.scene


def srgb(h):
    h = h.lstrip('#'); c = [int(h[i:i+2], 16)/255 for i in (0, 2, 4)]
    return tuple((x/12.92 if x <= .04045 else ((x+.055)/1.055)**2.4) for x in c) + (1,)


def link(o, mat=None, parent=None):
    if o.name not in sc.collection.objects: sc.collection.objects.link(o)
    if mat: o.data.materials.append(mat)
    if parent: o.parent = parent
    return o


def lathe(name, profile, seg=128, smooth=True, closed=True):
    """Turns a (radius, height) profile about the upright axis."""
    import bmesh
    n = len(profile); v, f = [], []
    for i in range(seg):
        a = 2*math.pi*i/seg
        v += [(r*math.cos(a), r*math.sin(a), z) for r, z in profile]
        j = (i+1) % seg
        for k in range(n if closed else n-1):
            l = (k+1) % n; f.append((i*n+k, j*n+k, j*n+l, i*n+l))
    m = bpy.data.meshes.new(name); m.from_pydata(v, [], f); m.validate()
    b = bmesh.new(); b.from_mesh(m); bmesh.ops.recalc_face_normals(b, faces=b.faces); b.to_mesh(m); b.free(); m.update()
    for p in m.polygons: p.use_smooth = smooth
    return link(bpy.data.objects.new(name, m))


def ring(r, z, t, mat):
    o = lathe('ring', [(r+t*math.cos(a), z+t*math.sin(a)) for a in [2*math.pi*i/20 for i in range(20)]])
    o.data.materials.append(mat); return o


def arc(c, r, a0, a1, n=8):
    return [(c[0]+r*math.cos(a0+(a1-a0)*i/n), c[1]+r*math.sin(a0+(a1-a0)*i/n)) for i in range(n+1)]


def tube(points, depth, mat, radii=None, parent=None, caps=True, res=8):
    cu = bpy.data.curves.new('tube', 'CURVE'); cu.dimensions = '3D'; cu.bevel_depth = depth; cu.bevel_resolution = res; cu.use_fill_caps = caps
    s = cu.splines.new('POLY'); s.points.add(len(points)-1); s.use_smooth = True
    for i, p in enumerate(points):
        s.points[i].co = (*p, 1)
        if radii: s.points[i].radius = radii[i]
    return link(bpy.data.objects.new('tube', cu), mat, parent)


def ball(loc, scale, mat, parent=None, rot=(0, 0, 0)):
    bpy.ops.mesh.primitive_uv_sphere_add(segments=96, ring_count=64, radius=1); o = bpy.context.object
    o.location, o.scale, o.rotation_euler = loc, scale, rot
    for p in o.data.polygons: p.use_smooth = True
    o.data.materials.append(mat)
    if parent: o.parent = parent
    return o


def material(name, **kw):
    m = bpy.data.materials.new(name); m.use_nodes = True
    b = next((n for n in m.node_tree.nodes if n.type == 'BSDF_PRINCIPLED'), None) or m.node_tree.nodes.new('ShaderNodeBsdfPrincipled')
    for k, x in kw.items(): b.inputs[k].default_value = x
    return m, b


steel, _ = material('steel', **{'Base Color': (.82, .82, .84, 1), 'Metallic': 1, 'Roughness': .16})


def _wood():
    m, b = material('walnut', **{'Roughness': .36, 'Coat Weight': .5, 'Coat Roughness': .12})
    t = m.node_tree; N, L = t.nodes.new, t.links.new
    co, mp, nz, rp = N('ShaderNodeTexCoord'), N('ShaderNodeMapping'), N('ShaderNodeTexNoise'), N('ShaderNodeValToRGB')
    mp.inputs['Scale'].default_value = (2.2, 16, 16); nz.inputs['Scale'].default_value = 2; nz.inputs['Detail'].default_value = 6
    rp.color_ramp.elements[0].position, rp.color_ramp.elements[1].position = .35, .68
    rp.color_ramp.elements[0].color, rp.color_ramp.elements[1].color = srgb('#3E2212'), srgb('#7E4E2A')
    L(co.outputs['Object'], mp.inputs[0]); L(mp.outputs[0], nz.inputs['Vector']); L(nz.outputs[0], rp.inputs[0]); L(rp.outputs[0], b.inputs['Base Color'])
    return m
walnut = _wood()

# ---- the coin

COIN_R, COIN_T = 0.27, 0.06


def _strike():
    """The coin's face as a height map: Ledger's mark, a ring of beads, a raised rim."""
    n = 1024; y, x = np.mgrid[0:n, 0:n]; u, v = (x/(n-1)-.5)*2, (y/(n-1)-.5)*2; r = np.hypot(u, v); a = np.arctan2(v, u)
    s = lambda d, w=.018: np.clip(.5-d/(2*w), 0, 1)  # inside a shape, with a softly struck edge
    mark = np.maximum(s(np.abs(r-.46)-.062), s(np.hypot(u, np.maximum(np.abs(v)-.2, 0))-.062))
    k = 44; da = (a*k/(2*math.pi)) % 1 - .5; beads = np.clip(1-(np.hypot(da*2*math.pi/k*.745, r-.745)/.036)**2, 0, 1)**.5
    rim = s(.86-r)
    h = np.maximum.reduce([mark*.9, beads*.75, rim])
    im = bpy.data.images.new('strike', n, n, float_buffer=True); im.colorspace_settings.name = 'Non-Color'
    im.pixels = np.dstack([h, h, h, np.ones_like(h)]).astype(np.float32).ravel(); im.pack(); return im


def _gold():
    m, b = material('gold', **{'Metallic': 1})
    t = m.node_tree; N, L = t.nodes.new, t.links.new
    co, mp, im, bp = N('ShaderNodeTexCoord'), N('ShaderNodeMapping'), N('ShaderNodeTexImage'), N('ShaderNodeBump')
    mp.inputs['Scale'].default_value = (.5/COIN_R, .5/COIN_R, 1); mp.inputs['Location'].default_value = (.5, .5, 0)
    im.image = _strike(); im.extension = 'EXTEND'; bp.inputs['Strength'].default_value = 1; bp.inputs['Distance'].default_value = .016
    L(co.outputs['Object'], mp.inputs[0]); L(mp.outputs[0], im.inputs[0]); L(im.outputs[0], bp.inputs['Height']); L(bp.outputs[0], b.inputs['Normal'])
    # No two alike: some fresh from the mint, some handled to a darker bronze-gold. Wear sits in the low ground.
    inf, tone, wear, nz, rgh = N('ShaderNodeObjectInfo'), N('ShaderNodeValToRGB'), N('ShaderNodeMix'), N('ShaderNodeTexNoise'), N('ShaderNodeMapRange')
    e = tone.color_ramp.elements; e[0].color, e[1].color = srgb('#C98F35'), srgb('#F3C763')
    x = e.new(.45); x.color = srgb('#E6AE46')
    L(inf.outputs['Random'], tone.inputs[0])
    wear.data_type = 'RGBA'; wear.blend_type = 'MULTIPLY'; wear.inputs['Factor'].default_value = 1
    low = N('ShaderNodeValToRGB'); low.color_ramp.elements[0].color, low.color_ramp.elements[1].color = srgb('#B08A5C'), (1, 1, 1, 1)
    low.color_ramp.elements[1].position = .7
    L(im.outputs[0], low.inputs[0])
    col = [i for i in wear.inputs if i.type == 'RGBA']; L(tone.outputs[0], col[0]); L(low.outputs[0], col[1])
    L([o for o in wear.outputs if o.type == 'RGBA'][0], b.inputs['Base Color'])
    nz.inputs['Scale'].default_value = 14; nz.inputs['Detail'].default_value = 8
    rgh.inputs['To Min'].default_value, rgh.inputs['To Max'].default_value = .17, .42
    L(co.outputs['Object'], nz.inputs['Vector']); L(nz.outputs[0], rgh.inputs[0]); L(rgh.outputs[0], b.inputs['Roughness'])
    return m
gold = _gold()


def coin_mesh():
    """Blank with a milled edge: the edge alternates in and out, one ridge per 5 degrees."""
    c, t, seg = COIN_R, COIN_T/2, 288
    prof = [(E, 0), (c*.86, 0), (c*.9, 0), (c*.965, 0), (c, -.007)]
    prof = [(r, -t-z) for r, z in prof] + [(r, t+z) for r, z in reversed(prof)]
    o = lathe('coin', prof, seg=seg, closed=False); n = len(prof); m = o.data
    for i in range(seg):
        if i % 4 < 2:
            for k in (4, 5): v = m.vertices[i*n+k]; v.co.x *= .982; v.co.y *= .982
    for p in m.polygons: p.use_smooth = False
    m.materials.append(gold); m.update(); o.hide_render = True
    return m
coin = coin_mesh()


def add_coin(loc, rot=None, quat=None, parent=None, scale=1):
    o = link(bpy.data.objects.new('c', coin), parent=parent); o.location = loc; o.scale = (scale,)*3
    if quat: o.rotation_mode = 'QUATERNION'; o.rotation_quaternion = quat
    elif rot: o.rotation_euler = rot
    return o

# ---- light, camera, picture


def area(loc, target, w, h, power, col=(1, 1, 1)):
    l = bpy.data.lights.new('a', 'AREA'); l.shape = 'RECTANGLE'; l.size, l.size_y, l.energy, l.color = w, h, power, col
    o = bpy.data.objects.new('a', l); o.location = loc; o.rotation_euler = (Vector(target)-Vector(loc)).to_track_quat('-Z', 'Y').to_euler(); link(o)


def stage(target, lens, size, samples, aspect=1.08, d=8.6, elevation=20, swing=-.28, ground=True):
    if ground:
        bpy.ops.mesh.primitive_plane_add(size=30); bpy.context.object.is_shadow_catcher = True
    area((-4, -3, 5), (0, 0, .8), 3, 3, 420, (1, .96, .9))
    area((4.5, -1.5, 3), (0, 0, .9), 1.2, 4, 190, (.93, .96, 1))
    area((0, 4, 3.5), (0, 0, 1), 5, 1.5, 260)
    area((0, -5, 7), (0, 0, 1), 4, 2, 160)
    wd = bpy.data.worlds.new('w'); sc.world = wd; wd.use_nodes = True
    bg = next(n for n in wd.node_tree.nodes if n.type == 'BACKGROUND'); bg.inputs[0].default_value = (.95, .93, .9, 1); bg.inputs[1].default_value = .55
    cam = bpy.data.cameras.new('c'); cam.lens = lens; co = bpy.data.objects.new('c', cam); link(co); sc.camera = co
    el = math.radians(elevation); t = Vector(target)
    co.location = t+Vector((d*math.sin(swing)*math.cos(el), -d*math.cos(swing)*math.cos(el), d*math.sin(el)))
    co.rotation_euler = (t-co.location).to_track_quat('-Z', 'Y').to_euler()
    sc.render.engine = 'CYCLES'; cy = sc.cycles
    p = bpy.context.preferences.addons['cycles'].preferences; p.compute_device_type = 'METAL'; p.get_devices()
    for x in p.devices: x.use = x.type == 'METAL'
    cy.device = 'GPU'; cy.samples = samples; cy.use_denoising = True; cy.max_bounces = 16; cy.transparent_max_bounces = 32
    cy.caustics_refractive = cy.caustics_reflective = False
    sc.render.film_transparent = True; sc.render.resolution_x = size; sc.render.resolution_y = int(size*aspect)
    sc.render.image_settings.file_format = 'PNG'; sc.render.image_settings.color_mode = 'RGBA'
    sc.view_settings.view_transform = 'AgX'; sc.view_settings.look = 'AgX - Medium High Contrast'
    sc.render.use_persistent_data = True
    return co


def shoot(path, foot=(.52, .135), pool=(.46, .13)):
    """Renders, then keeps the shadow to an oval pooled around the foot; the lights spread it past the frame."""
    path = os.path.abspath(path); os.makedirs(os.path.dirname(path), exist_ok=True)
    sc.render.filepath = path; bpy.ops.render.render(write_still=True)
    if not foot: return
    im = bpy.data.images.load(path); w, h = im.size
    px = np.array(im.pixels[:], dtype=np.float32).reshape(h, w, 4)
    y, x = np.mgrid[0:h, 0:w]  # y counts up from the bottom
    k = np.clip(1-np.hypot((x/w-foot[0])/pool[0], (y/h-foot[1])/pool[1]), 0, 1)**.8
    px[..., 3] *= np.where(px[..., :3].max(-1) < .02, np.where(px[..., 3] > .97, 1, k), 1)
    im.pixels = px.ravel(); im.filepath_raw = path; im.file_format = 'PNG'; im.save(); bpy.data.images.remove(im)
