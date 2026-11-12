--!strict
-- 監査 7a2d3ab の残り2件:
--   (1) 購入の確認中は、どの確認が Owned を書いても差額を払わない（捨てる）。データの読み込み中に捨てられなかったら
--       印を付けて、読み込めたときに精算より先に捨てる（MonetizationLogic.passBonusSteps）
--   (2) 確認の待ちを PassConfirmPollInterval ごとに区切っても、Roblox に聞く回数は増えない

local fs = require("@lune/fs")
local GameConfig = require("../src/shared/GameConfig")
local H = require("./harness")
local MonetizationLogic = require("../src/shared/MonetizationLogic")
local PassChecker = require("../src/shared/PassChecker")
local ProfileLogic = require("../src/shared/ProfileLogic")

return function()
	local check, eq = H.check, H.eq
	local P = {}

	-- MonetizationService.settlePassBonus と同じ流れ（profile = nil は読み込み中）
	local function makeSettler(checker: any)
		local s = { profile = nil :: ProfileLogic.Profile?, mark = false, paid = 0 }
		function s.settle(state: MonetizationLogic.PassState, discard: boolean?)
			local steps, keep = MonetizationLogic.passBonusSteps(
				s.profile ~= nil,
				state,
				checker:isConfirming(P, "double_pass"),
				discard == true or s.mark
			)
			s.mark = keep
			for _, step in steps do
				s.paid += (MonetizationLogic.settlePendingPassBonus(s.profile :: ProfileLogic.Profile, step))
			end
		end
		return s
	end

	local function newChecker(owns: () -> any)
		local log = { calls = 0, waits = 0, waited = 0 }
		local c: any = PassChecker.new({
			passId = function(_key: string): any
				return 666
			end,
			ownsAsync = function(_p: any, _id: number): (boolean, boolean)
				log.calls += 1
				local a = owns()
				if a == "fail" then
					return false, false
				end
				return true, a == true
			end,
			wait = function(s: number)
				log.waits += 1
				log.waited += s
			end,
			isPresent = function(_p: any): boolean
				return true
			end,
			clock = function(): number
				return 0
			end,
		})
		return c, log
	end

	H.section("7a2d3ab (1): passBonusSteps")
	do
		local function same(a: { string }, b: { string }): boolean
			if #a ~= #b then
				return false
			end
			for i, v in a do
				if b[i] ~= v then
					return false
				end
			end
			return true
		end
		local steps, keep = MonetizationLogic.passBonusSteps(true, "Owned", false, false)
		check("not confirming, Owned -> pay (unchanged)", same(steps, { "Owned" }) and keep == false)
		steps, keep = MonetizationLogic.passBonusSteps(true, "NotOwned", false, false)
		check("NotOwned -> discard (unchanged)", same(steps, { "NotOwned" }) and keep == false)
		steps, keep = MonetizationLogic.passBonusSteps(true, "Unknown", false, false)
		check("Unknown -> nothing (unchanged)", same(steps, { "Unknown" }) and keep == false)
		steps, keep = MonetizationLogic.passBonusSteps(true, "Owned", true, false)
		check("confirming, Owned -> discard", same(steps, { "NotOwned" }) and keep == false)
		steps, keep = MonetizationLogic.passBonusSteps(true, "Unknown", true, false)
		check("confirming, Unknown -> nothing", same(steps, { "Unknown" }) and keep == false)
		steps, keep = MonetizationLogic.passBonusSteps(false, "Owned", false, true)
		check("loading -> nothing, mark kept", #steps == 0 and keep == true)
		steps, keep = MonetizationLogic.passBonusSteps(false, "Owned", false, false)
		check("loading, no mark -> nothing", #steps == 0 and keep == false)
		steps, keep = MonetizationLogic.passBonusSteps(true, "Owned", false, true)
		check("loaded with mark -> discard first, then settle", same(steps, { "NotOwned", "Owned" }) and keep == false)
	end

	H.section("7a2d3ab (1): 確認中に refresh が先に Owned を書いても、publish で払わない")
	do
		local answer: any = false
		local c, _log = newChecker(function()
			return answer
		end)
		local s = makeSettler(c)
		s.profile = ProfileLogic.new()
		-- onChecked = publish（今の状態で精算）。discardPending は呼ばないことにして、publish 側の守りだけを見る
		c.deps.onChecked = function(p: any, key: string)
			s.settle(c:state(p, key))
		end
		local paidDuring = -1
		local done = false
		c.deps.confirmAttempts = 1
		c.deps.confirmLateDelays = { 30 }
		c.deps.wait = function(_sec: number)
			if done then
				return
			end
			done = true
			;(s.profile :: ProfileLogic.Profile).pendingPassBonus += 40 -- 確認中に Unknown で受けた差額
			answer = true
			-- refresh が Owned を書く（確認はまだ終わっていない）
			c.cache[P] = c.cache[P] or {}
			c.cache[P]["double_pass"] = true
			s.settle(c:state(P, "double_pass")) -- publish
			paidDuring = s.paid
		end
		check("confirm -> newly owned", c:confirmPurchase(P, "double_pass") == true)
		eq("publish during confirm did not pay", paidDuring, 0)
		eq("nothing paid at end", s.paid, 0)
		eq("pending discarded", (s.profile :: ProfileLogic.Profile).pendingPassBonus, 0)

		-- 確認が終わったあとの差額は今まで通り Owned で払う
		;(s.profile :: ProfileLogic.Profile).pendingPassBonus = 25
		s.settle(c:state(P, "double_pass"))
		eq("after confirm: Owned pays", s.paid, 25)
	end

	H.section("7a2d3ab (1): 読み込み中に買ったら、読み込めたときに精算より先に捨てる")
	do
		-- 前のセッションから持ち越した差額 60。読み込み中に買う → 確認は長く失敗 → refresh の true で Owned → 読み込み完了
		local answer: any = "fail"
		local c = newChecker(function()
			return answer
		end)
		local s = makeSettler(c)
		local loaded = ProfileLogic.new()
		loaded.pendingPassBonus = 60
		c.deps.confirmAttempts = 2
		c.deps.confirmLateDelays = {}
		local newly = c:confirmPurchase(P, "double_pass", function()
			s.settle("Unknown", true) -- discardPending
		end, function()
			s.settle("Unknown", true) -- onStart
		end)
		check("confirm gave up", newly == false)
		check("mark set while loading", s.mark == true)
		answer = true
		eq("later refresh -> Owned", c:refresh(P, "double_pass"), "Owned")
		s.settle(c:state(P, "double_pass")) -- publish（まだ読み込み中）
		check("mark still set", s.mark == true)
		-- 読み込み完了 → DataStatus の publish
		s.profile = loaded
		s.settle(c:state(P, "double_pass"))
		eq("pre-purchase pending not paid", s.paid, 0)
		eq("pending discarded", loaded.pendingPassBonus, 0)
		check("mark cleared", s.mark == false)
		-- そのあとの差額は Owned で払う（印は1回だけ）
		loaded.pendingPassBonus = 10
		s.settle(c:state(P, "double_pass"))
		eq("later pending paid once", s.paid, 10)

		-- 読み込み済みなら印は付かず、その場で捨てる（今まで通り）
		local c2 = newChecker(function()
			return true
		end)
		local s2 = makeSettler(c2)
		s2.profile = ProfileLogic.new()
		;(s2.profile :: ProfileLogic.Profile).pendingPassBonus = 30
		c2:confirmPurchase(P, "double_pass", nil, function()
			s2.settle("Unknown", true)
		end)
		eq("loaded: discarded at start", (s2.profile :: ProfileLogic.Profile).pendingPassBonus, 0)
		check("loaded: no mark", s2.mark == false)

		-- MonetizationService がこの流れを使っている
		local src = fs.readFile("src/server/MonetizationService.luau")
		check("service uses passBonusSteps", string.find(src, "MonetizationLogic.passBonusSteps(", 1, true) ~= nil)
		check("service passes isConfirming", string.find(src, 'checker:isConfirming(player, "double_pass")', 1, true) ~= nil)
		local _, discards = string.gsub(src, 'settlePassBonus%(player, "Unknown", true, true%)', "")
		eq("onStart and discardPending both mark", discards, 2)
		check("marks cleared on leave", string.find(src, "discardMarks[player] = nil", 1, true) ~= nil)
	end

	H.section("7a2d3ab (2): 待ちを区切っても Roblox に聞く回数は増えない")
	do
		-- 既定の設定（5回 + 30・60・120・240 秒）で、区切りあり・なしの聞く回数と待ちの合計が同じ
		local function run(poll: number?)
			local c, log = newChecker(function()
				return false
			end)
			c.deps.confirmPollInterval = poll
			c:confirmPurchase(P, "double_pass")
			return log
		end
		local m = GameConfig.Monetization
		local expectedCalls = m.PassConfirmAttempts + #m.PassConfirmLateDelays
		local plain = run(nil)
		local polled = run(m.PassConfirmPollInterval)
		eq("no poll: asks", plain.calls, expectedCalls)
		eq("poll 1s: asks unchanged", polled.calls, expectedCalls)
		eq("poll 1s: total wait unchanged", polled.waited, plain.waited)
		check("poll 1s: wait really split", polled.waits > plain.waits)

		-- 区切りの間に聞いていない（聞く直前の待ちは、いつも区切りの最後）
		local c, log = newChecker(function()
			return false
		end)
		c.deps.confirmPollInterval = m.PassConfirmPollInterval
		local callsAtWait: { number } = {}
		c.deps.wait = function(s: number)
			log.waited += s
			table.insert(callsAtWait, log.calls)
		end
		c:confirmPurchase(P, "double_pass")
		local maxPerWait = 0
		for i = 2, #callsAtWait do
			maxPerWait = math.max(maxPerWait, callsAtWait[i] - callsAtWait[i - 1])
		end
		check("at most one ask between waits", maxPerWait <= 1)
		eq("asks unchanged", log.calls, expectedCalls)
	end
end
