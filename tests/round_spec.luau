--!strict
-- RoundLogic（§3、§10.6）

local GameConfig = require("../src/shared/GameConfig")
local H = require("./harness")
local RoundLogic = require("../src/shared/RoundLogic")

return function()
	local check, eq = H.check, H.eq
	local R = GameConfig.Round

	H.section("RoundLogic 進行")
	do
		local s = RoundLogic.newState(0)
		check("1 player stays Waiting", RoundLogic.step(s, 1, 1) == nil and s.phase == "Waiting")
		local t = RoundLogic.step(s, 2, 2) :: RoundLogic.Transition
		check("2 players -> Intermission", t ~= nil and t.to == "Intermission" and s.endsAt == 2 + R.IntermissionTime)
		check("before end stays", RoundLogic.step(s, 2 + R.IntermissionTime - 0.01, 2) == nil)
		eq("-> Countdown", (RoundLogic.step(s, 2 + R.IntermissionTime, 2) :: RoundLogic.Transition).to, "Countdown")
		local c0 = s.startedAt
		eq("-> Playing", (RoundLogic.step(s, c0 + R.CountdownTime, 2) :: RoundLogic.Transition).to, "Playing")
		eq("Playing length", s.endsAt - s.startedAt, R.RoundTime)
		local p0 = s.startedAt
		local done = RoundLogic.step(s, p0 + R.RoundTime, 2) :: RoundLogic.Transition
		check("-> Results (not void)", done.to == "Results" and not done.voided)
		local r0 = s.startedAt
		eq("Results -> Intermission with 2", (RoundLogic.step(s, r0 + R.ResultsTime, 2) :: RoundLogic.Transition).to, "Intermission")
	end
	do
		local s = RoundLogic.newState(0)
		RoundLogic.step(s, 0, 2)
		eq("not enough in Intermission -> Waiting", (RoundLogic.step(s, 1, 1) :: RoundLogic.Transition).to, "Waiting")
		RoundLogic.step(s, 2, 3)
		RoundLogic.step(s, 2 + R.IntermissionTime, 3) -- Countdown
		eq("not enough in Countdown -> Waiting", (RoundLogic.step(s, 3 + R.IntermissionTime, 1) :: RoundLogic.Transition).to, "Waiting")
	end
	do
		local s = RoundLogic.newState(0)
		RoundLogic.step(s, 0, 3)
		RoundLogic.step(s, R.IntermissionTime, 3)
		RoundLogic.step(s, R.IntermissionTime + R.CountdownTime, 3)
		eq("Playing", s.phase, "Playing")
		local t = RoundLogic.step(s, R.IntermissionTime + R.CountdownTime + 10, 1) :: RoundLogic.Transition
		check("participants drop to 1 -> Results voided", t.to == "Results" and t.voided and s.voided)
		eq("Results -> Waiting when < min", (RoundLogic.step(s, s.endsAt, 1) :: RoundLogic.Transition).to, "Waiting")
	end
	do
		-- 8人そろったら残り5秒に短縮
		local s = RoundLogic.newState(0)
		RoundLogic.step(s, 0, 4)
		eq("normal intermission 12", s.endsAt, R.IntermissionTime)
		check("7 players: no shortening", RoundLogic.step(s, 1, 7) == nil and s.endsAt == R.IntermissionTime)
		RoundLogic.step(s, 2, 8)
		eq("8 players: ends in 5s", s.endsAt, 2 + R.IntermissionFullTime)
		RoundLogic.step(s, 3, 8)
		eq("already short: not extended", s.endsAt, 2 + R.IntermissionFullTime)
		local full = RoundLogic.newState(0)
		RoundLogic.step(full, 0, 8)
		eq("enter with 8 -> 5s", full.endsAt, R.IntermissionFullTime)
		local nearEnd = RoundLogic.newState(0)
		RoundLogic.step(nearEnd, 0, 4)
		RoundLogic.step(nearEnd, R.IntermissionTime - 2, 8)
		eq("2s left: stays 2s (not lengthened)", nearEnd.endsAt, R.IntermissionTime)
	end
	do
		-- Studio の1人テスト用: MinPlayers = 1
		local saved = R.MinPlayers
		R.MinPlayers = 1
		local s = RoundLogic.newState(0)
		eq("MinPlayers=1: 1 player starts", (RoundLogic.step(s, 0, 1) :: RoundLogic.Transition).to, "Intermission")
		R.MinPlayers = saved
	end

	H.section("RoundLogic 途中参加 (§3.3)")
	eq("Waiting -> Join", RoundLogic.lateJoin("Waiting", 0), "Join")
	eq("Intermission -> Join", RoundLogic.lateJoin("Intermission", 5), "Join")
	eq("Countdown -> NextPlaying", RoundLogic.lateJoin("Countdown", 2), "NextPlaying")
	eq("Playing 30s left -> Join", RoundLogic.lateJoin("Playing", 30), "Join")
	eq("Playing 29.99s left -> Spectate", RoundLogic.lateJoin("Playing", 29.99), "Spectate")
	eq("Results -> NextRound", RoundLogic.lateJoin("Results", 4), "NextRound")

	H.section("RoundLogic フェーズごとの許可 (§11)")
	check("throw allowed Waiting/Intermission/Playing", RoundLogic.throwAllowed("Waiting") and RoundLogic.throwAllowed("Intermission") and RoundLogic.throwAllowed("Playing"))
	check("throw blocked Countdown/Results", not RoundLogic.throwAllowed("Countdown") and not RoundLogic.throwAllowed("Results"))
	check("scoring only Playing", RoundLogic.scoringActive("Playing") and not RoundLogic.scoringActive("Intermission") and not RoundLogic.scoringActive("Waiting"))
	do
		local s = RoundLogic.newState(0)
		s.phase = "Playing"
		s.endsAt = 100
		check("last spurt at 10s left", RoundLogic.isLastSpurt(s, 90) and not RoundLogic.isLastSpurt(s, 89.9))
	end
end
