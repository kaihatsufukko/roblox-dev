--!strict
-- 投げる処理の純ロジック（Roblox API不使用）。Lune でテスト可能。
-- クライアントから受け取るのは「狙った方向」だけ。強さ（チャージ時間）・アイテム・
-- クールダウン・同時投射数はすべてサーバー側の ThrowState で決める。

local MathUtil = require("./MathUtil")
local ThrowConfig = require("./ThrowConfig")

export type Vec3 = { x: number, y: number, z: number }

-- プレイヤーごとのサーバー側状態
export type ThrowState = {
	cooldownUntil: number, -- この時刻までは投げられない
	activeCount: number, -- 現在 Workspace にある自分の投射物数
	chargeStartedAt: number?, -- ThrowChargeStart を受けたサーバー時刻（未チャージなら nil）
	equippedItemId: string, -- サーバーが管理する装備中アイテム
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
	return {
		cooldownUntil = 0,
		activeCount = 0,
		chargeStartedAt = nil,
		equippedItemId = ThrowConfig.DefaultItemId,
	}
end

-- 装備変更（サーバーからのみ呼ぶ）。未知のアイテムなら変更せず false。
function ThrowLogic.setEquippedItem(state: ThrowState, itemId: any): boolean
	local item = ThrowConfig.getItem(itemId)
	if not item then
		return false
	end
	state.equippedItemId = item.id
	return true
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

-- サーバー時刻 2 点から power を出す。非有限・逆順（release < start）は最小パワー。
function ThrowLogic.powerFromTimestamps(startTime: number, releaseTime: number): number
	if not (isFiniteNumber(startTime) and isFiniteNumber(releaseTime)) then
		return ThrowConfig.MinPower
	end
	return ThrowLogic.powerFromCharge(releaseTime - startTime)
end

-- Start からこれ以上経った Release は古いとみなす秒数
function ThrowLogic.chargeTimeout(): number
	return ThrowConfig.MaxChargeTime + ThrowConfig.ChargeStaleGrace
end

-- チャージ開始（ThrowChargeStart 受信時）。再送されたら最新時刻で上書き。
function ThrowLogic.beginCharge(state: ThrowState, now: number)
	state.chargeStartedAt = now
end

-- チャージを取り出して消す（Release 受信時、検証結果に関係なく必ず呼ぶ＝使い回し防止）
function ThrowLogic.takeCharge(state: ThrowState): number?
	local startedAt = state.chargeStartedAt
	state.chargeStartedAt = nil
	return startedAt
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

-- ThrowRelease の検証（state は変更しない）。
-- chargeStartedAt は takeCharge で取り出した値（サーバー時刻）。direction だけがクライアント由来。
-- 失敗時は理由文字列を返す（ログ・デバッグ用）。
function ThrowLogic.validateRelease(
	state: ThrowState,
	chargeStartedAt: number?,
	direction: any,
	now: number
): (boolean, string?)
	if chargeStartedAt == nil or not isFiniteNumber(chargeStartedAt) then
		return false, "no_charge"
	end
	local elapsed = now - chargeStartedAt
	if not isFiniteNumber(elapsed) or elapsed < 0 then
		return false, "no_charge"
	end
	if elapsed > ThrowLogic.chargeTimeout() then
		return false, "stale_charge"
	end

	if not ThrowLogic.isValidDirection(direction) then
		return false, "bad_direction"
	end

	if not ThrowConfig.getItem(state.equippedItemId) then
		return false, "unknown_item"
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
