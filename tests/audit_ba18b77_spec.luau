--!strict
-- 監査 ba18b77 のあとの3件:
--   (1) 投げるたびに見る Game Pass は、装備したスキンの Pass だけ（裏の確認を始めない peekPassState）
--   (2) 購入の確認中に貯まった2倍パスの差額は、あとの refresh で Owned になっても払わない
--   (3) 確認中にほかの確認が Owned を書いたら、待ちを区切って早めに「今買えた」で終える

local fs = require("@lune/fs")
local CosmeticLogic = require("../src/shared/CosmeticLogic")
local GameConfig = require("../src/shared/GameConfig")
local H = require("./harness")
local MonetizationLogic = require("../src/shared/MonetizationLogic")
local PassChecker = require("../src/shared/PassChecker")
local ProfileLogic = require("../src/shared/ProfileLogic")
local ShopCatalog = require("../src/shared/ShopCatalog")
local ShopLogic = require("../src/shared/ShopLogic")
local ThrowConfig = require("../src/shared/ThrowConfig")

return function()
	local check, eq = H.check, H.eq
	local P = {}

	-- owns: ownsAsync の答えを返す関数（true / false / "fail"）
	local function setup(owns: () -> any)
		local log = { calls = 0, checked = 0, waited = 0, waits = 0 }
		local checker: any = PassChecker.new({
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
			onChecked = function()
				log.checked += 1
			end,
			confirmAttempts = 1,
			confirmLateDelays = { 240 },
			clock = function(): number
				return 0
			end,
		})
		return checker, log
	end

	H.section("ba18b77 (1): 投げるときに見る Game Pass は装備したスキンの Pass だけ")
	do
		local function prof(skins: { [string]: any }): ProfileLogic.Profile
			local p = ProfileLogic.new()
			for k, v in skins do
				p.equippedSkins[k] = v
			end
			return p
		end
		eq("no skin -> no pass", CosmeticLogic.passKeyFor(prof({}), "Ball"), nil)
		eq("ZENII skin -> no pass", CosmeticLogic.passKeyFor(prof({ Ball = "skin_ball_melon" }), "Ball"), nil)
		eq("neon skin -> neon_set", CosmeticLogic.passKeyFor(prof({ Ball = "skin_ball_neonnight" }), "Ball"), "neon_set")
		eq("limited skin -> its own key", CosmeticLogic.passKeyFor(prof({ Ball = "skin_ball_golden" }), "Ball"), "skin_ball_golden")
		eq("other item's equip not looked at", CosmeticLogic.passKeyFor(prof({ Ball = "skin_ball_neonnight" }), "Crate"), nil)
		eq("skin of another item under this key -> nil", CosmeticLogic.passKeyFor(prof({ Ball = "skin_crate_neonnight" }), "Ball"), nil)
		eq("unknown id -> nil", CosmeticLogic.passKeyFor(prof({ Ball = "skin_nope" }), "Ball"), nil)
		eq("non-string id -> nil", CosmeticLogic.passKeyFor(prof({ Ball = 123 }), "Ball"), nil)
		eq("nil profile -> nil", CosmeticLogic.passKeyFor(nil, "Ball"), nil)
		eq("non-string itemId -> nil", CosmeticLogic.passKeyFor(prof({ Ball = "skin_ball_neonnight" }), 5), nil)

		-- 装備した Pass だけを見ても、全部の Pass を見たときと同じスキンになる（全スキン × 3状態 × 全部の物）
		local allKeys = { "double_pass", "neon_set" }
		for key in GameConfig.Monetization.LimitedSkinPassIds do
			table.insert(allKeys, key)
		end
		local same, total, detail = true, 0, ""
		for _, e in ShopCatalog.Entries do
			if e.category ~= "Skin" then
				continue
			end
			for _, state in { "Owned", "NotOwned", "Unknown" } do
				local p = ProfileLogic.new()
				p.equippedSkins[e.targetItemId :: string] = e.id
				if e.pass == nil and state == "Owned" then
					table.insert(p.owned, e.id)
				end
				local full: ShopLogic.PassStates = {}
				for _, k in allKeys do
					full[k] = state :: any
				end
				for _, item in ThrowConfig.ItemOrder do
					total += 1
					local only: ShopLogic.PassStates = {}
					local k = CosmeticLogic.passKeyFor(p, item)
					if k then
						only[k] = state :: any
					end
					local a = CosmeticLogic.resolveSkin(p, item, ShopLogic.passesFromStates(full), true)
					local b = CosmeticLogic.resolveSkin(p, item, ShopLogic.passesFromStates(only), true)
					if a ~= b then
						same = false
						detail ..= `{e.id}/{state}/{item} `
					end
				end
			end
		end
		check(`only the equipped pass gives the same skin (total {total})`, same and total > 0, detail)
		-- Unknown は今まで通り元の見た目
		local n = prof({ Ball = "skin_ball_neonnight" })
		eq("neon Unknown -> default look", CosmeticLogic.resolveSkin(n, "Ball", ShopLogic.passesFromStates({ neon_set = "Unknown" }), true), nil)

		-- peekPassState は覚えている結果を読むだけ（refreshInBackground / passStateFor を呼ばない）
		local monSrc = fs.readFile("src/server/MonetizationService.luau")
		local body = string.match(monSrc, "function MonetizationService%.peekPassState%(.-\nend\n")
		check("peekPassState exists", body ~= nil)
		check("peekPassState reads the cache only (no background check)", body ~= nil
			and string.find(body, "stateOf(player, key)", 1, true) ~= nil
			and string.find(body, "refresh", 1, true) == nil
			and string.find(body, "passStateFor", 1, true) == nil
			and string.find(body, "task.", 1, true) == nil)
		-- passStates（ShopEquip 用）は今まで通り Unknown なら裏で確認を始める
		check("passStates unchanged (still uses passStateFor)", string.find(monSrc, "out[key] = MonetizationService.passStateFor(player, key)", 1, true) ~= nil)
	end

	H.section("ba18b77 (2): 確認中に貯まった差額は、確認中の refresh で Owned になっても払わない")
	do
		-- 確認の1回目は false → 待っている間に Unknown のまま報酬（差額 40）→ refresh が Owned を書く
		local profile = ProfileLogic.new()
		local paid = 0
		local answer: any = false
		local c, log = setup(function()
			return answer
		end)
		-- onChecked = MonetizationService の publish（Owned なら精算で払う）
		c.deps.onChecked = function(p: any, key: string)
			log.checked += 1
			paid += (MonetizationLogic.settlePendingPassBonus(profile, c:state(p, key)))
		end
		local discards, discardState = 0, nil :: string?
		local refreshed = false
		c.deps.wait = function(_s: number)
			if refreshed then
				return
			end
			refreshed = true
			profile.pendingPassBonus += 40 -- 確認中に Unknown で受けた報酬の差額
			answer = true
			c:refresh(P, "double_pass")
		end
		local newly = c:confirmPurchase(P, "double_pass", function()
			discards += 1
			discardState = c:state(P, "double_pass")
			MonetizationLogic.settlePendingPassBonus(profile, "NotOwned")
		end)
		check("confirm -> newly owned", newly == true)
		eq("discard called once", discards, 1)
		eq("discard ran before refresh wrote Owned", discardState, "Unknown")
		eq("during-confirm shortfall not paid", paid, 0)
		eq("pending emptied", profile.pendingPassBonus, 0)
		eq("Owned at end", c:state(P, "double_pass"), "Owned")
		eq("no extra ask after refresh's Owned (confirm 1 + refresh 1)", log.calls, 2)

		-- 確認そのものが Owned を書くときも今まで通り捨てる（1回だけ）
		local c2 = setup(function()
			return true
		end)
		local d2 = 0
		check("confirm itself -> Owned", c2:confirmPurchase(P, "double_pass", function()
			d2 += 1
		end) == true)
		eq("discard once when confirm writes Owned", d2, 1)

		-- 確認が Owned にならずに終わる → そのときに捨てる。あとの refresh の Owned では呼ばない
		local a3: any = false
		local c3 = setup(function()
			return a3
		end)
		local d3 = 0
		check("all false -> not owned", c3:confirmPurchase(P, "double_pass", function()
			d3 += 1
		end) == false)
		eq("discard once at give-up", d3, 1)
		a3 = true
		eq("later refresh -> Owned", c3:refresh(P, "double_pass"), "Owned")
		eq("discard not called by later refresh", d3, 1)

		-- 退出したときは呼ばない（forget で消える）
		local c4: any = setup(function()
			return false
		end)
		local d4 = 0
		c4.deps.wait = function(_s: number)
			c4:forget(P)
		end
		c4:confirmPurchase(P, "double_pass", function()
			d4 += 1
		end)
		eq("left while confirming: discard not called", d4, 0)
		check("forget clears discards", c4.discards[P] == nil)

		-- 確認中でない refresh の Owned は今まで通り（discard は無いので何もしない）
		local c5 = setup(function()
			return true
		end)
		eq("plain refresh -> Owned", c5:refresh(P, "double_pass"), "Owned")
	end

	H.section("ba18b77 (3): 確認中にほかの確認が Owned を書いたら、待ちを切り上げる")
	do
		eq("PassConfirmPollInterval = 1", GameConfig.Monetization.PassConfirmPollInterval, 1)
		local monSrc = fs.readFile("src/server/MonetizationService.luau")
		check("MonetizationService passes confirmPollInterval", string.find(monSrc, "confirmPollInterval = GameConfig.Monetization.PassConfirmPollInterval", 1, true) ~= nil)

		-- 240 秒の待ちの3秒目で refresh が Owned を書く → 3秒で「今買えた」
		local answer: any = false
		local c, log = setup(function()
			return answer
		end)
		c.deps.confirmPollInterval = 1
		c.deps.wait = function(s: number)
			log.waits += 1
			log.waited += s
			if log.waited == 3 then
				answer = true
				c:refresh(P, "neon_set")
			end
		end
		check("confirm -> newly owned", c:confirmPurchase(P, "neon_set") == true)
		eq("ended 3s into the 240s wait", log.waited, 3)
		eq("asked twice (confirm 1 + refresh 1)", log.calls, 2)

		-- Owned にならなければ、待つ合計と聞く回数は今まで通り（区切っても同じ）
		local c2, l2 = setup(function()
			return false
		end)
		c2.deps.confirmPollInterval = 1
		check("all false -> not owned", c2:confirmPurchase(P, "neon_set") == false)
		eq("total wait unchanged (240)", l2.waited, 240)
		eq("asks unchanged (2)", l2.calls, 2)
		eq("still Unknown", c2:state(P, "neon_set"), "Unknown")

		-- 区切りが待ちより長いときや nil のときは1回で待つ（今までのテストと同じ）
		local c3, l3 = setup(function()
			return false
		end)
		c3:confirmPurchase(P, "neon_set")
		check("no poll interval -> one 240s wait", l3.waits == 1 and l3.waited == 240)

		-- 区切りが割り切れなくても合計は同じ
		local c4, l4 = setup(function()
			return false
		end)
		c4.deps.confirmPollInterval = 7
		c4:confirmPurchase(P, "neon_set")
		eq("uneven poll interval: total 240", l4.waited, 240)

		-- 待っている間に退出 → すぐ止まる
		local c5: any, l5 = setup(function()
			return false
		end)
		c5.deps.confirmPollInterval = 1
		c5.deps.wait = function(s: number)
			l5.waited += s
			if l5.waited == 2 then
				c5:forget(P)
			end
		end
		check("left -> not owned", c5:confirmPurchase(P, "neon_set") == false)
		eq("left: stopped at 2s", l5.waited, 2)
	end
end
