extends RefCounted
## The building that the indoor room belongs to (the initial indoor location).
##
## JP: 屋内(部屋)がある建物。`user://home.cfg` の `[home]` で、地形(`terrain`。`user://terrain/<名前>/`)と、その建物の番号(`building`。
## `buildings.f32` の行番号)を指定する。無い・読めない・地形のデータが無いときは、空(今までの屋内。窓の外は `colony_view.gd` の簡易な景色)。
##
##   [home]
##   terrain="kurashiki"        ; 地形のフォルダ名(user://terrain/<名前>)
##   building=123               ; その地形の buildings.f32 の行番号(0 起点)
##   window_yaw_deg=0.0         ; 窓の向きを、建物の向きから回す(度。既定 0。正 = スピンワード側へ回す。建物の yaw と同じ向き)
##   floor_mode="top"            ; "top" = 最上階(既定)。窓の上辺が、屋根のてっぺんから window_below_roof_m 下。"ground" = 1 階(床が地面)。
##                               ; "level" = 床の高さ floor_m(建物の底から。m。ゲーム内の「ホームを選ぶ」が書く。0〜建物の高さ − 3.1)
##   window_below_roof_m=2.0    ; floor_mode が top のときの、屋根から窓の上辺までの距離(m)
##
## 部屋(`room.tscn`。10.2 m 角、床の上面が高さ 0)を、その建物の中に置く。窓(南の壁。部屋の +Z)は建物の向き(幅の辺に直交する側)に向く。
## 窓は部屋の床から敷居 1 m・上端 2.6 m。
##   - top(最上階。既定): 部屋の床を、窓の上辺が屋根のてっぺんの 2 m 下になる高さに置く(床 = 建物の高さ − 2 − 2.6 m)。部屋の天井は屋根の高さ
##     (部屋の高さ = 2.6 + 2 − 0.2 m。天井の板 0.2 m を足して屋根)。高い建物の最上階から、見晴らしよく外が見える。
##   - ground(1 階): 床 = 建物の底(その場所の地面の高さ)。部屋の高さ 10 m。
## 屋内の場面は、窓の外に本物のコロニー(地形つき)を、この部屋の座標系に合わせて置く(`indoor_scene.gd`)。
##
## `class_name` は付けない(`--script` の検査で認識されないため)。使う側は preload する。

const FieldScript = preload("res://scripts/terrain_field.gd")
const BuildingsScript = preload("res://scripts/terrain_buildings.gd")

## 既定の設定ファイル。検査が差し替えられるよう、変数にしてある。
static var cfg_path := "user://home.cfg"
## 地形のフォルダの親。検査が差し替えられる。
static var terrain_base := "user://terrain"
## 部屋の一辺(m)。建物の足跡がこれより小さいと、部屋が建物からはみ出す。
const ROOM_SIZE := 10.2
## 窓の外の地形を、部屋の床より下へ下げる量(m)。1 階(ground)のとき、地形のメッシュは、判定の表より 0.5〜4 cm 高い所があり、そのままだと、
## 部屋の床(上面 y = 0)を覆う・ちらつく(部屋の足跡の中は、建物の中の地面)。最上階(top)は、床が地面から離れているので、下げない。
const FLOOR_CLEARANCE := 0.3
## 部屋の窓(部屋の床から)。敷居 1 m、上端 2.6 m(`room.tscn` の南の壁の開口)。
const WINDOW_SILL := 1.0
const WINDOW_TOP := 2.6
## 天井の板の厚さ(m。`room.tscn`)。
const CEILING_THICKNESS := 0.2
## 最上階: 屋根から窓の上辺までの距離の下限(m)と、窓の上端より上に残す壁の高さの下限(m)。これを下回る設定・建物は、最上階の部屋にしない。
const MIN_BELOW_ROOF := 0.3
const MIN_ABOVE_WINDOW := 0.3
## 地面から(ground)の部屋の高さ(m。`room.tscn`)。
const ROOM_HEIGHT_GROUND := 10.0


## 設定(`cfg_path`)を読み、屋内の建物の情報を返す。無い・読めないときは空の Dictionary。
## 戻り値: {terrain, sector, index, angle_deg, axial, floor_h, width, depth, height, fits, basis, origin, yaw_offset_deg, floor_mode, below_roof, floor_offset, room_height}
##   basis / origin = 部屋の座標系 → ワールド(コロニー)の座標系の変換(部屋の +X = 建物の幅の向き、+Y = 上、+Z = 窓の向き)
static func load_home(physics: Node) -> Dictionary:
	return home_from_values(physics, read_values())


## 設定ファイルの `[home]` を、値の Dictionary で返す(キーは `home_from_values` と同じ。ファイルが無ければ空)。
## 起動時の値の保存(`SceneRouter`)と、書き戻し(`save_values`)に使う。
static func read_values() -> Dictionary:
	var cfg := ConfigFile.new()
	if cfg.load(cfg_path) != OK:
		return {}
	return {
		"terrain": str(cfg.get_value("home", "terrain", "")),
		"building": int(cfg.get_value("home", "building", -1)),
		"window_yaw_deg": float(cfg.get_value("home", "window_yaw_deg", 0.0)),
		"floor_mode": str(cfg.get_value("home", "floor_mode", "top")),
		"window_below_roof_m": float(cfg.get_value("home", "window_below_roof_m", 2.0)),
		"floor_m": float(cfg.get_value("home", "floor_m", 0.0)),
	}


## 値を設定ファイルへ書く(他のセクション・キーは残す)。空の values は「ホーム無し」(terrain="" building=-1)にする。成功なら true。
static func save_values(values: Dictionary) -> bool:
	var cfg := ConfigFile.new()
	if FileAccess.file_exists(cfg_path) and cfg.load(cfg_path) != OK:
		push_warning("home.cfg を読めない(書式の誤り?)。上書きしない: %s" % cfg_path)       # 手で直せる内容を、消さない
		return false
	cfg.set_value("home", "terrain", str(values.get("terrain", "")))
	cfg.set_value("home", "building", int(values.get("building", -1)))
	cfg.set_value("home", "window_yaw_deg", float(values.get("window_yaw_deg", 0.0)))
	cfg.set_value("home", "floor_mode", str(values.get("floor_mode", "top")))
	cfg.set_value("home", "window_below_roof_m", float(values.get("window_below_roof_m", 2.0)))
	if str(values.get("floor_mode", "top")) == "level":
		cfg.set_value("home", "floor_m", float(values.get("floor_m", 0.0)))
	elif cfg.has_section_key("home", "floor_m"):
		cfg.erase_section_key("home", "floor_m")
	return cfg.save(cfg_path) == OK


## 床の高さ(建物の底から。level)の範囲の上限(m)。部屋の高さが、窓の上端 + 余裕 以上は残るように。建物が低すぎて作れなければ負。
static func max_floor_m(building_height: float) -> float:
	return building_height - CEILING_THICKNESS - (WINDOW_TOP + MIN_ABOVE_WINDOW)


## 値から、屋内の建物の情報を作る(`load_home` の本体。試行中の値でも使う)。floor_mode は top / ground / level
## (level: 床の高さ = floor_m(建物の底から。0〜`max_floor_m` にクランプ)、部屋の高さ = min(建物の高さ − floor_m − 天井の板, 10))。
static func home_from_values(physics: Node, values: Dictionary) -> Dictionary:
	var name := str(values.get("terrain", ""))
	var index := int(values.get("building", -1))
	var yaw_offset := float(values.get("window_yaw_deg", 0.0))
	var floor_mode := str(values.get("floor_mode", "top"))
	var below_roof := float(values.get("window_below_roof_m", 2.0))
	var floor_m := float(values.get("floor_m", 0.0))
	if floor_mode != "top" and floor_mode != "ground" and floor_mode != "level":
		push_warning("home.cfg の floor_mode が正しくない(top・ground・level のどれか): %s。top にする" % floor_mode)
		floor_mode = "top"
	if name == "" or index < 0:
		return {}
	var dir := terrain_base.path_join(name)
	var field = FieldScript.new()
	if not field.load(dir):
		push_warning("屋内の建物の地形が読めない: %s" % dir)
		return {}
	var table = BuildingsScript.new()
	if not table.load(dir, field.meta) or index >= table.count():
		push_warning("屋内の建物(%s の %d 番)が読めない" % [name, index])
		return {}
	var p: Dictionary = table.placement(physics, field.center_deg(), index)
	var up: Vector3 = p.up
	# 正の yaw = 幅の向きからスピンワード側(depth_dir の向き)へ回す。up まわりの正の回転は、その逆(反スピンワード側)へ回すので、符号を反転する。
	var right: Vector3 = (p.right as Vector3).rotated(up, -deg_to_rad(yaw_offset))
	var basis := Basis(right, up, right.cross(up)).orthonormalized()
	var o := index * BuildingsScript.STRIDE
	# 部屋の床の高さ(建物の底から)と、部屋の高さ(床から天井の下面)。top: 窓の上辺が、屋根の below_roof 下。
	var floor_offset := 0.0
	var room_height := ROOM_HEIGHT_GROUND
	if floor_mode == "top":
		below_roof = clampf(below_roof, MIN_BELOW_ROOF, 30.0)
		floor_offset = maxf(p.height - below_roof - WINDOW_TOP, 0.0)
		room_height = p.height - floor_offset - CEILING_THICKNESS
		# 窓の上端(2.6 m)の上に、壁が MIN_ABOVE_WINDOW 以上残らない(低い建物。窓が天井を突き抜ける)なら、最上階の部屋は作れない
		if room_height < WINDOW_TOP + MIN_ABOVE_WINDOW:
			push_warning("屋内の建物(%s の %d 番。高さ %.1f m)は低すぎて、最上階の部屋(窓の上端 %.1f m + 余裕)が作れない。今までの屋内にする" % [name, index, p.height, WINDOW_TOP])
			return {}
	elif floor_mode == "level":
		var top_floor := max_floor_m(p.height)
		if top_floor < 0.0:
			push_warning("屋内の建物(%s の %d 番。高さ %.1f m)は低すぎて、部屋が作れない。今までの屋内にする" % [name, index, p.height])
			return {}
		floor_offset = clampf(floor_m, 0.0, top_floor)
		room_height = minf(p.height - floor_offset - CEILING_THICKNESS, ROOM_HEIGHT_GROUND)
		below_roof = 0.0
	var base: Vector3 = (p.base as Vector3) + up * floor_offset
	var fits := _fits(p.width, p.depth, p.height, yaw_offset, floor_mode, WINDOW_TOP + below_roof)
	if not fits:
		push_warning("屋内の部屋(%.1f m 角、高さ %.1f m)が、建物(%s の %d 番。%.1f x %.1f m、高さ %.1f m)からはみ出す" % [ROOM_SIZE, room_height, name, index, p.width, p.depth, p.height])
	return {
		"terrain": name, "sector": field.sector, "index": index,
		"angle_deg": field.center_deg() + table.data[o + 1], "axial": table.data[o], "floor_h": table.data[o + 2],
		"width": p.width, "depth": p.depth, "height": p.height,
		"fits": fits,
		"basis": basis, "origin": base, "yaw_offset_deg": yaw_offset,
		"floor_mode": floor_mode, "below_roof": below_roof, "floor_offset": floor_offset, "room_height": room_height,
	}


## 部屋(一辺 ROOM_SIZE の正方形。建物の幅の向きから yaw_offset 度回す)が、建物の足跡(width × depth)の中に収まるか。高さも足りるか。
static func _fits(width: float, depth: float, height: float, yaw_offset_deg: float, floor_mode := "ground", top_min_height := ROOM_SIZE) -> bool:
	var a := deg_to_rad(yaw_offset_deg)
	var half := ROOM_SIZE * 0.5 * (absf(cos(a)) + absf(sin(a)))                 # 回した正方形の、建物の軸に沿った半幅
	# 高さ: 1 階は部屋の高さ(10 m)、最上階は、窓の上辺と屋根の間(top_min_height = 窓の上端 + 屋根までの距離)があればよい
	# level は、高さを部屋の高さの計算で保証している(足跡だけ見る)
	var need_height := top_min_height if floor_mode == "top" else (0.0 if floor_mode == "level" else ROOM_SIZE)
	return half <= width * 0.5 and half <= depth * 0.5 and height >= need_height


## 屋内の部屋の座標系 → ワールドの変換。
static func room_to_world(home: Dictionary) -> Transform3D:
	return Transform3D(home.basis, home.origin)


## 屋内の場面で、窓の外のコロニー(`Room/World`)に与える変換。部屋の座標系 → ワールドの逆変換(1 階のときは、さらに `FLOOR_CLEARANCE` だけ下げる)。
static func world_transform(home: Dictionary) -> Transform3D:
	var t := room_to_world(home).affine_inverse()
	if home.floor_offset < 0.01:
		t.origin += Vector3(0.0, -FLOOR_CLEARANCE, 0.0)
	return t
