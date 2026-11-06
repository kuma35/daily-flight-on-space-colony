# JP: Carlos.Maciel の「F16-C Falcon」(CC BY 4.0)の .blend を、ゲーム用の .glb に変換する(Blender 4.0.2 で確認)。
#   F16_DIR=<データ置き場>/models/CarlosMaciel/F16-C_Falcon \
#     blender -b --disable-autoexec $F16_DIR/source/*.blend --python tools/models/blend_to_glb_f16c.py
# 入力: $F16_DIR/source/*.blend、$F16_DIR/textures/*.png(元の .blend は作者の Desktop を指すので、パスを差し替える)。
# 出力: $F16_DIR/export/F16-C_Falcon.glb(リポジトリの外。ゲームは user://models/ へコピーして読む)。
# 改変(AIRCRAFT.md の「使用モデルの出典」にも書く): 操縦士・射出座席を外す、全長を実機の 15.06 m に拡大(約 1.65 倍)、
# 外形の中心を原点に。出力の向き: 機首が -Z、上が +Y、右が +X(このプロジェクトの機体の局所軸と同じ)。
import bpy, mathutils, os, sys
D=os.environ["F16_DIR"]
tex=D+"/textures/"
# テクスチャのパスを、データ置き場の textures へ差し替える(元のパスは作者の Desktop)
for im in bpy.data.images:
    base=os.path.basename(im.filepath)
    p=tex+base
    if os.path.exists(p):
        im.filepath=p; im.reload()
    elif base:
        print("MISSING TEXTURE",base)
# 機内の操縦士・射出座席は外観に不要なので外す
for n in ["Pilot","Eject_Seat"]:
    o=bpy.data.objects.get(n)
    if o: bpy.data.objects.remove(o, do_unlink=True)
meshes=[o for o in bpy.data.objects if o.type=='MESH']
mn=mathutils.Vector((1e9,)*3); mx=mathutils.Vector((-1e9,)*3)
for o in meshes:
    for v in o.data.vertices:
        w=o.matrix_world@v.co
        for i in range(3):
            mn[i]=min(mn[i],w[i]); mx[i]=max(mx[i],w[i])
length=mx[1]-mn[1]
REAL_LENGTH=15.06   # F-16C の全長(m)
s=REAL_LENGTH/length
center=(mn+mx)/2
print("length",length,"scale",s,"center",center)
root=bpy.data.objects.new("F16C",None)
bpy.context.scene.collection.objects.link(root)
for o in meshes:
    mw=o.matrix_world.copy()
    o.parent=root
    o.matrix_parent_inverse=mathutils.Matrix.Identity(4)
    o.matrix_world=mw
root.scale=(s,s,s)
root.location=-center*s
bpy.context.view_layer.update()
out=D+"/export/F16-C_Falcon.glb"
bpy.ops.export_scene.gltf(filepath=out, export_format='GLB', export_yup=True, export_apply=True)
print("EXPORTED",out)
