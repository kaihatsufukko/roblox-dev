--!strict
-- 投げる物の定義と全体設定（純Luau、Roblox API不使用）。
-- 仕様確定後はこのファイルの値と Items を差し替えるだけで済むようにする。

export type Shape = "Ball" | "Block" | "Cylinder"

export type ItemDef = {
	id: string,
	displayName: string,
	shape: Shape,
	size: number, -- 直径/一辺 (studs)
	density: number, -- 質量相当 (PhysicalProperties density, 0.01..100)
	elasticity: number, -- 反発 0..1
	friction: number, -- 摩擦 0..2
	color: string, -- BrickColor 名
	baseSpeed: number, -- power=MinPower のときの初速 (studs/s)
	maxSpeed: number, -- power=MaxPower のときの初速 (studs/s)
	cooldown: number, -- 次に投げられるまでの秒数
}

local ThrowConfig = {}

-- 全体設定
ThrowConfig.MaxChargeTime = 1.5 -- この秒数でフルパワー
-- ChargeStart から MaxChargeTime + この秒数を超えた Release は古いチャージとして拒否
ThrowConfig.ChargeStaleGrace = 3
ThrowConfig.MinPower = 0.2
ThrowConfig.MaxPower = 1
ThrowConfig.MaxProjectilesPerPlayer = 5 -- 同時に存在できる投射物数
ThrowConfig.ProjectileLifetime = 8 -- 秒。経過後に Debris で削除
ThrowConfig.MaxThrowDistanceFromCharacter = 6 -- 生成位置と HumanoidRootPart の最大距離 (studs)
ThrowConfig.DefaultItemId = "Ball"

-- アイテム定義。追加するときは Items と ItemOrder の両方に足す。
ThrowConfig.Items = {
	Ball = {
		id = "Ball",
		displayName = "ボール",
		shape = "Ball",
		size = 2,
		density = 0.7,
		elasticity = 0.5,
		friction = 0.3,
		color = "Bright red",
		baseSpeed = 40,
		maxSpeed = 120,
		cooldown = 0.5,
	},
} :: { [string]: ItemDef }

-- UI やランダム選択用の並び順
ThrowConfig.ItemOrder = { "Ball" } :: { string }

function ThrowConfig.getItem(itemId: any): ItemDef?
	if type(itemId) ~= "string" then
		return nil
	end
	return ThrowConfig.Items[itemId]
end

return ThrowConfig
