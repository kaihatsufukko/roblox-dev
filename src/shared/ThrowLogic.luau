--!strict
-- 投げる処理の純ロジック（Roblox API不使用）。Lune でテスト可能。
-- サーバーはクライアント値を信用せず、必ず validateRequest を通す。

local MathUtil = require("./MathUtil")
local ThrowConfig = require("./ThrowConfig")

export type Vec3 = { x: number, y: number, z: number }

-- クライアントから届いた生の値（型は保証されない）
export type ThrowRequest = {
	itemId: any,
	power: any,
	direction: any,
}

-- プレイヤーごとのサーバー側状態
export type ThrowState = {
	cooldownUntil: number, -- この時刻までは投げられない
	activeCount: number, -- 現在 Workspace にある自分の投射物数
}

local ThrowLogic = {}

local MIN_DIRECTION_MAGNITUDE = 1e-4

local function isFiniteNumber(n: any): boolean
	return type(n) == "number" and n == n and n ~= math.huge and n ~= -math.huge
end
ThrowLogic.isFiniteNumber = isFiniteNumber

local function magnitude(v: Vec3): number
	return math.sqrt(v.x * v.x + v.y * v.y + v.z * v.z)
end

function ThrowLogic.newState(): ThrowState
	return { cooldownUntil = 0, activeCount = 0 }
end

-- チャージ秒数 -> MinPower..MaxPower（線形）
function ThrowLogic.powerFromCharge(chargeSeconds: number): number
	local minP, maxP = ThrowConfig.MinPower, ThrowConfig.MaxPower
	if not isFiniteNumber(chargeSeconds) then
		-- +inf は満タン扱い、NaN / -inf は最小
		return if chargeSeconds == math.huge then maxP else minP
	end
	local t = MathUtil.clamp(chargeSeconds / ThrowConfig.MaxChargeTime, 0, 1)
	return MathUtil.lerp(minP, maxP, t)
end

-- power(MinPower..MaxPower) -> baseSpeed..maxSpeed。未知の itemId は 0。
function ThrowLogic.computeSpeed(itemId: string, power: number): number
	local item = ThrowConfig.getItem(itemId)
	if not item then
		return 0
	end
	local minP, maxP = ThrowConfig.MinPower, ThrowConfig.MaxPower
	local p = if isFiniteNumber(power) then MathUtil.clamp(power, minP, maxP) else minP
	local t = (p - minP) / (maxP - minP)
	return MathUtil.lerp(item.baseSpeed, item.maxSpeed, t)
end

-- 単位ベクトルにする。ゼロ（または非有限）ベクトルは {0,0,0} を返す。
function ThrowLogic.normalizeDirection(v: Vec3): Vec3
	local m = magnitude(v)
	if not isFiniteNumber(m) or m < MIN_DIRECTION_MAGNITUDE then
		return { x = 0, y = 0, z = 0 }
	end
	return { x = v.x / m, y = v.y / m, z = v.z / m }
end

-- HumanoidRootPart から生成位置までの距離（MaxThrowDistanceFromCharacter で上限）
function ThrowLogic.spawnOffset(itemId: string): number
	local item = ThrowConfig.getItem(itemId)
	local size = if item then item.size else 0
	return math.min(size / 2 + 2.5, ThrowConfig.MaxThrowDistanceFromCharacter)
end

-- 方向として使える {x,y,z} か
function ThrowLogic.isValidDirection(dir: any): boolean
	if type(dir) ~= "table" then
		return false
	end
	local x, y, z = dir.x, dir.y, dir.z
	if not (isFiniteNumber(x) and isFiniteNumber(y) and isFiniteNumber(z)) then
		return false
	end
	local m = magnitude({ x = x, y = y, z = z })
	return isFiniteNumber(m) and m >= MIN_DIRECTION_MAGNITUDE
end

-- サーバー用検証。失敗時は理由文字列を返す（ログ・デバッグ用）。
function ThrowLogic.validateRequest(req: ThrowRequest, state: ThrowState, now: number): (boolean, string?)
	if type(req) ~= "table" then
		return false, "bad_request"
	end

	if not ThrowConfig.getItem(req.itemId) then
		return false, "unknown_item"
	end

	local power = req.power
	if not isFiniteNumber(power) then
		return false, "bad_power"
	end
	if power < ThrowConfig.MinPower or power > ThrowConfig.MaxPower then
		return false, "power_out_of_range"
	end

	if not ThrowLogic.isValidDirection(req.direction) then
		return false, "bad_direction"
	end

	if now < state.cooldownUntil then
		return false, "cooldown"
	end

	if state.activeCount >= ThrowConfig.MaxProjectilesPerPlayer then
		return false, "too_many_projectiles"
	end

	return true, nil
end

-- 投げた直後に呼ぶ（クールダウン開始・同時数カウント）
function ThrowLogic.recordThrow(state: ThrowState, itemId: string, now: number)
	local item = ThrowConfig.getItem(itemId)
	local cooldown = if item then item.cooldown else 0
	state.cooldownUntil = now + cooldown
	state.activeCount += 1
end

-- 投射物が消えたときに呼ぶ
function ThrowLogic.releaseProjectile(state: ThrowState)
	state.activeCount = math.max(0, state.activeCount - 1)
end

return ThrowLogic
