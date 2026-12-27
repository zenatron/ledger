"""Renders the bucket pictures on Plan: a clear pail in each app colour, holding
more coins the closer the bucket is to its goal.

    uv venv --python 3.13 /tmp/render && uv pip install --python /tmp/render/bin/python bpy
    /tmp/render/bin/python ios/scripts/render/pails.py <out> <colors> <levels> [size] [samples]

`all.sh` runs it for every colour and level and writes the
asset catalog. The coins are dropped once, with real physics, and that heap is
kept in pail-heap.txt so every render shows the same one.
"""
import os, random, sys
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from studio import *

out, colors, levels = sys.argv[1], sys.argv[2].split(','), [int(x) for x in sys.argv[3].split(',')]
size = int(sys.argv[4]) if len(sys.argv) > 4 else 480
samples = int(sys.argv[5]) if len(sys.argv) > 5 else 128
TOP, FOOT, H, WALL = 1.0, 0.76, 1.55, 0.045
e = E
R = 0.12  # the rounded foot
prof = [(e, 0)] + arc((FOOT-R, R), R, -math.pi/2, -0.12) + [(TOP, H)] + [(TOP-WALL, H)] \
     + list(reversed(arc((FOOT-R, R+WALL), R-WALL*.4, -math.pi/2, -0.12))) + [(e, WALL+.02)]
pail = lathe('pail', prof, closed=False)
glass = bpy.data.materials.new('glass'); glass.use_nodes = True
nt = glass.node_tree; nt.nodes.clear(); N_ = nt.nodes.new
clear, body, gloss = N_('ShaderNodeBsdfTransparent'), N_('ShaderNodeBsdfPrincipled'), N_('ShaderNodeBsdfGlossy')
body.inputs['Roughness'].default_value = .25; gloss.inputs['Roughness'].default_value = .04
m1, m2, fr, end = N_('ShaderNodeMixShader'), N_('ShaderNodeMixShader'), N_('ShaderNodeFresnel'), N_('ShaderNodeOutputMaterial')
fr.inputs['IOR'].default_value = 1.5; m1.inputs[0].default_value = .13
L = nt.links.new
L(clear.outputs[0], m1.inputs[1]); L(body.outputs[0], m1.inputs[2]); 
# Gloss on outward faces only: seen from inside the wall, it would mirror instead of letting the coins show.
geo, inv, mul = N_('ShaderNodeNewGeometry'), N_('ShaderNodeMath'), N_('ShaderNodeMath')
inv.operation = 'SUBTRACT'; inv.inputs[0].default_value = 1; mul.operation = 'MULTIPLY'
L(geo.outputs['Backfacing'], inv.inputs[1]); L(inv.outputs[0], mul.inputs[0]); L(fr.outputs[0], mul.inputs[1]); L(mul.outputs[0], m2.inputs[0])
L(m1.outputs[0], m2.inputs[1]); L(gloss.outputs[0], m2.inputs[2]); L(m2.outputs[0], end.inputs[0])
def tint(h):
    c = srgb(h)[:3]; top = max(c)
    # Paler for what shines through (two walls deep), full strength for the body.
    clear.inputs[0].default_value = tuple(.80+.20*(x/top)**.6 for x in c)+(1,)
    body.inputs['Base Color'].default_value = (*c, 1)
pail.data.materials.append(glass)

ring(TOP-WALL/2+.005, H, .052, steel)

# The handle: a wire bail leaning back, with a turned wooden grip.
N = 60
lean = math.radians(38); zc = H-.1; hr = 1.055
pts = []
for i in range(N+1):
    a = math.pi*i/N; x, u = hr*math.cos(a), 1.02*math.sin(a)
    pts.append(Vector((x, u*math.sin(lean), zc+u*math.cos(lean))))
tube(pts, .03, steel)
sel = pts[N//2-7:N//2+8]
tube(sel, .085, walnut, [1-.3*abs(i/(len(sel)-1)*2-1)**4 for i in range(len(sel))])
for s in (-1, 1):
    bpy.ops.mesh.primitive_cylinder_add(radius=.085, depth=.07, location=(s*1.03, 0, zc), rotation=(0, math.pi/2, 0), vertices=48)
    o = bpy.context.object; o.data.materials.append(steel); b = o.modifiers.new('b', 'BEVEL'); b.width = .015; b.segments = 3

# Coins: one settled heap; a lower level is the same heap with the top taken off.
cache = os.path.join(os.path.dirname(os.path.abspath(__file__)), 'pail-heap.txt')
if os.path.exists(cache):
    poses = [tuple(map(float, l.split())) for l in open(cache)]
else:
    bpy.ops.rigidbody.world_add(); w = sc.rigidbody_world; w.substeps_per_frame = 20; w.solver_iterations = 30; w.point_cache.frame_end = 420
    def rb(o, kind, shape):
        bpy.context.view_layer.objects.active = o; o.select_set(True); bpy.ops.rigidbody.object_add(type=kind)
        o.rigid_body.collision_shape = shape; o.rigid_body.friction = .45; o.rigid_body.restitution = .05
        o.rigid_body.use_margin = True; o.rigid_body.collision_margin = .004; o.select_set(False)
    walls = []
    def slab(loc, dims, rot):
        bpy.ops.mesh.primitive_cube_add(size=1, location=loc, rotation=rot); o = bpy.context.object
        o.scale = dims; bpy.ops.object.transform_apply(location=False, rotation=False, scale=True); rb(o, 'PASSIVE', 'BOX'); walls.append(o)
    slab((0, 0, -.2), (4, 4, .5), (0, 0, 0))
    th = .5; tilt = math.atan((TOP-FOOT)/H)
    for i in range(32):
        a = 2*math.pi*i/32; mid = (FOOT+TOP)/2-WALL-.01+th/2/math.cos(tilt)
        slab((mid*math.cos(a), mid*math.sin(a), H/2), (th, .32, H+.5), (0, tilt, a))
        o = 1.0-WALL+.03+th/2; slab((o*math.cos(a), o*math.sin(a), H+13), (th, .32, 25.6), (0, 0, a))
    random.seed(7); coins = []
    for i in range(150):
        o = bpy.data.objects.new('c', coin); sc.collection.objects.link(o)
        a, rr = random.uniform(0, 6.28), .55*math.sqrt(random.random())
        o.location = (rr*math.cos(a), rr*math.sin(a), .6+i*.16); o.rotation_euler = (random.uniform(-.9, .9), random.uniform(-.9, .9), 0)
        rb(o, 'ACTIVE', 'CONVEX_HULL'); coins.append(o)
    for f in range(1, 421): sc.frame_set(f)
    dg = bpy.context.evaluated_depsgraph_get(); poses = []
    for o in coins:
        m = o.evaluated_get(dg).matrix_world; l = m.translation; q = m.to_quaternion()
        if l.z > 0 and math.hypot(l.x, l.y) < TOP: poses.append((*l, *q))
    poses.sort(key=lambda p: p[2])
    open(cache, 'w').write('\n'.join(' '.join(f'{x:.5f}' for x in p) for p in poses))
    bpy.ops.rigidbody.world_remove(); [bpy.data.objects.remove(o) for o in walls]
    for o in coins: bpy.data.objects.remove(o)
print('coins', len(poses), 'top', poses[-1][2])
heap = [(p[2], add_coin(p[:3], quat=p[3:])) for p in poses]

stage((.03, 0, 1.08), 102, size, samples)
for lv in levels:
    # By count, not height: the same share of the coins as of the goal.
    n = 0 if lv == 0 else max(3, round(122*lv/100))
    for i, (_, o) in enumerate(heap): o.hide_render = i >= n
    for col in colors:
        tint(col)
        shoot(f'{out}/{col.lstrip("#")}-{lv}.png')
