extends SceneTree
## JP: 実際に描画して、内壁が映っているかと陸地・河の色を確かめる。
## headless では描画できないので、画面のあるセッションで実行する。
##
##   DISPLAY=:0 godot4 --path . --script res://tools/checks/render_check.gd --resolution 800x500
##
## 元プロジェクトの SPEC.md 8.22 の「巻き順が逆で内壁がまるごと消える」を検出するために置いた。
## 頂点カラーやマテリアルを読むだけでは表裏の誤りは分からず、描いてみるしかない。

## 出力する PNG の置き場所。空文字なら保存しない。
const SHOT_PATH := "user://render_check.png"

var _frames := 0
var _camera: Camera3D
var _physics
var _shots := []


func _initialize() -> void:
	root.add_child(load("res://scenes/colony.tscn").instantiate())
	_physics = root.get_node("ColonyPhysics")
	_camera = Camera3D.new()
	_camera.far = 40000.0
	root.add_child(_camera)


func _physics_process(_delta: float) -> bool:
	_frames += 1
	# JP: SpringArm や照明が落ち着くまで待ってから撮る。
	if _frames == 30:
		_aim(0.0, 250.0, 0.0)
	elif _frames == 60:
		_grab("陸地(真下)", "green")
		_aim(0.0, 400.0, 55.0)
	elif _frames == 90:
		_grab("河(隣の採光窓セクタ)", "blue")
		_report()
		quit()
	return false


## 位置と向きを決める。altitude m の高さから、円周方向 target_deg の地面を見る。
func _aim(deg: float, altitude: float, target_deg: float) -> void:
	var pos = _physics.surface_position(deg, 0.0, altitude)
	_camera.global_position = pos
	var up = (
		_physics.spinward_at(pos) if is_equal_approx(deg, target_deg)
		else _physics.up_at(pos)
	)
	_camera.look_at(_physics.surface_position(target_deg, 0.0, 0.0), up)
	_camera.current = true


## 画面中央あたりの平均色を測る。
##
## JP: 色の絶対値ではなく「緑が勝っているか / 青が勝っているか」で判定する。
## 時刻や露出で明るさは動くが、陸地が青くなったり河が緑になったりはしないため。
## 内壁が描かれていないときは背景色に霧が乗った無彩色に近い灰色になるので、
## どちらの条件にも引っかからない。
func _grab(label: String, expect: String) -> void:
	var image: Image = root.get_texture().get_image()
	var sum := Color(0, 0, 0)
	var samples := 0
	for u in [0.2, 0.35, 0.5, 0.65, 0.8]:
		var x := int(u * image.get_width())
		var y := int(0.6 * image.get_height())
		sum += image.get_pixel(x, y)
		samples += 1
	var average := sum / float(samples)
	# JP: 無彩色との差。0.04 は「灰色ではない」と言える最小限の色みとして取った。
	var bias := average.g - average.b if expect == "green" else average.b - average.g
	_shots.append({
		"label": label, "average": average,
		"expect": "緑が勝つ" if expect == "green" else "青が勝つ",
		"bias": bias, "ok": bias > 0.04,
	})
	if SHOT_PATH != "" and _shots.size() == 1:
		image.save_png(SHOT_PATH)


func _report() -> void:
	print("-- 描画された色 (画面中央の横一列を平均) --")
	for shot in _shots:
		print("  %s 実測 %s  期待 %s (差 %+.3f)  %s" % [
			shot["label"], _fmt(shot["average"]), shot["expect"],
			shot["bias"], "OK" if shot["ok"] else "NG",
		])
	if not _shots.all(func(s): return s["ok"]):
		print("  無彩色に近い灰色なら、内壁が描かれず背景と霧だけが見えている。")
		print("  マテリアルの cull_mode を CULL_DISABLED にして映るなら巻き順が逆(元プロジェクトの SPEC.md 8.22)。")
	if SHOT_PATH != "":
		print("  1枚目のスクリーンショット: %s" % ProjectSettings.globalize_path(SHOT_PATH))


func _fmt(color: Color) -> String:
	return "(%.2f, %.2f, %.2f)" % [color.r, color.g, color.b]
