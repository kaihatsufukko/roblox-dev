--!strict
-- コンボ（docs/game-spec.md §6.3）。純Luau（Roblox API不使用）。
-- 最後に「コンボに数える出来事」をしてから Window 秒以内（ちょうど Window 秒も含む）に次の出来事があれば +1、
-- 超えたらリセットして次の出来事がコンボ1。
-- 減衰した命中（counts=false）はコンボを増やさず、リセットもしない（窓も延ばさない）。
--
-- 2人戦（参加者がちょうど2人。§6.3 確定）: 倍率の上限は ×1.5（×1.0 / ×1.2 / ×1.4 / ×1.5 / ×1.5）。
-- 減衰したヒットもコンボに数えるかどうかは呼び出し側（ScoreLogic）が counts で決める。
-- twoPlayer を省略（nil / false）すると 3人以上の従来ルール。

local GameConfig = require("./GameConfig")

export type ComboState = {
	count: number, -- 0 = コンボなし
	lastAt: number?, -- 最後に数えた出来事の時刻
	maxCount: number, -- このラウンドの最大コンボ（ハイライト用）
}

local ComboLogic = {}

function ComboLogic.newState(): ComboState
	return { count = 0, lastAt = nil, maxCount = 0 }
end

-- 参加人数 -> 2人戦ルールか（ちょうど2人のときだけ）
function ComboLogic.isTwoPlayer(participantCount: number): boolean
	return participantCount == GameConfig.Combo.TwoPlayerCount
end

-- コンボ数 -> 倍率（上限は表の最後の値。2人戦はさらに ×1.5 まで）
function ComboLogic.multiplierFor(count: number, twoPlayer: boolean?): number
	local list = GameConfig.Combo.Multipliers
	local m = if count <= 1 then list[1] else list[math.min(count, #list)]
	if twoPlayer then
		m = math.min(m, GameConfig.Combo.TwoPlayerMaxMultiplier)
	end
	return m
end

-- now の時点で窓が生きているか
function ComboLogic.isAlive(state: ComboState, now: number): boolean
	local lastAt = state.lastAt
	return state.count > 0 and lastAt ~= nil and now - lastAt <= GameConfig.Combo.Window
end

-- now の時点のコンボ数（窓切れなら 0）と倍率
function ComboLogic.current(state: ComboState, now: number, twoPlayer: boolean?): (number, number)
	if ComboLogic.isAlive(state, now) then
		return state.count, ComboLogic.multiplierFor(state.count, twoPlayer)
	end
	return 0, ComboLogic.multiplierFor(1, twoPlayer)
end

-- 窓の残り秒数（HUD のバー用）。窓切れなら 0。
function ComboLogic.remaining(state: ComboState, now: number): number
	local lastAt = state.lastAt
	if not ComboLogic.isAlive(state, now) or lastAt == nil then
		return 0
	end
	return math.max(0, GameConfig.Combo.Window - (now - lastAt))
end

-- 出来事を登録し、その瞬間のコンボ数と倍率を返す（この倍率で点数を固定する）。
-- counts=false（減衰した命中など）は状態を変えずに今の倍率を返す。
function ComboLogic.register(state: ComboState, now: number, counts: boolean, twoPlayer: boolean?): (number, number)
	if not counts then
		return ComboLogic.current(state, now, twoPlayer)
	end
	if ComboLogic.isAlive(state, now) then
		state.count += 1
	else
		state.count = 1
	end
	state.lastAt = now
	if state.count > state.maxCount then
		state.maxCount = state.count
	end
	return state.count, ComboLogic.multiplierFor(state.count, twoPlayer)
end

return ComboLogic
