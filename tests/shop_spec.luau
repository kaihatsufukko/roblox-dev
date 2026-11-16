--!strict
-- ShopCatalog / ShopLogic / UiFormat / UiAssets（docs/ui-spec.md §1.4・§1.5・§2・§5.3）

local fs = require("@lune/fs")
local GameConfig = require("../src/shared/GameConfig")
local H = require("./harness")
local ProfileLogic = require("../src/shared/ProfileLogic")
local ShopCatalog = require("../src/shared/ShopCatalog")
local ShopLogic = require("../src/shared/ShopLogic")
local ThrowConfig = require("../src/shared/ThrowConfig")
local UiAssets = require("../src/shared/UiAssets")
local UiFormat = require("../src/shared/UiFormat")

return function()
	local check, eq = H.check, H.eq

	H.section("ShopCatalog（価格は economy-and-shop.md の確定値）")
	do
		local expected: { [string]: number } = {
			skin_ball_melon = 150,
			skin_ball_neon = 1200,
			skin_ball_planet = 3000,
			skin_bouncer_candy = 300,
			skin_bouncer_mirror = 1200,
			skin_beach_dot = 300,
			skin_beach_moon = 1200,
			skin_barrel_drum = 300,
			skin_barrel_cake = 1200,
			skin_crate_gift = 300,
			skin_crate_treasure = 1200,
			land_dust = 0,
			land_confetti = 500,
			land_stars = 500,
			land_hearts = 500,
			land_rainbow = 1500,
			land_firework = 1500,
			emote_wave = 0,
			emote_fistpump = 400,
			emote_bow = 400,
			emote_spin = 1000,
			emote_dance = 1000,
			title_rookie = 0,
			title_slugger = 800,
			title_bouncer = 800,
		}
		local count, bad = 0, ""
		for id, price in expected do
			local e = ShopCatalog.get(id)
			if not e or e.priceCoins ~= price then
				bad ..= id .. " "
			end
		end
		for _ in ShopCatalog.Entries do
			count += 1
		end
		check("all prices match spec", bad == "", bad)
		-- ＋単品限定スキン ゴールデンボール skin_ball_golden（docs/cosmetic-spec.md §4.3.1。Game Pass。ZENII の価格は 0）
		eq("entry count (25 ZENII items + 5 neon skins + 1 limited golden ball)", count, 31)
		local sum = 0
		for _, e in ShopCatalog.Entries do
			sum += e.priceCoins
		end
		eq("total ZENII prices 19,250 (economy §7)", sum, 19250)
		local skinsOk = true
		for _, e in ShopCatalog.Entries do
			if e.category == "Skin" and (e.targetItemId == nil or ThrowConfig.getItem(e.targetItemId) == nil) then
				skinsOk = false
			end
		end
		check("skin targets exist in ThrowConfig", skinsOk)
		check("defaults are free catalog items", (ShopCatalog.get(ProfileLogic.DefaultLanding) :: any).priceCoins == 0 and (ShopCatalog.get(ProfileLogic.DefaultTitle) :: any).priceCoins == 0)
		local ids = {}
		local unique = true
		for _, e in ShopCatalog.Entries do
			if ids[e.id] or #e.id > ProfileLogic.ItemIdMaxLength then
				unique = false
			end
			ids[e.id] = true
		end
		check("ids unique and short", unique)
		local ball = ShopCatalog.list("Skin", "Ball")
		-- ゴールデンボールは本物の ID が入ったので、スキンを出す設定ならネオンの後ろに並ぶ
		check("list sorted cheapest first, neon, then golden", #ball == 5 and ball[1].id == "skin_ball_melon" and ball[3].id == "skin_ball_planet" and ball[4].id == "skin_ball_neonnight" and ball[5].id == "skin_ball_golden")
		eq("landing list starts with free dust", ShopCatalog.list("Landing")[1].id, "land_dust")
		check("get non-string", ShopCatalog.get(5) == nil and ShopCatalog.get(nil) == nil)
		eq("5 tabs", #ShopCatalog.Tabs, 5)

		local robux: { [string]: number } = { double_pass = 199, boost_30m = 25, pack_s = 49, pack_m = 129, pack_l = 299, neon_set = 199 }
		local rbad = ""
		for key, price in robux do
			local p = ShopCatalog.getRobux(key)
			if not p or p.priceRobux ~= price then
				rbad ..= key .. " "
			end
		end
		check("robux prices match spec", rbad == "", rbad)
		check("pack amounts", (ShopCatalog.getRobux("pack_s") :: any).zenii == 500 and (ShopCatalog.getRobux("pack_m") :: any).zenii == 1500 and (ShopCatalog.getRobux("pack_l") :: any).zenii == 4000)
		local M = GameConfig.Monetization
		local expectedIds: { [string]: number } = {
			double_pass = 2088548380,
			boost_30m = 3730814861,
			pack_s = 3730814999,
			pack_m = 3730815124,
			pack_l = 3730815174,
			neon_set = 2089460368,
			skin_ball_golden = 2088236381,
		}
		local idBad = ""
		for _, p in ShopCatalog.RobuxProducts do
			if p.idOf() ~= expectedIds[p.key] then
				idBad ..= p.key .. " "
			end
		end
		check("robux product ids match GameConfig", idBad == "", idBad)
		check("GameConfig ids are the real Roblox ids", M.DoublePassId == 2088548380 and M.BoostProductId == 3730814861 and M.PackSmallProductId == 3730814999 and M.PackMediumProductId == 3730815124 and M.PackLargeProductId == 3730815174 and M.NeonSetPassId == 2089460368 and M.LimitedSkinPassIds.skin_ball_golden == 2088236381)
		check("id 0 -> not for sale", not ShopLogic.isRobuxForSale(ShopCatalog.getRobux("double_pass") :: any, 0))
		check("config id + grant -> for sale", ShopLogic.isRobuxForSale(ShopCatalog.getRobux("double_pass") :: any))
		check("real id + grant -> for sale", ShopLogic.isRobuxForSale(ShopCatalog.getRobux("boost_30m") :: any, 123))
		check("no grant handler (neon_set, 未決#8) -> not for sale even with real id", not ShopLogic.isRobuxForSale(ShopCatalog.getRobux("neon_set") :: any, 123))
		check("pack + real id -> for sale", ShopLogic.isRobuxForSale(ShopCatalog.getRobux("pack_s") :: any, 123))
		-- 強さ・有利と読める文言を出さない（ui-spec.md §8.6 #52）
		local wordsOk = true
		for _, p in ShopCatalog.RobuxProducts do
			if string.find(p.description, "強くなる") or string.find(p.description, "有利") then
				wordsOk = false
			end
		end
		check("no power wording", wordsOk)
	end

	H.section("ShopLogic.canPurchase / applyPurchase（サーバーの価格だけを使う）")
	do
		local p = ProfileLogic.new()
		p.zenii = 1000
		local function code(id: any): string
			local _, c = ShopLogic.canPurchase(p, id)
			return c
		end
		eq("ok", code("skin_ball_melon"), "ok")
		eq("insufficient", code("skin_ball_neon"), "insufficient")
		eq("unknown id", code("skin_nope"), "not_found")
		eq("free item not purchasable", code("land_dust"), "not_found")
		eq("number id", code(5), "bad_request")
		eq("table id", code({}), "bad_request")
		eq("empty id", code(""), "bad_request")
		eq("too long id", code(string.rep("a", 65)), "bad_request")
		local ok, _, entry = ShopLogic.canPurchase(p, "skin_ball_melon")
		check("returns catalog entry", ok and entry ~= nil and (entry :: any).priceCoins == 150)
		eq("balance after buy", ShopLogic.applyPurchase(p, entry :: any), 850)
		check("now owned", ShopLogic.isOwned(p, entry :: any, {}) and p.owned[1] == "skin_ball_melon")
		eq("already owned", code("skin_ball_melon"), "already_owned")
		p.zenii = 1200
		eq("exact balance ok", code("skin_ball_neon"), "ok")
		check("free items always owned", ShopLogic.isOwned(ProfileLogic.new(), ShopCatalog.get("emote_wave") :: any, {}))
		local ownedIds = ShopLogic.ownedIds(p, {})
		check("ownedIds include free + bought", table.find(ownedIds, "land_dust") ~= nil and table.find(ownedIds, "title_rookie") ~= nil and table.find(ownedIds, "skin_ball_melon") ~= nil)
		p.owned = { "skin_ball_melon", "removed_item" }
		check("ownedIds skip unknown ids", table.find(ShopLogic.ownedIds(p, {}), "removed_item") == nil)
	end

	H.section("ShopLogic.canEquip / applyEquip / equippedState")
	do
		local p = ProfileLogic.new()
		p.owned = { "skin_ball_melon", "skin_ball_neon", "land_confetti", "title_slugger", "emote_bow" }
		local function code(id: any, equip: any): string
			local _, c = ShopLogic.canEquip(p, id, equip)
			return c
		end
		eq("equip owned skin", code("skin_ball_melon", true), "ok")
		eq("equip default (nil) = true", code("skin_ball_melon", nil), "ok")
		eq("not owned", code("skin_ball_planet", true), "not_owned")
		eq("emote not equippable", code("emote_bow", true), "not_equippable")
		eq("unequip landing refused", code("land_confetti", false), "not_equippable")
		eq("unequip title refused", code("title_slugger", false), "not_equippable")
		eq("unequip skin ok", code("skin_ball_melon", false), "ok")
		eq("bad equip arg", code("skin_ball_melon", "yes"), "bad_request")
		eq("unknown", code("nope", true), "not_found")
		eq("free landing equippable", code("land_dust", true), "ok")

		local function apply(id: string, equip: boolean)
			ShopLogic.applyEquip(p, ShopCatalog.get(id) :: any, equip)
		end
		apply("skin_ball_melon", true)
		eq("skin equipped", p.equippedSkins.Ball, "skin_ball_melon")
		apply("skin_ball_neon", true)
		eq("same item swaps", p.equippedSkins.Ball, "skin_ball_neon")
		apply("skin_ball_melon", false)
		eq("unequip other skin keeps current", p.equippedSkins.Ball, "skin_ball_neon")
		apply("skin_ball_neon", false)
		check("unequip -> original look", p.equippedSkins.Ball == nil)
		apply("land_confetti", true)
		apply("title_slugger", true)
		check("landing/title", p.equippedLanding == "land_confetti" and p.equippedTitle == "title_slugger")

		-- 変わったかどうか（変わっていなければ保存の印を付けない）
		local function changed(id: string, equip: boolean): boolean
			return ShopLogic.applyEquip(p, ShopCatalog.get(id) :: any, equip)
		end
		check("re-equip landing -> unchanged", not changed("land_confetti", true))
		check("re-equip title -> unchanged", not changed("title_slugger", true))
		check("equip skin -> changed", changed("skin_ball_melon", true))
		check("re-equip skin -> unchanged", not changed("skin_ball_melon", true))
		check("unequip other skin -> unchanged", not changed("skin_ball_neon", false))
		check("unequip skin -> changed", changed("skin_ball_melon", false))
		check("unequip again -> unchanged", not changed("skin_ball_melon", false))
		check("switch landing -> changed", changed("land_dust", true) and p.equippedLanding == "land_dust")

		-- 保存データに所持していない／カタログに無い装備があっても、標準に戻して扱う
		local q = ProfileLogic.new()
		q.equippedSkins = { Ball = "skin_ball_planet", Crate = "skin_ball_melon", Barrel = "gone" }
		q.equippedLanding = "land_rainbow"
		q.equippedTitle = "gone"
		q.owned = { "skin_ball_melon" }
		local st = ShopLogic.equippedState(q, {})
		check("unowned skin ignored", st.skins.Ball == nil)
		check("skin on wrong item ignored", st.skins.Crate == nil and st.skins.Barrel == nil)
		check("unowned landing -> default", st.landing == "land_dust")
		check("unknown title -> default", st.title == "title_rookie")
	end

	H.section("ShopLogic フェーズ・データの状態")
	do
		for _, ph in { "Waiting", "Intermission", "Results" } do
			check(`shop open in {ph}`, ShopLogic.isShopPhase(ph))
		end
		check("closed in Countdown", not ShopLogic.isShopPhase("Countdown"))
		check("closed in Playing", not ShopLogic.isShopPhase("Playing"))
		check("nil phase = Waiting", ShopLogic.isShopPhase(nil))
		eq("Loading -> data_loading", ShopLogic.dataCode("Loading"), "data_loading")
		eq("WaitingLock -> data_loading", ShopLogic.dataCode("WaitingLock"), "data_loading")
		eq("nil -> data_loading", ShopLogic.dataCode(nil), "data_loading")
		eq("Failed -> data_failed", ShopLogic.dataCode("Failed"), "data_failed")
		eq("Lost -> data_failed", ShopLogic.dataCode("Lost"), "data_failed")
		check("usable Loaded/MemoryOnly", ShopLogic.isDataUsable("Loaded") and ShopLogic.isDataUsable("MemoryOnly"))
		check("not usable Loading/Failed/nil", not ShopLogic.isDataUsable("Loading") and not ShopLogic.isDataUsable("Failed") and not ShopLogic.isDataUsable(nil))
	end

	H.section("ShopLogic あと約Nラウンド（§2.4.2）")
	do
		local p = ProfileLogic.new()
		eq("new player avg 25", ShopLogic.rewardAverage(p), 25)
		p.roundsPlayed = 4
		p.recentRewards = { 100, 100, 100, 100 }
		eq("under 5 rounds -> 25", ShopLogic.rewardAverage(p), 25)
		p.roundsPlayed = 5
		p.recentRewards = { 30, 40, 50, 60, 70 }
		eq("5+ rounds -> recent avg", ShopLogic.rewardAverage(p), 50)
		p.recentRewards = { 1, 2, 3, 4, 5 }
		eq("low avg floored at 25", ShopLogic.rewardAverage(p), 25)
		eq("350 short / 25 -> 14", ShopLogic.roundsToAfford(350, 25), 14)
		eq("ceil", ShopLogic.roundsToAfford(26, 25), 2)
		eq("nothing short", ShopLogic.roundsToAfford(0, 25), 0)
		eq("bad avg -> 25", ShopLogic.roundsToAfford(50, 0), 2)
		eq("text", ShopLogic.roundsText(350, 25), "あと約14ラウンド")
		eq("text capped", ShopLogic.roundsText(3000, 25), "あと約100ラウンド以上")
		eq("text exactly 100", ShopLogic.roundsText(2500, 25), "あと約100ラウンド")

		local view = ShopLogic.profileView(p, "load", { double_pass = true })
		check("view shape", view.reason == "load" and view.passes.double_pass == true and view.equipped.landing == "land_dust" and view.rewardAverage == 25)
		eq("next target cheapest unowned", (ShopLogic.nextTarget({}, 0) :: any).id, "skin_ball_melon")
		eq("next target skips owned", (ShopLogic.nextTarget({ "skin_ball_melon" }, 0) :: any).priceCoins, 300)
	end

	H.section("ShopLogic.robuxPromptCode（§5.3 ShopPromptRobux）")
	do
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
		eq("boost ok", ShopLogic.robuxPromptCode("boost_30m", ctx()), "ok")
		eq("pass ok", ShopLogic.robuxPromptCode("double_pass", ctx()), "ok")
		eq("unknown key", ShopLogic.robuxPromptCode("free_robux", ctx()), "bad_request")
		eq("non-string key", ShopLogic.robuxPromptCode(7, ctx()), "bad_request")
		eq("playing", ShopLogic.robuxPromptCode("boost_30m", ctx({ phase = "Playing" })), "phase")
		eq("countdown", ShopLogic.robuxPromptCode("boost_30m", ctx({ phase = "Countdown" })), "phase")
		eq("loading", ShopLogic.robuxPromptCode("boost_30m", ctx({ dataStatus = "Loading" })), "data_loading")
		eq("failed", ShopLogic.robuxPromptCode("double_pass", ctx({ dataStatus = "Failed" })), "data_failed")
		eq("placeholder id", ShopLogic.robuxPromptCode("boost_30m", ctx({ productId = 0 })), "not_for_sale")
		local cfgCtx = ctx()
		cfgCtx.productId = nil -- GameConfig の値（本物の ID）を使う
		eq("config real id", ShopLogic.robuxPromptCode("boost_30m", cfgCtx), "ok")
		eq("pack with real id -> ok", ShopLogic.robuxPromptCode("pack_s", ctx()), "ok")
		eq("pack when cannot save", ShopLogic.robuxPromptCode("pack_s", ctx({ dataStatus = "MemoryOnly", canSave = false })), "not_for_sale")
		eq("pass owned", ShopLogic.robuxPromptCode("double_pass", ctx({ doublePass = "Owned" })), "already_owned")
		eq("pass unknown", ShopLogic.robuxPromptCode("double_pass", ctx({ doublePass = "Unknown" })), "checking")
		eq("boost for pass owner", ShopLogic.robuxPromptCode("boost_30m", ctx({ doublePass = "Owned", canPromptBoost = false })), "has_double_pass")
		eq("boost while pass unknown", ShopLogic.robuxPromptCode("boost_30m", ctx({ doublePass = "Unknown", canPromptBoost = false })), "checking")
		eq("boost when cannot save", ShopLogic.robuxPromptCode("boost_30m", ctx({ dataStatus = "MemoryOnly", canSave = false, canPromptBoost = false })), "not_for_sale")
	end

	H.section("ShopLogic カードの表示状態（2倍パス・ブースト・ZENII 商品）")
	do
		local REAL = 123
		eq("pass owned", ShopLogic.doublePassCardState("Owned", "Loaded", REAL), "Purchased")
		eq("pass placeholder", ShopLogic.doublePassCardState("NotOwned", "Loaded", 0), "Preparing")
		eq("pass config id", ShopLogic.doublePassCardState("NotOwned", "Loaded"), "Buy")
		eq("pass data failed", ShopLogic.doublePassCardState("NotOwned", "Failed", REAL), "Unavailable")
		eq("pass unknown -> checking", ShopLogic.doublePassCardState("Unknown", "Loaded", REAL), "Checking")
		eq("pass attr missing -> checking", ShopLogic.doublePassCardState(nil, "Loaded", REAL), "Checking")
		eq("pass buy", ShopLogic.doublePassCardState("NotOwned", "Loaded", REAL), "Buy")

		eq("boost hidden for pass owner", ShopLogic.boostCardState("Owned", false, "Loaded", 0, REAL), "Hidden")
		eq("boost hidden for pass owner even mid-boost", ShopLogic.boostCardState("Owned", false, "Loaded", 600, REAL), "Hidden")
		eq("boost unknown -> checking", ShopLogic.boostCardState("Unknown", false, "Loaded", 0, REAL), "Checking")
		eq("boost unknown even if CanBuyBoost stale", ShopLogic.boostCardState("Unknown", true, "Loaded", 0, REAL), "Checking")
		eq("boost attr missing -> checking", ShopLogic.boostCardState(nil, nil, "Loaded", 0, REAL), "Checking")
		eq("boost buy", ShopLogic.boostCardState("NotOwned", true, "Loaded", 0, REAL), "Buy")
		eq("boost extend", ShopLogic.boostCardState("NotOwned", true, "Loaded", 300, REAL), "Extend")
		eq("boost placeholder", ShopLogic.boostCardState("NotOwned", true, "Loaded", 0, 0), "Preparing")
		eq("boost config id", ShopLogic.boostCardState("NotOwned", true, "Loaded", 0), "Buy")
		eq("boost loading", ShopLogic.boostCardState("NotOwned", false, "Loading", 0, REAL), "Unavailable")
		eq("boost memory only", ShopLogic.boostCardState("NotOwned", false, "MemoryOnly", 0, REAL), "Unavailable")
		eq("boost NotOwned but CanBuyBoost not yet", ShopLogic.boostCardState("NotOwned", false, "Loaded", 0, REAL), "Checking")

		local melon = ShopCatalog.get("skin_ball_melon") :: any
		local eqState = { skins = { Ball = "skin_ball_melon" }, landing = "land_dust", title = "title_rookie" }
		eq("card unavailable first", ShopLogic.itemCardState(melon, { "skin_ball_melon" }, eqState, 999, false, true), "Unavailable")
		eq("card processing", ShopLogic.itemCardState(melon, {}, nil, 999, true, true), "Processing")
		eq("card equipped", ShopLogic.itemCardState(melon, { "skin_ball_melon" }, eqState, 0, true, false), "Equipped")
		eq("card owned", ShopLogic.itemCardState(melon, { "skin_ball_melon" }, { skins = {}, landing = "", title = "" }, 0, true, false), "Owned")
		eq("card buy", ShopLogic.itemCardState(melon, {}, nil, 150, true, false), "Buy")
		eq("card short", ShopLogic.itemCardState(melon, {}, nil, 149, true, false), "Short")
		eq("card short when zenii unknown", ShopLogic.itemCardState(melon, {}, nil, nil, true, false), "Short")
		eq("free landing equipped", ShopLogic.itemCardState(ShopCatalog.get("land_dust") :: any, {}, eqState, 0, true, false), "Equipped")
		eq("free emote owned", ShopLogic.itemCardState(ShopCatalog.get("emote_wave") :: any, {}, eqState, 0, true, false), "Owned")
	end

	H.section("UiFormat")
	do
		eq("1175", UiFormat.number(1175), "1,175")
		eq("-1200", UiFormat.number(-1200), "-1,200")
		eq("0", UiFormat.number(0), "0")
		eq("999", UiFormat.number(999), "999")
		eq("1000", UiFormat.number(1000), "1,000")
		eq("1234567", UiFormat.number(1234567), "1,234,567")
		eq("fraction floored", UiFormat.number(1999.9), "1,999")
		eq("NaN", UiFormat.number(0 / 0), "0")
		eq("duration m:ss", UiFormat.duration(754), "12:34")
		eq("duration ceil", UiFormat.duration(59.2), "1:00")
		eq("duration h:mm:ss", UiFormat.duration(3600 + 61), "1:01:01")
		eq("duration negative", UiFormat.duration(-5), "0:00")
		eq("robux", UiFormat.robux(1299), utf8.char(0xE002) .. " 1,299")
		eq("insufficient text", UiFormat.codeText("insufficient", 1350), "ZENII が足りません（あと 1,350 ZENII）")
		eq("rate limited text", UiFormat.codeText("rate_limited"), "少し待ってからもう一度ためしてください")
		eq("unknown code -> network", UiFormat.codeText("??"), UiFormat.NetworkError)
		eq("mult 2", UiFormat.multiplierLabel(2), "2倍パス ×2")
		eq("mult 1.5", UiFormat.multiplierLabel(1.5), "30分ブースト ×1.5")
		check("mult 1 none", UiFormat.multiplierLabel(1) == nil)
		check("fraction 37*1.5", UiFormat.hasFraction(37, 1, 1.5))
		check("no fraction 36*1.5", not UiFormat.hasFraction(36, 1, 1.5))
		-- 失敗中に「保留」「あとで受け取れます」と書かない（§8.5 #47）
		local okWords = true
		for _, c in { "data_loading", "data_failed" } do
			local t = UiFormat.codeText(c)
			if string.find(t, "保留") or string.find(t, "あとで受け取") then
				okWords = false
			end
		end
		check("no 'pending' wording", okWords)
	end

	H.section("UiAssets（assets/ui/ と一致・仮 ID）")
	do
		local missing, extra = "", ""
		for name, id in UiAssets.Ids do
			if not fs.isFile(`assets/ui/{name}.png`) then
				missing ..= name .. " "
			end
			if not string.match(id, "^rbxassetid://%d+$") or id == "rbxassetid://0" then
				extra ..= name .. " (id) "
			end
		end
		for _, file in fs.readDir("assets/ui") do
			local name = string.match(file, "^(.+)%.png$")
			if name and UiAssets.Ids[name] == nil then
				extra ..= file .. " "
			end
		end
		check("every UiAssets key has assets/ui/<name>.png", missing == "", missing)
		check("every png has a key, all ids real (non-zero)", extra == "", extra)
		check("real id is not placeholder", not UiAssets.isPlaceholder(UiAssets.get("icon_coin")))
		check("rbxassetid://0 is placeholder", UiAssets.isPlaceholder("rbxassetid://0"))
		check("real id not placeholder", not UiAssets.isPlaceholder("rbxassetid://123"))
		check("unknown name -> placeholder", UiAssets.isPlaceholder(UiAssets.get("nope")))
	end

	H.section("GameConfig ショップ")
	do
		eq("confirm threshold 1000", GameConfig.Shop.ConfirmThreshold, 1000)
		eq("ShopPurchase 2/s", GameConfig.RateLimits.ShopPurchase, 2)
		check("shop rate limits set", GameConfig.RateLimits.ShopEquip > 0 and GameConfig.RateLimits.ShopPromptRobux > 0 and GameConfig.RateLimits.ShopGetState > 0)
	end
end
