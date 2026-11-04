extends SceneTree
## JP: 地形の航空写真(photo.webp)の検査(headless で動く。描画はしない)。
##
##   godot4 --headless --path . --script res://tools/checks/terrain_photo_check.gd
##
## 次を確かめる:
##  1. `TerrainField.load_photo()`: ファイルが無ければ null / ある(RGBA。α つき)なら大きさと α が読める / 壊れていれば null(警告)
##  2. メッシュの UV: 頂点数と同じ数。縁(軸方向 0・端、角度 0・端)が (0, 0)〜(1, 1)。軸方向が u、角度が v
##  3. 利用者の地形(user://terrain/<名前>)に photo.webp があれば、読めて、α のある画素があること
## `class_name` は、`--script` では認識されないので、preload / 実行時の load を使う。

const FieldScript = preload("res://scripts/terrain_field.gd")
const DIR := "user://terrain_photo_check"

var _failed := 0


func _initialize() -> void:
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(DIR))
	_test_load()
	_test_uv()
	_test_user_data()
	DirAccess.remove_absolute(ProjectSettings.globalize_path(DIR.path_join("photo.webp")))
	DirAccess.remove_absolute(ProjectSettings.globalize_path(DIR))
	print("地形写真チェック: %s" % ("OK" if _failed == 0 else "NG %d 件" % _failed))
	quit(0 if _failed == 0 else 1)


func _expect(label: String, got, want) -> void:
	var ok: bool = got == want
	if not ok:
		_failed += 1
	print("%s %s%s" % ["OK " if ok else "NG ", label, "" if ok else "  (got %s, want %s)" % [str(got), str(want)]])


func _field(dir: String):
	var n_ax := 60
	var n_an := 12
	var h := PackedFloat32Array()
	var f := PackedByteArray()
	h.resize(n_ax * n_an)
	f.resize(n_ax * n_an)
	for i in n_ax * n_an:
		h[i] = 10.0
		f[i] = FieldScript.FLAG_COVERED
	var field = FieldScript.new()
	field.set_arrays(2, n_ax, n_an, h, f)
	field.dir = dir
	return field


func _test_load() -> void:
	print("[load_photo]")
	var field = _field(DIR)
	_expect("photo.webp が無ければ null", field.load_photo(), null)
	var img := Image.create(191, 20, false, Image.FORMAT_RGBA8)     # 縦横比 = 30000 m : 弧長 3141.6 m ≒ 9.55
	img.fill(Color(0.2, 0.5, 0.3, 1.0))
	img.set_pixel(0, 0, Color(0.0, 0.0, 0.0, 0.0))        # 写真なし(α = 0)
	img.save_webp(DIR.path_join("photo.webp"), false, 1.0)
	var got: Image = field.load_photo()
	_expect("読める。大きさは 191 x 20", got != null and got.get_width() == 191 and got.get_height() == 20, true)
	_expect("α = 0 の画素と、α = 255 の画素が保たれる", got != null and got.get_pixel(0, 0).a < 0.05 and got.get_pixel(5, 2).a > 0.95, true)
	var wrong := Image.create(16, 4, false, Image.FORMAT_RGBA8)
	wrong.fill(Color(1, 1, 1, 1))
	wrong.save_webp(DIR.path_join("photo.webp"), false, 1.0)
	_expect("縦横比が地形と合わなければ null(古い photo.webp のはねる。警告が出る)", field.load_photo(), null)
	img.save_webp(DIR.path_join("photo.webp"), false, 1.0)
	var f := FileAccess.open(DIR.path_join("photo.webp"), FileAccess.WRITE)
	f.store_string("これは画像ではない")
	f.close()
	_expect("壊れていれば null(警告が出る)", field.load_photo(), null)


func _test_uv() -> void:
	print("\n[メッシュの UV]")
	var field = _field("")
	var mesh_script = load("res://scripts/terrain_mesh.gd")
	var mesh: ArrayMesh = mesh_script.build(field, 3, func(_d: float, _a: float) -> Color: return Color.WHITE)
	var arrays := mesh.surface_get_arrays(0)
	var verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	var uvs: PackedVector2Array = arrays[Mesh.ARRAY_TEX_UV]
	_expect("UV の数 = 頂点の数(スカートを含む)", uvs.size(), verts.size())
	var lo := Vector2(INF, INF)
	var hi := Vector2(-INF, -INF)
	for uv in uvs:
		lo = Vector2(minf(lo.x, uv.x), minf(lo.y, uv.y))
		hi = Vector2(maxf(hi.x, uv.x), maxf(hi.y, uv.y))
	_expect("u・v の範囲は 0〜1(縁ちょうど)", [snappedf(lo.x, 1e-4), snappedf(lo.y, 1e-4), snappedf(hi.x, 1e-4), snappedf(hi.y, 1e-4)], [0.0, 0.0, 1.0, 1.0])
	# 最初の頂点 = 角度の番号 0・軸方向の番号 0 → (0, 0)。軸方向の端の頂点は u = 1
	_expect("先頭の頂点は (0, 0)", uvs[0], Vector2(0.0, 0.0))
	var n_ax: int = mesh_script._nodes(field.axial_cells, field.length_m, 3, PackedInt32Array())[0].size()
	_expect("同じ角度の列で、軸方向が増えると u が増える(v は同じ)", uvs[n_ax - 1].x > uvs[0].x and is_equal_approx(uvs[n_ax - 1].y, uvs[0].y), true)
	_expect("角度が増えると v が増える(u は同じ)", uvs[n_ax].y > uvs[0].y and is_equal_approx(uvs[n_ax].x, uvs[0].x), true)


func _test_user_data() -> void:
	print("\n[利用者の地形]")
	var any := false
	for n in ["okutama", "kurashiki", "toyohashi"]:
		var field = FieldScript.new()
		if not field.load("user://terrain/%s" % n):
			continue
		var img: Image = field.load_photo()
		if img == null:
			print("%s: photo.webp なし(飛ばす)" % n)
			continue
		any = true
		var opaque := 0
		for x in range(0, img.get_width(), 37):
			for y in range(0, img.get_height(), 7):
				if img.get_pixel(x, y).a > 0.5:
					opaque += 1
		_expect("%s: photo.webp が読めて(%d x %d)、写真のある画素がある" % [n, img.get_width(), img.get_height()], opaque > 0, true)
		_expect("%s: 横 = 軸方向(30 km)、縦 = 角度(60°)の縦横比(弧長 3.14 km。約 9.55:1)" % n, absf(float(img.get_width()) / float(img.get_height()) / (30000.0 / 3141.6) - 1.0) < 0.02, true)
		# 写真の α(写真のある画素)が、地形の flags(被覆)と、並び・向きまで合っている(軸方向・角度が反転・ずれていると、一致率が落ちる)
		var agree := 0
		var total := 0
		for i in range(0, field.axial_cells, 7):
			for j in range(0, field.angle_cells, 3):
				var covered: bool = (field.flags[i * field.angle_cells + j] & FieldScript.FLAG_COVERED) != 0
				var px := int((float(i) + 0.5) / float(field.axial_cells) * float(img.get_width()))
				var py := int((float(j) + 0.5) / float(field.angle_cells) * float(img.get_height()))
				var has: bool = img.get_pixel(px, py).a > 0.5
				total += 1
				if covered == has:
					agree += 1
		var rate := float(agree) / float(total)
		_expect("%s: 写真のある所と、地形の被覆が一致(一致率 %.4f ≥ 0.99)" % [n, rate], rate >= 0.99, true)
		# 写真のある所に、真っ黒に近い不透明な画素が(撮影範囲の外の透明を黒で焼いた失敗の再発として)ほとんど無い
		var dark := 0
		var seen := 0
		for x in range(0, img.get_width(), 5):
			for y in range(0, img.get_height(), 2):
				var c := img.get_pixel(x, y)
				if c.a > 0.5:
					seen += 1
					if c.r + c.g + c.b < 0.06:
						dark += 1
		_expect("%s: 不透明で真っ黒に近い画素が 0.1%% 未満(%d / %d)" % [n, dark, seen], seen > 0 and float(dark) / float(seen) < 0.001, true)
	if not any:
		print("利用者の地形の写真が無いので、飛ばす")
