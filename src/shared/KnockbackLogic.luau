--!strict
-- ノックバック（docs/game-spec.md §5.2）。純Luau（Roblox API不使用）。
--   強さ係数 k = clamp(命中時の投射物の速さ / item.maxSpeed, 0.3, 1.0)
--   水平速度 = 投射物の進行方向（水平成分） × knockback × k
--   上向き速度 = upward × k

local GameConfig = require("./GameConfig")
local MathUtil = require("./MathUtil")
local ThrowConfig = require("./ThrowConfig")

export type Vec3 = { x: number, y: number, z: number }

export type Knockback = {
	velocity: Vec3,
	ragdollTime: number,
	factor: number, -- k
}

local KnockbackLogic = {}

local MIN_HORIZONTAL = 1e-4

local function isFinite(n: number): boolean
	return n == n and n ~= math.huge and n ~= -math.huge
end

function KnockbackLogic.strengthFactor(itemId: string, hitSpeed: number): number
	local item = ThrowConfig.getItem(itemId)
	local minK = GameConfig.Hit.MinKnockbackFactor
	if not item or item.maxSpeed <= 0 or not isFinite(hitSpeed) then
		return minK
	end
	return MathUtil.clamp(hitSpeed / item.maxSpeed, minK, 1)
end

-- 水平の単位ベクトル。投射物の進行方向に水平成分がほぼ無い（真上・真下に動いている）ときは
-- fallback（投射物 → 相手の向きなど）を使う。両方だめなら +Z。
function KnockbackLogic.horizontalDirection(travel: Vec3, fallback: Vec3): Vec3
	for _, v in { travel, fallback } do
		local h = math.sqrt(v.x * v.x + v.z * v.z)
		if isFinite(h) and h >= MIN_HORIZONTAL then
			return { x = v.x / h, y = 0, z = v.z / h }
		end
	end
	return { x = 0, y = 0, z = 1 }
end

-- itemId の投射物が速さ hitSpeed、進行方向 travel で当たったときの相手の速度とラグドール秒。
-- 未知のアイテムは nil。
function KnockbackLogic.compute(itemId: string, hitSpeed: number, travel: Vec3, fallback: Vec3): Knockback?
	local rule = GameConfig.getItemRule(itemId)
	if not rule or not ThrowConfig.getItem(itemId) then
		return nil
	end
	local k = KnockbackLogic.strengthFactor(itemId, hitSpeed)
	local dir = KnockbackLogic.horizontalDirection(travel, fallback)
	return {
		velocity = {
			x = dir.x * rule.knockback * k,
			y = rule.upward * k,
			z = dir.z * rule.knockback * k,
		},
		ragdollTime = rule.ragdollTime,
		factor = k,
	}
end

return KnockbackLogic
