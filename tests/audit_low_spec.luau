--!strict
-- 監査【低】5件（新8の残り・B・C・A・D）

local GameConfig = require("../src/shared/GameConfig")
local H = require("./harness")
local MonetizationLogic = require("../src/shared/MonetizationLogic")
local MovementLogic = require("../src/shared/MovementLogic")
local PassChecker = require("../src/shared/PassChecker")
local ProfileLogic = require("../src/shared/ProfileLogic")
local PurchaseLog = require("../src/shared/PurchaseLog")

return function()
	local check, eq = H.check, H.eq
	local mcfg = GameConfig.Monetization
	local cfg = GameConfig.Movement
	local WALK = 16
	local DT = 1 / 60
	local P = {}

	local function at(x: number, z: number?)
		return { x = x, y = 0, z = z or 0 }
	end

	-- answers: ownsAsync の答えの列（true / false / "fail"。尽きたら "fail"）
	local function setup(answers: { any })
		local log = { calls = 0, checked = 0, clock = 0 }
		local checker: any = PassChecker.new({
			passId = function(_key: string): any
				return 666
			end,
			ownsAsync = function(_p: any, _id: number): (boolean, boolean)
				log.calls += 1
				local a = table.remove(answers, 1)
				if a == nil or a == "fail" then
					return false, false
				end
				return true, a == true
			end,
			wait = function(_s: number) end,
			isPresent = function(_p: any): boolean
				return true
			end,
			onChecked = function()
				log.checked += 1
			end,
			clock = function(): number
				return log.clock
			end,
		})
		return checker, log
	end

	H.section("監査 新8の残り: 購入の確認を始めた時点で、買う前の差額を捨てる")
	do
		eq("PassConfirmRefreshInterval", mcfg.PassConfirmRefreshInterval, 30)
		-- 2倍パスが Unknown の間に 1500 の差額が貯まっていた → 買う → 確認がずっと失敗 → あとの refresh で Owned
		local profile = ProfileLogic.new()
		profile.pendingPassBonus = 1500
		local startState: string? = nil
		local starts = 0
		local c, log = setup({})
		local function onStart()
			starts += 1
			startState = c:state(P, "double_pass")
			MonetizationLogic.settlePendingPassBonus(profile, "NotOwned")
		end
		-- 確認中に Unknown のまま報酬を受けた（確認中の分も、Owned にならずに終わった時点で捨てる。ba18b77 監査の依頼 (2)）
		c.deps.wait = function(_s: number)
			if profile.pendingPassBonus == 0 then
				profile.pendingPassBonus = 40
			end
		end
		local discards = 0
		check("confirm all failures -> not owned", c:confirmPurchase(P, "double_pass", function()
			discards += 1
			MonetizationLogic.settlePendingPassBonus(profile, "NotOwned")
		end, onStart) == false)
		eq("onStart called once", starts, 1)
		eq("onStart before Unknown is set (still Unknown here)", startState, "Unknown")
		eq("discard called once at give-up", discards, 1)
		eq("pre-purchase and during-confirm shortfall discarded", profile.pendingPassBonus, 0)
		-- 確認が終わったあと（まだ Unknown）に貯まった分は、あとの Owned で払う（今まで通り）
		profile.pendingPassBonus = 25
		c.deps.ownsAsync = function(): (boolean, boolean)
			return true, true
		end
		eq("later refresh -> Owned", c:refresh(P, "double_pass"), "Owned")
		eq("discard not called again by later refresh", discards, 1)
		local granted = MonetizationLogic.settlePendingPassBonus(profile, c:state(P, "double_pass"))
		eq("only after-confirm shortfall paid (not 1500 / 40)", granted, 25)
		check("calls happened", log.calls > 0)

		-- もう Owned・確認中・仮 ID なら onStart は呼ばない
		local c2 = setup({ true })
		c2:refresh(P, "double_pass")
		local s2 = 0
		c2:confirmPurchase(P, "double_pass", nil, function()
			s2 += 1
		end)
		eq("already Owned: onStart not called", s2, 0)
		local c3 = setup({})
		local s3 = 0
		c3.deps.wait = function(_s: number)
			c3:confirmPurchase(P, "double_pass", nil, function()
				s3 += 1
			end)
		end
		c3:confirmPurchase(P, "double_pass", nil, function()
			s3 += 1
		end)
		eq("second confirm while confirming: onStart not called again", s3, 1)
		-- onStart がエラーでも確認は続く
		local c4 = setup({ true })
		check("onStart error ignored", c4:confirmPurchase(P, "double_pass", nil, function()
			error("boom")
		end) == true and c4:state(P, "double_pass") == "Owned")
	end

	H.section("監査 C: 確認中でも「持っている」は書く。確認中の refresh は30秒に1回まで")
	do
		-- 確認1回目 false → 待つ間に refresh が true → すぐ Owned（次の番で聞かずに「今買えた」で終える）
		local c, log = setup({ false, true })
		local midState: string? = nil
		local checkedAtMid = 0
		c.deps.wait = function(_s: number)
			if midState == nil then
				c:refresh(P, "neon_set")
				midState = c:state(P, "neon_set")
				checkedAtMid = log.checked
			end
		end
		local before = false
		check("confirm -> newly owned", c:confirmPurchase(P, "neon_set", function()
			before = true
		end) == true)
		eq("refresh true written while confirming", midState, "Owned")
		eq("notified when refresh wrote true (start + refresh)", checkedAtMid, 2)
		check("confirm stopped without asking again", log.calls == 2)
		check("beforeOwned still called", before)
		eq("Owned at end", c:state(P, "neon_set"), "Owned")

		-- 確認中の refresh の false は今まで通り書かない（Unknown のまま）
		local cf = setup({ "fail", false })
		local fState: string? = nil
		cf.deps.wait = function(_s: number)
			if fState == nil then
				cf:refresh(P, "neon_set")
				fState = cf:state(P, "neon_set")
			end
		end
		cf:confirmPurchase(P, "neon_set")
		eq("refresh false while confirming not written", fState, "Unknown")

		-- 30秒に1回まで（確認中だけ）
		local cr, lr = setup({})
		local counts: { number } = {}
		cr.deps.attempts = 1
		cr.deps.wait = function(_s: number)
			if #counts > 0 then
				return
			end
			local base = lr.calls
			cr:refresh(P, "neon_set") -- t=0: 聞く
			table.insert(counts, lr.calls - base)
			lr.clock = 10
			cr:refresh(P, "neon_set") -- t=10: 聞かない
			table.insert(counts, lr.calls - base)
			lr.clock = 29.9
			cr:refresh(P, "neon_set") -- t=29.9: 聞かない
			table.insert(counts, lr.calls - base)
			lr.clock = 30
			cr:refresh(P, "neon_set") -- t=30: 聞く
			table.insert(counts, lr.calls - base)
		end
		cr:confirmPurchase(P, "neon_set")
		check("refresh at t=0 asks", counts[1] == 1, tostring(counts[1]))
		check("refresh at t=10 / 29.9 skipped", counts[2] == 1 and counts[3] == 1)
		check("refresh at t=30 asks", counts[4] == 2, tostring(counts[4]))
		-- 確認中でなければ制限なし（今まで通り）
		local cn, ln = setup({})
		cn.deps.attempts = 1
		cn.deps.failCooldown = 0 -- 全部失敗したあとの休み（監査 4852d50）は audit_4852d50_spec で試す
		cn:refresh(P, "neon_set")
		cn:refresh(P, "neon_set")
		eq("no limit when not confirming", ln.calls, 2)
		-- 退出で忘れる
		cr:forget(P)
		check("forget clears refresh times", cr.confirmRefreshAt[P] == nil)
	end

	H.section("監査 B: 引き戻しの上限に起き上がりの上乗せを入れない")
	do
		eq("rollbackCapacity ignores boost (60)", MovementLogic.rollbackCapacity(WALK, 60), 36)
		eq("rollbackCapacity ignores boost (10)", MovementLogic.rollbackCapacity(WALK, 10), MovementLogic.rollbackCapacity(WALK))
		eq("capacity still includes boost", MovementLogic.capacity(WALK, 10), (WALK * cfg.SpeedFactor + 10) * cfg.BankSeconds + cfg.Slack)
		-- 起き上がって1秒その場にとどまり（上乗せ中にためる）、一気に 100 stud 動く → 引き戻す（前は上限 126 で通っていた）
		local t = MovementLogic.newTracker()
		MovementLogic.observe(t, at(0), 0, WALK, false)
		MovementLogic.boost(t, 0, cfg.RagdollRecoverBoost, cfg.RecoverMaxExtraSpeed)
		local n = math.floor(1 / DT + 0.5)
		for i = 1, n do
			MovementLogic.observe(t, at(0), i * DT, WALK, false)
		end
		check("rollbackBudget capped at 36 during boost", t.rollbackBudget <= 36 + 1e-9, tostring(t.rollbackBudget))
		check("banked 100 stud jump during boost rolled back", MovementLogic.observe(t, at(100), (n + 1) * DT, WALK, false))
		-- 惰性で 60 stud/s で動き続けるのは今まで通り通る
		local r = MovementLogic.newTracker()
		MovementLogic.observe(r, at(0), 0, WALK, false)
		MovementLogic.boost(r, 0, cfg.RagdollRecoverBoost, 60)
		local rolled = false
		for i = 1, 60 do
			if MovementLogic.observe(r, at((WALK + 60) * i * DT), i * DT, WALK, false) then
				rolled = true
			end
		end
		check("continuous walk + 60 stud/s momentum not rolled back", not rolled)
	end

	H.section("監査 A: 古い位置の側でも、元の位置から動ける円の外は無視しない")
	do
		local function tp(): MovementLogic.Tracker
			local t = MovementLogic.newTracker()
			MovementLogic.observe(t, at(0), 0, WALK, false)
			MovementLogic.teleport(t, 1, at(30), WALK, at(0))
			return t
		end
		-- 元の位置の向こう側、遠く（-200）: 前は無視されていた → 弾く
		local a = tp()
		check("teleport: far on old side flagged", MovementLogic.observe(a, at(-200), 1 + DT, WALK, false))
		eq("rolled back to dest", (MovementLogic.rollbackTarget(a) :: any).x, 30)
		-- 横（z 方向）に遠く: 元の位置に近くても円の外 → 弾く
		local b = tp()
		check("teleport: far sideways from old pos flagged", MovementLogic.observe(b, at(0, 80), 1 + DT, WALK, false))
		-- 円の中（元の位置から歩ける範囲）は今まで通り無視
		local c = tp()
		check("teleport: near old pos ignored", not MovementLogic.observe(c, at(-10), 1 + DT, WALK, false))
		check("ignored -> untrusted, base kept", not MovementLogic.isTrusted(c, 1 + DT) and (MovementLogic.rollbackTarget(c) :: any).x == 30)
		-- 円は経過時間で広がる: 1秒後なら 18 + 20 = 38 stud 先まで無視
		local reach1 = MovementLogic.capacity(WALK) + MovementLogic.rate(WALK) * 1
		local d = tp()
		check("teleport: within grown circle ignored", not MovementLogic.observe(d, at(-(reach1 - 1)), 2, WALK, false))
		local e = tp()
		check("teleport: outside grown circle flagged", MovementLogic.observe(e, at(-(reach1 + 1)), 2, WALK, false))

		-- 引き戻しの直後: 弾いた位置（48）の側でも遠くは無視しない
		local function rolled(): MovementLogic.Tracker
			local t = MovementLogic.newTracker()
			MovementLogic.observe(t, at(0), 0, WALK, false)
			for i = 1, 180 do
				MovementLogic.observe(t, at(0), i * DT, WALK, false)
			end
			assert(MovementLogic.observe(t, at(48), 3 + DT, WALK, false), "rollback setup")
			return t
		end
		local f = rolled()
		check("rollback: walking on from rejected pos ignored", not MovementLogic.observe(f, at(48 + WALK * 0.2), 3 + DT + 0.2, WALK, false))
		local g = rolled()
		local fu = g.flaggedUntil
		check("rollback: far beyond rejected pos flagged again", MovementLogic.observe(g, at(300), 3 + 2 * DT, WALK, false))
		check("rollback: flaggedUntil extended", g.flaggedUntil > fu)
		eq("rollback: target still 0", (MovementLogic.rollbackTarget(g) :: any).x, 0)
	end

	H.section("監査 D: PurchaseLog のキーが50文字を超えるときは PurchaseId を短いハッシュに")
	do
		local function entry(userId: number, purchaseId: string): PurchaseLog.Entry
			return PurchaseLog.entry(userId, { kind = "pack", purchaseId = purchaseId, key = "pack_s", amount = 1 }, 0)
		end
		local USER = 1234567890
		local guid = "0f8fad5b-d9cb-469f-a165-70867728950e"
		eq("normal key unchanged", PurchaseLog.key(entry(USER, guid)), `u{USER}_{guid}`)
		-- ちょうど50文字はそのまま、51文字はハッシュ
		local prefix = `u{USER}_`
		local id50 = string.rep("a", 50 - #prefix)
		local id51 = id50 .. "b"
		eq("50 chars kept", PurchaseLog.key(entry(USER, id50)), prefix .. id50)
		local k51 = PurchaseLog.key(entry(USER, id51))
		check("51 chars hashed", k51 ~= prefix .. id51 and #k51 <= 50, k51)
		local long = string.rep("x", 80) .. guid
		local k1 = PurchaseLog.key(entry(USER, long))
		check("long key <= 50", #k1 <= PurchaseLog.MaxKeyLength, `{#k1}`)
		eq("same PurchaseId -> same key", PurchaseLog.key(entry(USER, long)), k1)
		check("different PurchaseId -> different key", PurchaseLog.key(entry(USER, long .. "1")) ~= k1)
		check("one-char change -> different key", PurchaseLog.key(entry(USER, "y" .. string.sub(long, 2))) ~= k1)
		check("hashed key keeps user prefix", string.sub(k1, 1, #prefix) == PurchaseLog.userPrefix(USER))
		eq("hashed key format", k1, `u{USER}_h{PurchaseLog.shortHash(long)}`)
		check("hash is 16 hex", string.match(PurchaseLog.shortHash(long), "^%x+$") ~= nil and #PurchaseLog.shortHash(long) == 16)
		check("different user -> different key", PurchaseLog.key(entry(USER + 1, long)) ~= k1)
		-- 大きい userId でも50文字以内
		check("max userId still <= 50", #PurchaseLog.key(entry(2 ^ 53, long)) <= 50)
		-- write もそのキーで書く
		local wrote: string? = nil
		PurchaseLog.write(entry(USER, long), {
			write = function(key: string, _e: PurchaseLog.Entry)
				wrote = key
			end,
			wait = function(_s: number) end,
			log = function(_m: string) end,
		})
		eq("write uses short key", wrote, k1)
		eq("entry keeps full PurchaseId", entry(USER, long).purchaseId, long)
	end
end
