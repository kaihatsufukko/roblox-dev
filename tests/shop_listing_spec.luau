--!strict
-- 効果がまだ無い物をショップに出さない（docs/release-checklist.md I5）。
-- GameConfig.Shop.EffectReady が false のカテゴリは、一覧（ShopCatalog.list / listedTabs）にも
-- サーバーの購入（ShopLogic.canPurchase）にも出てこない。持っている人のデータは消さない。true に戻せば元どおり。

local GameConfig = require("../src/shared/GameConfig")
local H = require("./harness")
local ProfileLogic = require("../src/shared/ProfileLogic")
local ShopCatalog = require("../src/shared/ShopCatalog")
local ShopLogic = require("../src/shared/ShopLogic")
local ThrowConfig = require("../src/shared/ThrowConfig")

local HIDDEN = { "Skin", "Landing", "Emote" }

return function()
	local check, eq = H.check, H.eq

	local function rich(): ProfileLogic.Profile
		local p = ProfileLogic.new()
		p.zenii = 1000000
		return p
	end

	local function promptCtx(): ShopLogic.PromptContext
		return {
			phase = "Waiting",
			dataStatus = "Loaded",
			canSave = true,
			doublePass = "NotOwned",
			canPromptBoost = true,
			ownsPass = false,
			productId = 123,
		}
	end

	H.section("I5: 今の設定（スキン・着地エフェクト・エモートは隠す、称号は出す）")
	do
		local ready = GameConfig.Shop.EffectReady
		for _, cat in HIDDEN do
			eq(`EffectReady.{cat} is false`, ready[cat], false)
		end
		eq("EffectReady.Title is true", ready.Title, true)
		-- タブのカテゴリ（Robux商品以外）は全部 EffectReady に印がある（書き忘れると黙って隠れるため）
		for _, t in ShopCatalog.Tabs do
			if t.key ~= "Robux" then
				check(`EffectReady has {t.key}`, type(ready[t.key]) == "boolean")
			end
		end
	end

	H.section("I5: 一覧（クライアントの表示）から隠れる")
	do
		for _, itemId in ThrowConfig.ItemOrder do
			eq(`list Skin {itemId} empty`, #ShopCatalog.list("Skin", itemId), 0)
		end
		eq("list Skin (all) empty", #ShopCatalog.list("Skin"), 0)
		eq("list Landing empty", #ShopCatalog.list("Landing"), 0)
		eq("list Emote empty", #ShopCatalog.list("Emote"), 0)
		check("list Title still shown", #ShopCatalog.list("Title") > 0)
		local keys = {}
		for _, t in ShopCatalog.listedTabs() do
			table.insert(keys, t.key)
		end
		eq("listed tabs = Title, Robux", table.concat(keys, ","), "Title,Robux")
		for _, entry in ShopCatalog.Entries do
			local hidden = table.find(HIDDEN, entry.category) ~= nil
			eq(`isListed {entry.id}`, ShopCatalog.isListed(entry), not hidden)
		end
		check("neon set (limited skins) hidden", not ShopCatalog.isRobuxListed(ShopCatalog.getRobux("neon_set") :: any))
		for _, key in { "double_pass", "boost_30m", "pack_s", "pack_m", "pack_l" } do
			check(`{key} still listed`, ShopCatalog.isRobuxListed(ShopCatalog.getRobux(key) :: any))
		end
		-- 結果画面の「もうすぐ買える」にも出ない
		local target = ShopLogic.nextTarget({}, 0)
		check("nextTarget only listed items", target ~= nil and ShopCatalog.isListed(target :: any))
		eq("nextTarget is a title", (target :: any).category, "Title")
		eq("nextTarget none when all titles owned", ShopLogic.nextTarget({ "title_slugger", "title_bouncer" }, 0), nil)
	end

	H.section("I5: 購入（サーバーの検証）でも断る")
	do
		local p = rich()
		for _, entry in ShopCatalog.Entries do
			if entry.pass == nil and entry.priceCoins > 0 and table.find(HIDDEN, entry.category) then
				local ok, code = ShopLogic.canPurchase(p, entry.id)
				check(`canPurchase {entry.id} -> not_for_sale`, not ok and code == "not_for_sale", code)
			end
		end
		eq("ZENII unchanged", p.zenii, 1000000)
		eq("nothing added to owned", #p.owned, 0)
		local ok, code = ShopLogic.canPurchase(p, "title_slugger")
		check("title still purchasable", ok and code == "ok", code)
		-- 隠していても、知らない id・無料品・Game Pass の物は今までどおりの code
		eq("unknown id still not_found", select(2, ShopLogic.canPurchase(p, "skin_nope")), "not_found")
		eq("neon skin still not_found", select(2, ShopLogic.canPurchase(p, "skin_ball_neonnight")), "not_found")
		eq("free landing still not_found", select(2, ShopLogic.canPurchase(p, "land_dust")), "not_found")
		-- ネオンスキンセット（Robux）も、付与の処理ができても（granted = true）スキンが隠れている間は売らない
		local neon = ShopCatalog.getRobux("neon_set") :: ShopCatalog.RobuxProduct
		local savedGranted = neon.granted
		neon.granted = true
		local okRun, err = pcall(function()
			eq("prompt neon hidden -> not_for_sale", ShopLogic.robuxPromptCode("neon_set", promptCtx()), "not_for_sale")
			H.withEffectReady({ Skin = true, Title = true }, function()
				eq("prompt neon when Skin ready -> ok", ShopLogic.robuxPromptCode("neon_set", promptCtx()), "ok")
			end)
		end)
		neon.granted = savedGranted
		check("neon prompt test ran", okRun, tostring(err))
		eq("prompt double pass unaffected", ShopLogic.robuxPromptCode("double_pass", promptCtx()), "ok")
	end

	H.section("I5: 持っている人のデータは消さない")
	do
		local p = rich()
		table.insert(p.owned, "skin_ball_melon")
		table.insert(p.owned, "land_stars")
		table.insert(p.owned, "emote_spin")
		p.equippedSkins.Ball = "skin_ball_melon"
		p.equippedLanding = "land_stars"
		local view = ShopLogic.profileView(p, "load", {})
		for _, id in { "skin_ball_melon", "land_stars", "emote_spin" } do
			check(`still owned {id}`, table.find(view.owned, id) ~= nil and table.find(p.owned, id) ~= nil)
		end
		eq("equipped skin kept", view.equipped.skins.Ball, "skin_ball_melon")
		eq("equipped landing kept", view.equipped.landing, "land_stars")
		eq("saved equip untouched", p.equippedSkins.Ball, "skin_ball_melon")
		check("catalog still knows hidden ids", ShopCatalog.get("skin_ball_melon") ~= nil and ShopCatalog.get("emote_spin") ~= nil)
		eq("already-owned hidden item: not_for_sale (no double charge)", select(2, ShopLogic.canPurchase(p, "skin_ball_melon")), "not_for_sale")
		local ok = ShopLogic.canEquip(p, "skin_ball_melon", false, {})
		check("can still unequip a hidden skin", ok)
	end

	H.section("I5: 印を true にすれば戻る")
	do
		H.withEffectReady({ Skin = true, Landing = true, Emote = true, Title = true }, function()
			eq("Ball skins back (4 + golden ball with real id)", #ShopCatalog.list("Skin", "Ball"), 5)
			eq("landing back", ShopCatalog.list("Landing")[1].id, "land_dust")
			check("emote back", #ShopCatalog.list("Emote") > 0)
			eq("all 5 tabs", #ShopCatalog.listedTabs(), 5)
			check("neon set back", ShopCatalog.isRobuxListed(ShopCatalog.getRobux("neon_set") :: any))
			local ok, code = ShopLogic.canPurchase(rich(), "skin_ball_melon")
			check("skin purchasable again", ok and code == "ok", code)
			eq("nextTarget back to cheapest skin", (ShopLogic.nextTarget({}, 0) :: any).id, "skin_ball_melon")
		end)
		-- 1つだけ戻す
		H.withEffectReady({ Landing = true, Title = true }, function()
			check("only landing back", #ShopCatalog.list("Landing") > 0 and #ShopCatalog.list("Skin") == 0 and #ShopCatalog.list("Emote") == 0)
			check("landing purchasable", (ShopLogic.canPurchase(rich(), "land_stars")))
			eq("skin still not_for_sale", select(2, ShopLogic.canPurchase(rich(), "skin_ball_melon")), "not_for_sale")
		end)
		-- withEffectReady のあとは元の設定に戻っている
		eq("restored Skin=false", GameConfig.Shop.EffectReady.Skin, false)
		eq("restored Title=true", GameConfig.Shop.EffectReady.Title, true)
	end
end
