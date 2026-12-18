"""在海岸基模上制作可单独编辑的石梯、岩块与林缘，并烘焙土路遮罩。"""

from collections import defaultdict
from math import atan2, cos, floor, pi, sin
from pathlib import Path
from random import Random
import json
import struct
import sys
import zlib

import numpy as np
import bpy
from mathutils.bvhtree import BVHTree
import bmesh
from mathutils import Vector


# 平面坐标沿用 Godot 的 X、Z。Blender 映射为 (x, -z, 高程)。
STAIRS = [((130.6, -2.2), (129.8, -8.3), 6.1, 10),
          ((122.8, -20.5), (123.0, -27.0), 6.0, 11),
          ((123.3, -35.5), (122.8, -43.2), 5.8, 12)]
PATHS = [
    (2.25, [(137, 14), (135, 8), (134, 3), (130.6, -2.2), (129.8, -8.3),
            (125.5, -11), (123, -15.5), (122.8, -20.5), (123, -27),
            (125.4, -29.5), (125, -33), (123.3, -35.5), (122.8, -43.2), (125, -47), (129, -52)]),
    # 沿下层山脚向西绕行，避开北面的陡坎，进林前收窄。
    (1.55, [(125, -14), (116, -16.3), (110, -15.5), (105, -13.7),
            (102, -12.1), (96, -10.5), (92, -10.8), (89, -11)]),
    (1.75, [(46, 26), (47, 20), (50, 15), (52, 9), (50, 1), (51, -8), (56, -18), (59, -26)]),
    (1.85, [(74, 90), (82, 88), (89, 91), (95, 98), (97, 107), (104, 114)]),
    (1.75, [(36, 65), (43, 64), (49, 60), (54, 54), (57, 50)]),
]
ROAD_RECT = (0.0, -80.0, 196.0, 240.0)
WATER_HEIGHT = -1.05669
PALETTE = {
    "路床": ("ae8c63",),
    "岩石灰蓝": ("465c78", "526684", "576f8c", "3d506e", "647d99"),
    "板岩石阶": ("647c99", "6c85a2", "596d8b", "7489a2"),
    "冷杉": ("193f3c", "21523f", "285f4a", "2d6653", "366e53"),
    "阔叶": ("244e3b", "32684a", "397959", "4a8961", "2b5e49"),
    "树干": ("504237", "433930"),
}


def line_distance(point, start, end):
    segment = end - start
    offset = point - start
    along = min(1.0, max(0.0, offset.dot(segment) / segment.length_squared))
    return (offset - segment * along).length


def smooth_path(points):
    points = list(map(Vector, points))
    padded = [points[0], *points, points[-1]]
    result = [points[0]]
    for a, b, c, d in zip(padded, padded[1:], padded[2:], padded[3:]):
        for index in range(1, 9):
            t = index / 8
            result.append(0.5 * ((2 * b) + (-a + c) * t + (2*a - 5*b + 4*c - d) * t*t + (-a + 3*b - 3*c + d) * t*t*t))
    return result


def bake_roads(roads, path):
    # R 为原路面，GB 分别为邻近高处的遮蔽量、水下基模深度。
    points, polygons = [], []
    for obj in bpy.context.scene.objects:
        if obj.type != "MESH" or obj.name == "LakeSurface":
            continue
        offset = len(points)
        points.extend(obj.matrix_world @ v.co for v in obj.data.vertices)
        polygons.extend(tuple(offset + i for i in poly.vertices) for poly in obj.data.polygons)
    tree = BVHTree.FromPolygons(points, polygons)
    width, height = 784, 960
    left, top, span_x, span_z = ROAD_RECT
    scale_x, scale_z = width / span_x, height / span_z
    pixels = bytearray(width * height)
    for radius, points in roads:
        segments = [(a, b, (b-a).length) for a, b in zip(points, points[1:])]
        total_length = sum(length for _, _, length in segments)
        traveled = 0.0
        for a, b, length in segments:
            midpoint = traveled + length * 0.5
            end_fade = min(1.0, min(midpoint, total_length - midpoint) / 6.5)
            road_width = radius * (0.44 + 0.56 * end_fade)
            traveled += length
            x0, x1 = sorted(((a.x-left) * scale_x, (b.x-left) * scale_x))
            y0, y1 = sorted(((a.y-top) * scale_z, (b.y-top) * scale_z))
            margin = (road_width + 1) * scale_x
            for y in range(max(0, floor(y0-margin)), min(height, floor(y1+margin)+1)):
                for x in range(max(0, floor(x0-margin)), min(width, floor(x1+margin)+1)):
                    p = Vector((left + (x+0.5)/scale_x, top + (y+0.5)/scale_z))
                    distance = line_distance(p, a, b)
                    value = round(255 * end_fade * min(1.0, max(0.0, (road_width + 0.65 - distance) / 1.30)))
                    offset = y * width + x
                    pixels[offset] = max(value, pixels[offset])
    def chunk(tag, payload):
        return struct.pack(">I", len(payload)) + tag + payload + struct.pack(">I", zlib.crc32(tag + payload))
    def elevation(x, y):
        p = tree.ray_cast((left+(x+.5)/scale_x, -top-(y+.5)/scale_z, 40), (0,0,-1))[0]
        return p.z if p else -8
    h = np.array([[elevation(x,y) for x in range(width)] for y in range(height)])
    shade = np.zeros_like(h)
    padded = np.pad(h, 12, mode="edge")
    for angle in range(8):
        horizon = np.zeros_like(h)
        for radius in (2, 5, 11):
            x = 12 + round(cos(angle*pi/4)*radius)
            y = 12 + round(sin(angle*pi/4)*radius)
            neighbor = padded[y:y+height, x:x+width]
            horizon = np.maximum(horizon, (neighbor-h-.065)*scale_x/radius)
        shade += np.minimum(horizon, 1) / 8
    rgb = np.empty((height,width,3), dtype=np.uint8)
    road = np.frombuffer(pixels,dtype=np.uint8).reshape(h.shape)
    # 土路是俯投遮罩。西岔道贴着崖脚，剔除高台和高差过大的岩面。
    x = left + (np.arange(width) + .5) / scale_x
    z = top + (np.arange(height)[:,None] + .5) / scale_z
    fork = (x < 118) & (x > 84) & (z > -22) & (z < -6)
    dz, dx = np.gradient(h, 1/scale_z, 1/scale_x)
    fade = np.clip((5.0-h)/.55, 0, 1) * np.clip((1.1-np.hypot(dx, dz))/.55, 0, 1)
    rgb[:,:,0] = np.where(fork, road*fade, road)
    rgb[:,:,1] = np.clip(shade*350,0,255)
    rgb[:,:,2] = np.clip((WATER_HEIGHT-h)*120,0,255)
    rows = b"".join(b"\0"+row.tobytes() for row in rgb)
    path.write_bytes(b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", width, height, 8, 2, 0, 0, 0)) +
                     chunk(b"IDAT", zlib.compress(rows)) + chunk(b"IEND", b""))


def linear_channel(channel):
    return channel / 12.92 if channel < 0.04045 else ((channel + 0.055) / 1.055) ** 2.4


def grade_landings(batch):
    # 沿南北剖面放样。内缘伸进末级踏面，路肩按横坡沉回基模。
    # 各行依次为向北距离、路心 X、设计高程、半宽。折弯处加宽承接岔路。
    profiles = [
        [(7.75, 129.8, 4.59, 2.5), (8.6, 129.4, 4.65, 2.7),
         (10, 127.7, 4.65, 3.6), (11, 126.2, 4.82, 3.8),
         (12.7, 124.5, 5.14, 3.2), (13.5, 123.9, 5.03, 2.9),
         (15, 123.2, 4.55, 2.9), (17, 122.8, 3.98, 2.5),
         (19.4, 122.8, 3.66, 2.5)],
        [(26.6, 123, 8.84, 2.5), (27.6, 123.4, 8.91, 2.8),
         (28.7, 124.4, 8.88, 3.1), (30.5, 125.3, 8.32, 2.6),
         (31.8, 125.3, 7.96, 2.6), (34.4, 123.4, 7.13, 2.5)],
        [(42.7, 122.8, 13.06, 2.4), (44, 123.1, 13.19, 2.6),
         (45.1, 123.7, 13.16, 2.7), (46, 124.2, 12.86, 2.6),
         (48, 125.8, 12.12, 2.5), (50, 127.5, 11.29, 2.4)],
    ]
    verts, faces = batch
    for profile in profiles:
        count = round((profile[-1][0] - profile[0][0]) * 4)
        stations = np.linspace(profile[0][0], profile[-1][0], count + 1)
        north, centers, heights, widths = np.array(profile).T
        sections = [np.interp(stations, north, v) for v in (centers, heights, widths)]
        for row, (y, x, h, w) in enumerate(zip(stations, *sections)):
            for col in range(33):
                u = (col - 16) / 16
                shoulder = max(0, abs(u) - .54) / .46
                drop = .10*u*u + 2.9*shoulder**2
                # 西侧支路逐渐压回原坡，减小岔口的侧向高差。
                if u < 0 and 11 < y < 18:
                    drop += min(1, (y-11)/2, (18-y)/2) * .95*u*u
                if row in (0, count):
                    drop += 2.6
                i = len(verts)
                verts.append((x + u*(w + 1.65), y, h - drop))
                if row and col:
                    faces.append((i-34, i-33, i, i-1))


def build(output, layout):
    scene = bpy.context.scene
    dependencies = bpy.context.evaluated_depsgraph_get()
    random = Random(371216)
    batches = defaultdict(lambda: ([], []))
    water = scene.objects.get("LakeSurface")
    if water:
        scene.collection.objects.unlink(water)

    def surface(x, z):
        hit, point, normal, *_ = scene.ray_cast(dependencies, Vector((x, -z, 34)), Vector((0, 0, -1)))
        return (point.z, normal.z) if hit else (-8.0, 0.0)

    def ring_mesh(group, color, center, yaw, rings, sides, irregularity, omit=False):
        # 先消耗轮廓的随机数，避免局部避让导致其余海岸重新散布。
        factors = [random.uniform(1-irregularity, 1+irregularity) for _ in range(sides)]
        if omit:
            return
        vertices, faces = batches[group, color]
        start = len(vertices)
        for rx, rz, height in rings:
            for index, fac in enumerate(factors):
                angle = (index + 0.5) * 2*pi/sides
                x, z = cos(angle)*rx*fac, sin(angle)*rz*fac
                vertices.append((center[0] + x*cos(yaw)-z*sin(yaw), -center[1] - x*sin(yaw)-z*cos(yaw), center[2] + height))
        faces.append(tuple(start + n for n in range(sides)))
        for layer in range(len(rings)-1):
            row = start + layer*sides
            for n in range(sides):
                m = (n+1) % sides
                faces.append((row+n, row+n+sides, row+m+sides, row+m))
        last = start + (len(rings)-1)*sides
        faces.append(tuple(last + n for n in reversed(range(sides))))

    # 踏面按横剖面加厚，前端延长到土路。仅调整景观层。
    wear = Random(371217)
    def slab(group, color, center, yaw, width, depth, thickness):
        vertices, faces = batches[group, color]
        start = len(vertices)
        w, d = width/2, depth/2
        l, r = wear.uniform(.07,.23), wear.uniform(.06,.18)
        outline = [(-w+l,-d), (w-r,-d), (w,-d+r), (w,d-.07),
                   (w-.1,d), (-w+.12,d), (-w,d-.1), (-w,-d+l)]
        if wear.random()<.43:
            t=wear.uniform(-w*.45,w*.45)
            outline[1:1]=[(t-.13,-d),(t,-d+.105),(t+.12,-d)]
        n=len(outline)
        for inset, dz in ((.035,-thickness),(0,-.09),(.065,0)):
            for u,v in outline:
                x,z=u*(1-inset/w),v*(1-inset/d)
                vertices.append((center[0]+x*cos(yaw)-z*sin(yaw),
                                 -center[1]-x*sin(yaw)-z*cos(yaw),center[2]+dz))
        faces.append(tuple(range(start,start+n)))
        for i in range(start,start+2*n,n):
            for j in range(n):
                k=(j+1)%n
                faces.append((i+j,i+j+n,i+k+n,i+k))
        faces.append(tuple(reversed(range(start+2*n,start+3*n))))

    grade_landings(batches["路床", 0])
    for index, (foot, top, width, count) in enumerate(STAIRS, 1):
        base, finish = Vector(foot), Vector(top)
        axis = (finish - base).normalized()
        across = Vector((-axis.y, axis.x))
        yaw = atan2(across.y, across.x)
        base -= axis * 1.48
        length = (finish - base).length
        low = surface(*base)[0]
        high = (4.77, 9.01, 13.28)[index-1]
        print("梯段", index, "起止高程", low, high)
        for step in range(count):
            p = base + axis * (step + .5) * length/count
            elev = low + (step+1) * (high-low)/count
            depth = length/count
            half = width*.41
            seam = wear.uniform(-.95,.95)
            for left,right in ((-half,seam),(seam,half)):
                c = p + across*((left+right)*.5)
                slab(f"石阶_{index}", wear.randrange(4), (c.x,c.y,elev+wear.uniform(0,.028)),
                     yaw,right-left-.016,depth+.055,2.6)
            if step%2 == 0:
                for side in (-1,1):
                    c=p+across*(half+.27)*side+axis*depth*.49
                    slab("岩石灰蓝",wear.choice([1,2,4]),(c.x,c.y,elev+.62+wear.uniform(-.08,.09)),
                         yaw,.72,depth*2-.025,3.45)
            # 保持原有树林和岩块随机序列。
            for _ in range(4):
                random.random()

    roads = [(width, smooth_path(points)) for width, points in PATHS]
    # 保留原山脊空地和林带的布点基线。西岔道改线后只移开占道的树石。
    clearings = roads.copy()
    clearings[1] = (1.85, smooth_path([(125, -14), (116, -15.5), (108, -17), (100, -19),
                                       (92, -24), (89, -33), (91, -43), (100, -52)]))

    def on_fork(x, z, margin):
        width, points = roads[1]
        p = Vector((x, z))
        return any(line_distance(p, a, b) < width + margin for a, b in zip(points, points[1:]))

    rare_cliffs = set(map(tuple, layout["terrain"]["cliff"]))
    water_cells = set(map(tuple, layout["terrain"]["water"]))

    def free_scenery(x, z, radius, allow_water=False):
        for ox, oz in ((0, 0), (radius, 0), (-radius, 0), (0, radius), (0, -radius)):
            cell = floor(x + ox), floor(z + oz)
            if 0 <= cell[0] < 196 and 0 <= cell[1] < 80:
                if cell not in rare_cliffs and (not allow_water or cell not in water_cells):
                    return False
        return True

    def near_clearing(x, z, margin):
        p = Vector((x, z))
        for width, points in clearings:
            if any(line_distance(p, a, b) < width + margin for a, b in zip(points, points[1:])):
                return True
        return False

    planted = []
    groves = [(44, 5, 13, 16), (58, -18, 14, 17), (92, -36, 13, 20), (103, -12, 11, 11),
              (142, -46, 17, 13), (43, 46, 11, 28), (53, 84, 18, 15),
              (85, 106, 21, 13), (130, 89, 20, 20), (176, 85, 11, 15)]
    for gx, gz, rx, rz in groves:
        for _ in range(90):
            dx, dz = random.uniform(-1, 1), random.uniform(-1, 1)
            if dx*dx + dz*dz > 1:
                continue
            x, z = gx + dx*rx, gz + dz*rz
            if not free_scenery(x, z, 2.7) or near_clearing(x, z, 1.4):
                continue
            if any((x-u)**2 + (z-v)**2 < 15.0 for u, v in planted):
                continue
            height, slope = surface(x, z)
            if slope < 0.67 or height < WATER_HEIGHT + 1.3:
                continue
            neighbor_floor = min(surface(x+ox, z+oz)[0] for ox, oz in [(2,0),(-2,0),(0,2),(0,-2)])
            if height - neighbor_floor > 1.7:
                continue
            planted.append((x, z))
            # 将弯道内的三棵树退到北侧草台，保持原树形。
            if on_fork(x, z, 1.4):
                z = -29.2 if x < 95 else -23.8
                height, slope = surface(x, z)
                assert slope > .7 and not on_fork(x, z, 1.4), (x, z, height, slope)
            size = random.uniform(2.5, 5.3)
            color = random.randrange(4)
            yaw = random.uniform(0, pi*2)
            ring_mesh("树干", color%2, (x, z, height - size*.05), yaw,
                      [(size*.075, size*.075, 0), (size*.044, size*.044, size*.40)], 7, .14)
            if random.random() < .62:
                for tier, (level, radius) in enumerate(((.23, .31), (.43, .25), (.62, .19))):
                    r = size*radius
                    ring_mesh("冷杉", min(4, color + (tier == 2)), (x, z, height + size*level), yaw + tier*.26,
                              [(r*.64, r*.64, -size*.045), (r, r, 0), (r*.64, r*.64, size*.12), (.02, .02, size*.38)], 9, .20)
            else:
                for crown in range(7):
                    a = crown * pi/3 + yaw
                    offset = size*.20 if crown < 6 else 0.0
                    r = size*random.uniform(.16, .25)
                    c = (x + offset*cos(a), z + offset*sin(a), height + size*(.53 if crown < 6 else .74))
                    ring_mesh("阔叶", (color + crown%3)%5, c, a,
                              [(r*.46, r*.46, -r*.72), (r, r, -r*.2), (r*.81, r*.81, r*.58), (r*.38, r*.38, r*.84)], 8, .16)

    rocks = []
    # 沿镜头中可见的断崖与岬尖成簇布置，避开新石阶的前缘。
    for gx, gz, rx, rz in [(18, 56, 17, 36), (135, -29, 31, 33), (109, 104, 37, 21),
                            (175, -8, 13, 16), (155, 50, 12, 26), (142, -64, 24, 12)]:
        for _ in range(120):
            x, z = gx + random.uniform(-rx, rx), gz + random.uniform(-rz, rz)
            if not free_scenery(x, z, 2.2, True) or near_clearing(x, z, 1.1):
                continue
            if z < 0 and any(line_distance(Vector((x,z)),Vector(a),Vector(b)) < 5.1
                             for a,b,_,_ in STAIRS):
                continue
            height, slope = surface(x, z)
            if not WATER_HEIGHT - .55 < height < 20 or (slope > .81 and height > .6):
                continue
            if any((x-u)**2 + (z-v)**2 < 11.0 for u, v in rocks + planted):
                continue
            rocks.append((x,z))
            sx = random.uniform(.96, 2.65)
            sz = sx * random.uniform(.62, .91)
            tall = sx * random.uniform(.68, 1.72)
            ring_mesh("岩石灰蓝", random.randrange(5), (x, z, height - tall*.50), random.uniform(0, 2*pi),
                      [(sx*.74, sz*.75, -tall*.65), (sx, sz, -tall*.24), (sx*.86, sz*.89, tall*.41),
                       (sx*.61, sz*.66, tall*.69)], random.choice([5, 6, 7]), .22,
                      omit=on_fork(x, z, sx))

    # 样区按坡脚聚集砾石，在外围乔木下补灌丛和幼树。
    for _ in range(550):
        x,z=random.uniform(98,166),random.uniform(-49,6)
        if not free_scenery(x,z,1.25) or near_clearing(x,z,.75):
            continue
        h,slope=surface(x,z)
        if slope<.69 or h<-.92 or h>13:
            continue
        neighbors=[surface(x+u,z+v)[0] for u,v in [(1,0),(-1,0),(0,1),(0,-1)]]
        if min(neighbors)<h-.95:
            continue
        edge=max(neighbors)>h+.38 or h<-.45
        grove=any((x-u)**2+(z-v)**2<23 for u,v in planted)
        if not edge and not grove and random.random()>.11:
            continue
        scale=random.uniform(.24,.68) * (1 if edge else 1.38)
        green=h>.22 and (grove or random.random()<.48)
        for k in range(random.randint(3,6)):
            a=k*2.4
            u,v=x+cos(a)*scale*k*.41,z+sin(a)*scale*k*.41
            floor_h,n=surface(u,v)
            if abs(h-floor_h)>.36 or n<.68 or not free_scenery(u,v,.72):
                continue
            r=scale*(1-k*.14)
            if green:
                ring_mesh("阔叶",random.choice([1,2,3,4]),(u,v,floor_h),a,
                          [(r*.6,r*.6,-r*.35),(r,r*.87,r*.41),(r*.58,r*.57,r*.94)],7,.23,
                          omit=on_fork(u, v, r))
            else:
                ring_mesh("岩石灰蓝",random.randrange(5),(u,v,floor_h),a,
                          [(r,r*.7,-r*.45),(r*.86,r*.65,r*.36),(r*.56,r*.48,r*.59)],6,.20,
                          omit=on_fork(u, v, r))

    # 用高低不一的风化石和矮灌木衔接挡墙、树根和崖脚，路心留空。
    for x, z in [(127, -2), (133.9, -1.6), (133.6, -4.7), (132.8, -8.5),
                 (129.3, -13.4), (119.3, -18.5), (126.8, -19.3), (126.6, -22.5),
                 (127.4, -25.8), (119.1, -27), (129, -30), (120, -33),
                 (127.2, -35), (127.5, -38.7), (126.9, -42), (119.1, -44)]:
        for k in range(9):
            angle = k*2.4
            u, v = x + cos(angle)*k*.18, z + sin(angle)*k*.22
            h, slope = surface(u, v)
            if slope < .52 or h < -.65 or v > -.75 or near_clearing(u, v, .6):
                continue
            r = random.uniform(.69, 1.13) * (1 - k*.09)
            leafy = k % 3 == 1
            ring_mesh("阔叶" if leafy else "岩石灰蓝", random.randrange(1, 5), (u, v, h), angle,
                      [(r*.8, r*.66, -r*.74), (r, r*.76, r*.28),
                       (r*.61, r*.54, r*(1.23 if leafy else .74))], 7, .20)

    collection = bpy.data.collections.new("海岸精修 · 石阶、岩块与林缘")
    scene.collection.children.link(collection)
    materials = {}
    bpy.ops.object.select_all(action="DESELECT")
    for (group, color), (vertices, faces) in batches.items():
        palette = PALETTE["板岩石阶" if group.startswith("石阶_") else group]
        rgb = palette[color]
        if rgb not in materials:
            material = bpy.data.materials.new(f"{group}_{rgb}")
            material.diffuse_color = tuple(linear_channel(int(rgb[i:i+2], 16)/255) for i in (0,2,4)) + (1.0,)
            material.use_nodes = True
            shader = next(n for n in material.node_tree.nodes if n.type == "BSDF_PRINCIPLED")
            shader.inputs["Base Color"].default_value = material.diffuse_color
            shader.inputs["Roughness"].default_value = 0.94
            materials[rgb] = material
        mesh = bpy.data.meshes.new(group)
        mesh.from_pydata(vertices, [], faces)
        editable = bmesh.new()
        editable.from_mesh(mesh)
        bmesh.ops.recalc_face_normals(editable, faces=list(editable.faces))
        editable.to_mesh(mesh)
        editable.free()
        if group == "路床":
            for face in mesh.polygons:
                face.use_smooth = True
        mesh.materials.append(materials[rgb])
        obj = bpy.data.objects.new(f"{group}_{color + 1}", mesh)
        collection.objects.link(obj)
        obj.select_set(True)

    bake_roads(roads, output / "moonlake_road_mask.png")
    export_path = output / "moonlake_coastal_detail.glb"
    bpy.ops.export_scene.gltf(filepath=str(export_path), export_format="GLB", use_selection=True)
    if water:
        scene.collection.objects.link(water)
    camera = bpy.data.objects.new("设计图构图 · 45° 俯视", bpy.data.cameras.new("设计图正交镜头"))
    camera.data.type = "ORTHO"
    camera.data.ortho_scale = 188
    target = Vector((117, -27, 0))
    camera.location = target + Vector((.508, -.491, .707)) * 230
    camera.rotation_euler = (target-camera.location).to_track_quat("-Z", "Y").to_euler()
    scene.collection.objects.link(camera)
    scene.camera = camera
    scene.render.resolution_x = 1672
    scene.render.resolution_y = 941
    scene.render.resolution_percentage = 100
    bpy.ops.object.select_all(action="DESELECT")
    for screen in bpy.data.screens:
        for area in screen.areas:
            if area.type == "VIEW_3D":
                area.spaces.active.region_3d.view_perspective = "CAMERA"
                area.spaces.active.shading.color_type = "MATERIAL"
    bpy.ops.wm.save_as_mainfile(filepath=str(output / "moonlake_coastal_detail.blend"), compress=True)
    print(f"海岸精修导出：三段石阶，{len(planted)} 棵树，{len(rocks)} 组断崖岩块，{len(batches)} 个渲染网格。")


if __name__ == "__main__":
    layout_path, output_dir = (Path(arg).resolve() for arg in sys.argv[sys.argv.index("--") + 1:])
    output_dir.mkdir(parents=True, exist_ok=True)
    build(output_dir, json.loads(layout_path.read_text(encoding="utf-8")))
