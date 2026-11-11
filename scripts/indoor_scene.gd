extends Node3D
## 屋内(部屋)シーンのルート。
##
## JP: 重力が固定であることを宣言し、屋外への遷移を取り持つ。
## colony_scene.gd と対になる。

const HomeLocation = preload("res://scripts/home_location.gd")
const ShellScript = preload("res://scripts/colony_shell.gd")
const PropsScript = preload("res://scripts/colony_props.gd")

## 屋内の建物(`HomeLocation.load_home`)。設定が無い・読めないときは空(今までの屋内。窓の外は簡易な景色)。
var home := {}


func _enter_tree() -> void:
	GravityState.set_source(GravityState.Source.FIXED)


func _ready() -> void:
	# 開発用: user://dev.cfg の [outdoor_start] があれば、最初の 1 回だけ、屋内を飛ばして、屋外のその位置にロボットが立った状態で始める。
	# (検査は `--script`(短い形は `-s`)で動かすので、対象外にする)
	var args := OS.get_cmdline_args()
	if not ("--script" in args or "-s" in args) and not SceneRouter.dev_start_used and not SceneRouter.dev_outdoor_start().is_empty():
		SceneRouter.dev_start_used = true
		SceneRouter.go_outdoor_dev.call_deferred()
		return
	home = SceneRouter.home()
	if not home.is_empty():
		# JP: 窓の外のコロニーの構築は重い(数秒)。先に「読み込み中」の表示を 2 フレーム描いて(起動時は、最初の描画の前に止まって、暗いまま待たされる)から行う
		SceneRouter.loading_holds += 1
		await get_tree().process_frame
		await get_tree().process_frame
		_build_world()
		SceneRouter.loading_holds -= 1


## 窓の外に、本物のコロニー(地形つき)を置く。部屋の座標系(床の上面が高さ 0、窓は +Z)が、建物の場所の地面に合うよう、
## コロニー全体を、部屋の座標系 → ワールドの変換の逆で動かす(さらに 0.3 m 下げて、地形が部屋の床を覆わないようにする)。その建物の箱は描かない(窓の外を遮るため)。
## 物理(重力・床)は部屋の中だけなので、地形は `ColonyPhysics` に登録しない。
func _build_world() -> void:
	var room: Node = $Room
	var world := Node3D.new()
	world.name = "World"
	world.transform = HomeLocation.world_transform(home)
	var shell := Node3D.new()
	shell.name = "ColonyShell"
	shell.set_script(ShellScript)
	shell.use_terrain = true
	shell.register_physics = false
	var props := Node3D.new()
	props.name = "ColonyProps"
	props.set_script(PropsScript)
	props.skip_terrain = home.terrain
	props.skip_index = home.index
	world.add_child(shell)
	world.add_child(props)
	room.add_child(world)
	room.set_world(shell, props)
	_set_room_height(room, home.room_height)


func _unhandled_input(event: InputEvent) -> void:
	if not UiState.accepts_input():
		return
	# JP: 部屋の出口は描画しない方針なので、場所を問わず E だけで外へ出る。
	# 外へ出るとビークルに乗って部屋の上空に現れる(元プロジェクトの SPEC.md 8.13)。
	if event.is_action_pressed(&"enter_exit") and not SceneRouter.busy:
		SceneRouter.go_outdoor()


## 部屋の高さを変える(最上階の部屋は、天井が屋根の高さ。`HomeLocation.load_home` の `room_height`)。床の上面が y = 0、天井の下面が y = height。
## 南の壁の窓(敷居 1 m・上端 2.6 m)の高さは変えない。部屋のもとの高さ(10 m)なら何もしない。
func _set_room_height(room: Node, height: float) -> void:
	if absf(height - HomeLocation.ROOM_HEIGHT_GROUND) < 0.001:
		return
	var h := height
	var top := HomeLocation.WINDOW_TOP
	var sill := HomeLocation.WINDOW_SILL
	(room.get_node("Ceiling") as Node3D).position.y = h + 0.1
	for wall_name in ["WallNorth", "WallEast", "WallWest"]:
		var wall: Node3D = room.get_node(wall_name)
		wall.position.y = h * 0.5
		_resize(wall.get_node("MeshInstance3D"), wall.get_node("CollisionShape3D"), h)
	var south: Node3D = room.get_node("WallSouth")
	south.position.y = h * 0.5
	for side in ["Left", "Right"]:                                                    # 窓の左右の壁(全高)
		_resize(south.get_node("Mesh" + side), south.get_node("Shape" + side), h)
	var above_h := h - top                                                             # 窓の上の壁(窓の上端から天井まで)
	_resize(south.get_node("MeshAbove"), south.get_node("ShapeAbove"), above_h)
	south.get_node("MeshAbove").position.y = top + above_h * 0.5 - h * 0.5
	south.get_node("ShapeAbove").position.y = top + above_h * 0.5 - h * 0.5
	south.get_node("MeshBelow").position.y = sill * 0.5 - h * 0.5                      # 窓の下の壁(床から敷居まで)
	south.get_node("ShapeBelow").position.y = sill * 0.5 - h * 0.5
	for frame in ["FrameTop", "FrameBottom", "FrameLeft", "FrameRight"]:               # 窓枠は、窓の高さのまま(壁の中心が動いたぶん、ずらす)
		var node: Node3D = south.get_node(frame)
		node.position.y += 5.0 - h * 0.5
	(room.get_node("CeilingLight") as Node3D).position.y = maxf(h - 1.5, 1.0)


## 箱(BoxMesh と BoxShape3D)の高さ(y)を変える。メッシュと形は、シーンの中で複数の壁が共有している場合があるので、複製して変える。
func _resize(mesh_node: Node, shape_node: Node, height: float) -> void:
	var mi := mesh_node as MeshInstance3D
	var cs := shape_node as CollisionShape3D
	var mesh := (mi.mesh as BoxMesh).duplicate() as BoxMesh
	mesh.size = Vector3(mesh.size.x, height, mesh.size.z)
	mi.mesh = mesh
	var shape := (cs.shape as BoxShape3D).duplicate() as BoxShape3D
	shape.size = Vector3(shape.size.x, height, shape.size.z)
	cs.shape = shape


## 初期位置に戻す(メニューの「初期位置に戻す」から呼ばれる)。
## JP: 屋内の初期位置は部屋の中央寄り。重力も通常に戻す。
func reset_to_start() -> void:
	var player: CharacterBody3D = $Player
	player.global_transform = Transform3D(Basis.IDENTITY, SceneRouter.INDOOR_SPAWN)
	player.velocity = Vector3.ZERO
	player.center_view()
	GravityState.set_mode(GravityState.GravityMode.NORMAL)
	$GuideUI.show_line("部屋の真ん中に戻った。")
