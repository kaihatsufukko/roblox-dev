--!strict
-- アイテムの出現（docs/game-spec.md §4.4）。純Luau（Roblox API不使用）。
-- 乱数は呼び出し側から 0 <= r < 1 の数で渡す（テストで再現できるように）。

local GameConfig = require("./GameConfig")
local ThrowConfig = require("./ThrowConfig")

local SpawnLogic = {}

-- 重み付き抽選。weights は { {id, weight} }（並び順で結果が決まる）。重み 0 以下は出ない。
-- 全部 0 なら nil。
function SpawnLogic.pickWeighted(weights: { { id: string, weight: number } }, r: number): string?
	local total = 0
	for _, w in weights do
		if w.weight > 0 then
			total += w.weight
		end
	end
	if total <= 0 then
		return nil
	end
	local x = math.clamp(r, 0, 1) * total
	local acc = 0
	local lastPositive: string? = nil
	for _, w in weights do
		if w.weight > 0 then
			acc += w.weight
			lastPositive = w.id
			if x < acc then
				return w.id
			end
		end
	end
	return lastPositive -- r = 1 などの端
end

-- ThrowConfig.ItemOrder の順で GameConfig.ItemRules の出現の重みを並べる
function SpawnLogic.itemWeights(): { { id: string, weight: number } }
	local list = {}
	for _, id in ThrowConfig.ItemOrder do
		local rule = GameConfig.getItemRule(id)
		table.insert(list, { id = id, weight = if rule then rule.spawnWeight else 0 })
	end
	return list
end

function SpawnLogic.pickItem(r: number): string?
	return SpawnLogic.pickWeighted(SpawnLogic.itemWeights(), r)
end

-- 空いているポイント（occupied[i] が true でない i）から選ぶ。直前に使ったポイントは、
-- ほかに空きがあれば避ける。空きが無ければ nil。
function SpawnLogic.choosePoint(pointCount: number, occupied: { [number]: boolean }, lastUsed: number?, r: number): number?
	local free = {}
	for i = 1, pointCount do
		if not occupied[i] and i ~= lastUsed then
			table.insert(free, i)
		end
	end
	if #free == 0 and lastUsed ~= nil and lastUsed >= 1 and lastUsed <= pointCount and not occupied[lastUsed] then
		table.insert(free, lastUsed)
	end
	if #free == 0 then
		return nil
	end
	local index = math.clamp(math.floor(r * #free) + 1, 1, #free)
	return free[index]
end

-- 床にもう置けるか
function SpawnLogic.canSpawn(onField: number): boolean
	return onField < GameConfig.ItemSpawn.MaxOnField
end

-- 人数 -> 出現間隔（途中の人数は線形補間、0.5秒単位に丸め。ラストスパートは半分）
function SpawnLogic.interval(playerCount: number, lastSpurt: boolean): number
	local cfg = GameConfig.ItemSpawn
	local rows = cfg.IntervalByPlayers
	local value: number
	if playerCount <= rows[1].players then
		value = rows[1].interval
	elseif playerCount >= rows[#rows].players then
		value = rows[#rows].interval
	else
		value = rows[#rows].interval
		for i = 1, #rows - 1 do
			local a, b = rows[i], rows[i + 1]
			if playerCount >= a.players and playerCount <= b.players then
				local t = (playerCount - a.players) / (b.players - a.players)
				value = a.interval + (b.interval - a.interval) * t
				break
			end
		end
	end
	local step = cfg.IntervalRounding
	value = math.round(value / step) * step
	if lastSpurt then
		value *= cfg.LastSpurtFactor
	end
	return value
end

return SpawnLogic
