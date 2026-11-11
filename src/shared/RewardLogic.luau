--!strict
-- ラウンド報酬 ZENII（docs/game-spec.md §9.2）。純Luau（Roblox API不使用）。
--
-- ラウンド報酬 = 参加報酬 + 順位報酬 + スコア報酬 (+ その日の初勝利ボーナス)
--   参加報酬   = floor(10 × 参加秒数 / ラウンド秒数)   ※参加15秒未満・放置扱いなら 0、それ以外は最低 3
--   順位報酬   = 開始時の人数の表
--   スコア報酬 = min(floor(点数 / 20), 20)
--   初勝利     = 1日1回、3人以上のラウンドで1位なら +30
-- 順位報酬・初勝利は「有効命中3回以上 または ギミック得点2回以上」のときだけ。
-- 不成立ラウンドは参加報酬のみ。
--
-- 最後に（economy-and-shop.md §3.4、game-spec.md §9.1 / §12 #13 #19）:
--   支給額 = floor(ラウンド報酬（初勝利を含む） × プライベート係数 × ZENII倍率)
--   ZENII倍率 = 2倍パス ×2 / 30分ブースト ×1.5。両方でも最大 ×2（大きい方）
--   プライベートサーバー: 初勝利ボーナスなし、係数 ×0.5（ZENII倍率はこの後にかける）
-- 倍率は ZENII の支給額だけ。点数・順位・順位報酬の判定（rank / score 入力）には一切使わない。

local GameConfig = require("./GameConfig")

export type RewardInput = {
	participatedSeconds: number, -- そのラウンドに参加していた秒数
	roundSeconds: number, -- ラウンドの長さ（GameConfig.Round.RoundTime）
	wasIdle: boolean, -- 放置扱いになったか
	voided: boolean, -- 不成立ラウンド（§3.4）
	rank: number?, -- 順位（同順位あり）。不成立なら nil でよい
	startPlayers: number, -- ラウンド開始時の人数
	score: number,
	validHits: number,
	gimmickScores: number,
	firstWinAvailable: boolean, -- 今日まだ初勝利ボーナスを受け取っていないか
	-- ZENII 倍率（省略 = なし）。所持・有効期限の判定はサーバー側で済ませて真偽で渡す
	hasDoublePass: boolean?, -- ZENII 2倍パス（Game Pass）
	boostActive: boolean?, -- 30分ZENIIブーストが有効
	privateServer: boolean?, -- プライベートサーバーのラウンド
}

export type RewardBreakdown = {
	participation: number,
	rank: number,
	score: number,
	firstWin: number, -- 初勝利ボーナス（倍率をかける前。0 = なし）
	base: number, -- 倍率をかける前の合計（参加 + 順位 + スコア + 初勝利）
	privateFactor: number, -- 1 または 0.5
	multiplier: number, -- ZENII 倍率（1 / 1.5 / 2）
	total: number, -- 実際に付与する ZENII = floor(base × privateFactor × multiplier)
}

local RewardLogic = {}

local EPS = 1e-6

function RewardLogic.participation(seconds: number, roundSeconds: number, wasIdle: boolean): number
	local cfg = GameConfig.Reward
	if wasIdle or seconds ~= seconds or seconds < cfg.ParticipationMinSeconds or roundSeconds <= 0 then
		return 0
	end
	local s = math.min(seconds, roundSeconds)
	local value = math.floor(cfg.Participation * s / roundSeconds + EPS)
	return math.max(cfg.ParticipationMin, value)
end

-- 開始時の人数と順位 -> 順位報酬
function RewardLogic.rankReward(rank: number, startPlayers: number): number
	if rank < 1 then
		return 0
	end
	local rows = GameConfig.Reward.RankByPlayers
	for _, r in rows do
		if startPlayers >= r.minPlayers and startPlayers <= r.maxPlayers then
			return r.rewards[rank] or 0
		end
	end
	-- 表の最大より多いときは最後の行。最小より少ない（1人ラウンド）は順位報酬なし
	local last = rows[#rows]
	if startPlayers > last.maxPlayers then
		return last.rewards[rank] or 0
	end
	return 0
end

function RewardLogic.scoreReward(score: number): number
	local cfg = GameConfig.Reward
	if score ~= score or score <= 0 then
		return 0
	end
	return math.min(math.floor(score / cfg.ScoreDivisor + EPS), cfg.ScoreCap)
end

-- 順位報酬・初勝利の活動条件
function RewardLogic.meetsActivity(validHits: number, gimmickScores: number): boolean
	local cfg = GameConfig.Reward
	return validHits >= cfg.RankRewardMinHits or gimmickScores >= cfg.RankRewardMinGimmick
end

-- ZENII 倍率: 2倍パス ×2、ブースト ×1.5。重ねても大きい方（最大 ×2）
function RewardLogic.zeniiMultiplier(hasDoublePass: boolean?, boostActive: boolean?): number
	local cfg = GameConfig.Reward
	local m = 1
	if hasDoublePass then
		m = math.max(m, cfg.DoublePassMultiplier)
	end
	if boostActive then
		m = math.max(m, cfg.BoostMultiplier)
	end
	return math.min(m, cfg.MaxZeniiMultiplier)
end

-- 倍率前の合計 -> 実際に付与する ZENII
function RewardLogic.applyMultipliers(base: number, privateFactor: number, multiplier: number): number
	if base <= 0 then
		return 0
	end
	return math.floor(base * privateFactor * multiplier + EPS)
end

-- 2倍パスを持っていた場合との差額。所持が「わからない」まま（等倍・ブースト）で渡したラウンドの、あとで足す分。
-- 同じ base（初勝利を含む）・プライベート係数で、倍率だけ「2倍パスあり」（ブーストと合わせても上限 ×2）にして比べる
function RewardLogic.doublePassShortfall(breakdown: RewardBreakdown): number
	local withPass = math.max(breakdown.multiplier, RewardLogic.zeniiMultiplier(true, false))
	withPass = math.min(withPass, GameConfig.Reward.MaxZeniiMultiplier)
	local full = RewardLogic.applyMultipliers(breakdown.base, breakdown.privateFactor, withPass)
	return math.max(0, full - math.max(0, breakdown.total))
end

local function finish(
	input: RewardInput,
	participation: number,
	rankReward: number,
	scoreReward: number,
	firstWin: number
): RewardBreakdown
	local privateFactor = if input.privateServer then GameConfig.Reward.PrivateServerFactor else 1
	local multiplier = RewardLogic.zeniiMultiplier(input.hasDoublePass, input.boostActive)
	local base = participation + rankReward + scoreReward + firstWin
	return {
		participation = participation,
		rank = rankReward,
		score = scoreReward,
		firstWin = firstWin,
		base = base,
		privateFactor = privateFactor,
		multiplier = multiplier,
		total = RewardLogic.applyMultipliers(base, privateFactor, multiplier),
	}
end

function RewardLogic.compute(input: RewardInput): RewardBreakdown
	local cfg = GameConfig.Reward
	local participation = RewardLogic.participation(input.participatedSeconds, input.roundSeconds, input.wasIdle)
	if input.voided then
		return finish(input, participation, 0, 0, 0)
	end

	local active = RewardLogic.meetsActivity(input.validHits, input.gimmickScores)
	local rank = input.rank
	local rankReward = 0
	local firstWin = 0
	if active and rank ~= nil then
		rankReward = RewardLogic.rankReward(rank, input.startPlayers)
		if
			rank == 1
			and input.firstWinAvailable
			and not input.privateServer -- プライベートサーバーでは初勝利ボーナス自体が出ない
			and input.startPlayers >= cfg.DailyFirstWinMinPlayers
		then
			firstWin = cfg.DailyFirstWin
		end
	end
	local scoreReward = RewardLogic.scoreReward(input.score)
	return finish(input, participation, rankReward, scoreReward, firstWin)
end

-- UTC の日付番号（1日のリセット = UTC 0:00。§12 #12）
function RewardLogic.dayKey(unixSeconds: number): number
	return math.floor(unixSeconds / GameConfig.Reward.DayLengthSeconds)
end

return RewardLogic
