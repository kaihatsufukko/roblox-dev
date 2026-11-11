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

	H.section("GameConfig.Movement / Arena（監査で変えた値）")
	eq("RecoverMaxExtraSpeed", cfg.RecoverMaxExtraSpeed, 60)
	eq("RollbackMinInterval", cfg.RollbackMinInterval, 0.5)
	eq("ThrowMaxYAboveFloor", GameConfig.Arena.ThrowMaxYAboveFloor, 25)
	check("TeleportExempt removed", (cfg :: any).TeleportExempt == nil)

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
		-- 引き戻しの直後（RollbackGrace の間）は、弾いた位置に近い位置を古い位置として無視する（弾き直さない）
		check("stale cheat pos ignored in rollback grace", not MovementLogic.observe(t2, at(60), 2 * DT, WALK, false))
		check("stale cheat pos untrusted", not MovementLogic.isTrusted(t2, 2 * DT))
		eq("rollback target unchanged", (MovementLogic.rollbackTarget(t2) :: any).x, 0)
		-- 戻らずにそこに居続けたら、窓が終わったところでまた弾く
		check("cheat pos flagged again after grace", MovementLogic.observe(t2, at(60), DT + cfg.RollbackGrace + 0.01, WALK, false))
		eq("rollback target still unchanged", (MovementLogic.rollbackTarget(t2) :: any).x, 0)
	end

	H.section("MovementLogic.observe: 止まって待ってから瞬間移動")
	do
		local t = MovementLogic.newTracker()
		MovementLogic.observe(t, at(0), 0, WALK, false)
		for i = 1, 600 do -- 10秒止まる
			MovementLogic.observe(t, at(0), i * DT, WALK, false)
		end
		local cap = MovementLogic.rollbackCapacity(WALK)
		check("standing 10s banks only up to rollback cap", MovementLogic.observe(t, at(cap + 1), 10 + DT, WALK, false))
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
		-- 位置更新が 0.5秒まったく来ず、まとめて届く（BankSeconds=0.6 の範囲）
		local u = MovementLogic.newTracker()
		MovementLogic.observe(u, at(0), 0, WALK, false)
		run(u, 0, 0, WALK, 2, DT)
		check("0.5s gap burst not flagged", not MovementLogic.observe(u, at(WALK * 2.5), 2.5, WALK, false))
		-- そのあと普通に歩き続けても弾かれない
		eq("walk after burst ok", run(u, 2.5, WALK * 2.5, WALK, 3, DT), nil)
	end

	H.section("MovementLogic: BankSeconds=0.6（ためられる距離を小さく）")
	do
		eq("BankSeconds", cfg.BankSeconds, 0.6)
		-- 止まって待っても、ためられるのは 20 × 0.6 + 6 = 18 stud まで
		eq("capacity at WalkSpeed 16", MovementLogic.capacity(WALK), WALK * cfg.SpeedFactor * 0.6 + cfg.Slack)
		-- 毎フレーム観測しながら 5 秒立ち止まる（観測を飛ばすとサーバーのカクつき扱いになる）
		local function stood(): MovementLogic.Tracker
			local s = MovementLogic.newTracker()
			MovementLogic.observe(s, at(0), 0, WALK, false)
			for i = 1, 299 do
				MovementLogic.observe(s, at(0), i * DT, WALK, false)
			end
			return s
		end
		local t = stood()
		-- 18 stud を超えたら投げ・拾いを無視する（引き戻すのは 36 stud を超えたときだけ。監査 新1）
		check("25 stud jump after waiting 5s not rolled back", not MovementLogic.observe(t, at(25), 5, WALK, false))
		check("25 stud jump untrusted", not MovementLogic.isTrusted(t, 5))
		check("25 stud jump untrusted for OverBankUntrustSeconds", not MovementLogic.isTrusted(t, 5 + cfg.OverBankUntrustSeconds - 0.01))
		check("trusted after OverBankUntrustSeconds", MovementLogic.isTrusted(t, 5 + cfg.OverBankUntrustSeconds))
		check("over bank is still player-driven", MovementLogic.isPlayerDriven(t, 5.1))
		-- 1.5秒止まって見えた後の 1.5秒分のまとめ移動（24 stud）: 引き戻さず、投げ・拾いだけ無視
		local u = MovementLogic.newTracker()
		MovementLogic.observe(u, at(0), 0, WALK, false)
		run(u, 0, 0, WALK, 2, DT)
		check("1.5s burst not rolled back", not MovementLogic.observe(u, at(WALK * 3.5), 3.5, WALK, false))
		check("1.5s burst untrusted", not MovementLogic.isTrusted(u, 3.5))
		-- 40 stud（1.5秒分を超える）は引き戻す
		local v = stood()
		check("40 stud jump after waiting 5s rolled back", MovementLogic.observe(v, at(40), 5, WALK, false))
	end

	H.section("MovementLogic: 1回で BigStepDistance を超えたら少しのあいだ投げ・拾いを無視")
	do
		eq("BigStepDistance", cfg.BigStepDistance, 15)
		eq("BigStepUntrustSeconds", cfg.BigStepUntrustSeconds, 0.5)
		local t = MovementLogic.newTracker()
		MovementLogic.observe(t, at(0), 0, WALK, false)
		check("16 stud in one step not flagged (within budget)", not MovementLogic.observe(t, at(16), 2, WALK, false))
		check("but not trusted right after", not MovementLogic.isTrusted(t, 2))
		check("not trusted at +0.49s", not MovementLogic.isTrusted(t, 2.49))
		check("trusted after 0.5s", MovementLogic.isTrusted(t, 2.5))
		eq("no rollback (base moved)", (MovementLogic.rollbackTarget(t) :: any).x, 16)
		check("still player-driven (not flagged)", MovementLogic.isPlayerDriven(t, 2.1))
		local u = MovementLogic.newTracker()
		MovementLogic.observe(u, at(0), 0, WALK, false)
		check("15 stud exactly ok", not MovementLogic.observe(u, at(15), 2, WALK, false))
		check("15 stud exactly stays trusted", MovementLogic.isTrusted(u, 2))
		-- 普通に歩くだけなら一度も無視されない
		local w = MovementLogic.newTracker()
		MovementLogic.observe(w, at(0), 0, WALK, false)
		run(w, 0, 0, WALK, 3, 0.2)
		check("walking at 0.2s steps stays trusted", MovementLogic.isTrusted(w, 3))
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

	H.section("MovementLogic: サーバーのテレポート（基準をすぐテレポート先に）")
	do
		eq("TeleportGrace", cfg.TeleportGrace, 1.5)
		local DEST = at(100)
		-- テレポート先に届けば受け付ける
		local t = MovementLogic.newTracker()
		MovementLogic.observe(t, at(0), 0, WALK, false)
		MovementLogic.teleport(t, 1, DEST, WALK)
		eq("base is dest immediately", (MovementLogic.rollbackTarget(t) :: any).x, 100)
		check("dest observed ok", not MovementLogic.observe(t, at(100), 1 + DT, WALK, false))
		check("trusted at dest", MovementLogic.isTrusted(t, 1 + DT))
		eq("walk from dest ok", run(t, 1 + DT, 100, WALK, 1, DT), nil)

		-- テレポート前の古い位置が遅れて届く: 無視（弾かない・基準を変えない）
		local u = MovementLogic.newTracker()
		MovementLogic.observe(u, at(0), 0, WALK, false)
		MovementLogic.teleport(u, 1, DEST, WALK)
		check("stale old pos not flagged", not MovementLogic.observe(u, at(0), 1 + DT, WALK, false))
		check("stale old pos keeps base", (MovementLogic.rollbackTarget(u) :: any).x == 100)
		check("not trusted while stale", not MovementLogic.isTrusted(u, 1 + DT))
		check("stale again not flagged", not MovementLogic.observe(u, at(0.3), 1 + 0.3, WALK, false))
		check("stale does not set flaggedUntil", u.flaggedUntil == 0)
		-- そのあとテレポート先の位置が届けば、ふつうに受け付ける
		check("dest after stale ok", not MovementLogic.observe(u, at(100), 1 + 0.4, WALK, false))
		check("trusted after dest arrives", MovementLogic.isTrusted(u, 1 + 0.4))

		-- 監査【中1】: テレポート直後に好きな場所へ動く → 1秒間どこへでも動けた穴
		local c = MovementLogic.newTracker()
		MovementLogic.observe(c, at(0), 0, WALK, false)
		MovementLogic.teleport(c, 1, DEST, WALK)
		check("cheat far away in grace not accepted as base", not MovementLogic.observe(c, at(300), 1 + DT, WALK, false))
		check("cheat pos untrusted (no throw/pickup)", not MovementLogic.isTrusted(c, 1 + DT))
		eq("base still dest", (MovementLogic.rollbackTarget(c) :: any).x, 100)
		local afterGrace = 1 + cfg.TeleportGrace + 0.01
		check("after grace, far pos flagged", MovementLogic.observe(c, at(300), afterGrace, WALK, false))
		eq("rolled back to dest", (MovementLogic.rollbackTarget(c) :: any).x, 100)
		-- 近くでも、ためた距離を超える細かい移動は弾く（テレポート先の近く = ふつうの調べ方）
		local d = MovementLogic.newTracker()
		MovementLogic.observe(d, at(0), 0, WALK, false)
		MovementLogic.teleport(d, 1, DEST, WALK)
		-- 10倍速で走り続ける: テレポート先から離れた分は無視、猶予が切れたら弾く。0.2秒以降は一度も信頼しない
		local everTrusted = false
		local flaggedAt: number? = nil
		for i = 1, 180 do
			local now = 1 + i * DT
			if MovementLogic.observe(d, at(100 + WALK * 10 * i * DT), now, WALK, false) then
				flaggedAt = flaggedAt or now
			end
			if now > 1.2 and MovementLogic.isTrusted(d, now) then
				everTrusted = true
			end
		end
		check("10x speed after teleport never trusted", not everTrusted)
		check("10x speed after teleport flagged by end of grace", flaggedAt ~= nil and flaggedAt <= 1 + cfg.TeleportGrace + DT, tostring(flaggedAt))

		-- ラグドール中（exempt 観測）でも、古い位置を基準にしない
		local r = MovementLogic.newTracker()
		MovementLogic.observe(r, at(0), 0, WALK, true)
		MovementLogic.teleport(r, 1, DEST, WALK)
		MovementLogic.observe(r, at(0), 1 + DT, WALK, true)
		eq("ragdoll stale keeps base", (MovementLogic.rollbackTarget(r) :: any).x, 100)

		-- リスポーン直後の「調べない」時間はテレポートで打ち切る
		local s = MovementLogic.newTracker()
		MovementLogic.exempt(s, 1, cfg.SpawnExempt)
		MovementLogic.teleport(s, 1 + DT, DEST, WALK)
		MovementLogic.observe(s, at(100), 1 + 2 * DT, WALK, false)
		-- 以前ならリスポーンの「調べない」時間で基準ごと 160 へ移っていた
		MovementLogic.observe(s, at(160), 1 + 3 * DT, WALK, false)
		check("spawn exempt cleared by teleport (base stays)", (MovementLogic.rollbackTarget(s) :: any).x == 100)
		check("spawn exempt cleared by teleport (untrusted)", not MovementLogic.isTrusted(s, 1 + 3 * DT))

		-- 不正なテレポート先 → 調べない（基準を捨てる）にとどめる
		local n = MovementLogic.newTracker()
		MovementLogic.teleport(n, 1, at(0 / 0), WALK)
		check("invalid dest falls back to exempt", n.lastPos == nil and n.exemptUntil > 1)
	end

	H.section("MovementLogic: リスポーン（調べない）")
	do
		local t = MovementLogic.newTracker()
		MovementLogic.observe(t, at(0), 0, WALK, false)
		MovementLogic.exempt(t, 1, cfg.SpawnExempt)
		check("spawn exempt", not MovementLogic.observe(t, at(-50), 1 + DT, WALK, false))
		check("still exempt within window", not MovementLogic.observe(t, at(50), 1 + cfg.SpawnExempt / 2, WALK, false))
		local after = 1 + cfg.SpawnExempt + 0.01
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
		MovementLogic.exempt(t, 10, cfg.SpawnExempt)
		check("spawn not counted", not MovementLogic.isPlayerDriven(t, 10 + cfg.SpawnExempt / 2))
		check("counted after exempt", MovementLogic.isPlayerDriven(t, 10 + cfg.SpawnExempt))
		local tp = MovementLogic.newTracker()
		MovementLogic.teleport(tp, 10, at(0), WALK)
		check("server teleport not counted", not MovementLogic.isPlayerDriven(tp, 10 + cfg.TeleportGrace / 2))
		check("counted after grace", MovementLogic.isPlayerDriven(tp, 10 + cfg.TeleportGrace))
		local u = MovementLogic.newTracker()
		MovementLogic.observe(u, at(0), 0, WALK, false)
		MovementLogic.observe(u, at(80), DT, WALK, false)
		check("suspicious move not counted", not MovementLogic.isPlayerDriven(u, DT))
	end

	H.section("監査 新1: 通信が止まってまとめて届いても、1.5秒分までは引き戻さない")
	do
		eq("RollbackBankSeconds", cfg.RollbackBankSeconds, 1.5)
		eq("RollbackGrace", cfg.RollbackGrace, 1.0)
		eq("rollback capacity at WalkSpeed 16 = 36", MovementLogic.rollbackCapacity(WALK), 36)
		-- 歩いている間に通信が 1.1 秒止まる（サーバーには同じ位置が届き続ける）→ 1.1 秒分（17.6 stud）がまとめて届く
		local function stall(seconds: number): (MovementLogic.Tracker, boolean, number)
			local t = MovementLogic.newTracker()
			MovementLogic.observe(t, at(0), 0, WALK, false)
			run(t, 0, 0, WALK, 2, DT)
			local x = WALK * 2
			local n = math.floor(seconds / DT + 0.5)
			for i = 1, n do
				MovementLogic.observe(t, at(x), 2 + i * DT, WALK, false)
			end
			local now = 2 + n * DT + DT
			return t, MovementLogic.observe(t, at(x + WALK * (seconds + DT)), now, WALK, false), now
		end
		local t1, rolled1, now1 = stall(1.1)
		check("1.1s stall: not rolled back", not rolled1)
		check("1.1s stall: no flag", t1.flaggedUntil == 0)
		eq("1.1s stall: walk on ok", run(t1, now1, WALK * (3.1 + DT), WALK, 2, DT), nil)
		local t2, rolled2, now2 = stall(1.5)
		check("1.5s stall: not rolled back", not rolled2)
		check("1.5s stall: throws ignored", not MovementLogic.isTrusted(t2, now2))
		check("1.5s stall: base moved to new pos", (MovementLogic.rollbackTarget(t2) :: any).x > WALK * 3)
		local _, rolled3 = stall(2.5)
		check("2.5s stall (40 stud): rolled back", rolled3)

		-- 引き戻したあと、引き戻しが届くまで古い位置が届き続けても、弾き直さない（1回だけ）
		local t = MovementLogic.newTracker()
		MovementLogic.observe(t, at(0), 0, WALK, false)
		for i = 1, 180 do -- 3秒止まる
			MovementLogic.observe(t, at(0), i * DT, WALK, false)
		end
		check("3s stall burst rolled back", MovementLogic.observe(t, at(48), 3 + DT, WALK, false))
		local flaggedUntil = t.flaggedUntil
		local again = 0
		-- 往復 0.4 秒の間はクライアントが先へ歩き続けた位置が届く
		for i = 1, 24 do
			if MovementLogic.observe(t, at(48 + WALK * i * DT), 3 + DT + i * DT, WALK, false) then
				again += 1
			end
		end
		-- 引き戻しが届いたあとは戻した位置から歩く
		for i = 1, 60 do
			if MovementLogic.observe(t, at(WALK * i * DT), 3.4 + DT + i * DT, WALK, false) then
				again += 1
			end
		end
		eq("no second rollback from stale positions", again, 0)
		eq("flaggedUntil not extended", t.flaggedUntil, flaggedUntil)
		check("trusted after FlagSeconds", MovementLogic.isTrusted(t, 3 + DT + cfg.FlagSeconds))
	end

	H.section("監査 新2: サーバーのカクつき（dt が大きい）では引き戻さない")
	do
		-- 4人がそれぞれの向き・速さで歩いている最中にサーバーが 1.1 秒止まる
		local rolled = 0
		for k = 1, 4 do
			local t = MovementLogic.newTracker()
			local speed = WALK * (0.5 + k * 0.125)
			MovementLogic.observe(t, at(0), 0, WALK, false)
			run(t, 0, 0, speed, 2, DT)
			if MovementLogic.observe(t, at(speed * 3.1), 3.1, WALK, false) then
				rolled += 1
			end
			-- そのあとも普通に歩ける
			if run(t, 3.1, speed * 3.1, speed, 2, DT) ~= nil then
				rolled += 1
			end
		end
		eq("1.1s server hitch: nobody rolled back", rolled, 0)
		-- 2秒止まっても、止まった時間分はまるごと認める
		local t = MovementLogic.newTracker()
		MovementLogic.observe(t, at(0), 0, WALK, false)
		run(t, 0, 0, WALK, 2, DT)
		check("2s server hitch not rolled back", not MovementLogic.observe(t, at(WALK * 4), 4, WALK, false))
		check("2s server hitch not over bank (throws ok after big step)", MovementLogic.isTrusted(t, 4 + cfg.BigStepUntrustSeconds))
		-- dt はサーバーの時計: 止まった分を超える瞬間移動は今まで通り引き戻す
		local c = MovementLogic.newTracker()
		MovementLogic.observe(c, at(0), 0, WALK, false)
		run(c, 0, 0, WALK, 2, DT)
		check("hitch + teleport beyond dt*rate still rolled back", MovementLogic.observe(c, at(WALK * 2 + 80), 3.1, WALK, false))
		-- 1フレームごとの観測ではためられる量は増えない
		local f = MovementLogic.newTracker()
		MovementLogic.observe(f, at(0), 0, WALK, false)
		for i = 1, 600 do
			MovementLogic.observe(f, at(0), i * DT, WALK, false)
		end
		check("normal frames: still capped", f.budget <= MovementLogic.capacity(WALK) + 1e-9 and f.rollbackBudget <= 36 + 1e-9)
	end

	H.section("監査 新3: テレポートの猶予中は、テレポート先より元の位置に近い位置を無視")
	do
		-- 0 から 30 stud 先へテレポート。クライアントはまだ元の位置からテレポート先の向きへ歩いている
		local function tp(): MovementLogic.Tracker
			local t = MovementLogic.newTracker()
			MovementLogic.observe(t, at(0), 0, WALK, false)
			MovementLogic.teleport(t, 1, at(30), WALK, at(0))
			return t
		end
		local t = tp()
		local flagged = false
		for i = 1, 36 do -- 0.6 秒分の古い位置（0 → 9.6）
			if MovementLogic.observe(t, at(WALK * i * DT), 1 + i * DT, WALK, false) then
				flagged = true
			end
		end
		check("30 stud teleport: old pos at 0.6s not flagged", not flagged)
		check("old pos ignored (untrusted)", not MovementLogic.isTrusted(t, 1.6))
		eq("base still dest", (MovementLogic.rollbackTarget(t) :: any).x, 30)
		check("then dest arrives ok", not MovementLogic.observe(t, at(30), 1.65, WALK, false))
		check("trusted at dest", MovementLogic.isTrusted(t, 1.65))
		-- 0.6 秒たった時点の古い位置ひとつだけ
		local u = tp()
		check("single old pos at +0.6s not flagged", not MovementLogic.observe(u, at(9.6), 1.6, WALK, false))
		check("single old pos at +1.4s not flagged", not MovementLogic.observe(u, at(14), 2.4, WALK, false))
		-- 猶予が終わっても元の位置の近くに居続けたら、ふつうに弾く
		check("after grace far old pos flagged", MovementLogic.observe(u, at(-10), 1 + cfg.TeleportGrace + 0.01, WALK, false))
		-- テレポート先の向こう側（元の位置より遠い）へ瞬間移動したら、猶予中でも弾く
		local c = tp()
		check("cheat beyond dest flagged in grace", MovementLogic.observe(c, at(100), 1 + DT, WALK, false))
		eq("rolled back to dest", (MovementLogic.rollbackTarget(c) :: any).x, 30)
	end
end
