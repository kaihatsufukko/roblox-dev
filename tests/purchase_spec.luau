--!strict
-- 購入の付与（docs/purchase-grant-spec.md §11）
--   ReceiptFlow.process（偽の deps）/ MonetizationLogic.productTable・applyPackPurchase・undoPackPurchase・receiptWaitDecision /
--   ネオンスキンセット（ShopCatalog・ShopLogic の passes 対応・PassChecker）/ 仮 ID（0）のあいだ
-- ID は引数で 111 / 222 … を渡す（GameConfig は 0 のまま）

local GameConfig = require("../src/shared/GameConfig")
local H = require("./harness")
local MonetizationLogic = require("../src/shared/MonetizationLogic")
local PassChecker = require("../src/shared/PassChecker")
local ProfileLogic = require("../src/shared/ProfileLogic")
local PurchaseLog = require("../src/shared/PurchaseLog")
local ReceiptFlow = require("../src/shared/ReceiptFlow")
local RewardLogic = require("../src/shared/RewardLogic")
local ShopCatalog = require("../src/shared/ShopCatalog")
local ShopLogic = require("../src/shared/ShopLogic")
local ThrowConfig = require("../src/shared/ThrowConfig")
local UiFormat = require("../src/shared/UiFormat")

local NOW = 1_800_000_000
local BOOST, PACK_S, PACK_M, PACK_L = 111, 222, 333, 444
local USER = 42

local NEON_IDS = {
	"skin_ball_neonnight",
	"skin_bouncer_neonnight",
	"skin_beach_neonnight",
	"skin_barrel_neonnight",
	"skin_crate_neonnight",
}

local function products(): MonetizationLogic.ProductTable
	return MonetizationLogic.productTable({ boost_30m = BOOST, pack_s = PACK_S, pack_m = PACK_M, pack_l = PACK_L })
end

-- 偽の世界（プレイヤー1人。時計は wait で進むだけ）
type World = {
	player: { name: string },
	present: boolean,
	status: string?,
	profile: ProfileLogic.Profile,
	saveResults: { any }, -- 先頭から順に save の結果（true / false / "error"）。空なら true
	saves: number,
	granted: { { [string]: any } },
	reverted: number,
	time: number,
	waits: number,
	locked: { [number]: boolean },
	lockCalls: number,
	onWait: ((world: World) -> ())?,
	onSave: ((world: World) -> ())?,
	profileError: boolean,
}

local function newWorld(): World
	return {
		player = { name = "p" },
		present = true,
		status = "Loaded",
		profile = ProfileLogic.new(),
		saveResults = {},
		saves = 0,
		granted = {},
		reverted = 0,
		time = 0,
		waits = 0,
		locked = {},
		lockCalls = 0,
		onWait = nil,
		onSave = nil,
		profileError = false,
	}
end

local function depsFor(w: World): ReceiptFlow.Deps
	return {
		findPlayer = function(userId: number): any?
			return if userId == USER and w.present then w.player else nil
		end,
		isPresent = function(_p: any): boolean
			return w.present
		end,
		status = function(_p: any): string?
			return w.status
		end,
		profile = function(_p: any): ProfileLogic.Profile?
			if w.profileError then
				error("profile exploded")
			end
			return if w.status == "Loaded" or w.status == "MemoryOnly" then w.profile else nil
		end,
		canSave = function(_p: any): boolean
			return w.status == "Loaded"
		end,
		save = function(_p: any): boolean
			w.saves += 1
			local hook = w.onSave
			if hook then
				hook(w)
			end
			local r = table.remove(w.saveResults, 1)
			if r == "error" then
				error("UpdateAsync failed")
			elseif r == "yield" then
				coroutine.yield("save")
				return true
			end
			return r ~= false
		end,
		wait = function(seconds: number)
			w.waits += 1
			w.time += seconds
			local hook = w.onWait
			if hook then
				hook(w)
			end
		end,
		clock = function(): number
			return w.time
		end,
		now = function(): number
			return NOW
		end,
		lock = function(userId: number)
			w.lockCalls += 1
			while w.locked[userId] do
				coroutine.yield("lock")
			end
			w.locked[userId] = true
		end,
		unlock = function(userId: number)
			w.locked[userId] = nil
		end,
		products = products(),
		onGranted = function(_p: any, info: ReceiptFlow.GrantInfo)
			table.insert(w.granted, info :: any)
		end,
		onReverted = function()
			w.reverted += 1
		end,
		log = function(_m: string) end,
	}
end

local function receipt(productId: any, purchaseId: any, userId: any?): { [string]: any }
	return { PlayerId = if userId == nil then USER else userId, ProductId = productId, PurchaseId = purchaseId }
end

local function snapshot(p: ProfileLogic.Profile): string
	return `{p.zenii}|{p.boostExpiresAt}|{table.concat(p.purchaseIds, ",")}|{p.roundsPlayed}|{#p.recentRewards}|{p.lastFirstWinDay}|{p.pendingPassBonus}`
end

return function()
	local check, eq = H.check, H.eq

	H.section("purchase: MonetizationLogic.productTable（§10.1）")
	do
		local t = products()
		check("boost entry", t[BOOST] ~= nil and t[BOOST].kind == "boost" and t[BOOST].key == "boost_30m")
		check("pack entries use catalog amounts", t[PACK_S].kind == "pack" and t[PACK_S].zenii == 500 and t[PACK_M].zenii == 1500 and t[PACK_L].zenii == 4000)
		local n = 0
		for _ in t do
			n += 1
		end
		eq("only developer products with a grant handler (4)", n, 4)
		check("placeholder ids not in table", next(MonetizationLogic.productTable({ boost_30m = 0, pack_s = 0, pack_m = 0, pack_l = 0 })) == nil)
		do
			local ct = MonetizationLogic.productTable()
			local M = GameConfig.Monetization
			check("config ids -> boost + 3 packs only (no passes)", ct[M.BoostProductId].key == "boost_30m" and ct[M.PackSmallProductId].key == "pack_s" and ct[M.PackMediumProductId].key == "pack_m" and ct[M.PackLargeProductId].key == "pack_l" and ct[M.DoublePassId] == nil and ct[M.NeonSetPassId] == nil)
		end
		check("same real id twice -> error", not pcall(MonetizationLogic.productTable, { boost_30m = 5, pack_s = 5 }))
		check("neon_set (Game Pass) never in receipt table", (function()
			for _, p in MonetizationLogic.productTable({ boost_30m = 1, pack_s = 2, pack_m = 3, pack_l = 4 }) do
				if p.key == "neon_set" or p.key == "double_pass" then
					return false
				end
			end
			return true
		end)())
		-- 公開時に本物の ID を入れたとき、同じ ID が2つの商品に入っていない（今は全部 0）
		local seen: { [string]: string } = {}
		local dup = ""
		for _, p in ShopCatalog.RobuxProducts do
			local id = p.idOf()
			if MonetizationLogic.isRealId(id) then
				local k = `{p.kind}:{id}`
				if seen[k] then
					dup ..= `{seen[k]}={p.key} `
				end
				seen[k] = p.key
			end
		end
		check("no real id shared by two robux products", dup == "", dup)
	end

	H.section("purchase: receiptAction（パック対応）")
	do
		local p = ProfileLogic.new()
		local t = products()
		local a, _, prod = MonetizationLogic.receiptAction(PACK_M, "X1", p, true, t)
		check("pack -> Apply with product", a == "Apply" and prod ~= nil and (prod :: any).key == "pack_m")
		local b, why = MonetizationLogic.receiptAction(PACK_M, "X1", p, true, MonetizationLogic.productTable({ boost_30m = 0, pack_s = 0, pack_m = 0, pack_l = 0 }))
		check("pack with placeholder ids -> unknown_product", b == "Retry" and why == "unknown_product")
		local c, why2 = MonetizationLogic.receiptAction(0, "X1", p, true, t)
		check("product 0 -> unknown_product", c == "Retry" and why2 == "unknown_product")
		check("old call style (boost id number) still works", (MonetizationLogic.receiptAction(BOOST, "X1", p, true, BOOST)) == "Apply")
	end

	H.section("purchase: receiptWaitDecision（§2.3）")
	do
		eq("Loaded -> go", MonetizationLogic.receiptWaitDecision("Loaded", 0, 360), "go")
		eq("Loading -> wait", MonetizationLogic.receiptWaitDecision("Loading", 10, 360), "wait")
		eq("WaitingLock -> wait", MonetizationLogic.receiptWaitDecision("WaitingLock", 359, 360), "wait")
		eq("nil -> wait", MonetizationLogic.receiptWaitDecision(nil, 0, 360), "wait")
		eq("over max -> give_up", MonetizationLogic.receiptWaitDecision("WaitingLock", 360, 360), "give_up")
		for _, s in { "Failed", "Lost", "Released", "MemoryOnly" } do
			eq(`{s} -> give_up`, MonetizationLogic.receiptWaitDecision(s, 0, 360), "give_up")
		end
		eq("default max from config", GameConfig.Monetization.ReceiptDataWaitMax, 360)
		check("wait max longer than lock wait", GameConfig.Monetization.ReceiptDataWaitMax > GameConfig.Data.LockWaitMax)
	end

	H.section("purchase: applyPackPurchase / undoPackPurchase（§3.3）")
	do
		local p = ProfileLogic.new()
		p.zenii = 100
		local balance, undo = MonetizationLogic.applyPackPurchase(p, "A", 500)
		check("adds exactly amount", balance == 600 and p.zenii == 600)
		check("records purchase id", MonetizationLogic.hasPurchase(p, "A") and undo.added == 500)
		MonetizationLogic.undoPackPurchase(p, undo)
		check("undo restores", p.zenii == 100 and #p.purchaseIds == 0)
		for _, bad in { 0, -5, 1.5, 0 / 0, math.huge } do
			check(`bad amount {bad} -> error`, not pcall(MonetizationLogic.applyPackPurchase, ProfileLogic.new(), "B", bad))
		end
		check("bad amount changes nothing", (function()
			local q = ProfileLogic.new()
			pcall(MonetizationLogic.applyPackPurchase, q, "B", 0)
			return q.zenii == 0 and #q.purchaseIds == 0
		end)())
		-- 取り消しで 0 未満にはしない
		local q = ProfileLogic.new()
		local _, u = MonetizationLogic.applyPackPurchase(q, "C", 500)
		q.zenii = 200 -- 何かで減った（本来は isGranting で ShopPurchase を止める）
		check("undo never below 0 (reports unclean)", MonetizationLogic.undoPackPurchase(q, u) == false and q.zenii == 0)
		-- 上限 PurchaseIdsMax（150）件: 一番古いものが捨てられ、取り消すと先頭に戻る
		local MAX = ProfileLogic.PurchaseIdsMax
		eq("PurchaseIdsMax is 150", MAX, 150)
		local r = ProfileLogic.new()
		for i = 1, MAX do
			table.insert(r.purchaseIds, `id{i}`)
		end
		local _, ur = MonetizationLogic.applyPackPurchase(r, "newest", 1500)
		check("full: oldest dropped, still max", #r.purchaseIds == MAX and r.purchaseIds[1] == "id2" and r.purchaseIds[MAX] == "newest")
		MonetizationLogic.undoPackPurchase(r, ur)
		check("undo puts dropped id back first", #r.purchaseIds == MAX and r.purchaseIds[1] == "id1" and not MonetizationLogic.hasPurchase(r, "newest"))
	end

	H.section("purchase: パックに倍率・プライベート係数をかけない（§3.2）")
	do
		local p = ProfileLogic.new()
		p.boostExpiresAt = NOW + 600 -- ブースト中
		p.roundsPlayed = 7
		p.recentRewards = { 30, 40 }
		p.lastFirstWinDay = 123
		local before = snapshot(p)
		MonetizationLogic.applyPackPurchase(p, "M", 4000)
		eq("pack ignores boost/pass/private: +4000 exactly", p.zenii, 4000)
		check("roundsPlayed / recentRewards / lastFirstWinDay unchanged", p.roundsPlayed == 7 and #p.recentRewards == 2 and p.lastFirstWinDay == 123)
		check("only zenii and purchaseIds changed", before ~= snapshot(p) and p.boostExpiresAt == NOW + 600 and p.pendingPassBonus == 0)
		-- 比較: ラウンド報酬なら倍率がかかる量（ブースト ×1.5）。パックはかからない
		check("reward with boost would differ (sanity)", RewardLogic.applyMultipliers(500, 1, 1.5) ~= 500)
		-- ReceiptFlow 経由でも等倍（ブースト中でも）
		local w = newWorld()
		w.profile.boostExpiresAt = NOW + 600
		local d = ReceiptFlow.process(receipt(PACK_S, "R-mult"), depsFor(w))
		check("flow: boosted player gets exactly 500", d == "Granted" and w.profile.zenii == 500)
	end

	H.section("purchase: ReceiptFlow.process（§2・§11）")
	do
		-- 正しいレシート
		local w = newWorld()
		local deps = depsFor(w)
		local d, why = ReceiptFlow.process(receipt(PACK_M, "P1"), deps)
		check("granted", d == "Granted" and why == nil)
		check("zenii += pack amount", w.profile.zenii == 1500)
		check("purchase id recorded", MonetizationLogic.hasPurchase(w.profile, "P1"))
		eq("saved once", w.saves, 1)
		check("onGranted got pack info", #w.granted == 1 and w.granted[1].kind == "pack" and w.granted[1].zenii == 1500 and w.granted[1].balance == 1500)
		check("lock released", w.locked[USER] == nil)

		-- 同じレシートを2回 → 2回目は何も増えない・保存もしない
		local d2, why2 = ReceiptFlow.process(receipt(PACK_M, "P1"), deps)
		check("duplicate -> Granted without grant", d2 == "Granted" and why2 == "already_granted")
		check("duplicate: zenii unchanged, no save, no notify", w.profile.zenii == 1500 and w.saves == 1 and #w.granted == 1)
	end
	do
		-- 保存に失敗 → 元どおり・NotYet・通知なし。もう一度（成功）→ 1回だけ増える
		local w = newWorld()
		w.profile.zenii = 70
		local before = snapshot(w.profile)
		w.saveResults = { false }
		local deps = depsFor(w)
		local d, why = ReceiptFlow.process(receipt(PACK_L, "S1"), deps)
		check("save failed -> NotYet", d == "NotYet" and why == "save_failed")
		check("save failed -> profile restored", snapshot(w.profile) == before)
		check("save failed -> no onGranted, onReverted called", #w.granted == 0 and w.reverted == 1)
		local d2 = ReceiptFlow.process(receipt(PACK_L, "S1"), deps)
		check("retry after failure -> Granted once", d2 == "Granted" and w.profile.zenii == 4070 and #w.profile.purchaseIds == 1)
		local d3 = ReceiptFlow.process(receipt(PACK_L, "S1"), deps)
		check("third delivery -> no double grant", d3 == "Granted" and w.profile.zenii == 4070)

		-- save がエラーを投げても取り消す
		local w2 = newWorld()
		w2.saveResults = { "error" }
		local e = ReceiptFlow.process(receipt(PACK_S, "E1"), depsFor(w2))
		check("save error -> NotYet and rolled back", e == "NotYet" and w2.profile.zenii == 0 and #w2.profile.purchaseIds == 0 and w2.locked[USER] == nil)

		-- 上限件数のときに保存失敗 → 捨てた番号が先頭に戻る
		local w3 = newWorld()
		for i = 1, ProfileLogic.PurchaseIdsMax do
			table.insert(w3.profile.purchaseIds, `old{i}`)
		end
		w3.saveResults = { false }
		ReceiptFlow.process(receipt(PACK_S, "N1"), depsFor(w3))
		check("full list + save fail -> dropped id restored", #w3.profile.purchaseIds == ProfileLogic.PurchaseIdsMax and w3.profile.purchaseIds[1] == "old1" and w3.profile.zenii == 0)
		w3.saveResults = {}
		ReceiptFlow.process(receipt(PACK_S, "N1"), depsFor(w3))
		check("full list + success -> oldest dropped", #w3.profile.purchaseIds == ProfileLogic.PurchaseIdsMax and w3.profile.purchaseIds[1] == "old2" and w3.profile.zenii == 500)
	end
	do
		-- 保存の失敗をはさんでも、間に足された差額・報酬は残る（足した量だけ引く）
		local w = newWorld()
		w.profile.pendingPassBonus = 40
		w.saveResults = { false }
		w.onSave = function(world)
			MonetizationLogic.settlePendingPassBonus(world.profile, "Owned") -- 保存待ちの間に差額を精算
		end
		ReceiptFlow.process(receipt(PACK_M, "D1"), depsFor(w))
		check("rollback keeps pass bonus settled meanwhile", w.profile.zenii == 40 and w.profile.pendingPassBonus == 0)
	end
	do
		-- おかしなレシート
		local w = newWorld()
		local deps = depsFor(w)
		local before = snapshot(w.profile)
		for _, bad in { { nil, "nil" }, { 5, "number" }, { "", "empty" }, { string.rep("x", 129), "129 chars" } } do
			local d, why = ReceiptFlow.process(receipt(PACK_S, bad[1]), deps)
			check(`purchase id {bad[2]} -> NotYet`, d == "NotYet" and why == "bad_purchase_id")
		end
		check("128 chars ok", (ReceiptFlow.process(receipt(PACK_S, string.rep("y", 128)), deps)) == "Granted")
		w.profile = ProfileLogic.new()
		before = snapshot(w.profile)
		local u1, uw = ReceiptFlow.process(receipt(999, "U1"), deps)
		check("unknown product -> NotYet", u1 == "NotYet" and uw == "unknown_product")
		local u2 = ReceiptFlow.process(receipt(0, "U2"), deps)
		check("product 0 -> NotYet", u2 == "NotYet")
		check("bad receipts change nothing, no save", snapshot(w.profile) == before and w.saves == 1)
		check("non-table receipt -> NotYet", (ReceiptFlow.process(nil :: any, deps)) == "NotYet")
	end
	do
		-- プレイヤーがいない
		local w = newWorld()
		w.present = false
		local d, why = ReceiptFlow.process(receipt(PACK_S, "A1"), depsFor(w))
		check("player absent -> NotYet", d == "NotYet" and why == "no_player" and w.saves == 0)
		local d2 = ReceiptFlow.process(receipt(PACK_S, "A1", "42"), depsFor(newWorld()))
		check("non-number PlayerId -> NotYet", d2 == "NotYet")
	end
	do
		-- Loading から 5 秒後に Loaded → 待ってから Granted
		local w = newWorld()
		w.status = "Loading"
		w.onWait = function(world)
			if world.time >= 5 then
				world.status = "Loaded"
			end
		end
		local d = ReceiptFlow.process(receipt(PACK_S, "L1"), depsFor(w))
		check("waits for load then grants", d == "Granted" and w.waits == 5 and w.profile.zenii == 500)
		check("waited before lock (lock taken once, after load)", w.lockCalls == 1)

		-- WaitingLock のまま上限 → NotYet
		local w2 = newWorld()
		w2.status = "WaitingLock"
		local d2, why2 = ReceiptFlow.process(receipt(PACK_S, "L2"), depsFor(w2))
		check("WaitingLock past max -> NotYet", d2 == "NotYet" and why2 == "not_loaded" and w2.time >= GameConfig.Monetization.ReceiptDataWaitMax)
		check("never locked / saved while waiting", w2.lockCalls == 0 and w2.saves == 0)

		-- 待っている間に退出
		local w3 = newWorld()
		w3.status = "Loading"
		w3.onWait = function(world)
			if world.time >= 3 then
				world.present = false
			end
		end
		local d3, why3 = ReceiptFlow.process(receipt(PACK_S, "L3"), depsFor(w3))
		check("left while waiting -> NotYet", d3 == "NotYet" and why3 == "left" and w3.time == 3)

		-- 使えない状態は待たない
		for _, s in { "Failed", "Lost", "Released", "MemoryOnly" } do
			local wx = newWorld()
			wx.status = s
			local dx = ReceiptFlow.process(receipt(PACK_S, "F1"), depsFor(wx))
			check(`{s} -> NotYet without waiting`, dx == "NotYet" and wx.waits == 0 and wx.profile.zenii == 0)
		end
	end
	do
		-- profile の取得でエラー → NotYet、lock は外れる
		local w = newWorld()
		w.profileError = true
		local d, why = ReceiptFlow.process(receipt(PACK_S, "X1"), depsFor(w))
		check("deps error -> NotYet", d == "NotYet" and why == "error" and w.locked[USER] == nil)
		-- onGranted がエラーでも、保存済みなので Granted
		local w2 = newWorld()
		local deps2 = depsFor(w2)
		deps2.onGranted = function()
			error("UI exploded")
		end
		check("onGranted error still Granted", (ReceiptFlow.process(receipt(PACK_S, "X2"), deps2)) == "Granted" and w2.profile.zenii == 500)
	end
	do
		-- 同じ人のレシート2つ: 1つ目が保存を待っている間、2つ目は lock で待つ。どちらも1回ずつ増える
		local w = newWorld()
		w.saveResults = { "yield", true }
		local deps = depsFor(w)
		local results: { string } = {}
		local a = coroutine.create(function()
			results[1] = (ReceiptFlow.process(receipt(PACK_S, "C1"), deps))
		end)
		local b = coroutine.create(function()
			results[2] = (ReceiptFlow.process(receipt(PACK_M, "C2"), deps))
		end)
		coroutine.resume(a) -- 保存で止まる（lock を持ったまま）
		check("first holds lock while saving (isGranting)", w.locked[USER] == true and w.profile.zenii == 500)
		coroutine.resume(b) -- lock で止まる
		check("second waits for lock (no grant yet)", w.profile.zenii == 500 and results[2] == nil)
		coroutine.resume(a)
		check("first done", results[1] == "Granted" and w.locked[USER] == nil)
		coroutine.resume(b)
		check("second done after first", results[2] == "Granted" and w.profile.zenii == 2000 and #w.profile.purchaseIds == 2)
	end
	do
		-- ブーストも同じ流れ（延長・二重なし・取り消し）。2倍パス所持者でも断らない
		local w = newWorld()
		local deps = depsFor(w)
		local d = ReceiptFlow.process(receipt(BOOST, "B1"), deps)
		check("boost granted 30 min", d == "Granted" and w.profile.boostExpiresAt == NOW + 1800 and w.granted[1].kind == "boost" and w.granted[1].boostExpiresAt == NOW + 1800)
		check("boost duplicate -> no extension", (ReceiptFlow.process(receipt(BOOST, "B1"), deps)) == "Granted" and w.profile.boostExpiresAt == NOW + 1800)
		w.saveResults = { false }
		check("boost save fail -> NotYet + rollback", (ReceiptFlow.process(receipt(BOOST, "B2"), deps)) == "NotYet" and w.profile.boostExpiresAt == NOW + 1800 and #w.profile.purchaseIds == 1)
		check("boost does not touch zenii", w.profile.zenii == 0)
		-- 2倍パスの所持は ReceiptFlow に渡さない（見ない）ので、所持者のブーストも Granted
		check("boost for pass owner still granted", (ReceiptFlow.process(receipt(BOOST, "B3"), deps)) == "Granted")
	end

	H.section("purchase: 購入の記録 PurchaseLog（§12.1。返金で引く処理は作らない）")
	do
		-- パック: 付与の前後の残高と量が GrantInfo に入る（保存を待つ間のラウンド報酬は入らない）
		local w = newWorld()
		w.profile.zenii = 120
		w.onSave = function(world)
			world.profile.zenii += 30 -- 保存を待つ間のラウンド報酬
		end
		local d = ReceiptFlow.process(receipt(PACK_M, "LOG-1"), depsFor(w))
		check("pack granted", d == "Granted" and #w.granted == 1)
		local info = w.granted[1]
		check("pack info: amount/before/after", info.amount == 1500 and info.zeniiBefore == 120 and info.zeniiAfter == 1620)
		check("pack info: boost unchanged", info.boostExpiresBefore == 0 and info.boostExpiresAfter == 0)
		eq("pack info: balance for UI includes reward during save", info.balance, 1650)
		local e = PurchaseLog.entry(USER, info, NOW + 5)
		check(
			"pack entry fields",
			e.userId == USER
				and e.purchaseId == "LOG-1"
				and e.product == "pack_m"
				and e.kind == "pack"
				and e.amount == 1500
				and e.time == NOW + 5
				and e.zeniiBefore == 120
				and e.zeniiAfter == 1620
		)
		eq("key is u{userId}_{PurchaseId}", PurchaseLog.key(e), `u{USER}_LOG-1`)
		eq("user prefix", PurchaseLog.userPrefix(USER), `u{USER}_`)
		-- DataStore に入れられる形（数値と文字列だけ）
		local plain = true
		for k, v in e :: any do
			if type(k) ~= "string" or (type(v) ~= "number" and type(v) ~= "string") then
				plain = false
			end
		end
		check("entry is plain (string keys, number/string values)", plain)

		-- ブースト: 量は秒数、期限の前後、ZENII は変わらない
		local wb = newWorld()
		wb.profile.zenii = 77
		ReceiptFlow.process(receipt(BOOST, "LOG-2"), depsFor(wb))
		local ib = wb.granted[1]
		check(
			"boost info",
			ib ~= nil
				and ib.amount == GameConfig.Monetization.BoostDurationSeconds
				and ib.zeniiBefore == 77
				and ib.zeniiAfter == 77
				and ib.boostExpiresBefore == 0
				and ib.boostExpiresAfter == NOW + GameConfig.Monetization.BoostDurationSeconds
		)
		eq("boost entry product", PurchaseLog.entry(USER, ib, NOW).product, "boost_30m")

		-- 保存に失敗したら記録しない（onGranted が呼ばれない）・付与済みの送り直しも記録しない
		local wf = newWorld()
		wf.saveResults = { false }
		ReceiptFlow.process(receipt(PACK_S, "LOG-3"), depsFor(wf))
		check("save failed -> no grant info (no log)", #wf.granted == 0)
		-- 付与済みの再送（AlreadyGranted）: 渡さない（onGranted は呼ばない）が、記録は書く（監査 新9）
		local resent: { any } = {}
		local dr = depsFor(w)
		dr.onAlreadyGranted = function(_p: any, i: any)
			table.insert(resent, i)
		end
		local zBefore = w.profile.zenii
		local dResend, whyResend = ReceiptFlow.process(receipt(PACK_M, "LOG-1"), dr)
		check("already granted resend -> Granted, no second grant", dResend == "Granted" and whyResend == "already_granted" and #w.granted == 1)
		eq("resend: zenii unchanged", w.profile.zenii, zBefore)
		check("AlreadyGranted -> log info", #resent == 1 and resent[1].purchaseId == "LOG-1" and resent[1].resent == true)
		local er = PurchaseLog.entry(USER, resent[1], NOW + 9)
		check("resend entry fields", er.product == "pack_m" and er.amount == 1500 and er.resent == true and er.zeniiAfter == zBefore)
		eq("resend key same as original", PurchaseLog.key(er), PurchaseLog.key(e))
		-- 再送の記録は、もう記録があれば上書きしない。なければ書く
		check("merge: resend keeps original", PurchaseLog.merge(e, er) == nil)
		check("merge: resend written when missing", PurchaseLog.merge(nil, er) == er)
		check("merge: normal entry always written", PurchaseLog.merge(er, e) == e)
		check("normal entry has no resent flag", e.resent == nil)
		-- onAlreadyGranted が壊れても Granted
		local db = depsFor(w)
		db.onAlreadyGranted = function()
			error("log broke")
		end
		eq("AlreadyGranted log error still Granted", (ReceiptFlow.process(receipt(PACK_M, "LOG-1"), db)), "Granted")
		-- ブーストの再送
		local wr = newWorld()
		ReceiptFlow.process(receipt(BOOST, "LOG-5"), depsFor(wr))
		local rb: { any } = {}
		local dbo = depsFor(wr)
		dbo.onAlreadyGranted = function(_p: any, i: any)
			table.insert(rb, i)
		end
		ReceiptFlow.process(receipt(BOOST, "LOG-5"), dbo)
		check("boost resend logged", #rb == 1 and rb[1].kind == "boost" and rb[1].amount == GameConfig.Monetization.BoostDurationSeconds)

		-- 書き込み: 成功
		local writes: { { key: string, entry: any } } = {}
		local logs: { string } = {}
		local waits = 0
		local function wdeps(results: { any }): PurchaseLog.WriteDeps
			return {
				write = function(key: string, entry: PurchaseLog.Entry)
					local r = table.remove(results, 1)
					if r == "error" then
						error("DataStore 503")
					end
					table.insert(writes, { key = key, entry = entry })
				end,
				wait = function(_s: number)
					waits += 1
				end,
				log = function(m: string)
					table.insert(logs, m)
				end,
			}
		end
		check("write ok", PurchaseLog.write(e, wdeps({})) == true and #writes == 1 and writes[1].key == `u{USER}_LOG-1` and #logs == 0)
		-- 失敗してもエラーを外に出さない。警告を出して 3 回までやり直す
		table.clear(writes)
		check("write error then ok", PurchaseLog.write(e, wdeps({ "error", "error" })) == true and #writes == 1 and waits == 2 and #logs == 2)
		table.clear(logs)
		waits = 0
		local okCall, res = pcall(PurchaseLog.write, e, wdeps({ "error", "error", "error", "error" }))
		check("all fail -> false, no throw", okCall and res == false)
		check("3 attempts, 2 waits, warned", waits == 2 and #logs == 4) -- 3回の失敗＋あきらめ
		-- log 自体がエラーでも止まらない
		local d2 = wdeps({ "error" })
		d2.log = function()
			error("log broke")
		end
		check("broken log still ok", PurchaseLog.write(e, d2) == true)

		-- 記録が書けなくても購入は Granted（MonetizationService は onGranted の中で裏に回す。ここでは onGranted が壊れても Granted）
		local wl = newWorld()
		local dl = depsFor(wl)
		dl.onGranted = function()
			error("PurchaseLog store exploded")
		end
		eq("log failure never blocks purchase", (ReceiptFlow.process(receipt(PACK_S, "LOG-4"), dl)), "Granted")
		eq("zenii still granted", wl.profile.zenii, 500)

		-- 名前: Studio は _studio
		eq("store name", PurchaseLog.storeName(false), "PurchaseLog")
		eq("studio store name", PurchaseLog.storeName(true), "PurchaseLog_studio")
		-- 返金で ZENII を引く処理は無い（記録だけ）
		check("no refund deduction API", (PurchaseLog :: any).refund == nil and (MonetizationLogic :: any).applyRefund == nil)
		eq("profile version still 4", ProfileLogic.Version, 4)
	end

	H.section("neon: ShopCatalog（§4.1・§4.7）")
	do
		local targets: { [string]: number } = {}
		local allOk = true
		for _, id in NEON_IDS do
			local e = ShopCatalog.get(id)
			if not e or e.category ~= "Skin" or e.pass ~= "neon_set" or e.rarity ~= "Limited" or e.targetItemId == nil then
				allOk = false
			else
				targets[e.targetItemId :: string] = (targets[e.targetItemId :: string] or 0) + 1
			end
		end
		check("5 neon skins with pass = neon_set", allOk)
		local cover = true
		for _, item in ThrowConfig.ItemOrder do
			if targets[item] ~= 1 then
				cover = false
			end
		end
		check("one neon skin per ThrowConfig item", cover and #ThrowConfig.ItemOrder == 5)
		-- Game Pass の物 = ネオンの5つ（pass = neon_set）＋単品限定スキン（pass = 自分の id。cosmetic-spec.md §4.3）
		local passCount, limitedCount = 0, 0
		for _, e in ShopCatalog.Entries do
			if e.pass == "neon_set" then
				passCount += 1
				if not string.find(e.id, "neonnight", 1, true) then
					cover = false
				end
			elseif e.pass ~= nil then
				limitedCount += 1
				if e.pass ~= e.id or GameConfig.Monetization.LimitedSkinPassIds[e.id] == nil or string.find(e.id, "neonnight", 1, true) then
					cover = false
				end
			elseif string.find(e.id, "neonnight", 1, true) then
				cover = false -- ZENII 商品・単品限定スキンに neonnight は使わない
			end
		end
		check("only neon set + single limited entries have pass; neonnight reserved", passCount == 5 and limitedCount >= 1 and cover)
		check("ZENII neon ball is a different product", (ShopCatalog.get("skin_ball_neon") :: any).pass == nil and (ShopCatalog.get("skin_ball_neon") :: any).priceCoins == 1200)
		local limitedOk = true
		for skinId in GameConfig.Monetization.LimitedSkinPassIds do
			if table.find(NEON_IDS, skinId) or string.find(skinId, "neonnight", 1, true) then
				limitedOk = false
			end
		end
		check("single limited skins never reuse neon ids", limitedOk)
		eq("Limited rarity label", ShopCatalog.RarityLabel.Limited, "限定")
		check("isFree: neon is not free", not ShopCatalog.isFree(ShopCatalog.get(NEON_IDS[1]) :: any))
		check("isFree: land_dust is free", ShopCatalog.isFree(ShopCatalog.get("land_dust") :: any))
		for _, item in ThrowConfig.ItemOrder do
			local list = ShopCatalog.list("Skin", item)
			-- ゴールデンボール（本物の ID あり）は Ball の最後（ネオンの後ろ）
			local lastIdx = if item == "Ball" then #list - 1 else #list
			check(`list("Skin", {item}) neon last`, list[lastIdx].pass == "neon_set" and (item ~= "Ball" or list[#list].id == "skin_ball_golden"))
		end
	end

	H.section("neon: 0円扱いの修正（§4.4）— passes なし・false では所持にならない")
	do
		-- passes は省略できない引数。省略した呼び出し（直し忘れ）も「持っていない」になることを試すため any で呼ぶ
		local isOwnedLoose: any = ShopLogic.isOwned
		local ownedIdsLoose: any = ShopLogic.ownedIds
		local equippedStateLoose: any = ShopLogic.equippedState
		local p = ProfileLogic.new()
		local allNot = true
		for _, id in NEON_IDS do
			local e = ShopCatalog.get(id) :: any
			if isOwnedLoose(p, e) or ShopLogic.isOwned(p, e, {}) or ShopLogic.isOwned(p, e, { neon_set = false }) then
				allNot = false
			end
		end
		check("isOwned false without pass", allNot)
		local ids = ownedIdsLoose(p)
		local ids2 = ShopLogic.ownedIds(p, { neon_set = false, double_pass = true })
		local leak = false
		for _, id in NEON_IDS do
			if table.find(ids, id) or table.find(ids2, id) then
				leak = true
			end
		end
		check("ownedIds has no neon without pass", not leak)
		check("free items still owned", table.find(ids, "land_dust") ~= nil and table.find(ids, "emote_wave") ~= nil)
		-- 保存データの owned に id が紛れ込んでいても所持にしない（所持は保存しない）
		p.owned = { "skin_ball_neonnight" }
		check("neon id in saved owned is ignored", not isOwnedLoose(p, ShopCatalog.get("skin_ball_neonnight") :: any) and not ShopLogic.isOwned(p, ShopCatalog.get("skin_ball_neonnight") :: any, {}))
		-- equippedState
		p.equippedSkins = { Ball = "skin_ball_neonnight", Crate = "skin_crate_neonnight" }
		local st = equippedStateLoose(p)
		check("equippedState drops neon without pass", st.skins.Ball == nil and st.skins.Crate == nil)
		check("saved equip value kept", p.equippedSkins.Ball == "skin_ball_neonnight")
		-- 持っていて売っている（Skin を出す・granted = true）ときだけ付く（売る前は外す。監査 074b98a【中】）
		H.withGranted({ "neon_set" }, function()
			local st2 = ShopLogic.equippedState(p, { neon_set = true })
			check("equippedState returns neon with pass", st2.skins.Ball == "skin_ball_neonnight" and st2.skins.Crate == "skin_crate_neonnight")
		end)
		check("equippedState drops neon with pass before sale", ShopLogic.equippedState(p, { neon_set = true }).skins.Ball == nil)
		-- profileView
		local view = ShopLogic.profileView(p, "robux", { neon_set = false })
		check("profileView without pass: no neon owned/equipped", not table.find(view.owned, "skin_ball_neonnight") and view.equipped.skins.Ball == nil)
		H.withGranted({ "neon_set" }, function()
			local view2 = ShopLogic.profileView(p, "robux", { neon_set = true })
			check("profileView with pass: 5 neon owned", (function()
				for _, id in NEON_IDS do
					if not table.find(view2.owned, id) then
						return false
					end
				end
				return view2.equipped.skins.Ball == "skin_ball_neonnight"
			end)())
		end)
		-- canPurchase（ZENII）
		local rich = ProfileLogic.new()
		rich.zenii = 1_000_000
		for _, id in NEON_IDS do
			local ok, code = ShopLogic.canPurchase(rich, id)
			check(`canPurchase {id} -> not_found`, not ok and code == "not_found")
		end
		-- nextTarget: ZENII 商品を全部持っていても neon は出ない
		local all = {}
		for _, e in ShopCatalog.Entries do
			if e.pass == nil then
				table.insert(all, e.id)
			end
		end
		check("nextTarget never neon", ShopLogic.nextTarget(all, 0) == nil)
		check("nextTarget still finds ZENII items", (ShopLogic.nextTarget({}, 0) :: any).pass == nil)
		eq("passesFromStates", ShopLogic.passesFromStates({ neon_set = "Owned", double_pass = "Unknown" }).double_pass, false)
	end

	H.section("所持の判定は「渡し忘れたら持っていない」向き（監査 中1）— カタログ全部")
	do
		local isOwnedLoose: any = ShopLogic.isOwned
		local ownedIdsLoose: any = ShopLogic.ownedIds
		local equippedStateLoose: any = ShopLogic.equippedState
		-- 保存データに全商品の id が入っていて、全部を装備しているプロフィール（いちばん漏れやすい形）
		local p = ProfileLogic.new()
		local allPasses: { [string]: boolean } = {}
		local passCount = 0
		for _, e in ShopCatalog.Entries do
			table.insert(p.owned, e.id)
			if e.category == "Skin" and e.targetItemId then
				p.equippedSkins[e.targetItemId] = e.id
			end
			if e.pass ~= nil then
				allPasses[e.pass] = true
				passCount += 1
			end
		end
		check("catalog has Game Pass items", passCount > 0)
		local noPassArgs: { [string]: any } = {
			["{}"] = {},
			["全部 false"] = (function()
				local t = {}
				for k in allPasses do
					t[k] = false
				end
				return t
			end)(),
			["ほかの Game Pass だけ true"] = { double_pass = true, unknown_pass = true },
		}
		for _, e in ShopCatalog.Entries do
			if e.pass ~= nil then
				check(`{e.id}: passes 省略 -> 持っていない`, isOwnedLoose(p, e) == false)
				for label, passes in noPassArgs do
					check(`{e.id}: {label} -> 持っていない`, ShopLogic.isOwned(p, e, passes) == false)
				end
				check(`{e.id}: ownedIds 省略 -> 出ない`, table.find(ownedIdsLoose(p), e.id) == nil)
				check(`{e.id}: passes[{e.pass}] = true -> 持っている`, ShopLogic.isOwned(p, e, { [e.pass] = true }))
				check(`{e.id}: "Owned" 文字列などは true ではない`, not ShopLogic.isOwned(p, e, { [e.pass] = "Owned" :: any }))
			else
				-- Game Pass でない物は passes に関係なく、保存データ（または無料）で決まる
				check(`{e.id}: Game Pass でない物は passes 省略でも所持`, isOwnedLoose(p, e) == true and ShopLogic.isOwned(p, e, {}) == true)
			end
		end
		-- 装備も同じ: passes を渡さないと Game Pass のスキンは返らない
		local st = equippedStateLoose(p)
		for _, id in st.skins do
			check(`equippedState 省略: {id} は Game Pass の物ではない`, (ShopCatalog.get(id) :: any).pass == nil)
		end
		local view = (ShopLogic.profileView :: any)(p, "load")
		check("profileView 省略: owned に Game Pass の物が無い", (function()
			for _, id in view.owned do
				if (ShopCatalog.get(id) :: any).pass ~= nil then
					return false
				end
			end
			return true
		end)())
		check("profileView 省略: passes は空", type(view.passes) ~= "table" or next(view.passes) == nil)
		-- canEquip: passStates を渡さないと Game Pass の物は装備できない（売り始めたあとでも。監査 4852d50 で売る前は not_for_sale）
		H.withGranted({ "neon_set", "skin_ball_golden" }, function()
			for _, e in ShopCatalog.Entries do
				if e.pass ~= nil and e.category ~= "Emote" then
					local ok, code = ShopLogic.canEquip(p, e.id, true)
					check(`canEquip {e.id} 省略 -> not_owned`, not ok and code == "not_owned")
				end
			end
		end)
	end

	H.section("neon: canEquip 3状態（§4.5）")
	-- 売り始めたあと（granted = true）の動き。売る前は not_for_sale（監査 4852d50【低】、audit_4852d50_spec）
	H.withGranted({ "neon_set" }, function()
		local p = ProfileLogic.new()
		local function code(states: any, equip: boolean?): string
			local _, c = ShopLogic.canEquip(p, "skin_bouncer_neonnight", equip, states)
			return c
		end
		eq("Owned -> ok", code({ neon_set = "Owned" }), "ok")
		eq("Unknown -> checking", code({ neon_set = "Unknown" }), "checking")
		eq("NotOwned -> not_owned", code({ neon_set = "NotOwned" }), "not_owned")
		eq("no states -> not_owned", code(nil), "not_owned")
		eq("other pass owned only -> not_owned", code({ double_pass = "Owned" }), "not_owned")
		eq("unequip NotOwned -> ok", code({ neon_set = "NotOwned" }, false), "ok")
		eq("unequip Unknown -> ok", code({ neon_set = "Unknown" }, false), "ok")
		eq("unequip no states -> ok", code(nil, false), "ok")
		-- 5つとも Owned で装備できる
		local allOk = true
		for _, id in NEON_IDS do
			local ok, _, e = ShopLogic.canEquip(p, id, true, { neon_set = "Owned" })
			if not ok or not e then
				allOk = false
			else
				ShopLogic.applyEquip(p, e, true)
			end
		end
		check("all 5 equippable when Owned", allOk)
		-- Unknown の間は返す装備から外すが、保存値は消さない
		local st = ShopLogic.equippedState(p, ShopLogic.passesFromStates({ neon_set = "Unknown" }))
		check("Unknown: equippedState hides neon", next(st.skins) == nil)
		check("Unknown: profile.equippedSkins kept", p.equippedSkins.Ball == "skin_ball_neonnight" and p.equippedSkins.Crate == "skin_crate_neonnight")
		-- 既存の ZENII スキンは今までどおり
		local _, c = ShopLogic.canEquip(p, "skin_ball_melon", true, { neon_set = "Owned" })
		eq("ZENII skin not owned still not_owned", c, "not_owned")
	end)

	H.section("neon: 購入画面・カードの状態（§4.2・§4.8・§6）")
	do
		local neon = ShopCatalog.getRobux("neon_set") :: ShopCatalog.RobuxProduct
		local function ctx(over: { [string]: any }?): ShopLogic.PromptContext
			local c: { [string]: any } = {
				phase = "Waiting",
				dataStatus = "Loaded",
				canSave = true,
				doublePass = "NotOwned",
				canPromptBoost = true,
				ownsPass = false,
				productId = 123,
			}
			for k, v in over or {} do
				c[k] = v
			end
			return c :: any
		end
		-- 今（未決#8: CosmeticService ができるまで granted = false）: 本物の ID でも売らない
		check("neon_set not granted yet (未決#8)", neon.granted == false)
		eq("prompt neon (not granted) -> not_for_sale", ShopLogic.robuxPromptCode("neon_set", ctx()), "not_for_sale")
		eq("prompt neon placeholder -> not_for_sale", ShopLogic.robuxPromptCode("neon_set", ctx({ productId = 0 })), "not_for_sale")
		eq("card neon (not granted, NotOwned) -> Preparing", ShopLogic.passCardState("neon_set", "NotOwned", "Loaded", 123), "Preparing")
		eq("card neon Owned even if not for sale -> Purchased", ShopLogic.passCardState("neon_set", "Owned", "Loaded", 123), "Purchased")
		-- CosmeticService を入れて granted = true にしたときの動き
		neon.granted = true
		local ok, err = pcall(function()
			eq("prompt neon NotOwned -> ok", ShopLogic.robuxPromptCode("neon_set", ctx({ ownsPass = false })), "ok")
			eq("prompt neon Owned -> already_owned", ShopLogic.robuxPromptCode("neon_set", ctx({ ownsPass = true })), "already_owned")
			local unknownCtx = ctx()
			unknownCtx.ownsPass = nil
			eq("prompt neon Unknown -> checking", ShopLogic.robuxPromptCode("neon_set", unknownCtx), "checking")
			eq("prompt neon placeholder still not_for_sale", ShopLogic.robuxPromptCode("neon_set", ctx({ productId = 0 })), "not_for_sale")
			eq("prompt neon in MemoryOnly (Game Pass needs no save) -> ok", ShopLogic.robuxPromptCode("neon_set", ctx({ dataStatus = "MemoryOnly", canSave = false })), "ok")
			eq("card neon Buy", ShopLogic.passCardState("neon_set", "NotOwned", "Loaded", 123), "Buy")
			eq("card neon Checking", ShopLogic.passCardState("neon_set", "Unknown", "Loaded", 123), "Checking")
			eq("card neon Unavailable", ShopLogic.passCardState("neon_set", "NotOwned", "Failed", 123), "Unavailable")
			eq("card neon placeholder Preparing", ShopLogic.passCardState("neon_set", "NotOwned", "Loaded", 0), "Preparing")
			local e = ShopCatalog.get("skin_ball_neonnight") :: any
			eq("item card Limited", ShopLogic.itemCardState(e, {}, nil, 999999, true, false, "NotOwned", 123), "Limited")
			eq("item card Checking", ShopLogic.itemCardState(e, {}, nil, 999999, true, false, "Unknown", 123), "Checking")
			eq("item card attr missing -> Checking", ShopLogic.itemCardState(e, {}, nil, 999999, true, false, nil, 123), "Checking")
		end)
		neon.granted = false
		check("granted=true scenario ran", ok, tostring(err))
		eq("double pass card wrapper unchanged", ShopLogic.doublePassCardState("NotOwned", "Loaded", 123), "Buy")
		eq("passCardState non-pass key -> Preparing", ShopLogic.passCardState("pack_s", "Owned", "Loaded", 123), "Preparing")

		local e = ShopCatalog.get("skin_ball_neonnight") :: any
		local eqState = { skins = { Ball = "skin_ball_neonnight" }, landing = "land_dust", title = "title_rookie" }
		-- 売っている間だけ Equipped/Owned（売る前は持っていても Preparing。監査 f1a32d0）
		H.withEffectReady(nil, function()
			H.withGranted({ "neon_set" }, function()
				eq("item card Owned+equipped -> Equipped", ShopLogic.itemCardState(e, {}, eqState, 0, true, false, "Owned"), "Equipped")
				eq("item card Owned -> Owned", ShopLogic.itemCardState(e, {}, nil, 0, true, false, "Owned"), "Owned")
			end)
		end)
		eq("item card Owned before sale -> Preparing", ShopLogic.itemCardState(e, {}, eqState, 0, true, false, "Owned"), "Preparing")
		eq("item card not for sale -> Preparing", ShopLogic.itemCardState(e, {}, nil, 999999, true, false, "NotOwned", 123), "Preparing")
		eq("item card id in owned list but no pass -> not owned", ShopLogic.itemCardState(e, { "skin_ball_neonnight" }, eqState, 0, true, false, "NotOwned", 123), "Preparing")
		eq("item card data unusable first", ShopLogic.itemCardState(e, {}, nil, 0, false, false, "Owned"), "Unavailable")
		-- 0円の標準品は今までどおり
		eq("paid landing unowned -> Short", ShopLogic.itemCardState(ShopCatalog.get("land_stars") :: any, {}, nil, 0, true, false), "Short")
		eq("free landing still Owned", ShopLogic.itemCardState(ShopCatalog.get("land_dust") :: any, {}, nil, 0, true, false), "Owned")
		eq("free emote still Owned", ShopLogic.itemCardState(ShopCatalog.get("emote_wave") :: any, {}, nil, 0, true, false), "Owned")
	end

	H.section("neon: PassChecker（所持の3状態、§4.2）")
	do
		local function setup(answers: { any }, ids: { [string]: any }?)
			local log = { calls = 0, waits = 0, checked = 0 }
			local present = true
			local checker = PassChecker.new({
				passId = function(key: string): any
					local t = ids or { neon_set = 555, double_pass = 666 }
					return t[key]
				end,
				ownsAsync = function(_p: any, _id: number): (boolean, boolean)
					log.calls += 1
					local a = table.remove(answers, 1)
					if a == "error" then
						error("http 500")
					elseif a == nil or a == "fail" then
						return false, false
					end
					return true, a == true
				end,
				wait = function(_s: number)
					log.waits += 1
				end,
				isPresent = function(_p: any): boolean
					return present
				end,
				onChecked = function()
					log.checked += 1
				end,
			})
			return checker, log, function(v: boolean)
				present = v
			end
		end
		local P = {}
		local c1, l1 = setup({ true })
		eq("before check -> Unknown", c1:state(P, "neon_set"), "Unknown")
		eq("check true -> Owned", c1:refresh(P, "neon_set"), "Owned")
		check("one call, notified", l1.calls == 1 and l1.checked == 1)
		eq("double_pass is separate (still Unknown)", c1:state(P, "double_pass"), "Unknown")

		local c2, l2 = setup({ false })
		eq("check false -> NotOwned", c2:refresh(P, "neon_set"), "NotOwned")
		eq("NotOwned: no recheck", c2:refresh(P, "neon_set"), "NotOwned")
		check("only one call", l2.calls == 1)

		local c3, l3 = setup({ "fail", "error", "fail" })
		eq("3 failures -> Unknown", c3:refresh(P, "neon_set"), "Unknown")
		check("3 attempts, 2 waits between, no notify", l3.calls == 3 and l3.waits == 2 and l3.checked == 0)

		local c4, l4 = setup({ "fail", true })
		eq("fail then true -> Owned", c4:refresh(P, "neon_set"), "Owned")
		check("stopped after success", l4.calls == 2 and l4.waits == 1)

		-- 購入の知らせ: Roblox に聞き直して true なら Owned。遅れて来た false で NotOwned にならない（監査 中2）
		local c5, l5 = setup({ true, false })
		local order = {}
		check("confirmPurchase true -> newly owned", c5:confirmPurchase(P, "neon_set", function()
			table.insert(order, c5:state(P, "neon_set")) -- Owned にする前に呼ばれる
		end) == true)
		eq("purchased -> Owned", c5:state(P, "neon_set"), "Owned")
		check("beforeOwned called while not yet Owned", #order == 1 and order[1] == "Unknown")
		check("asked Roblox once, notified (start + Owned)", l5.calls == 1 and l5.checked == 2)
		c5:checkOnce(P, "neon_set") -- 遅れて来た false
		eq("late false keeps Owned", c5:state(P, "neon_set"), "Owned")
		check("confirm again when Owned -> not new, no call", c5:confirmPurchase(P, "neon_set") == false and l5.calls == 2)

		-- wasPurchased だけでは Owned にしない。購入直後に Roblox が false を返し続けても NotOwned に決めず Unknown のまま（監査 新8）
		local mcfg = GameConfig.Monetization
		local firstN, lateN = mcfg.PassConfirmAttempts, #mcfg.PassConfirmLateDelays
		local allFalse = {}
		for _ = 1, firstN + lateN do
			table.insert(allFalse, false)
		end
		local c5b: any, l5b = setup(allFalse)
		local waited: { number } = {}
		c5b.deps.wait = function(s: number)
			l5b.waits += 1
			table.insert(waited, s)
			-- 聞き直している間に別の確認（refresh）の false が来ても書かない
			c5b:checkOnce(P, "neon_set")
		end
		check("confirm all false -> not owned", c5b:confirmPurchase(P, "neon_set") == false)
		eq("purchase then all false -> still Unknown (not NotOwned)", c5b:state(P, "neon_set"), "Unknown")
		eq("waits: 4 short + late", #waited, firstN - 1 + lateN)
		eq("late delay 1 = 30s", waited[firstN], 30)
		eq("late delay 2 = 60s", waited[firstN + 1], 60)
		check("late delays grow", waited[firstN + lateN - 1] > waited[firstN])
		-- 遅れて true になったら Owned（beforeOwned も通る）
		local slow = {}
		for _ = 1, firstN + 1 do
			table.insert(slow, false)
		end
		table.insert(slow, true)
		local c5g, l5g = setup(slow)
		local before = false
		check("false x6 then true at late recheck -> newly owned", c5g:confirmPurchase(P, "neon_set", function()
			before = true
		end) == true)
		check("late owned -> Owned + beforeOwned", c5g:state(P, "neon_set") == "Owned" and before and l5g.calls == firstN + 2)

		-- 失敗・false のあとで true（反映の遅れ）: 待ってやり直して Owned。その間は Unknown
		local seen: { string } = {}
		local c5c: any
		local c5cl: any
		c5c, c5cl = setup({ "error", false, true })
		c5c.deps.wait = function(_s: number)
			c5cl.waits += 1
			table.insert(seen, c5c:state(P, "neon_set"))
		end
		check("error, false, true -> newly owned", c5c:confirmPurchase(P, "neon_set") == true)
		check("Unknown while retrying", #seen == 2 and seen[1] == "Unknown" and seen[2] == "Unknown")
		check("3 calls, 2 waits", c5cl.calls == 3 and c5cl.waits == 2)

		-- 全部失敗（通信エラー）: Unknown のまま（あとで refresh）
		local c5d = setup({ "fail", "error", "fail", "fail", "fail" })
		check("all failures -> not owned", c5d:confirmPurchase(P, "neon_set") == false)
		eq("all failures -> Unknown", c5d:state(P, "neon_set"), "Unknown")

		-- 前が NotOwned でも、確かめている間は Unknown（Owned と確定するまで使えない）
		local c5e: any
		c5e = setup({ false, "fail", false, true }) -- refresh / 確認1回目 / 割り込みの checkOnce / 確認2回目
		c5e:refresh(P, "neon_set")
		eq("before purchase -> NotOwned", c5e:state(P, "neon_set"), "NotOwned")
		local mid: string? = nil
		c5e.deps.wait = function()
			mid = c5e:state(P, "neon_set")
			-- 確かめている間に別の確認（refresh）が false を返しても書かない
			c5e:checkOnce(P, "neon_set")
		end
		check("NotOwned -> confirm -> Owned", c5e:confirmPurchase(P, "neon_set") == true and c5e:state(P, "neon_set") == "Owned")
		eq("NotOwned -> Unknown while confirming", mid, "Unknown")

		-- 確かめている間に退出: キャッシュしない
		local c5f: any
		local setPresentF: any
		c5f, _, setPresentF = setup({ "fail", true })
		c5f.deps.wait = function()
			setPresentF(false)
			c5f:forget(P)
		end
		check("left while confirming -> not owned", c5f:confirmPurchase(P, "neon_set") == false)
		check("left: nothing cached", c5f:cached(P, "neon_set") == nil)

		-- 仮 ID（0）: 聞かずに NotOwned。購入の知らせでも Owned にしない
		local c6, l6 = setup({ true }, { neon_set = 0 })
		eq("placeholder -> NotOwned", c6:refresh(P, "neon_set"), "NotOwned")
		check("placeholder: never asks Roblox", l6.calls == 0)
		check("placeholder: purchase ignored", c6:confirmPurchase(P, "neon_set") == false and c6:state(P, "neon_set") == "NotOwned" and l6.calls == 0)
		check("no markPurchased (wasPurchased alone never Owned)", (PassChecker :: any).markPurchased == nil)

		-- 退出したら忘れる。退出中の答えはキャッシュしない
		local c7, _, setPresent = setup({ true })
		c7:refresh(P, "neon_set")
		c7:forget(P)
		eq("forget -> Unknown", c7:state(P, "neon_set"), "Unknown")
		setPresent(false)
		eq("absent -> no check", c7:refresh(P, "neon_set"), "Unknown")
	end

	H.section("neon / pack: 保存データは v4 のまま（§9）")
	do
		eq("profile version still 4", ProfileLogic.Version, 4)
		local keys = {}
		for k in ProfileLogic.new() :: any do
			table.insert(keys, k)
		end
		table.sort(keys)
		eq(
			"profile fields unchanged (no neon ownership saved)",
			table.concat(keys, ","),
			-- tutorialDone は遊び方の進み具合（docs/tutorial-spec.md §2.2。版は上げずに足した）。所持品ではない
			"boostExpiresAt,equippedLanding,equippedSkins,equippedTitle,lastFirstWinDay,owned,pendingPassBonus,purchaseIds,recentRewards,roundsPlayed,tutorialDone,version,zenii"
		)
	end

	H.section("purchase: 仮 ID（0）のあいだは準備中（§6）")
	do
		for _, key in { "pack_s", "pack_m", "pack_l", "neon_set" } do
			local p = ShopCatalog.getRobux(key) :: ShopCatalog.RobuxProduct
			check(`{key} id is real`, MonetizationLogic.isRealId(p.idOf()))
			check(`{key} not for sale with id 0`, not ShopLogic.isRobuxForSale(p, 0))
			local code = ShopLogic.robuxPromptCode(key, {
				phase = "Waiting",
				dataStatus = "Loaded",
				canSave = true,
				doublePass = "NotOwned",
				canPromptBoost = true,
				ownsPass = false,
			})
			eq(`{key} prompt with config ids`, code, if key == "neon_set" then "not_for_sale" else "ok")
		end
		check("packs granted = true (sold once real ids are set)", (ShopCatalog.getRobux("pack_s") :: any).granted and (ShopCatalog.getRobux("pack_m") :: any).granted and (ShopCatalog.getRobux("pack_l") :: any).granted)
		eq("neon pass state with id 0 -> NotOwned", MonetizationLogic.passState(nil, 0), "NotOwned")
		eq("neon pass state with config id, unanswered -> Unknown", MonetizationLogic.passState(nil, GameConfig.Monetization.NeonSetPassId), "Unknown")
		eq("neon card (granted = false) -> Preparing", ShopLogic.passCardState("neon_set", "NotOwned", "Loaded"), "Preparing")
		eq("neon skin card (granted = false) -> Preparing", ShopLogic.itemCardState(ShopCatalog.get("skin_crate_neonnight") :: any, {}, nil, 99999, true, false, "NotOwned"), "Preparing")
		local _, c = ShopLogic.canEquip(ProfileLogic.new(), "skin_crate_neonnight", true, { neon_set = MonetizationLogic.passState(nil, 0) })
		-- 売る前（granted = false）は所持の状態に関係なく装備させない（監査 4852d50【低】）
		eq("neon equip with id 0 (granted = false) -> not_for_sale", c, "not_for_sale")
		local _, c2 = ShopLogic.canEquip(ProfileLogic.new(), "skin_crate_neonnight", true, { neon_set = MonetizationLogic.passState(nil, GameConfig.Monetization.NeonSetPassId) })
		eq("neon equip with config id, unanswered (granted = false) -> not_for_sale", c2, "not_for_sale")
		H.withGranted({ "neon_set" }, function()
			local _, c3 = ShopLogic.canEquip(ProfileLogic.new(), "skin_crate_neonnight", true, { neon_set = MonetizationLogic.passState(nil, 0) })
			eq("neon equip with id 0 (granted) -> not_owned", c3, "not_owned")
			local _, c4 = ShopLogic.canEquip(ProfileLogic.new(), "skin_crate_neonnight", true, { neon_set = MonetizationLogic.passState(nil, GameConfig.Monetization.NeonSetPassId) })
			eq("neon equip with config id, unanswered (granted) -> checking", c4, "checking")
		end)
		-- レシート（来ないはず）: 知らない商品
		local w = newWorld()
		local deps = depsFor(w)
		deps.products = MonetizationLogic.productTable()
		local d, why = ReceiptFlow.process(receipt(0, "Z1"), deps)
		check("receipt with config ids -> NotYet unknown_product", d == "NotYet" and why == "unknown_product" and w.profile.zenii == 0)
	end

	H.section("purchase: トーストの文言（§7）")
	do
		eq("pack toast", UiFormat.robuxGrantedText({ kind = "pack", key = "pack_m", zenii = 1500 }, NOW), "ZENIIパック中 を受け取りました！ +1,500 ZENII")
		eq("boost toast", UiFormat.robuxGrantedText({ kind = "boost", key = "boost_30m", boostExpiresAt = NOW + 1800 }, NOW), "30分ZENIIブーストを受け取りました！（残り 30:00）")
		eq("neon toast", UiFormat.robuxGrantedText({ kind = "pass", key = "neon_set" }, NOW), "ネオンスキンセットを購入しました！スキンタブで装備できます")
		eq("passUnknown without boost", UiFormat.passUnknownText(1), "（2倍パスを確認できなかったため今回は倍率なし）")
		check("passUnknown with boost: shown, not 倍率なし", not string.find(UiFormat.passUnknownText(1.5), "倍率なし", 1, true) and string.find(UiFormat.passUnknownText(1.5), "2倍パス", 1, true) ~= nil)
		check("unknown kind -> nil", UiFormat.robuxGrantedText({ kind = "??", key = "x" }, NOW) == nil)
		check("no power wording", not string.find(UiFormat.EquipChecking .. UiFormat.RobuxSlowPass, "強", 1, true))
	end
end
