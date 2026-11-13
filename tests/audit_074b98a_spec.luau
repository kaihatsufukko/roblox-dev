--!strict
-- 監査 074b98a:
--   【中】売る前の Game Pass の物（ネオン・ゴールデン）は、前から装備していても equippedState / resolveSkin で外す
--         （ShopLogic.isPassItemOnSale。保存データは消さない。売り始めれば自動で戻る）
--   【低】所持の確認が全部失敗して休みに入ったら、休み明けに1回だけ確認し直す（PassChecker deps.schedule）
--   【低】MonetizationService のつなぎ方を動きで確かめる（MonetizationLogic.makeOwnsAsync・PassChecker.canStartRefresh）

local CosmeticLogic = require("../src/shared/CosmeticLogic")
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
	local NEON = "skin_ball_neonnight"
	local NEON_CRATE = "skin_crate_neonnight"
	local GOLDEN = "skin_ball_golden"

	-- 売っている状態（Skin を出す・granted = true）で fn を呼ぶ
	local function onSale(fn: () -> ())
		H.withEffectReady(nil, function()
			H.withGranted({ "neon_set", GOLDEN }, fn)
		end)
	end

	H.section("074b98a 中: isPassItemOnSale")
	do
		local neon = ShopCatalog.get(NEON) :: ShopCatalog.ShopEntry
		local golden = ShopCatalog.get(GOLDEN) :: ShopCatalog.ShopEntry
		check("ZENII item -> false", not ShopLogic.isPassItemOnSale(ShopCatalog.get("skin_ball_melon") :: any))
		check("free item -> false", not ShopLogic.isPassItemOnSale(ShopCatalog.get("land_dust") :: any))
		check("neon before sale (config) -> false", not ShopLogic.isPassItemOnSale(neon))
		check("golden before sale (config) -> false", not ShopLogic.isPassItemOnSale(golden))
		H.withEffectReady(nil, function()
			check("listed but not granted -> false", not ShopLogic.isPassItemOnSale(neon))
		end)
		H.withGranted({ "neon_set", GOLDEN }, function()
			check("granted but Skin hidden -> false", not ShopLogic.isPassItemOnSale(neon))
		end)
		onSale(function()
			check("neon on sale -> true", ShopLogic.isPassItemOnSale(neon))
			check("golden on sale -> true", ShopLogic.isPassItemOnSale(golden))
			local saved = mcfg.NeonSetPassId
			mcfg.NeonSetPassId = 0
			local zero = ShopLogic.isPassItemOnSale(neon)
			mcfg.NeonSetPassId = saved
			check("on sale but id 0 -> false", not zero)
		end)
	end

	H.section("074b98a 中: 売る前は持っていて装備していても見た目は付かない（保存は消さない）")
	do
		local p = ProfileLogic.new()
		p.equippedSkins = { Ball = NEON, Crate = NEON_CRATE }
		local q = ProfileLogic.new()
		q.equippedSkins = { Ball = GOLDEN }
		local neonOwned = ShopLogic.passesFromStates({ neon_set = "Owned" })
		local goldenOwned = ShopLogic.passesFromStates({ [GOLDEN] = "Owned" })

		-- 今の設定（Skin を出さない・granted = false）
		eq("resolveSkin neon Owned before sale -> nil", CosmeticLogic.resolveSkin(p, "Ball", neonOwned, true), nil)
		eq("resolveSkin neon crate Owned before sale -> nil", CosmeticLogic.resolveSkin(p, "Crate", neonOwned, true), nil)
		eq("resolveSkin golden Owned before sale -> nil", CosmeticLogic.resolveSkin(q, "Ball", goldenOwned, true), nil)
		local st = ShopLogic.equippedState(p, neonOwned)
		check("equippedState hides neon before sale", next(st.skins) == nil)
		check("profileView.equipped hides neon before sale", next(ShopLogic.profileView(p, "robux", neonOwned).equipped.skins) == nil)
		check("saved equips kept", p.equippedSkins.Ball == NEON and p.equippedSkins.Crate == NEON_CRATE and q.equippedSkins.Ball == GOLDEN)
		-- 片方だけそろっても付かない
		H.withEffectReady(nil, function()
			eq("listed but not granted -> nil", CosmeticLogic.resolveSkin(p, "Ball", neonOwned, true), nil)
		end)
		H.withGranted({ "neon_set", GOLDEN }, function()
			eq("granted but Skin hidden -> nil", CosmeticLogic.resolveSkin(p, "Ball", neonOwned, true), nil)
		end)

		-- 売り始めたら、装備し直さなくても戻る
		onSale(function()
			eq("on sale: neon back", CosmeticLogic.resolveSkin(p, "Ball", neonOwned, true), NEON)
			eq("on sale: neon crate back", CosmeticLogic.resolveSkin(p, "Crate", neonOwned, true), NEON_CRATE)
			eq("on sale: golden back", CosmeticLogic.resolveSkin(q, "Ball", goldenOwned, true), GOLDEN)
			eq("on sale: Unknown -> nil", CosmeticLogic.resolveSkin(p, "Ball", ShopLogic.passesFromStates({ neon_set = "Unknown" }), true), nil)
			eq("on sale: NotOwned -> nil", CosmeticLogic.resolveSkin(p, "Ball", ShopLogic.passesFromStates({ neon_set = "NotOwned" }), true), nil)
		end)
		-- 売るのをやめたら（設定を戻したら）また外れる
		eq("after sale config restored -> nil again", CosmeticLogic.resolveSkin(p, "Ball", neonOwned, true), nil)

		-- ZENII・無料の物は今までどおり（ショップに出していないカテゴリでも、持っていれば付く）
		local z = ProfileLogic.new()
		table.insert(z.owned, "skin_ball_melon")
		z.equippedSkins.Ball = "skin_ball_melon"
		eq("owned ZENII skin before Skin listed -> id", CosmeticLogic.resolveSkin(z, "Ball", {}, true), "skin_ball_melon")
		eq("free landing kept", ShopLogic.equippedState(z, {}).landing, ProfileLogic.DefaultLanding)
	end

	H.section("074b98a 中: canEquip と equippedState が同じ判定（Game Pass の物 × 売る前後 × 3状態）")
	do
		local total, same, detail = 0, true, ""
		for _, sale in { false, true } do
			local function run()
				for _, e in ShopCatalog.Entries do
					if e.pass == nil or e.category ~= "Skin" then
						continue
					end
					for _, state in { "Owned", "NotOwned", "Unknown" } do
						local states = { [e.pass :: string] = state }
						local prof = ProfileLogic.new()
						prof.equippedSkins[e.targetItemId :: string] = e.id
						local canOk = (ShopLogic.canEquip(prof, e.id, true, states :: any))
						local shown = ShopLogic.equippedState(prof, ShopLogic.passesFromStates(states :: any)).skins[e.targetItemId :: string] == e.id
						total += 1
						if canOk ~= shown then
							same = false
							detail ..= `{e.id}/{sale}/{state} `
						end
					end
				end
			end
			if sale then
				onSale(run)
			else
				run()
			end
		end
		check(`canEquip ok == shown in equippedState (total {total})`, same and total == 6 * 3 * 2, detail)
	end

	-- 所持の確認の偽物（answers: true / false / "fail"。尽きたら "fail"）。schedule は予約を jobs に積むだけ
	local function setup(answers: { any }, over: { [string]: any }?)
		local log = { calls = 0, clock = 0, present = true, jobs = {} :: { { seconds: number, fn: () -> () } } }
		local deps: { [string]: any } = {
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
				return log.present
			end,
			clock = function(): number
				return log.clock
			end,
			attempts = 3,
			schedule = function(seconds: number, fn: () -> ())
				table.insert(log.jobs, { seconds = seconds, fn = fn })
			end,
		}
		for k, v in over or {} do
			deps[k] = v
		end
		return PassChecker.new(deps :: any) :: any, log
	end
	-- 積んだ予約を1つ取り出して呼ぶ
	local function runJob(log: any)
		local job = table.remove(log.jobs, 1)
		assert(job, "no job")
		job.fn()
	end
	local A = { name = "A" }

	H.section("074b98a 低: 休み明けに1回だけ確認し直す")
	do
		local c, log = setup({})
		c:refresh(A, "double_pass")
		eq("all failed: 3 calls", log.calls, 3)
		eq("one retry scheduled", #log.jobs, 1)
		eq("scheduled after GameConfig cooldown (60)", log.jobs[1].seconds, mcfg.PassCheckFailCooldown)
		-- 休み中に何度呼ばれても、予約は増えない（refresh は止まる）
		log.clock = 10
		c:refresh(A, "double_pass")
		c:refresh(A, "double_pass")
		eq("no extra schedule during cooldown", #log.jobs, 1)
		eq("no calls during cooldown", log.calls, 3)
		-- 休み明け: 予約が動いて確認し直す。また全部失敗したら、次の休み明けを1つだけ予約
		log.clock = 60
		runJob(log)
		eq("retry asked again (3 more)", log.calls, 6)
		eq("next retry scheduled once", #log.jobs, 1)
		check("cooling again", c:isCoolingDown(A, "double_pass"))

		-- 休み明けに確認できたら、もう予約しない
		local c2, l2 = setup({ "fail", "fail", "fail", true })
		c2:refresh(A, "double_pass")
		l2.clock = 60
		runJob(l2)
		eq("retry -> Owned", c2:state(A, "double_pass"), "Owned")
		eq("no more schedule after success", #l2.jobs, 0)
		eq("4 calls", l2.calls, 4)
	end

	H.section("074b98a 低: 予約が動いても何もしないとき")
	do
		-- 退出（forget）していたら何もしない
		local c, log = setup({})
		c:refresh(A, "double_pass")
		c:forget(A)
		log.clock = 60
		runJob(log)
		eq("forgotten -> no calls", log.calls, 3)
		eq("forgotten -> no new schedule", #log.jobs, 0)

		-- まだいない（isPresent = false）なら何もしない
		local c2, l2 = setup({})
		c2:refresh(A, "neon_set")
		l2.present = false
		l2.clock = 60
		runJob(l2)
		eq("left -> no calls", l2.calls, 3)
		eq("left -> no new schedule", #l2.jobs, 0)

		-- 待っている間に購入の確認で Owned になった
		local c3, l3 = setup({ "fail", "fail", "fail", true }, { confirmAttempts = 1, confirmLateDelays = {} })
		c3:refresh(A, "double_pass")
		check("purchase confirmed", c3:confirmPurchase(A, "double_pass") == true)
		l3.clock = 60
		runJob(l3)
		eq("already Owned -> no calls", l3.calls, 4)
		eq("already Owned -> no new schedule", #l3.jobs, 0)

		-- 時計の差で少し早く呼ばれた: 聞かずに残りの時間で予約し直す
		local c4, l4 = setup({})
		c4:refresh(A, "double_pass")
		l4.clock = 59
		runJob(l4)
		eq("early -> no calls", l4.calls, 3)
		eq("early -> rescheduled once", #l4.jobs, 1)
		eq("rescheduled for the rest (1s)", l4.jobs[1].seconds, 1)
		l4.clock = 60
		runJob(l4)
		eq("then asks", l4.calls, 6)

		-- failCooldown を変えたらその秒数で予約
		local c5, l5 = setup({}, { failCooldown = 5 })
		c5:refresh(A, "double_pass")
		eq("failCooldown = 5 -> scheduled after 5", l5.jobs[1].seconds, 5)

		-- キーごとに1つ
		local c6, l6 = setup({})
		c6:refresh(A, "double_pass")
		c6:refresh(A, "neon_set")
		eq("one schedule per key", #l6.jobs, 2)

		-- schedule が無ければ今までどおり（予約しない）
		local c7, l7 = setup({}, { schedule = false })
		c7.deps.schedule = nil
		c7:refresh(A, "double_pass")
		check("no schedule dep -> still cools down", c7:isCoolingDown(A, "double_pass") and l7.calls == 3)

		-- 確認の途中で退出: 休みも予約も付けない
		local c8, l8 = setup({})
		c8.deps.wait = function(_s: number)
			l8.present = false
		end
		c8:refresh(A, "double_pass")
		eq("left during refresh -> no schedule", #l8.jobs, 0)
	end

	H.section("074b98a 低: canStartRefresh（MonetizationService の refreshInBackground の判定）")
	do
		local c, log = setup({})
		check("Unknown + present -> true", c:canStartRefresh(A, "double_pass"))
		c:refresh(A, "double_pass")
		check("cooling down -> false", not c:canStartRefresh(A, "double_pass"))
		check("other key not blocked", c:canStartRefresh(A, "neon_set"))
		log.clock = 60
		check("after cooldown -> true", c:canStartRefresh(A, "double_pass"))
		log.present = false
		check("left -> false", not c:canStartRefresh(A, "double_pass"))
		log.present = true

		local c2 = setup({ false })
		c2:refresh(A, "double_pass")
		check("NotOwned -> false", not c2:canStartRefresh(A, "double_pass"))
		local c3 = setup({ true })
		c3:refresh(A, "double_pass")
		check("Owned -> false", not c3:canStartRefresh(A, "double_pass"))

		-- 確認中（refresh の途中）は始めない
		local c4, l4 = setup({})
		local during: boolean? = nil
		c4.deps.wait = function(_s: number)
			if during == nil then
				during = c4:canStartRefresh(A, "double_pass")
			end
		end
		c4:refresh(A, "double_pass")
		check("while refreshing -> false", during == false)
		eq("refresh ran fully", l4.calls, 3)

		-- 仮 ID（0）は NotOwned なので始めない
		local c5 = setup({}, {
			passId = function(_k: string): any
				return 0
			end,
		})
		check("placeholder id -> false", not c5:canStartRefresh(A, "double_pass"))
	end

	H.section("074b98a 低: makeOwnsAsync（MonetizationService の ownsAsync。warn はパスごとに1分1回）")
	do
		local now = 0
		local warns: { string } = {}
		local mode: any = "fail"
		local owns = MonetizationLogic.makeOwnsAsync({
			call = function(_player: any, _passId: number): any
				if mode == "fail" then
					error("HTTP 503")
				end
				return mode
			end,
			warn = function(message: string)
				table.insert(warns, message)
			end,
			clock = function(): number
				return now
			end,
		})
		local P = { UserId = 42 }

		mode = true
		local ok1, v1 = owns(P, 111)
		check("success true -> (true, true)", ok1 == true and v1 == true)
		mode = false
		local ok2, v2 = owns(P, 111)
		check("success false -> (true, false)", ok2 == true and v2 == false)
		mode = "yes" :: any
		local ok3, v3 = owns(P, 111)
		check("non-boolean answer -> (true, false)", ok3 == true and v3 == false)
		eq("no warn on success", #warns, 0)

		mode = "fail"
		local ok4, v4 = owns(P, 111)
		check("error -> (false, false)", ok4 == false and v4 == false)
		eq("first failure warns", #warns, 1)
		check("warn has pass id, user id, error", string.find(warns[1], "Game Pass 111", 1, true) ~= nil
			and string.find(warns[1], "42", 1, true) ~= nil
			and string.find(warns[1], "HTTP 503", 1, true) ~= nil)
		check("first warn has no skipped count", string.find(warns[1], "ほか", 1, true) == nil)
		for i = 1, 8 do
			now = i
			owns(P, 111)
		end
		eq("8 more within a minute -> still 1 warn", #warns, 1)
		now = 5
		owns(P, 222)
		eq("other pass warns separately", #warns, 2)
		now = 59.9
		owns(P, 111)
		eq("59.9s -> silent", #warns, 2)
		now = 60
		owns(P, 111)
		eq("60s -> warns again", #warns, 3)
		check("with skipped count (8 + 1 = 9)", string.find(warns[3], "ほか 9 回失敗", 1, true) ~= nil, warns[3])

		-- 既定の間隔は GameConfig（PassCheckWarnInterval = 60）
		local t = 0
		local n = 0
		local owns2 = MonetizationLogic.makeOwnsAsync({
			call = function(): any
				error("x")
			end,
			warn = function(_m: string)
				n += 1
			end,
			clock = function(): number
				return t
			end,
		})
		owns2(P, 1)
		t = mcfg.PassCheckWarnInterval - 0.1
		owns2(P, 1)
		eq("default interval: silent before", n, 1)
		t = mcfg.PassCheckWarnInterval
		owns2(P, 1)
		eq("default interval: warns at PassCheckWarnInterval", n, 2)

		-- PassChecker と組み合わせ: 20回の確認失敗でも warn は1行
		local lines = 0
		local checker = PassChecker.new({
			passId = function(_k: string): any
				return 777
			end,
			ownsAsync = MonetizationLogic.makeOwnsAsync({
				call = function(): any
					error("down")
				end,
				warn = function(_m: string)
					lines += 1
				end,
				clock = function(): number
					return 0
				end,
			}),
			wait = function(_s: number) end,
			isPresent = function(_p: any): boolean
				return true
			end,
			clock = function(): number
				return 0
			end,
			attempts = 3,
		})
		for i = 1, 7 do
			checker:refresh({ name = `p{i}` }, "double_pass")
		end
		eq("7 players x 3 attempts -> 1 warn", lines, 1)
		eq("still Unknown", checker:state({ name = "p1" }, "double_pass"), "Unknown")
	end
end
