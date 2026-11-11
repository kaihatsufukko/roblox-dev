--!strict
-- MovementLogic（§11 テレポート対策。動ける距離を時間でためる方式）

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

	-- start から speed (studs/s) で x 方向へ seconds 秒、step 秒ごとに観測。最初に弾かれた時刻（なければ nil）
	local function run(t: MovementLogic.Tracker, t0: number, x0: number, speed: number, seconds: number, step: number): number?
		local n = math.floor(seconds / step + 0.5)
		for i = 1, n do
			local now = t0 + i * step
			if MovementLogic.observe(t, at(x0 + speed * i * step), now, WALK, false) then
				return now
			end
		end
		return nil
	end

	H.section("MovementLogic.rate / capacity")
	eq("rate", MovementLogic.rate(WALK), WALK * cfg.SpeedFactor)
	eq("rate with boost", MovementLogic.rate(WALK, 30), WALK * cfg.SpeedFactor + 30)
	eq("WalkSpeed 0 uses MinWalkSpeed", MovementLogic.rate(0), cfg.MinWalkSpeed * cfg.SpeedFactor)
	eq("NaN WalkSpeed uses MinWalkSpeed", MovementLogic.rate(0 / 0), cfg.MinWalkSpeed * cfg.SpeedFactor)
	eq("negative boost ignored", MovementLogic.rate(WALK, -50), MovementLogic.rate(WALK))
	check("capacity", H.near(MovementLogic.capacity(WALK), WALK * cfg.SpeedFactor * cfg.BankSeconds + cfg.Slack))

	H.section("MovementLogic.observe: 普通に歩く")
	do
		local t = MovementLogic.newTracker()
		check("first observe never flags", not MovementLogic.observe(t, at(0), 0, WALK, false))
		eq("walk 10s every frame not flagged", run(t, 0, 0, WALK, 10, DT), nil)
		check("trusted while walking", MovementLogic.isTrusted(t, 10))
		local u = MovementLogic.newTracker()
		MovementLogic.observe(u, at(0), 0, WALK, false)
		eq("walk 10s at 0.2s steps not flagged", run(u, 0, 0, WALK, 10, 0.2), nil)
	end

	H.section("MovementLogic.observe: 速度10倍")
	do
		local t = MovementLogic.newTracker()
		MovementLogic.observe(t, at(0), 0, WALK, false)
		local hit = run(t, 0, 0, WALK * 10, 3, DT)
		check("10x speed (every frame) flagged", hit ~= nil)
		check("flagged within 0.3s", hit ~= nil and hit < 0.3, tostring(hit))
		check("not trusted after", hit ~= nil and not MovementLogic.isTrusted(t, hit + 0.1))
		check("trusted after FlagSeconds", hit ~= nil and MovementLogic.isTrusted(t, hit + cfg.FlagSeconds))

		-- 細かい刻み（1回の移動は小さい: 160/240 ≒ 0.67 stud）
		local u = MovementLogic.newTracker()
		MovementLogic.observe(u, at(0), 0, WALK, false)
		local step = 1 / 240
		local hit2 = run(u, 0, 0, WALK * 10, 3, step)
		check("10x speed in tiny steps flagged", hit2 ~= nil)
		check("tiny-step move each < 1 stud", WALK * 10 * step < 1)

		-- 少し速い（2倍）も、上限を使い切ったら弾かれる
		local w = MovementLogic.newTracker()
		MovementLogic.observe(w, at(0), 0, WALK, false)
		check("2x speed flagged eventually", run(w, 0, 0, WALK * 2, 10, DT) ~= nil)
	end

	H.section("MovementLogic.observe: 弾いたら最後に信頼できた位置へ戻す")
	do
		local t = MovementLogic.newTracker()
		MovementLogic.observe(t, at(0), 0, WALK, false)
		MovementLogic.observe(t, at(0.2), DT, WALK, false)
		check("60 stud jump in 1 frame flagged", MovementLogic.observe(t, at(60), 2 * DT, WALK, false))
		local back = MovementLogic.rollbackTarget(t)
		check("rollback to last trusted", back ~= nil and back.x == 0.2)
		-- 戻されたあと（またはそこから普通に歩く）は弾かれない
		check("walk from rollback pos ok", not MovementLogic.observe(t, at(0.4), 3 * DT, WALK, false))
		-- まだ戻されていない古い位置が届いても、また弾く
		local t2 = MovementLogic.newTracker()
		MovementLogic.observe(t2, at(0), 0, WALK, false)
		MovementLogic.observe(t2, at(60), DT, WALK, false)
		check("stale cheat pos flagged again", MovementLogic.observe(t2, at(60), 2 * DT, WALK, false))
		eq("rollback target unchanged", (MovementLogic.rollbackTarget(t2) :: any).x, 0)
	end

	H.section("MovementLogic.observe: 止まって待ってから瞬間移動")
	do
		local t = MovementLogic.newTracker()
		MovementLogic.observe(t, at(0), 0, WALK, false)
		for i = 1, 600 do -- 10秒止まる
			MovementLogic.observe(t, at(0), i * DT, WALK, false)
		end
		local cap = MovementLogic.capacity(WALK)
		check("standing 10s banks only up to cap", MovementLogic.observe(t, at(cap + 1), 10 + DT, WALK, false))
		local u = MovementLogic.newTracker()
		MovementLogic.observe(u, at(0), 0, WALK, false)
		check("move within cap ok", not MovementLogic.observe(u, at(cap - 1), 10, WALK, false))
	end

	H.section("MovementLogic.observe: 通信の遅れ（止まって見えたあと、まとめて動く）")
	do
		local t = MovementLogic.newTracker()
		MovementLogic.observe(t, at(0), 0, WALK, false)
		eq("walk 2s", run(t, 0, 0, WALK, 2, DT), nil)
		local x = WALK * 2
		-- 1秒届かず（同じ位置のまま）、そのあと 1秒ぶん歩いた位置がまとめて届く
		for i = 1, 60 do
			MovementLogic.observe(t, at(x), 2 + i * DT, WALK, false)
		end
		check("1s lag burst not flagged", not MovementLogic.observe(t, at(x + WALK * 1), 3 + DT, WALK, false))
		-- 位置更新が 1.2秒まったく来ず、まとめて届く
		local u = MovementLogic.newTracker()
		MovementLogic.observe(u, at(0), 0, WALK, false)
		run(u, 0, 0, WALK, 2, DT)
		check("1.2s gap burst not flagged", not MovementLogic.observe(u, at(WALK * 3.2), 3.2, WALK, false))
		-- そのあと普通に歩き続けても弾かれない
		eq("walk after burst ok", run(u, 3.2, WALK * 3.2, WALK, 3, DT), nil)
	end

	H.section("MovementLogic: パッド・起き上がり直後（調べ続けて上乗せ）")
	do
		local t = MovementLogic.newTracker()
		MovementLogic.observe(t, at(0), 0, WALK, false)
		MovementLogic.boost(t, 0, cfg.PadBoost, cfg.PadExtraSpeed)
		check("10x speed right after pad flagged", run(t, 0, 0, WALK * 10, 1, DT) ~= nil)
		local u = MovementLogic.newTracker()
		MovementLogic.observe(u, at(0), 0, WALK, false)
		MovementLogic.boost(u, 0, cfg.PadBoost, cfg.PadExtraSpeed)
		check("teleport right after pad flagged", MovementLogic.observe(u, at(80), DT, WALK, false))
		local w = MovementLogic.newTracker()
		MovementLogic.observe(w, at(0), 0, WALK, false)
		MovementLogic.boost(w, 0, cfg.PadBoost, cfg.PadExtraSpeed)
		eq("walk + pad horizontal speed ok", run(w, 0, 0, WALK + cfg.PadExtraSpeed, cfg.PadBoost, DT), nil)
		check("not player-driven during boost", not MovementLogic.isPlayerDriven(w, cfg.PadBoost / 2))

		-- 起き上がり: ラグドール中は調べない → 起き上がったら惰性（60 stud/s）ぶん上乗せ
		local r = MovementLogic.newTracker()
		MovementLogic.observe(r, at(0), 0, WALK, true)
		check("ragdoll (exempt) skips check", not MovementLogic.observe(r, at(100), DT, WALK, true))
		MovementLogic.boost(r, 2 * DT, cfg.RagdollRecoverBoost, 60)
		eq("knockback momentum after recover ok", run(r, 2 * DT, 100, 60, 0.5, DT), nil)
		local r2 = MovementLogic.newTracker()
		MovementLogic.observe(r2, at(0), 0, WALK, true)
		MovementLogic.boost(r2, DT, cfg.RagdollRecoverBoost, 60)
		check("teleport right after recover flagged", MovementLogic.observe(r2, at(150), 2 * DT, WALK, false))
		-- 上乗せの時間が切れたら元の速さ
		local r3 = MovementLogic.newTracker()
		MovementLogic.observe(r3, at(0), 0, WALK, false)
		MovementLogic.boost(r3, 0, 0.5, 60)
		check("boost expires", run(r3, 1, 0, 60, 2, DT) ~= nil)
	end

	H.section("MovementLogic: サーバーのテレポート（調べない）")
	do
		local t = MovementLogic.newTracker()
		MovementLogic.observe(t, at(0), 0, WALK, false)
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
		check("rollback target after NaN", MovementLogic.rollbackTarget(t) ~= nil)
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
