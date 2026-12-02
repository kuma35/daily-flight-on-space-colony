extends Node
## JP: Android 実機で F-16 を飛ばして、操作(仮想スティック)と、フレーム時間を確かめる(`tools/android/build_perf_apk.sh --flight`)。
##
## 場面は `SceneRouter.go_f16()` で F-16 の飛行へ入る(この場面は、そのとき解放される)。タッチ操作と計測の表示は
## `flight_stats.gd` で、`root` の子にして残す。

func _ready() -> void:
	get_tree().root.add_child.call_deferred(load("res://tools/android/flight_stats.gd").new())
	await get_tree().create_timer(1.0).timeout
	SceneRouter.go_f16()
