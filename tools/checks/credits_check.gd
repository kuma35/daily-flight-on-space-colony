extends SceneTree
## JP: クレジット(CREDITS.md とクレジット画面)の検査。headless で動く。
## 必須語(SPECS/terrain-license.md の「公開に必要なこと」3)・同梱する地形の meta.json の都市名・位置座標や絶対パスが
## meta.json に無いこと・LOD2 のテクスチャ名・画面の開閉。
## godot4 --headless --path . --script res://tools/checks/credits_check.gd

const REQUIRED := ["地理院タイル", "ichiran.html", "Project PLATEAU", "site-policy", "公共測量", "CC BY 4.0", "本作で作成したモデル", "架空",
		"NASA TP-1538", "Godot Engine"]

var _fails := 0


func _ok(cond: bool, msg: String) -> void:
	print("%s  %s" % ["OK" if cond else "NG", msg])
	if not cond:
		_fails += 1


func _initialize() -> void:
	await process_frame           # 起動直後はまだ木に入っていないので、1 フレーム待つ
	var text: String = load("res://scripts/credits_ui.gd").read_credits()
	_ok(not text.begins_with("クレジットのファイルが読めません"), "res://CREDITS.md が読める")
	# 冒頭に、公開ページ用の 1 行の短い版がある
	var lines := text.split("\n")
	_ok(lines.size() > 2 and lines[2].contains("Project PLATEAU") and lines[2].contains("地理院タイル"), "冒頭に 1 行の短い版がある")
	for w in REQUIRED:
		_ok(text.contains(w), "必須語: %s" % w)
	_check_terrains(text)
	_check_endcap(text)
	await _check_ui()
	print("クレジットチェック: %s" % ("OK" if _fails == 0 else "NG(%d 件)" % _fails))
	quit(0 if _fails == 0 else 1)


func _check_terrains(credits: String) -> void:
	var base := "user://terrain"
	var dir := DirAccess.open(base)
	if dir == null:
		print("-- user://terrain が無いので、地形の検査は飛ばす")
		return
	var n := 0
	for name in dir.get_directories():
		var mp := "%s/%s/meta.json" % [base, name]
		if not FileAccess.file_exists(mp):
			continue
		n += 1
		var raw := FileAccess.get_file_as_string(mp)
		var meta = JSON.parse_string(raw)
		_ok(meta is Dictionary, "%s: meta.json が読める" % name)
		if not (meta is Dictionary):
			continue
		var src = meta.get("sources")
		var has_gsi_dem: bool = src is Dictionary and src.get("gsi_dem") is Dictionary           # PLATEAU の無い場所(地理院の標高タイル)
		_ok(src is Dictionary and src.get("plateau") is Array and (not (src["plateau"] as Array).is_empty() or has_gsi_dem), "%s: sources.plateau(または、標高タイルの sources.gsi_dem)がある" % name)
		if has_gsi_dem:
			_ok(credits.contains("標高タイル"), "%s: 標高タイルの出典が CREDITS.md にある" % name)
		if src is Dictionary and src.get("plateau") is Array:
			for e in src["plateau"]:
				_ok(credits.contains(str(e.get("city", "?"))), "%s: 都市名「%s」が CREDITS.md にある" % [name, e.get("city", "?")])
				_ok(credits.contains(str(e.get("dataset_url", "?"))), "%s: %s のデータセットのページが CREDITS.md にある" % [name, e.get("city", "?")])
			if src.has("gsi_photo"):
				_ok(not bool(src["gsi_photo"].get("grus", false)), "%s: 写真に GRUS 画像が含まれない(含まれるなら併記が要る)" % name)
		# 同梱物から位置座標・出所の手がかりを除く
		for bad in ["center_lat_lon", "source_grid", "/home/"]:
			_ok(not raw.contains(bad), "%s: meta.json に「%s」が無い" % [name, bad])
		if FileAccess.file_exists("%s/%s/buildings.json" % [base, name]):            # 建物なしの陸(標高タイルの都市)には無い
			_ok(not FileAccess.get_file_as_string("%s/%s/buildings.json" % [base, name]).contains("center_lat_lon"), "%s: buildings.json に center_lat_lon が無い" % name)
		var ld := DirAccess.open("%s/%s/lod2" % [base, name])
		if ld != null:
			var bad_names := 0
			for f in ld.get_files():
				if f != "lod2.json" and not f.begins_with("tex"):
					bad_names += 1
			_ok(bad_names == 0, "%s: LOD2 のテクスチャ名が連番(メッシュ番号を含む名前 %d 枚)" % [name, bad_names])
	_ok(n > 0, "meta.json のある地形がある(%d 件)" % n)


## エンドの山(user://endcap/<north|south>/meta.json)。標高タイルと写真の出典(sources.gsi_dem・gsi_photo)があり、CREDITS.md に「エンドの山」の出典がある。
func _check_endcap(credits: String) -> void:
	var n := 0
	for side in ["north", "south"]:
		var mp := "user://endcap/%s/meta.json" % side
		if not FileAccess.file_exists(mp):
			continue
		n += 1
		var raw := FileAccess.get_file_as_string(mp)
		var meta = JSON.parse_string(raw)
		_ok(meta is Dictionary, "エンドの山(%s): meta.json が読める" % side)
		if not (meta is Dictionary):
			continue
		var src = meta.get("sources")
		_ok(src is Dictionary and src.get("gsi_dem") is Dictionary and src.get("gsi_photo") is Dictionary, "エンドの山(%s): sources.gsi_dem と gsi_photo がある" % side)
		for bad in ["/home/"]:
			_ok(not raw.contains(bad), "エンドの山(%s): meta.json に「%s」が無い" % [side, bad])
	if n > 0:
		_ok(credits.contains("エンドの山") and credits.contains("標高タイル") and credits.contains("年度別空中写真"), "エンドの山の出典が CREDITS.md にある(標高タイル・空中写真)")
	else:
		print("-- user://endcap が無いので、エンドの山の検査は飛ばす")


func _check_ui() -> void:
	var ui = load("res://scenes/credits_ui.tscn").instantiate()
	root.add_child(ui)
	await process_frame
	var closed := [0]
	ui.closed.connect(func() -> void: closed[0] += 1)
	_ok(not ui.visible, "初めは隠れている")
	ui.open()
	_ok(ui.visible and ui.body.text.contains("Project PLATEAU"), "開くと CREDITS.md の中身が出る")
	ui.show_godot_license()
	_ok(ui.body.text.length() > 10000 and ui.body.text.contains("MIT") and ui.body.text.contains("Third-party"), "Godot のライセンス全文(本体+サードパーティ)が出る(%d 文字)" % ui.body.text.length())
	ui.close()
	_ok(not ui.visible and closed[0] == 1, "閉じると隠れて closed が出る")
	ui.queue_free()
	await process_frame
	var menu = load("res://scenes/menu_ui.tscn").instantiate()
	root.add_child(menu)
	await process_frame
	menu.panel.visible = true
	menu.credits_button.pressed.emit()
	_ok(not menu.panel.visible and menu.credits.visible, "メニューのボタンでクレジットが開き、メニューの枠は隠れる")
	menu.credits.close()
	_ok(menu.panel.visible and not menu.credits.visible, "閉じるとメニューの枠が戻る")
	menu.queue_free()
