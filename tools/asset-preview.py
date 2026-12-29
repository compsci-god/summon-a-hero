"""Headless mesh preview. The opened Blender file is never saved."""
import json
import sys
from pathlib import Path

import bpy
from mathutils import Vector


def select_meshes(scene, mode):
    meshes = [obj for obj in scene.objects if obj.type == "MESH"]
    marked = [obj for obj in meshes if obj.get("export")]
    chosen = marked if mode == "marked" or (mode == "auto" and marked) else meshes
    if not chosen:
        raise ValueError(f"No meshes for selection {mode}. Scene contains {len(meshes)} meshes.")
    for collection in bpy.data.collections:
        collection.hide_render = collection.hide_select = collection.hide_viewport = False
    for obj in scene.objects:
        obj.hide_render = obj not in chosen
    for obj in chosen:
        if obj.name not in bpy.context.view_layer.objects:
            raise ValueError(f"{obj.name} is excluded from the current view layer.")
        obj.hide_viewport = obj.hide_select = False
        obj.hide_set(False)
    bpy.ops.object.select_all(action="DESELECT")
    for obj in chosen:
        obj.select_set(True)
    bpy.context.view_layer.objects.active = chosen[0]
    bpy.context.view_layer.update()
    return chosen, [obj.name for obj in meshes if obj not in chosen]


def bounds(points):
    lo = Vector(tuple(min(point[i] for point in points) for i in range(3)))
    hi = Vector(tuple(max(point[i] for point in points) for i in range(3)))
    return (lo + hi) / 2, hi - lo


def measure(objects):
    graph = bpy.context.evaluated_depsgraph_get()
    parts, corners = [], []
    for obj in objects:
        evaluated = obj.evaluated_get(graph)
        mesh = evaluated.to_mesh()
        try:
            mesh.calc_loop_triangles()
            box = [evaluated.matrix_world @ Vector(corner) for corner in evaluated.bound_box]
            _, size = bounds(box)
            parts.append(dict(name=obj.name, triangles=len(mesh.loop_triangles), size=list(size)))
            corners.extend(box)
        finally:
            evaluated.to_mesh_clear()
    return parts, corners


def export_meshes(folder, fmt):
    if fmt == "fbx":
        result = bpy.ops.export_scene.fbx(
            filepath=str(folder / "model.fbx"), use_selection=True, object_types={"MESH"},
            apply_scale_options="FBX_SCALE_ALL", use_mesh_modifiers=True,
            axis_forward="-Z", axis_up="Y", path_mode="COPY", embed_textures=True,
            bake_anim=False,
        )
    elif fmt == "glb":
        result = bpy.ops.export_scene.gltf(
            filepath=str(folder / "model.glb"), use_selection=True, export_format="GLB",
            export_apply=True, export_yup=True, export_animations=False,
        )
    else:
        raise ValueError(f"Unknown export format {fmt}")
    if "FINISHED" not in result:
        raise RuntimeError(f"Blender could not export {fmt}.")


def render(scene, corners, folder):
    center, size = bounds(corners)
    radius = max(size.length, 0.01)
    direction = Vector((-0.57, -1, 0.28)).normalized()
    rotation = (-direction).to_track_quat("-Z", "Y")
    offset, extent = bounds([rotation.inverted() @ (point - center) for point in corners])
    camera = bpy.data.objects.new("Preview", bpy.data.cameras.new("Preview"))
    scene.collection.objects.link(camera)
    camera.location = center + rotation @ offset + direction * radius * 2
    camera.rotation_euler = rotation.to_euler()
    camera.data.type = "ORTHO"
    camera.data.ortho_scale = max(extent.x, extent.y, 0.01) * 1.12
    camera.data.clip_start = max(radius * 0.001, 0.0001)
    camera.data.clip_end = radius * 5
    scene.camera = camera
    for name, pos, energy in (
        ("Key", (-2, -3, 4), 2.5), ("Fill", (3, -2, 1), 1.3), ("Rim", (2, 2, 3), 2.0)
    ):
        data = bpy.data.lights.new(name, "SUN")
        data.energy, data.angle = energy, 0.2
        light = bpy.data.objects.new(name, data)
        light.rotation_euler = (-Vector(pos)).to_track_quat("-Z", "Y").to_euler()
        scene.collection.objects.link(light)
    scene.world = bpy.data.worlds.new("Preview")
    scene.world.color = (0.09, 0.10, 0.13)
    scene.render.engine = "BLENDER_EEVEE"
    scene.render.resolution_x = scene.render.resolution_y = 768
    scene.render.resolution_percentage = 100
    scene.render.pixel_aspect_x = scene.render.pixel_aspect_y = 1
    scene.render.use_border = scene.render.use_compositing = scene.render.use_sequencer = False
    scene.render.film_transparent = False
    scene.render.image_settings.file_format = "PNG"
    scene.render.filepath = str(folder / "preview.png")
    bpy.ops.render.render(write_still=True)


source, destination, mode, fmt = sys.argv[sys.argv.index("--") + 1:]
folder = Path(destination)
bpy.ops.wm.open_mainfile(filepath=source, load_ui=False, use_scripts=False)
scene = bpy.context.scene
objects, omitted = select_meshes(scene, mode)
parts, corners = measure(objects)
if fmt != "none":
    export_meshes(folder, fmt)
render(scene, corners, folder)
report = dict(meshes=parts, excluded=omitted, meshCount=len(parts), units="Blender units",
              triangles=sum(p["triangles"] for p in parts), largest=max(parts, key=lambda p:p["triangles"]),
              size=list(bounds(corners)[1]))
(folder / "report.json").write_text(json.dumps(report, indent=2), encoding="utf-8")
