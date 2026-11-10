--!strict
-- アリーナの寸法と場外判定（docs/game-spec.md §5.4）。純Luau（Roblox API不使用）。
-- アリーナは「床面の中心」と「水平の半分の大きさ（軸に平行な長方形）」で表す。

local GameConfig = require("./GameConfig")

export type Vec3 = { x: number, y: number, z: number }

export type ArenaBounds = {
	center: Vec3, -- 床面の中心（y = 床の高さ）
	halfX: number,
	halfZ: number,
	killY: number,
}

local ArenaLogic = {}

function ArenaLogic.newBounds(center: Vec3, sizeX: number, sizeZ: number): ArenaBounds
	return {
		center = { x = center.x, y = center.y, z = center.z },
		halfX = math.max(1, sizeX / 2),
		halfZ = math.max(1, sizeZ / 2),
		killY = center.y + GameConfig.Arena.KillYOffset,
	}
end

-- GameConfig.Arena の確定値（§5.5）から作る。Workspace.Arena が無いとき（このプレイスの既定）はこれ。
function ArenaLogic.defaultBounds(): ArenaBounds
	local cfg = GameConfig.Arena
	local c = cfg.Center
	return ArenaLogic.newBounds({ x = c.x, y = cfg.FloorY, z = c.z }, cfg.HalfSize * 2, cfg.HalfSize * 2)
end

-- 投げてよい位置か（§11 投げる位置のチェック）: 水平に Center ± half の内側（境界ちょうどは内側）、
-- かつ高さが FloorY − ThrowMinYBelowFloor 〜 FloorY + ThrowMaxYAboveFloor。NaN は不可。
function ArenaLogic.canThrowFrom(bounds: ArenaBounds, pos: Vec3): boolean
	local x, y, z = pos.x, pos.y, pos.z
	if x ~= x or y ~= y or z ~= z or math.abs(x) == math.huge or math.abs(y) == math.huge or math.abs(z) == math.huge then
		return false
	end
	local cfg = GameConfig.Arena
	if math.abs(x - bounds.center.x) > bounds.halfX or math.abs(z - bounds.center.z) > bounds.halfZ then
		return false
	end
	local floorY = bounds.center.y
	return y >= floorY - cfg.ThrowMinYBelowFloor and y <= floorY + cfg.ThrowMaxYAboveFloor
end

-- 半径（ギミックの配置用。短い方の半分）
function ArenaLogic.radius(bounds: ArenaBounds): number
	return math.min(bounds.halfX, bounds.halfZ)
end

-- 割合で書いた相対座標（-1..1）-> ワールドの x, z
function ArenaLogic.relativeToWorld(bounds: ArenaBounds, rel: { x: number, z: number }): (number, number)
	return bounds.center.x + rel.x * bounds.halfX, bounds.center.z + rel.z * bounds.halfZ
end

-- 長方形の外へ水平に出た距離（中なら 0）
function ArenaLogic.outsideDistance(bounds: ArenaBounds, pos: Vec3): number
	local dx = math.max(0, math.abs(pos.x - bounds.center.x) - bounds.halfX)
	local dz = math.max(0, math.abs(pos.z - bounds.center.z) - bounds.halfZ)
	return math.sqrt(dx * dx + dz * dz)
end

-- 場外か: Y が killY を下回る、または範囲外へ水平に OutOfBoundsMargin 以上出た
function ArenaLogic.isRingOut(bounds: ArenaBounds, pos: Vec3): boolean
	if pos.y ~= pos.y or pos.x ~= pos.x or pos.z ~= pos.z then
		return true
	end
	if pos.y < bounds.killY then
		return true
	end
	return ArenaLogic.outsideDistance(bounds, pos) >= GameConfig.Arena.OutOfBoundsMargin
end

-- 水平距離（XZ平面）
function ArenaLogic.horizontalDistance(a: Vec3, b: Vec3): number
	local dx, dz = a.x - b.x, a.z - b.z
	return math.sqrt(dx * dx + dz * dz)
end

return ArenaLogic
