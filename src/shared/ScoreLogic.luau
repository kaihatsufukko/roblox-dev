--!strict
-- 点数（docs/game-spec.md §6）。純Luau（Roblox API不使用）。
-- サーバーの ScoreService はこのモジュールの関数を呼ぶだけにする（計算はすべてここ）。
--
-- 1回の命中の点（§6.4）:
--   命中イベントの点 = floor((10 + 距離点 または 場外ボーナス) × 同じ相手減衰 × コンボ倍率)
--   命中した瞬間に floor(10 × 減衰 × 倍率) を先に入れ、距離・場外が決まったら
--   「式の合計 − 先に入れた分」を足す（合計が式と必ず一致するように）。
--   距離点が先に確定したあとに場外になったら、差額 floor((75 − 距離点) × 減衰 × 倍率) を足す。

local ComboLogic = require("./ComboLogic")
local GameConfig = require("./GameConfig")

local ScoreLogic = {}

-- 浮動小数の誤差（例: 45 × 1.4 = 62.999…）で 1 点少なくならないように少しだけ足してから切り捨てる
local FLOOR_EPSILON = 1e-6
local function floorPoints(x: number): number
	return math.floor(x + FLOOR_EPSILON)
end
ScoreLogic.floorPoints = floorPoints

export type SameTargetEntry = { count: number, lastAt: number }
export type SameTargetTracker = { [string]: SameTargetEntry }

export type HitRecord = {
	factor: number, -- 同じ相手減衰（放置中の相手なら 0）
	multiplier: number, -- 命中した瞬間のコンボ倍率（固定）
	comboCounts: boolean, -- コンボに数えたか（減衰なしの有効命中。2人戦は減衰した命中も true）
	awarded: number, -- この命中で入れた点（命中＋距離＋場外。パッドは別）
	distancePoints: number?, -- 確定した距離点（nil = 未確定）
	distance: number?, -- 確定した距離 (studs)
	ringedOut: boolean,
	padAwarded: boolean,
}

export type PlayerRoundStats = {
	score: number,
	hits: number, -- 有効命中（放置中の相手への命中は数えない）
	ringOuts: number, -- 場外させた回数
	gimmickScores: number, -- ギミック得点の回数（ボヨンパッド・まと）
	longestDistance: number,
	combo: ComboLogic.ComboState,
	sameTarget: SameTargetTracker,
}

-- 距離 -> 段階点と表示（§6.2）
function ScoreLogic.distanceTier(distance: number): (number, string?)
	if distance ~= distance then
		return 0, nil
	end
	for _, tier in GameConfig.Score.DistanceTiers do
		if distance >= tier.min then
			return tier.points, tier.label
		end
	end
	return 0, nil
end

-- 同じ相手に当てた回数（1始まり）-> 減衰。2人戦は 2回目以降 ×0.75（以後下げない）。
function ScoreLogic.sameTargetFactor(count: number, twoPlayer: boolean?): number
	local list = if twoPlayer then GameConfig.Score.TwoPlayerSameTargetFactors else GameConfig.Score.SameTargetFactors
	if count <= 1 then
		return list[1]
	end
	return list[math.min(count, #list)]
end

-- 同じ相手の時間窓（3人以上 10秒、2人戦 5秒）
function ScoreLogic.sameTargetWindow(twoPlayer: boolean?): number
	return if twoPlayer then GameConfig.Score.TwoPlayerSameTargetWindow else GameConfig.Score.SameTargetWindow
end

-- 同じ投げ手が同じ相手に当てた回数を数える（最後に当ててから窓の秒数でリセット）
function ScoreLogic.registerSameTarget(
	tracker: SameTargetTracker,
	victimKey: string,
	now: number,
	twoPlayer: boolean?
): (number, number)
	local entry = tracker[victimKey]
	if entry and now - entry.lastAt < ScoreLogic.sameTargetWindow(twoPlayer) then
		entry.count += 1
		entry.lastAt = now
	else
		entry = { count = 1, lastAt = now }
		tracker[victimKey] = entry
	end
	return ScoreLogic.sameTargetFactor(entry.count, twoPlayer), entry.count
end

function ScoreLogic.newHit(factor: number, multiplier: number, comboCounts: boolean): (HitRecord, number)
	local points = floorPoints(GameConfig.Score.Hit * factor * multiplier)
	local hit: HitRecord = {
		factor = factor,
		multiplier = multiplier,
		comboCounts = comboCounts,
		awarded = points,
		distancePoints = nil,
		distance = nil,
		ringedOut = false,
		padAwarded = false,
	}
	return hit, points
end

-- 距離の確定。場外が先（または同時）なら 0。2回目以降も 0。
function ScoreLogic.resolveDistance(hit: HitRecord, distance: number): (number, number, string?)
	if hit.ringedOut or hit.distancePoints ~= nil then
		return 0, 0, nil
	end
	local tierPoints, label = ScoreLogic.distanceTier(distance)
	hit.distancePoints = tierPoints
	hit.distance = distance
	local total = floorPoints((GameConfig.Score.Hit + tierPoints) * hit.factor * hit.multiplier)
	local add = math.max(0, total - hit.awarded)
	hit.awarded += add
	return add, tierPoints, label
end

-- 場外の確定（当てた人の分）。距離が未確定なら場外ボーナスだけ、確定済みなら差額だけ。
function ScoreLogic.resolveRingOut(hit: HitRecord): number
	if hit.ringedOut then
		return 0
	end
	hit.ringedOut = true
	local add: number
	local distancePoints = hit.distancePoints
	if distancePoints == nil then
		local total = floorPoints((GameConfig.Score.Hit + GameConfig.Score.RingOut) * hit.factor * hit.multiplier)
		add = math.max(0, total - hit.awarded)
	else
		add = math.max(0, floorPoints((GameConfig.Score.RingOut - distancePoints) * hit.factor * hit.multiplier))
	end
	hit.awarded += add
	return add
end

-- ボヨンパッドの点（1命中につき1回まで、同じ相手減衰を適用）。multiplier は反応した瞬間の倍率。
function ScoreLogic.padPoints(hit: HitRecord, multiplier: number): number
	if hit.padAwarded then
		return 0
	end
	hit.padAwarded = true
	return floorPoints(GameConfig.Gimmick.BouncePad.Points * hit.factor * multiplier)
end

function ScoreLogic.targetPoints(multiplier: number): number
	return floorPoints(GameConfig.Gimmick.Target.Points * multiplier)
end

-- 自分で落ちた（倍率なし、0 点未満にならない）。新しい点数と実際に引いた値（0 以下）を返す。
function ScoreLogic.applySelfFall(score: number): (number, number)
	local newScore = math.max(0, score + GameConfig.Score.SelfFall)
	return newScore, newScore - score
end

-- 放置判定（最後の入力から IdleTime 秒以上）
function ScoreLogic.isIdle(lastInputAt: number, now: number): boolean
	return now - lastInputAt >= GameConfig.Score.IdleTime
end

---------------------------------------------------------------------------
-- プレイヤーごとのラウンド集計（ScoreService が使う）
---------------------------------------------------------------------------

function ScoreLogic.newPlayerStats(): PlayerRoundStats
	return {
		score = 0,
		hits = 0,
		ringOuts = 0,
		gimmickScores = 0,
		longestDistance = 0,
		combo = ComboLogic.newState(),
		sameTarget = {},
	}
end

local function addPoints(stats: PlayerRoundStats, points: number)
	stats.score = math.max(0, stats.score + points)
end

export type EventResult = {
	points: number,
	combo: number, -- その瞬間のコンボ数（0 = なし）
	multiplier: number,
}

-- 命中。victimIdle なら点 0・コンボ対象外・命中数に数えない（ノックバックはサービス側でする）。
-- twoPlayer（参加者ちょうど2人）: 同じ相手の窓 5秒・2回目以降 ×0.75、減衰したヒットもコンボに数える、
-- コンボ倍率の上限 ×1.5。省略時は 3人以上の従来ルール。
function ScoreLogic.onHit(
	stats: PlayerRoundStats,
	victimKey: string,
	now: number,
	victimIdle: boolean,
	twoPlayer: boolean?
): (HitRecord, EventResult)
	if victimIdle then
		local combo, multiplier = ComboLogic.current(stats.combo, now, twoPlayer)
		local hit, points = ScoreLogic.newHit(0, multiplier, false)
		return hit, { points = points, combo = combo, multiplier = multiplier }
	end
	local factor = ScoreLogic.registerSameTarget(stats.sameTarget, victimKey, now, twoPlayer)
	local counts = factor >= 1 or twoPlayer == true
	local combo, multiplier = ComboLogic.register(stats.combo, now, counts, twoPlayer)
	local hit, points = ScoreLogic.newHit(factor, multiplier, counts)
	stats.hits += 1
	addPoints(stats, points)
	return hit, { points = points, combo = combo, multiplier = multiplier }
end

function ScoreLogic.onDistance(stats: PlayerRoundStats, hit: HitRecord, distance: number): (number, number, string?)
	local points, tierPoints, label = ScoreLogic.resolveDistance(hit, distance)
	if hit.factor > 0 and hit.distance ~= nil and distance > stats.longestDistance then
		stats.longestDistance = distance
	end
	addPoints(stats, points)
	return points, tierPoints, label
end

function ScoreLogic.onRingOut(stats: PlayerRoundStats, hit: HitRecord): number
	local already = hit.ringedOut
	local points = ScoreLogic.resolveRingOut(hit)
	if not already and hit.factor > 0 then
		stats.ringOuts += 1
	end
	addPoints(stats, points)
	return points
end

-- ボヨンパッド反応。コンボに数えなかった命中（comboCounts=false）はコンボを増やさない。
-- 2人戦では減衰した命中も comboCounts=true なので数える。2回目以降は 0 点で何も変えない。
function ScoreLogic.onPad(stats: PlayerRoundStats, hit: HitRecord, now: number, twoPlayer: boolean?): EventResult?
	if hit.padAwarded or hit.factor <= 0 then
		return nil
	end
	local combo, multiplier = ComboLogic.register(stats.combo, now, hit.comboCounts, twoPlayer)
	local points = ScoreLogic.padPoints(hit, multiplier)
	stats.gimmickScores += 1
	addPoints(stats, points)
	return { points = points, combo = combo, multiplier = multiplier }
end

function ScoreLogic.onTarget(stats: PlayerRoundStats, now: number, twoPlayer: boolean?): EventResult
	local combo, multiplier = ComboLogic.register(stats.combo, now, true, twoPlayer)
	local points = ScoreLogic.targetPoints(multiplier)
	stats.gimmickScores += 1
	addPoints(stats, points)
	return { points = points, combo = combo, multiplier = multiplier }
end

-- 自分で落ちた。実際に引いた値（0 以下）を返す。
function ScoreLogic.onSelfFall(stats: PlayerRoundStats): number
	local newScore, delta = ScoreLogic.applySelfFall(stats.score)
	stats.score = newScore
	return delta
end

return ScoreLogic
