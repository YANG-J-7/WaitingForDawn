"""从 Godot 取样构建月牙双湾的 Blender 白模和预览用 GLB。"""

import argparse
import json
import math
import random
import sys
from pathlib import Path

import bpy
from mathutils import Vector


PALETTE = {
    "grass": "73934A", "mountain_grass": "879757", "forest": "526E3F",
    "boundary": "637847", "cliff": "807D73", "rock_dark": "686960",
    "road": "A58D65", "ramp": "A19C88", "stair": "B0A99B",
    "shore": "CFB78C", "water": "31617B", "shallows": "4A8B96",
    "pine": "416748", "leaf": "557544", "trunk": "63503C",
}

# 坐标以格为单位。新增梯位于 P01 南沿和 P02 北缘之间。
WEST_PASS = [(-41, 42), (-33, 41), (-25, 41), (-17, 43), (-9, 45), (0, 46), (9, 46)]
NEW_STAIR_TOP = (157.0, 8.0)
NEW_STAIR_FOOT = (157.0, 10.0)
NEW_STAIR_CUT = {(x, y) for x in (156, 157) for y in (8, 9)}


def collection(name, scene):
    group = bpy.data.collections.new(name)
    scene.collection.children.link(group)
    return group


def linear_color(code):
    values = [int(code[i:i + 2], 16) / 255 for i in (0, 2, 4)]
    return tuple(v / 12.92 if v < 0.04045 else ((v + 0.055) / 1.055) ** 2.4 for v in values)


def make_materials():
    materials = {}
    for name, code in PALETTE.items():
        material = bpy.data.materials.new(name)
        material.diffuse_color = (*linear_color(code), 1.0)
        material.use_nodes = True
        shader = next(node for node in material.node_tree.nodes if node.type == "BSDF_PRINCIPLED")
        shader.inputs["Base Color"].default_value = material.diffuse_color
        shader.inputs["Roughness"].default_value = 0.36 if name in ("water", "shallows") else 0.88
        materials[name] = material
    return materials


class MeshBuilder:
    """按共同坐标合并顶点，保留可独立编辑的材质和面。"""

    def __init__(self):
        self.vertices = {}
        self.faces = []
        self.kinds = []

    def face(self, points, kind):
        indices = []
        for point in points:
            key = tuple(round(float(value), 5) for value in point)
            indices.append(self.vertices.setdefault(key, len(self.vertices)))
        if len(set(indices)) >= 3:
            self.faces.append(indices)
            self.kinds.append(kind)

    def object(self, name, group, materials, smooth=False):
        mesh = bpy.data.meshes.new(name)
        mesh.from_pydata(list(self.vertices), [], self.faces)
        mesh.update()
        assert not mesh.validate(), name
        used = list(dict.fromkeys(self.kinds))
        for kind in used:
            mesh.materials.append(materials[kind])
        slots = {kind: index for index, kind in enumerate(used)}
        uv = mesh.uv_layers.new(name="地表坐标")
        for face, kind in zip(mesh.polygons, self.kinds, strict=True):
            face.material_index = slots[kind]
            face.use_smooth = smooth
            for loop in face.loop_indices:
                x, y, z = mesh.vertices[mesh.loops[loop].vertex_index].co
                uv.data[loop].uv = (x / 4, (y if abs(face.normal.z) > 0.4 else z) / 4)
        obj = bpy.data.objects.new(name, mesh)
        group.objects.link(obj)
        return obj


class Layout:
    def __init__(self, data):
        self.data = data
        self.width, self.depth = data["grid_size"]
        self.water = data["water_level"]
        self.size = data["cell_size"]
        self.coast = [
            next((x for x in range(self.width) if self.kind(x, y) == "water"), self.width)
            for y in range(self.depth)
        ]
        self.stair_baseline = self.cell_height(156, 10)
        self.stair_summit = self.cell_height(156, 7)

    def kind(self, x, y):
        return self.data["kinds"][y * self.width + x]

    def cell_height(self, x, y):
        return self.data["heights"][y * self.width + x]

    def scenery(self, x, y):
        margin = self.data["scenery_margin"]
        step = self.data["scenery_step"]
        rows = self.data["scenery"]
        u, v = (x + margin) / step, (y + margin) / step
        col = max(0, min(math.floor(u), len(rows[0]) - 2))
        row = max(0, min(math.floor(v), len(rows) - 2))
        north = mix(rows[row][col], rows[row][col + 1], u - col)
        south = mix(rows[row + 1][col], rows[row + 1][col + 1], u - col)
        height = mix(north, south, v - row)
        if x < 0:
            distance = road_distance(x, y)
            weight = max(0.0, 1.0 - distance / 5.0)
            height = mix(height, min(height, max(0.0, (-x - 20) * 0.10)), weight * weight)
        return height

    def height(self, x, y):
        if 0 <= x < self.width and 0 <= y < self.depth:
            cell = (math.floor(x), math.floor(y))
            if cell in NEW_STAIR_CUT:
                return self.stair_baseline
            return self.cell_height(*cell)
        return self.scenery(x, y)

    def corner(self, x, y, height):
        # 平滑海岸阶梯边，逻辑坐标轴与格网外围不做形变。
        delta = 0.0
        if 2 <= y <= self.depth - 2:
            previous, following = self.coast[y - 1:y + 1]
            shore = (previous + following) / 2
            if previous < self.width and following < self.width and abs(previous - following) <= 6:
                delta = max(-0.43, min(0.43, (following - previous) * 0.19))
                delta *= max(0.0, 1.0 - abs(x - shore) / 4.0)
        if x in (0, self.width):
            delta = 0.0
        return (x + delta, -y, height)


def mix(a, b, weight):
    return a + (b - a) * weight


def road_distance(x, y):
    point = Vector((x, y))
    distance = math.inf
    for start, end in zip(WEST_PASS, WEST_PASS[1:]):
        a, b = Vector(start), Vector(end)
        weight = min(1.0, max(0.0, (point - a).dot(b - a) / (b - a).length_squared))
        distance = min(distance, (point - a.lerp(b, weight)).length)
    return distance


def build_playfield(layout, groups, materials):
    meadow, highlands, coast = (MeshBuilder() for _ in range(3))
    for y in range(layout.depth):
        for x in range(layout.width):
            height = layout.height(x + 0.5, y + 0.5)
            kind = layout.kind(x, y)
            if (x, y) in NEW_STAIR_CUT:
                kind = "road"
            if kind == "water" and x < layout.coast[y] + 4:
                kind = "shallows"
            mesh = coast if kind in ("shore", "water", "shallows") else highlands if x >= 103 else meadow
            a, b, c, d = [(x, y), (x + 1, y), (x + 1, y + 1), (x, y + 1)]
            mesh.face([layout.corner(*p, height) for p in (d, c, b, a)], kind)
            for start, end, neighbor in [
                (a, b, (x + 0.5, y - 0.5)), (b, c, (x + 1.5, y + 0.5)),
                (c, d, (x + 0.5, y + 1.5)), (d, a, (x - 0.5, y + 0.5)),
            ]:
                low = layout.height(*neighbor)
                if low < height - 0.004:
                    # 岩层厚面使用两段垂直面，保持原地表高度和接缝坐标。
                    band = mix(low, height, 0.35)
                    for bottom, top, rock in [(low, band, "rock_dark"), (band, height, "cliff")]:
                        mesh.face(
                            [layout.corner(*start, top), layout.corner(*end, top),
                             layout.corner(*end, bottom), layout.corner(*start, bottom)],
                            rock if height - low > 0.25 else kind,
                        )
    for name, mesh in [("Meadow", meadow), ("Highlands", highlands), ("CrescentBays", coast)]:
        mesh.object(name, groups["ground"], materials)


def build_surrounds(layout, group, materials):
    outer = MeshBuilder()
    margin = layout.data["scenery_margin"]
    for y in range(-margin, layout.depth + margin):
        for x in range(-margin, layout.width + margin):
            if 0 <= x < layout.width and 0 <= y < layout.depth:
                continue
            corners = [(x, y + 1), (x + 1, y + 1), (x + 1, y), (x, y)]
            elevations = [layout.scenery(u, v) for u, v in corners]
            if max(elevations) < -0.16:
                kind = "water"
            elif max(elevations) - min(elevations) > 0.75:
                kind = "cliff"
            else:
                kind = "grass"
            outer.face([(u, -v, z) for (u, v), z in zip(corners, elevations, strict=True)], kind)
    outer.object("OuterFoothillsAndLake", group, materials, smooth=True)


def stair_mesh(builder, a, b, width, count):
    difference = b - a
    normal = Vector((-difference.y, difference.x, 0)).normalized() * width / 2
    for index in range(count):
        start, end = a.lerp(b, index / count), a.lerp(b, (index + 1) / count)
        level = end.z - 0.002
        foot = start.copy()
        start.z = level
        end.z = level
        builder.face([start - normal, end - normal, end + normal, start + normal], "stair")
        builder.face([start + normal, start - normal, foot - normal, foot + normal], "cliff")


def build_routes(layout, group, materials):
    west = MeshBuilder()
    segments = []
    for (start_x, start_y), (end_x, end_y) in zip(WEST_PASS, WEST_PASS[1:]):
        count = math.ceil((end_x - start_x) * 3)
        for index in range(count):
            weight = index / count
            segments.append((mix(start_x, end_x, weight), mix(start_y, end_y, weight)))
    segments.append(WEST_PASS[-1])

    def road_edge(x, y, side):
        width = mix(1.45, 0.23, max(0.0, x / WEST_PASS[-1][0]))
        edge = y + side * width
        clearance = mix(0.07, 0.016, min(1.0, max(0.0, (x + 8.0) / 8.0)))
        return (x, -edge, layout.height(x, edge) + clearance)

    for a, b in zip(segments, segments[1:]):
        west.face([road_edge(*a, 1), road_edge(*b, 1), road_edge(*b, -1), road_edge(*a, -1)], "road")
    west.object("WestPassMeadow", group, materials)

    for record in layout.data["stair_centerlines"]:
        points = [Vector((x / layout.size, -y / layout.size, layout.height(x / layout.size, y / layout.size)))
                  for x, y in record["points_world"]]
        if points[0].z > points[-1].z:
            points.reverse()
        stair = MeshBuilder()
        # 既有梯按运行中线取样，踏面略抬高避免与底面重合。
        for a, b in zip(points, points[1:]):
            stair_mesh(stair, a + Vector((0, 0, 0.28)), b + Vector((0, 0, 0.28)),
                       1.15, max(1, math.ceil((b - a).length * 1.65)))
        stair.object(record["id"], group, materials)

    lower = Vector((NEW_STAIR_FOOT[0], -NEW_STAIR_FOOT[1], layout.stair_baseline + 0.004))
    upper = Vector((NEW_STAIR_TOP[0], -NEW_STAIR_TOP[1], layout.stair_summit + 0.002))
    assert upper.z - lower.z > 0.5
    stair = MeshBuilder()
    stair_mesh(stair, lower, upper, 1.99, 7)
    stair.object("S10_Review_P02_P01", group, materials)


def link_primitive(group, material):
    obj = bpy.context.object
    for existing in list(obj.users_collection):
        existing.objects.unlink(obj)
    group.objects.link(obj)
    obj.data.materials.append(material)
    return obj


def build_forest(layout, group, materials):
    rng = random.Random(1209)
    bpy.ops.mesh.primitive_ico_sphere_add(subdivisions=1, radius=1.0)
    leaf = link_primitive(group, materials["leaf"])
    bpy.ops.mesh.primitive_cone_add(vertices=7, radius1=1.0, depth=1.0)
    pine = link_primitive(group, materials["pine"])
    bpy.ops.mesh.primitive_cylinder_add(vertices=6, radius=1.0, depth=1.0)
    trunk = link_primitive(group, materials["trunk"])
    meshes = [obj.data for obj in (leaf, pine, trunk)]
    for obj in (leaf, pine, trunk):
        bpy.data.objects.remove(obj, do_unlink=True)

    def place(name, mesh, position, scale):
        obj = bpy.data.objects.new(name, mesh)
        group.objects.link(obj)
        obj.location = position
        obj.scale = scale
        obj.rotation_euler.z = rng.uniform(0, math.tau)

    for y in range(-35, layout.depth + 35, 4):
        for x in range(-35, layout.width + 9, 4):
            u, v = x + rng.uniform(-1.3, 1.3), y + rng.uniform(-1.3, 1.3)
            inside = 0 <= u < layout.width and 0 <= v < layout.depth
            if inside or road_distance(u, v) < 3.3:
                continue
            h = layout.height(u, v)
            if h < 0.50 or h > 14 or rng.random() > 0.69:
                continue
            size = rng.uniform(1.65, 3.5)
            place("Trunk", meshes[2], (u, -v, h + size * 0.25), (size * 0.08, size * 0.08, size * 0.54))
            if rng.random() < 0.52:
                for tier in range(3):
                    base = size * (0.46 - tier * 0.09)
                    place("Pine", meshes[1], (u, -v, h + size * (0.52 + tier * 0.21)),
                          (base, base, size * 0.60))
            else:
                for dx, dy, dz in [(-0.28, 0, 0.72), (0.25, 0.16, 0.83), (0.12, -0.24, 0.70)]:
                    place("Broadleaf", meshes[0], (u + dx * size, -v + dy * size, h + dz * size),
                          (size * 0.42, size * 0.38, size * 0.35))


def marker(group, name, xyz):
    obj = bpy.data.objects.new(name, None)
    obj.location = xyz
    obj.empty_display_type = "PLAIN_AXES"
    obj.empty_display_size = 1.2
    group.objects.link(obj)
    return obj


def add_camera(scene, group, layout):
    target = Vector((layout.width * 0.47, -layout.depth * 0.49, 0))
    pitch, azimuth = map(math.radians, (47, 30))
    back = Vector((math.sin(azimuth) * math.cos(pitch), -math.cos(azimuth) * math.cos(pitch), math.sin(pitch)))
    camera = bpy.data.objects.new("正交评审 47°", bpy.data.cameras.new("正交评审"))
    camera.location = target + back * 230
    camera.rotation_euler = (-back).to_track_quat("-Z", "Y").to_euler()
    camera.data.type = "ORTHO"
    camera.data.ortho_scale = 224
    camera.data.clip_end = 650
    group.objects.link(camera)
    scene.camera = camera
    scene.render.resolution_x = 1600
    scene.render.resolution_y = 900
    scene.render.resolution_percentage = 100


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("layout", type=Path)
    parser.add_argument("blend", type=Path)
    parser.add_argument("glb", type=Path)
    args = parser.parse_args(sys.argv[sys.argv.index("--") + 1:])
    layout = Layout(json.loads(args.layout.read_text(encoding="utf-8")))
    assert (layout.width, layout.depth, layout.size) == (196, 80, 36)
    bpy.ops.wm.read_factory_settings(use_empty=True)
    scene = bpy.context.scene
    scene.name = "月湖山谷·月牙双湾全图白模"
    groups = {key: collection(name, scene) for key, name in [
        ("ground", "正式范围地表"), ("scenery", "外围景观"), ("route", "道路与石梯"),
        ("forest", "树木占位"), ("anchors", "坐标校准"), ("review", "评审相机"),
    ]}
    materials = make_materials()
    build_playfield(layout, groups, materials)
    build_surrounds(layout, groups["scenery"], materials)
    build_routes(layout, groups["route"], materials)
    build_forest(layout, groups["forest"], materials)
    for name, position in {
        "GridNW": (0, 0, 0), "GridNE": (layout.width, 0, 0),
        "GridSW": (0, -layout.depth, 0), "GridElevation": (0, 0, 2),
        "WestPass": (0, -46, 0),
        "NewStairTop": (*NEW_STAIR_TOP, layout.stair_summit),
        "NewStairFoot": (*NEW_STAIR_FOOT, layout.stair_baseline),
    }.items():
        x, y, z = position
        if name.startswith("NewStair"):
            y = -y
        marker(groups["anchors"], name, (x, y, z))
    add_camera(scene, groups["review"], layout)
    for screen in bpy.data.screens:
        for area in screen.areas:
            if area.type == "VIEW_3D":
                area.spaces.active.region_3d.view_perspective = "CAMERA"
                area.spaces.active.shading.color_type = "MATERIAL"
    bpy.ops.wm.save_as_mainfile(filepath=str(args.blend.resolve()))
    for obj in scene.objects:
        obj.select_set(obj.type in ("MESH", "EMPTY"))
    bpy.ops.export_scene.gltf(filepath=str(args.glb.resolve()), export_format="GLB", use_selection=True)
    print(f"正式边界 {layout.width}×{layout.depth}，新梯高差 {layout.stair_summit-layout.stair_baseline:.2f}")


if __name__ == "__main__":
    main()
