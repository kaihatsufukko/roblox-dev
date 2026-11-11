--!strict
-- MovementLogic（§11 テレポート対策）

local GameConfig = require("../src/shared/GameConfig")
local H = require("./harness")
local MovementLogic = require("../src/shared/MovementLogic")

return function()
	local check, eq = H.check, H.eq
	local cfg = GameConfig.Movement
	local WALK = 16
	local DT = 1 / 60

	local function at(x: number, z: number?, y: number?)
		return { x = x, y = y or 0, z = z or 0 }
	end

	H.section("MovementLogic.allowedDistance")
	check("1s walk", H.near(MovementLogic.allowedDistance(WALK, 1), WALK * 1 * cfg.SpeedFactor + cfg.Slack))
	eq("0s -> slack only", MovementLogic.allowedDistance(WALK, 0), cfg.Slack)
	check("elapsed capped at MaxElapsed", MovementLogic.allowedDistance(WALK, 100) == MovementLogic.allowedDistance(WALK, cfg.MaxElapsed))
	check("negative elapsed -> 0", MovementLogic.allowedDistance(WALK, -5) == cfg.Slack)
	check("NaN elapsed -> capped", MovementLogic.allowedDistance(WALK, 0 / 0) == MovementLogic.allowedDistance(WALK, cfg.MaxElapsed))
	check(
		"WalkSpeed 0 uses MinWalkSpeed",
		MovementLogic.allowedDistance(0, 0.5) == MovementLogic.allowedDistance(cfg.MinWalkSpeed, 0.5)
	)
	check("fast WalkSpeed allows more", MovementLogic.allowedDistance(32, 0.5) > MovementLogic.allowedDistance(16, 0.5))

	H.section("MovementLogic.observe: 普通に歩く")
	do
		local t = MovementLogic.newTracker()
		check("first observe never flags", not MovementLogic.observe(t, at(0), 0, WALK, false))
		local flagged = false
		local now = 0
		for i = 1, 300 do -- 5秒歩く（毎フレーム）
			now = i * DT
			if MovementLogic.observe(t, at(WALK * now), now, WALK, false) then
				flagged = true
			end
		end
		check("walking at WalkSpeed not flagged", not flagged)
		check("trusted while walking", MovementLogic.isTrusted(t, now))
	end

	H.section("MovementLogic.observe: テレポート")
	do
		local t = MovementLogic.newTracker()
		MovementLogic.observe(t, at(0), 0, WALK, false)
		MovementLogic.observe(t, at(0.2), DT, WALK, false)
		check("60 stud jump in 1 frame flagged", MovementLogic.observe(t, at(60), 2 * DT, WALK, false))
		check("not trusted right after", not MovementLogic.isTrusted(t, 2 * DT + 0.1))
		check("trusted after FlagSeconds", MovementLogic.isTrusted(t, 2 * DT + cfg.FlagSeconds))
		-- 基準は新しい位置に移るので、その後普通に歩けば再フラグなし
		check("walk after teleport ok", not MovementLogic.observe(t, at(60.3), 3 * DT, WALK, false))
	end

	H.section("MovementLogic.observe: 止まって待ってから瞬間移動")
	do
		local t = MovementLogic.newTracker()
		MovementLogic.observe(t, at(0), 0, WALK, false)
		for i = 1, 600 do -- 10秒止まる
			MovementLogic.observe(t, at(0), i * DT, WALK, false)
		end
		local limit = MovementLogic.allowedDistance(WALK, cfg.MaxElapsed)
		check("standing 10s does not bank 10s", MovementLogic.observe(t, at(limit + 1), 10 + DT, WALK, false))
	end

	H.section("MovementLogic.observe: 通信の遅れ（止まって見えたあと、まとめて動く）")
	do
		local t = MovementLogic.newTracker()
		MovementLogic.observe(t, at(0), 0, WALK, false)
		-- 0.8秒届かず、そのあと 0.8秒ぶん歩いた位置が届く
		check("0.8s lag burst not flagged", not MovementLogic.observe(t, at(WALK * 0.8), 0.8, WALK, false))
	end

	H.section("MovementLogic: 除外（ラグドール・テレポート）")
	do
		local t = MovementLogic.newTracker()
		MovementLogic.observe(t, at(0), 0, WALK, false)
		check("exempt flag skips check", not MovementLogic.observe(t, at(100), DT, WALK, true))
		check("base moves to exempt pos", not MovementLogic.observe(t, at(100.2), 2 * DT, WALK, false))

		MovementLogic.exempt(t, 1, cfg.TeleportExempt)
		check("server teleport exempt", not MovementLogic.observe(t, at(-50), 1 + DT, WALK, false))
		check(
			"still exempt within window",
			not MovementLogic.observe(t, at(50), 1 + cfg.TeleportExempt / 2, WALK, false)
		)
		local after = 1 + cfg.TeleportExempt + 0.01
		check("first observe after window only sets base", not MovementLogic.observe(t, at(50), after, WALK, false))
		check("check resumes after window", MovementLogic.observe(t, at(150), after + DT, WALK, false))
	end

	H.section("MovementLogic: 高さは見ない・不正な値")
	do
		local t = MovementLogic.newTracker()
		MovementLogic.observe(t, at(0, 0, 0), 0, WALK, false)
		check("vertical launch not flagged", not MovementLogic.observe(t, at(0, 0, 80), DT, WALK, false))
		check("NaN position flagged", MovementLogic.observe(t, at(0 / 0), 2 * DT, WALK, false))
		check("not trusted after NaN", not MovementLogic.isTrusted(t, 2 * DT))
	end

	H.section("MovementLogic.isPlayerDriven（放置判定）")
	do
		local t = MovementLogic.newTracker()
		check("fresh tracker counts", MovementLogic.isPlayerDriven(t, 10))
		MovementLogic.exempt(t, 10, cfg.TeleportExempt)
		check("server teleport not counted", not MovementLogic.isPlayerDriven(t, 10 + cfg.TeleportExempt / 2))
		check("counted after exempt", MovementLogic.isPlayerDriven(t, 10 + cfg.TeleportExempt))
		local u = MovementLogic.newTracker()
		MovementLogic.observe(u, at(0), 0, WALK, false)
		MovementLogic.observe(u, at(80), DT, WALK, false)
		check("suspicious move not counted", not MovementLogic.isPlayerDriven(u, DT))
	end
end
