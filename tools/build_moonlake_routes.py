"""为独立配准台生成可替换的 M2 高地与 S6，不写入可玩关卡。"""
import json
from math import floor, dist, ceil
from pathlib import Path
import sys

import bpy
from mathutils import Vector

sys.path.insert(0, str(Path(__file__).resolve().parent))
from build_moonlake_whitebox import (Layout, MeshBuilder, build_playfield,
                                     collection, make_materials, mix, stair_mesh)


def build(layout, output):
    bpy.ops.wm.read_factory_settings(use_empty=True)
    group = collection("配准样段", bpy.context.scene)
    materials = make_materials()
    # 在原先的谷底末端与 S6 上口之间按行放坡。只取实际经过的格。
    lane = layout.data["valley_route"]
    cells, shoulders = set(), set()
    for a, b in zip(lane, lane[1:]):
        n = ceil(dist(a, b) * 40)
        for i in range(n + 1):
            x, y = (mix(u, v, i/n) for u, v in zip(a, b))
            cells.add((floor(x), floor(y)))
            # 供灰盒狼转向时前后脚落地，肩部仍与道路分色。
            for dx in (-.68, 0, .68):
                for dy in (-.68, 0, .68):
                    shoulders.add((floor(x + dx), floor(y + dy)))
    foot = layout.cell_height(145, 32)
    top = layout.cell_height(148, 28)
    start = layout.cell_height(149, 17)
    for x, y in shoulders:
        idx = y * layout.width + x
        layout.data["heights"][idx] = (mix(start, top, min(1, (y-17)/10))
                                       if y > 17 else .23 + y/60)
        layout.data["kinds"][idx] = "road" if (x, y) in cells else "mountain_grass"
    # 梯下留出基座，梯顶北侧保留平台，避免原格面穿出踏面。
    for x, y in layout.data["stair_treads"][5]["cells"]:
        layout.data["heights"][int(y) * layout.width + int(x)] = mix(foot, top, max(0, (31-y)/4))
    for x, y in [(145, 32), (145, 33), (146, 33)]:
        layout.data["heights"][y * layout.width + x] = foot
    build_playfield(layout, {"ground": group}, materials)
    for name in ("Meadow", "CrescentBays"):
        bpy.data.objects.remove(group.objects[name], do_unlink=True)
    a, *_, b = next(s["points_world"] for s in layout.data["stair_centerlines"] if s["id"] == "S6")
    lower = Vector((a[0]/layout.size, -a[1]/layout.size, foot))
    upper = Vector((b[0]/layout.size, -b[1]/layout.size, top))
    steps = MeshBuilder()
    stair_mesh(steps, lower, upper, 1.15, 10)
    # 补齐斜梯两侧可见的立面。
    side = Vector((-(upper-lower).y, (upper-lower).x, 0)).normalized() * .575
    for i in range(10):
        a, b = lower.lerp(upper, i/10), lower.lerp(upper, (i+1)/10)
        a.z = b.z = b.z - .002
        for offset in (side, -side):
            p, q = a + offset, b + offset
            if offset == -side:
                p, q = q, p
            steps.face([p, q, (q.x, q.y, 0), (p.x, p.y, 0)], "cliff")
    steps.object("S6", group, materials)
    assert all(not obj.data.validate() for obj in group.objects)
    bpy.ops.wm.save_as_mainfile(filepath=str(output / "moonlake_routes.blend"), compress=True)
    bpy.ops.export_scene.gltf(filepath=str(output / "moonlake_routes.glb"), export_format="GLB")
    print(f"谷道和连接路 {len(cells)} 格，S6 梯脚 {foot:.3f}，梯顶 {top:.3f}")


if __name__ == "__main__":
    source, destination = [Path(arg).resolve() for arg in sys.argv[sys.argv.index("--")+1:]]
    destination.mkdir(parents=True, exist_ok=True)
    build(Layout(json.loads(source.read_text(encoding="utf-8"))), destination)
