"""Coin stacks that stand side by side as a bar chart on Income: one coin per
step of the amount. Camera, scale and ground line are the same in every
picture; only the number of coins changes.

python stacks.py <out> [counts] [size] [samples]

Laying them out (fractions of the picture height, measured from its bottom; at
360x576): the lowest edge of every stack sits at 0.090, and each coin adds
0.0484. The top of a stack of n is about 0.188 + 0.0484*n."""
import os, random, sys
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from studio import *
from bpy_extras.object_utils import world_to_camera_view

out = sys.argv[1]
counts = [int(x) for x in sys.argv[2].split(',')] if len(sys.argv) > 2 and sys.argv[2] else list(range(1, 17))
size = int(sys.argv[3]) if len(sys.argv) > 3 else 360
samples = int(sys.argv[4]) if len(sys.argv) > 4 else 192

MOST, S = 16, 1.35
R, TH = COIN_R*S, COIN_T*S
ASPECT, FILL, BASE = 1.6, .70, .09  # height/width, the coin's share of the width, where the foot sits
TALL = 2*R/FILL*ASPECT  # world height of the frame
# A long lens from the studio's usual distance, so that each coin adds the same height.
D = 8.6
cam = stage((0, 0, .6), D*36/TALL, size, samples, aspect=ASPECT, d=D, elevation=17)
cam.data.sensor_fit = 'VERTICAL'; cam.data.sensor_height = 36


def seen(p):
    """Where a world point falls in the frame: (x, y) as fractions, y from the bottom."""
    bpy.context.view_layer.update()
    v = world_to_camera_view(sc, cam, Vector(p)); return v.x, v.y


def foot_edge(z=0):
    return min((seen((R*math.cos(a), R*math.sin(a), z)) for a in [2*math.pi*i/360 for i in range(360)]), key=lambda p: p[1])


cam.data.shift_y = foot_edge()[1]-BASE  # a shift slides the frame without turning the camera
foot = seen((0, 0, 0))
step = (foot_edge(MOST*TH)[1]-foot_edge()[1])/MOST
top = max(seen((R*math.cos(a), R*math.sin(a), MOST*TH))[1] for a in [2*math.pi*i/360 for i in range(360)])
print(f'foot edge {foot_edge()[1]:.4f}, per coin {step:.4f}, top of {MOST} {top:.4f}, foot centre {foot}')

rnd = random.Random(7)
pile = [add_coin((rnd.uniform(-.02, .02), rnd.uniform(-.02, .02), TH*(i+.5)), rot=(0, 0, rnd.uniform(0, 2*math.pi)), scale=S)
        for i in range(MOST)]
for n in counts:
    for i, c in enumerate(pile): c.hide_render = i >= n
    shoot(f'{out}/{n}.png', foot=foot, pool=(.49, .12))
