--!strict
-- 監査 4852d50:
--   【中】所持の確認（PassChecker.refresh）が全部失敗したら、その人×パスの refresh を PassCheckFailCooldown 秒止める。
--         warn はパスごとに PassCheckWarnInterval 秒に1回まで。購入の確認（confirmPurchase）は止めない
--   【低】ShopLogic.canEquip: Game Pass の物は、ショップに出していて（isListed）売っている（isRobuxForSale）ときだけ装備できる

local fs = require("@lune/fs")
local GameConfig = require("../src/shared/GameConfig")
local H = require("./harness")
local MonetizationLogic = require("../src/shared/MonetizationLogic")
local PassChecker = require("../src/shared/PassChecker")
local ProfileLogic = require("../src/shared/ProfileLogic")
local ShopCatalog = require("../src/shared/ShopCatalog")
local ShopLogic = require("../src/shared/ShopLogic")

return function()
	local check, eq = H.check, H.eq
	local mcfg = GameConfig.Monetization

	-- answers: ownsAsync の答えの列（true / false / "fail"。尽きたら "fail"）。
	-- calls はプレイヤー×キーごとにも数える
	local function setup(answers: { any }, over: { [string]: any }?)
		local log = { calls = 0, by = {} :: { [string]: number }, clock = 0, present = true }
		local deps: { [string]: any } = {
			passId = function(_key: string): any
				return 666
			end,
			ownsAsync = function(p: any, _id: number): (boolean, boolean)
				log.calls += 1
				local k = tostring(p.name)
				log.by[k] = (log.by[k] or 0) + 1
				local a = table.remove(answers, 1)
				if a == nil or a == "fail" then
					return false, false
				end
				return true, a == true
			end,
			wait = function(_s: number) end,
			isPresent = function(_p: any): boolean
				return log.present
			end,
			clock = function(): number
				return log.clock
			end,
			attempts = 3,
		}
		for k, v in over or {} do
			deps[k] = v
		end
		return PassChecker.new(deps :: any) :: any, log
	end

	local A = { name = "A" }
	local B = { name = "B" }

	H.section("4852d50 中: 設定")
	do
		eq("PassCheckFailCooldown = 60", mcfg.PassCheckFailCooldown, 60)
		eq("PassCheckWarnInterval = 60", mcfg.PassCheckWarnInterval, 60)
	end

	H.section("4852d50 中: refresh が全部失敗したら約60秒やり直さない")
	do
		local c, log = setup({})
		eq("first refresh -> Unknown", c:refresh(A, "double_pass"), "Unknown")
		eq("3 attempts", log.calls, 3)
		check("cooling down after all failed", c:isCoolingDown(A, "double_pass"))
		log.clock = 10
		c:refresh(A, "double_pass")
		log.clock = 59.9
		c:refresh(A, "double_pass")
		eq("no calls during cooldown (t=10, 59.9)", log.calls, 3)
		log.clock = 60
		check("cooldown over at t=60", not c:isCoolingDown(A, "double_pass"))
		c:refresh(A, "double_pass")
		eq("asks again at t=60 (3 more)", log.calls, 6)
		check("cooling down again", c:isCoolingDown(A, "double_pass"))
		log.clock = 100
		c:refresh(A, "double_pass")
		eq("next cooldown counts from t=60", log.calls, 6)

		-- 既定値（deps.failCooldown なし）は GameConfig を読む
		local c2, l2 = setup({})
		c2:refresh(A, "neon_set")
		l2.clock = mcfg.PassCheckFailCooldown - 0.1
		c2:refresh(A, "neon_set")
		eq("default cooldown from GameConfig", l2.calls, 3)
		l2.clock = mcfg.PassCheckFailCooldown
		c2:refresh(A, "neon_set")
		eq("default cooldown ends", l2.calls, 6)

		-- deps.failCooldown で変えられる
		local c3, l3 = setup({}, { failCooldown = 5 })
		c3:refresh(A, "neon_set")
		l3.clock = 5
		c3:refresh(A, "neon_set")
		eq("failCooldown = 5", l3.calls, 6)
	end

	H.section("4852d50 中: 休みはプレイヤー×パスごと")
	do
		local c, log = setup({})
		c:refresh(A, "double_pass")
		eq("A double_pass: 3 calls", log.calls, 3)
		c:refresh(A, "neon_set")
		eq("A neon_set not blocked", log.calls, 6)
		c:refresh(B, "double_pass")
		eq("B double_pass not blocked", log.by.B, 3)
		check("A double_pass still cooling", c:isCoolingDown(A, "double_pass"))
		check("B other key not cooling", not c:isCoolingDown(B, "neon_set"))
	end

	H.section("4852d50 中: 確認できたら休まない・退出で消える")
	do
		-- 1回失敗して2回目で答え（false）: 休まない（答えが出たのでそもそも Unknown ではない）
		local c, log = setup({ "fail", false })
		eq("fail then false -> NotOwned", c:refresh(A, "double_pass"), "NotOwned")
		check("no cooldown after success", not c:isCoolingDown(A, "double_pass"))
		eq("2 calls", log.calls, 2)

		-- 確認の途中で退出: 休みは付けない。forget で消える
		local c2, l2 = setup({})
		local n = 0
		c2.deps.wait = function(_s: number)
			n += 1
			if n == 1 then
				l2.present = false
			end
		end
		c2:refresh(A, "double_pass")
		check("left during refresh -> no cooldown", not c2:isCoolingDown(A, "double_pass"))
		l2.present = true
		c2.deps.wait = function(_s: number) end
		c2:refresh(A, "double_pass")
		check("cooling after full failure", c2:isCoolingDown(A, "double_pass"))
		c2:forget(A)
		check("forget clears cooldown", not c2:isCoolingDown(A, "double_pass") and c2.failUntil[A] == nil)

		-- 休みが明けてから確認できたら、もう休まない
		local c3, l3 = setup({ "fail", "fail", "fail", true })
		c3:refresh(A, "double_pass")
		l3.clock = 60
		eq("after cooldown -> Owned", c3:refresh(A, "double_pass"), "Owned")
		check("cooldown cleared after success", c3.failUntil[A] == nil or c3.failUntil[A].double_pass == nil)
	end

	H.section("4852d50 中: 購入の確認（confirmPurchase）は休みで止まらない")
	do
		-- 休み中に買った: 確認はすぐ Roblox に聞く（答えは変えない）
		local c, log = setup({ "fail", "fail", "fail", true })
		c:refresh(A, "double_pass")
		check("cooling before purchase", c:isCoolingDown(A, "double_pass"))
		local newly = c:confirmPurchase(A, "double_pass")
		check("confirm during cooldown -> newly owned", newly == true)
		eq("confirm asked Roblox (1 call)", log.calls, 4)
		eq("Owned", c:state(A, "double_pass"), "Owned")

		-- 休み中に買って、確認が最後まで失敗: Unknown のまま。休みは解けていて次の refresh はすぐ聞ける
		local c2, l2 = setup({}, { confirmAttempts = 2, confirmRetryDelay = 1, confirmLateDelays = {} })
		c2:refresh(A, "neon_set")
		eq("refresh failed 3 times", l2.calls, 3)
		l2.clock = 1
		check("confirm all failures -> not owned", c2:confirmPurchase(A, "neon_set") == false)
		eq("confirm asked twice (same as before)", l2.calls, 5)
		eq("still Unknown", c2:state(A, "neon_set"), "Unknown")
		check("purchase cleared cooldown", not c2:isCoolingDown(A, "neon_set"))
		c2:refresh(A, "neon_set")
		eq("refresh right after confirm asks", l2.calls, 8)

		-- 確認中の refresh が全部失敗しても休みを付けない（確認中は今までどおり confirmRefreshInterval で間引く）
		local c3, l3 = setup({}, { confirmAttempts = 2, confirmRetryDelay = 1, confirmLateDelays = {} })
		local during: { boolean } = {}
		c3.deps.wait = function(_s: number)
			if #during == 0 then
				c3:refresh(A, "neon_set")
				table.insert(during, c3:isCoolingDown(A, "neon_set"))
				table.insert(during, c3.failUntil[A] ~= nil and c3.failUntil[A].neon_set ~= nil)
			end
		end
		c3:confirmPurchase(A, "neon_set")
		check("refresh while confirming: not cooling", during[1] == false)
		check("refresh while confirming: no cooldown recorded", during[2] == false)
		check("after confirm: not cooling", not c3:isCoolingDown(A, "neon_set"))
		check("refresh during confirm did ask", l3.calls >= 3)
	end

	H.section("4852d50 中: warn はパスごとに1分1回まで")
	do
		local t = MonetizationLogic.newWarnThrottle()
		local function hit(key: any, now: number): (boolean, number)
			return MonetizationLogic.warnThrottleHit(t, key, now, 60)
		end
		local s1, n1 = hit(111, 0)
		check("first failure warns, nothing skipped", s1 and n1 == 0)
		local shown = 0
		for i = 1, 8 do
			if (hit(111, i)) then
				shown += 1
			end
		end
		eq("8 more within a minute -> no warn", shown, 0)
		check("other pass warns separately", (hit(222, 5)))
		check("59.9s -> still silent", not (hit(111, 59.9)))
		local s2, n2 = hit(111, 60)
		check("at 60s warns again", s2)
		eq("with the count of silenced failures (8 + 1)", n2, 9)
		local s3, n3 = hit(111, 200)
		check("next one after a quiet gap", s3 and n3 == 0)
		-- 1ラウンド・20人・3パス・3回 = 180 回失敗しても、warn は3行
		local t2 = MonetizationLogic.newWarnThrottle()
		local lines = 0
		for _ = 1, 20 do
			for _, id in { 1, 2, 3 } do
				for _ = 1, 3 do
					if (MonetizationLogic.warnThrottleHit(t2, id, 10, 60)) then
						lines += 1
					end
				end
			end
		end
		eq("180 failures in a round -> 3 warns", lines, 3)
	end

	H.section("4852d50 中: MonetizationService のつなぎ方（ソース）")
	do
		local src = fs.readFile("src/server/MonetizationService.luau")
		check("ownsAsync uses warnThrottleHit", string.find(src, "MonetizationLogic.warnThrottleHit(", 1, true) ~= nil)
		check("warn interval from GameConfig", string.find(src, "GameConfig.Monetization.PassCheckWarnInterval", 1, true) ~= nil)
		check("passes failCooldown", string.find(src, "failCooldown = GameConfig.Monetization.PassCheckFailCooldown", 1, true) ~= nil)
		local body = string.match(src, "local function refreshInBackground%(.-\nend\n")
		check("refreshInBackground skips while cooling down", body ~= nil and string.find(body, "isCoolingDown", 1, true) ~= nil)
		-- 購入の確認は今までどおり confirmPurchase（休みを見ない）
		check("purchase still uses confirmPurchase", string.find(src, "checker:confirmPurchase(", 1, true) ~= nil)
		local confirmSrc = string.match(fs.readFile("src/shared/PassChecker.luau"), "function PassChecker%.confirmPurchase%(.-\nend\n")
		check("confirmPurchase does not check cooldown", confirmSrc ~= nil and string.find(confirmSrc, "isCoolingDown", 1, true) == nil)
	end

	H.section("4852d50 低: canEquip は売る前の Game Pass の物を装備させない")
	do
		local NEON = "skin_ball_neonnight"
		local GOLDEN = "skin_ball_golden"
		local neonId = mcfg.NeonSetPassId
		local p = ProfileLogic.new()
		local owned = { neon_set = "Owned", [GOLDEN] = "Owned" }
		local function code(id: string, equip: boolean?, states: any?): string
			local _, c = ShopLogic.canEquip(p, id, equip, if states == nil then owned else states)
			return c
		end

		-- 今の設定（Skin を出さない・granted = false）
		eq("neon Owned, before sale -> not_for_sale", code(NEON, true), "not_for_sale")
		eq("golden Owned, before sale -> not_for_sale", code(GOLDEN, true), "not_for_sale")
		eq("neon Unknown, before sale -> not_for_sale", code(NEON, true, { neon_set = "Unknown" }), "not_for_sale")
		-- はずすのはいつでもできる
		eq("unequip neon before sale -> ok", code(NEON, false), "ok")
		eq("unequip golden before sale -> ok", code(GOLDEN, false), "ok")
		eq("unequip with no states -> ok", code(NEON, false, {}), "ok")

		-- Skin を出しても granted = false なら売っていない
		H.withEffectReady(nil, function()
			check("neon listed when Skin ready", ShopCatalog.isListed(ShopCatalog.get(NEON) :: any))
			eq("listed but not granted -> not_for_sale", code(NEON, true), "not_for_sale")
			eq("golden listed but not granted -> not_for_sale", code(GOLDEN, true), "not_for_sale")
		end)
		-- granted = true でも Skin を出していなければ装備させない
		H.withGranted({ "neon_set", GOLDEN }, function()
			eq("granted but Skin hidden -> not_for_sale", code(NEON, true), "not_for_sale")
			eq("golden granted but Skin hidden -> not_for_sale", code(GOLDEN, true), "not_for_sale")
		end)
		-- 両方そろえば今までどおり所持で決まる
		H.withEffectReady(nil, function()
			H.withGranted({ "neon_set", GOLDEN }, function()
				eq("on sale + Owned -> ok", code(NEON, true), "ok")
				eq("golden on sale + Owned -> ok", code(GOLDEN, true), "ok")
				eq("on sale + Unknown -> checking", code(NEON, true, { neon_set = "Unknown" }), "checking")
				eq("on sale + NotOwned -> not_owned", code(NEON, true, { neon_set = "NotOwned" }), "not_owned")
				-- 売っていても ID が 0（仮）なら売っていない
				local saved = mcfg.NeonSetPassId
				mcfg.NeonSetPassId = 0
				local c0 = code(NEON, true)
				mcfg.NeonSetPassId = saved
				eq("on sale but id 0 -> not_for_sale", c0, "not_for_sale")
			end)
		end)
		check("granted restored", (ShopCatalog.getRobux("neon_set") :: any).granted == false and (ShopCatalog.getRobux(GOLDEN) :: any).granted == false)
		eq("neon id restored", mcfg.NeonSetPassId, neonId)

		-- 無料・ZENII の物の装備は今までどおり（ショップに出していないカテゴリでも、持っていれば装備できる）
		local q = ProfileLogic.new()
		table.insert(q.owned, "skin_ball_melon")
		eq("free landing -> ok", select(2, ShopLogic.canEquip(q, "land_dust", true, {})), "ok")
		eq("owned ZENII skin (Skin hidden) -> ok", select(2, ShopLogic.canEquip(q, "skin_ball_melon", true, {})), "ok")
		eq("not owned ZENII skin -> not_owned", select(2, ShopLogic.canEquip(q, "skin_ball_planet", true, {})), "not_owned")
		H.withEffectReady(nil, function()
			eq("owned ZENII skin (Skin listed) -> ok", select(2, ShopLogic.canEquip(q, "skin_ball_melon", true, {})), "ok")
		end)
	end
end
