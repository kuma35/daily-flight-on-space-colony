extends RefCounted
## Specifications of the cars.
##
## JP: 車種の諸元の表(どの車種をビークルの「種類」にするかは `vehicle_kinds.gd`)。値は、一般的な乗用車の大まかな値(出典のある実車の値ではない)。
## 座標は、車体の局所軸(x = 右、y = 上、z = 後ろ)。前は −z。`class_name` は付けない。

const CARS := {
	"sedan": {
		"name": "乗用車",
		"mass": 1400.0,                  # kg
		"inertia": Vector3(2100.0, 2400.0, 600.0),   # 主慣性モーメント(ピッチ x・ヨー y・ロール z)kg m²
		"front": 1.2,                    # 重心から前の車軸(m)
		"rear": 1.5,                     # 重心から後ろの車軸(m)
		"track": 1.55,                   # 輪距(m)
		"cg_height": 0.55,               # 地面からの重心の高さ(静止時。m)
		"spring": 27000.0,               # 1 輪のばね(N/m)
		"damper": 2600.0,                # 1 輪の減衰(N s/m)
		"anti_roll": 12000.0,            # 左右の沈みの差を抑えるばね(N/m)
		"stroke": 0.22,                  # 静止時からさらに沈める量(m)。超えると底づき
		"power": 100000.0,               # 最大出力(W)
		"drive_force": 5500.0,           # 発進の駆動力の上限(N)
		"drive_wheels": "rear",
		"brake_force": 12500.0,          # 全制動の力の合計(N。約 0.9 g)
		"mu": 0.95,                      # 舗装の上の摩擦係数
		"mu_ground": 0.6,                # 舗装でない地面
		"roll_road": 0.012,              # 転がり抵抗の係数
		"roll_ground": 0.06,
		"cda": 0.65,                     # 抗力係数 × 前面投影面積(m²)
		"steer_deg": 34.0,               # 低速の最大の舵角
		"steer_accel": 6.5,              # 舵角の制限に使う横加速度(m/s²)
		"size": Vector3(1.75, 1.45, 4.5),            # 幅・高さ・長さ(m)
	},
	"ae86": {                                        # 後輪駆動の小型クーペ。軸距・輪距は外観モデル(全長 4.2 m)に合わせる
		"name": "AE86",
		"mass": 950.0, "inertia": Vector3(1300.0, 1500.0, 380.0),
		"front": 1.2, "rear": 1.2, "track": 1.47, "cg_height": 0.5,
		"spring": 21000.0, "damper": 2100.0, "anti_roll": 9000.0, "stroke": 0.2,
		"power": 96000.0, "drive_force": 4300.0, "drive_wheels": "rear", "brake_force": 8500.0,
		"mu": 0.95, "mu_ground": 0.6, "roll_road": 0.012, "roll_ground": 0.06,
		"cda": 0.62, "steer_deg": 35.0, "steer_accel": 7.0,
		"size": Vector3(1.65, 1.34, 4.2),
	},
}

## 以前の謎ビークル並みの走り(F2 の「車体に応じた挙動にする」を外したとき)。質量あたりの値は `vehicle_like()` で力にする。
const VEHICLE_ACCEL := 14.0                       # 加速・制動(m/s²)
const VEHICLE_SPEED := 30.0                       # 最高速度(m/s)
const VEHICLE_SPEED_HOLD := 60.0                  # 前後の操作を押し続けたときの上限
const VEHICLE_BACK_SPEED := 12.0
const VEHICLE_BACK_SPEED_HOLD := 24.0


## spec の走りを、以前の謎ビークル並みにした写し(寸法・質量はそのまま)。
static func vehicle_like(spec: Dictionary) -> Dictionary:
	var out := spec.duplicate()
	var mass: float = out["mass"]
	out.merge({
		"drive_force": mass * VEHICLE_ACCEL, "power": mass * VEHICLE_ACCEL * VEHICLE_SPEED_HOLD,
		"brake_force": mass * VEHICLE_ACCEL,
		"drive_wheels": "all", "mu": 1.6, "mu_ground": 1.6, "steer_accel": 10.0, "force_arm": 0.2, "release_brake": true, "stabilize": true,
		"speed_limit": VEHICLE_SPEED, "speed_limit_hold": VEHICLE_SPEED_HOLD,
		"reverse_limit": VEHICLE_BACK_SPEED, "reverse_limit_hold": VEHICLE_BACK_SPEED_HOLD,
	}, true)
	return out


## 謎ビークル(`scenes/vehicle.tscn` の車体)の諸元。摩擦・加速・制動は実車並み(乗用車の値。四輪駆動。user 指示 2026-12-24)。
## 最高速度と「操作を離すと制動」「横転しないように戻す」は、以前の謎ビークルと同じ。
static func mystery() -> Dictionary:
	var out: Dictionary = CARS["sedan"].duplicate()
	out.merge({
		"name": "謎ビークル", "inertia": Vector3(1500.0, 1800.0, 700.0),
		"front": 1.05, "rear": 1.05, "track": 1.9, "cg_height": 0.45,
		"spring": 34000.0, "damper": 4000.0, "size": Vector3(1.8, 1.2, 3.2),
		"drive_wheels": "all", "release_brake": true, "stabilize": true,
		"speed_limit": VEHICLE_SPEED, "speed_limit_hold": VEHICLE_SPEED_HOLD,
		"reverse_limit": VEHICLE_BACK_SPEED, "reverse_limit_hold": VEHICLE_BACK_SPEED_HOLD,
	}, true)
	return out
