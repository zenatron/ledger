"""Harmony: a magpie, the songbird that keeps shiny things. Glazed like a desk
figure, standing on a few of the app's coins.

python harmony.py <out> [poses] [size] [samples]"""
import os, sys
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from studio import *

out = sys.argv[1]
want = sys.argv[2].split(',') if len(sys.argv) > 2 and sys.argv[2] else None
size = int(sys.argv[3]) if len(sys.argv) > 3 else 640
samples = int(sys.argv[4]) if len(sys.argv) > 4 else 160

glaze = {'Roughness': .3, 'Coat Weight': 1, 'Coat Roughness': .06}
black, _ = material('black', **{'Base Color': srgb('#1B1A20'), **glaze})
white, _ = material('white', **{'Base Color': srgb('#F4EEE2'), **glaze})
blue, _ = material('blue', **{'Base Color': srgb('#1C4E8C'), 'Metallic': .55, **glaze})
teal, _ = material('teal', **{'Base Color': srgb('#14585C'), 'Metallic': .55, **glaze})
horn, _ = material('horn', **{'Base Color': srgb('#26242A'), 'Roughness': .28, 'Coat Weight': .6})
eye, _ = material('eye', **{'Base Color': (.004, .004, .005, 1), 'Roughness': .05, 'Coat Weight': 1})

# The body is one egg, painted: a black bib over a white belly.
body_m, bb = material('body', **glaze)
t = body_m.node_tree; N, L = t.nodes.new, t.links.new
co, sep, wob, add, rp = N('ShaderNodeTexCoord'), N('ShaderNodeSeparateXYZ'), N('ShaderNodeMath'), N('ShaderNodeMath'), N('ShaderNodeValToRGB')
wob.operation = 'MULTIPLY_ADD'; add.operation = 'ADD'
L(co.outputs['Object'], sep.inputs[0])
wob.inputs[1].default_value = -.42; L(sep.outputs['Y'], wob.inputs[0]); wob.inputs[2].default_value = .5
neg = N('ShaderNodeMath'); neg.operation = 'MULTIPLY'; neg.inputs[1].default_value = -.5; L(sep.outputs['Z'], neg.inputs[0])
L(wob.outputs[0], add.inputs[0]); L(neg.outputs[0], add.inputs[1]); L(add.outputs[0], rp.inputs[0])
rp.color_ramp.elements[0].color, rp.color_ramp.elements[0].position = srgb('#1B1A20'), .85
rp.color_ramp.elements[1].color, rp.color_ramp.elements[1].position = srgb('#F4EEE2'), .865
L(rp.outputs[0], bb.inputs['Base Color'])

bird = bpy.data.objects.new('bird', None); link(bird); bird.rotation_euler = (0, 0, math.radians(52))
FOOT = COIN_T*3*1.55
ball((0, .04, FOOT+.86), (.54, .76, .6), body_m, bird, (math.radians(-24), 0, 0))

for s in (-1, 1):
    # Wing: white shoulder, blue coverts, long dark flight feathers folded towards the tail.
    ball((s*.44, -.1, FOOT+1.08), (.13, .3, .2), white, bird, (math.radians(-36), 0, s*.16))
    ball((s*.5, .2, FOOT+.93), (.12, .5, .27), blue, bird, (math.radians(-30), s*.1, s*-.08))
    for i in range(4):
        ball((s*(.5-.035*i), .5+.13*i, FOOT+.78-.075*i), (.075-.008*i, .5, .1), [blue, teal, blue, black][i], bird, (math.radians(-27+3*i), 0, s*(-.13-.04*i)))
    # Leg and toes, gripping the top coin.
    tube([(s*.2, -.02, FOOT+.36), (s*.2, -.05, FOOT+.18), (s*.2, -.09, FOOT+.02)], .035, horn, parent=bird)
    for a in (-.45, 0, .45):
        tube([(s*.2, -.09, FOOT+.03), (s*.2+math.sin(a)*.1, -.09-math.cos(a)*.1, FOOT+.045), (s*.2+math.sin(a)*.19, -.09-math.cos(a)*.19, FOOT+.012)], .028, horn, [1, 1, .6], bird)
# The long stepped tail, lifted a little.
for i, (x, l) in enumerate([(-.15, .5), (.15, .5), (-.08, .66), (.08, .66), (0, .8)]):
    ball((x, .5+l*.86, FOOT+.62+l*.1+i*.012), (.1, l, .035), [teal, teal, blue, blue, teal][i], bird, (math.radians(8), 0, -x*.6))

# The head turns on its own.
head = bpy.data.objects.new('head', None); link(head, parent=bird); head.location = (0, -.3, FOOT+1.5)
ball((0, 0, 0), (.45, .47, .43), black, head)
beak = [(0, -.38, .0), (0, -.55, -.005), (0, -.7, -.03), (0, -.82, -.075)]
tube(beak, .115, horn, [1.15, .85, .5, .1], head)
lids, eyes = [], []
for s in (-1, 1):
    d = Vector((s*.66, -.68, .22)).normalized(); p = Vector((d.x*.45, d.y*.47, d.z*.43))
    rot = d.to_track_quat('Z', 'Y').to_euler()
    eyes.append(ball(p*.965, (.118, .118, .05), white, head, rot))
    eyes.append(ball(p*1.0, (.088, .088, .05), eye, head, rot))
    # Closed: the lid's lower edge, as a soft smile of a line.
    q = d.to_track_quat('Z', 'Y')
    pts = [p*1.02+q @ Vector((.1*math.cos(a), .055*math.sin(a)+.02, 0)) for a in [math.pi+math.pi*i/14 for i in range(15)]]
    lids.append(tube(pts, .014, white, parent=head))
prize = add_coin((0, -.8, -.16), rot=(math.radians(90), 0, 0), parent=head, scale=.95)

# Its perch, clear of the feet of the bucket coins: three, not quite squared up.
for i, (x, y, a) in enumerate([(.02, .02, .3), (-.03, .0, 1.4), (0, -.02, 2.3)]):
    add_coin((x, y, COIN_T*1.55*(i+.5)), rot=(0, 0, a), scale=1.55)

POSES = {  # head pitch, tilt, turn; eyes shut; carrying a coin
    'idle': ((3, 4, -30), False, False),
    'blink': ((3, 4, -30), True, False),
    'think': ((-15, 22, -24), False, False),
    'think2': ((-18, -14, -46), False, False),
    'found': ((4, -6, -26), False, True),
    'sleep': ((26, 8, -22), True, False),
}
stage((-.36, 0, 1.0), 98, size, samples, aspect=1.0, elevation=9, swing=0)
for name, ((pitch, tilt, turn), shut, carry) in POSES.items():
    if want and name not in want: continue
    head.rotation_euler = (math.radians(pitch), math.radians(tilt), math.radians(turn))
    for o in eyes: o.hide_render = shut
    for o in lids: o.hide_render = not shut
    prize.hide_render = not carry
    shoot(f'{out}/{name}.png', foot=(.64, .155), pool=(.3, .085))

if not want or 'face' in want:
    # Head and shoulders, for the button and anywhere Harmony signs what it says.
    head.rotation_euler = [math.radians(a) for a in (3, 4, -30)]
    for o in eyes: o.hide_render = False
    for o in lids: o.hide_render = True
    prize.hide_render = True
    t = Vector((.2, -.1, FOOT+1.42)); cam = sc.camera; cam.data.lens = 205
    cam.location = t+Vector((0, -8.6*math.cos(.1), 8.6*math.sin(.1))); cam.rotation_euler = (t-cam.location).to_track_quat('-Z', 'Y').to_euler()
    shoot(f'{out}/face.png', foot=None)
