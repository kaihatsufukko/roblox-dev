--!strict
-- ラウンドの進行（docs/game-spec.md §3）。純Luau（Roblox API不使用）。
--
-- [Waiting] --(MinPlayers 以上)--> [Intermission 12] --> [Countdown 3] --> [Playing 75] --> [Results 8]
--   Results のあと MinPlayers 以上なら Intermission、未満なら Waiting。
--   Intermission / Countdown 中に MinPlayers 未満になったら Waiting に戻る。
--   Playing 中に参加者が MinPlayers 未満（既定 2 → 1人以下）になったら即 Results（不成立）。
--   Intermission 中に MaxPlayers そろったら残りを IntermissionFullTime 秒に短縮。

local GameConfig = require("./GameConfig")

export type Phase = GameConfig.Phase

export type RoundState = {
	phase: Phase,
	startedAt: number, -- このフェーズに入った時刻
	endsAt: number, -- このフェーズが終わる時刻（Waiting は math.huge）
	voided: boolean, -- 直前の Playing が不成立で終わったか（Results 中に参照）
}

export type Transition = {
	from: Phase,
	to: Phase,
	voided: boolean,
}

export type LateJoin = "Join" | "NextPlaying" | "Spectate" | "NextRound"

local RoundLogic = {}

function RoundLogic.newState(now: number): RoundState
	return { phase = "Waiting", startedAt = now, endsAt = math.huge, voided = false }
end

function RoundLogic.durationOf(phase: Phase, playerCount: number): number
	local r = GameConfig.Round
	if phase == "Intermission" then
		return if playerCount >= r.MaxPlayers then r.IntermissionFullTime else r.IntermissionTime
	elseif phase == "Countdown" then
		return r.CountdownTime
	elseif phase == "Playing" then
		return r.RoundTime
	elseif phase == "Results" then
		return r.ResultsTime
	end
	return math.huge
end

local function enter(state: RoundState, phase: Phase, now: number, playerCount: number, voided: boolean): Transition
	local from = state.phase
	state.phase = phase
	state.startedAt = now
	state.endsAt = now + RoundLogic.durationOf(phase, playerCount)
	state.voided = voided
	return { from = from, to = phase, voided = voided }
end

-- 1ステップ進める。フェーズが変わったら Transition を返す（変わらなければ nil）。
-- playerCount: Waiting/Intermission/Countdown/Results はサーバーの人数、Playing はそのラウンドの参加者数。
-- Intermission の短縮は state.endsAt を書き換えるだけ（Transition は返さない）。
function RoundLogic.step(state: RoundState, now: number, playerCount: number): Transition?
	local r = GameConfig.Round
	local enough = playerCount >= r.MinPlayers
	local phase = state.phase

	if phase == "Waiting" then
		if enough then
			return enter(state, "Intermission", now, playerCount, false)
		end
		return nil
	elseif phase == "Intermission" then
		if not enough then
			return enter(state, "Waiting", now, playerCount, false)
		end
		if playerCount >= r.MaxPlayers and state.endsAt - now > r.IntermissionFullTime then
			state.endsAt = now + r.IntermissionFullTime
		end
		if now >= state.endsAt then
			return enter(state, "Countdown", now, playerCount, false)
		end
		return nil
	elseif phase == "Countdown" then
		if not enough then
			return enter(state, "Waiting", now, playerCount, false)
		end
		if now >= state.endsAt then
			return enter(state, "Playing", now, playerCount, false)
		end
		return nil
	elseif phase == "Playing" then
		if not enough then
			return enter(state, "Results", now, playerCount, true)
		end
		if now >= state.endsAt then
			return enter(state, "Results", now, playerCount, false)
		end
		return nil
	elseif phase == "Results" then
		if now >= state.endsAt then
			local nextPhase: Phase = if enough then "Intermission" else "Waiting"
			return enter(state, nextPhase, now, playerCount, false)
		end
		return nil
	end
	return nil
end

function RoundLogic.remaining(state: RoundState, now: number): number
	return math.max(0, state.endsAt - now)
end

-- 残り LastSpurtTime 秒以内の Playing か
function RoundLogic.isLastSpurt(state: RoundState, now: number): boolean
	return state.phase == "Playing" and RoundLogic.remaining(state, now) <= GameConfig.Round.LastSpurtTime
end

-- 途中参加の扱い（§3.3）
--   Join        : すぐ参加（Playing なら点数0から、出現保護つき）
--   NextPlaying : Countdown 中。次の Playing 開始時に参加者として出現位置へ
--   Spectate    : Playing の残り LateJoinMinRemaining 秒未満。当たらない状態で観戦し、次ラウンドから
--   NextRound   : Results 中。次ラウンドから
function RoundLogic.lateJoin(phase: Phase, remaining: number): LateJoin
	if phase == "Waiting" or phase == "Intermission" then
		return "Join"
	elseif phase == "Countdown" then
		return "NextPlaying"
	elseif phase == "Playing" then
		if remaining >= GameConfig.Round.LateJoinMinRemaining then
			return "Join"
		end
		return "Spectate"
	end
	return "NextRound"
end

-- 投げられるか・点数が入るか（§11 フェーズ）
-- Countdown / Results は投げられない。Waiting / Intermission はフリープレイ（投げられるが点数なし）。
function RoundLogic.throwAllowed(phase: Phase): boolean
	return phase == "Waiting" or phase == "Intermission" or phase == "Playing"
end

function RoundLogic.scoringActive(phase: Phase): boolean
	return phase == "Playing"
end

return RoundLogic
