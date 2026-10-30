extends SceneTree
## JP: ジョイスティックの接続と、軸・ボタンの番号を確かめる(対話用。Ctrl+C か 60 秒で終わる)。
##
##   godot4 --path . --script res://tools/joystick_probe.gd
##
## スティックを倒す・ひねる・スロットルのレバーを動かすと、動いた軸の番号と値を表示する。
## 結果を見て、scripts/input_actions.gd の JOY_AXIS_ROLL / PITCH / YAW / THROTTLE と、向き(JOY_BINDINGS の +1 / −1)を直す。
## 向きの見方: スティックを「右へ倒す」で軸 0 が +、「手前へ引く」で軸 1 が + になる機種が多い(Godot の軸の向き)。

const DURATION := 60.0

var _elapsed := 0.0
var _last := {}


func _initialize() -> void:
	var pads := Input.get_connected_joypads()
	if pads.is_empty():
		print("ジョイスティックが見つからない(接続を確認して、もう一度)")
	for id in pads:
		print("デバイス %d: %s  (GUID %s)" % [id, Input.get_joy_name(id), Input.get_joy_guid(id)])
	print("スティック・ひねり・スロットルを動かすと、軸の番号と値を表示する(%.0f 秒)" % DURATION)


func _process(delta: float) -> bool:
	_elapsed += delta
	for id in Input.get_connected_joypads():
		for axis in 8:
			var v := Input.get_joy_axis(id, axis)
			var key := "%d:%d" % [id, axis]
			if absf(v - _last.get(key, 0.0)) > 0.15:
				print("デバイス %d 軸 %d = %+.2f" % [id, axis, v])
				_last[key] = v
		for button in 16:
			if Input.is_joy_button_pressed(id, button):
				var key := "%d:b%d" % [id, button]
				if not _last.has(key):
					print("デバイス %d ボタン %d" % [id, button])
					_last[key] = 1.0
			else:
				_last.erase("%d:b%d" % [id, button])
	return _elapsed >= DURATION
