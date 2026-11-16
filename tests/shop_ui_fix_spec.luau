--!strict
-- スマホ横向きのショップで見つかった4点:
--   (1) ZENIIパックの名前が「ZENIIパック（」/「小）」で割れていた
--   (2) いつでも買える ZENIIパックに「限定」が付いていた
--   (3) タブのまわりに既定の青い選択枠がはみ出していた
--   (4) HUD のショップボタンの絵が空に見えた（btn_shop は仮 ID で代用表示も無かった）

local fs = require("@lune/fs")
local H = require("./harness")
local ShopCatalog = require("../src/shared/ShopCatalog")
local ShopLayout = require("../src/shared/ShopLayout")
local UiAssets = require("../src/shared/UiAssets")

return function()
	local check, eq = H.check, H.eq

	H.section("shop_ui_fix 1: 名前がかっこの途中で割れない")
	do
		for _, key in { "pack_s", "pack_m", "pack_l" } do
			local name: string? = nil
			for _, p in ShopCatalog.RobuxProducts do
				if p.key == key then
					name = p.displayName
				end
			end
			check(`{key} exists`, name ~= nil)
			local n = name :: string
			check(`{key} no brackets`, string.find(n, "（", 1, true) == nil)
			for _, width in { 90, 110, 128, 160 } do
				local broken = ShopLayout.breakName(n, width, 22)
				check(`{key} w{width} no orphan bracket`, string.find(broken, "（\n", 1, true) == nil)
				local head = string.split(broken, "\n")[1]
				check(`{key} w{width} head is ZENIIパック`, head == "ZENIIパック" or broken == n)
			end
		end
		eq("no break inside brackets", ShopLayout.breakName("ABCDEFGH（あ い）", 60, 22), "ABCDEFGH（あ い）")
		eq("fits on one line stays", ShopLayout.breakName("小", 200, 22), "小")
		eq("breaks at outside space", ShopLayout.breakName("ZENIIパック 小", 130, 22), "ZENIIパック\n小")
		eq("breaks without space", ShopLayout.breakName("ZENIIパック小", 130, 22), "ZENIIパック\n小")
		eq("size shrinks until both lines fit", ShopLayout.brokenNameSize("ZENIIパック小", 160, 22, 18) ~= nil, true)
		eq("wide card: one line, no forced break", ShopLayout.brokenNameSize("ZENIIパック小", 400, 22, 18), nil)
	end

	H.section("shop_ui_fix 2: 「限定」は Game Pass の限定だけ")
	do
		local src = fs.readFile("src/client/ShopController.luau")
		local after = string.match(src, "ZENIIパックはいつでも買える[^\n]*\n([^\n]*)\n") or ""
		check("packs have no 限定 tag", string.find(after, "tag = nil", 1, true) ~= nil)
		for _, p in ShopCatalog.RobuxProducts do
			if p.group == "Pack" then
				eq(`{p.key} is Product`, p.kind, "Product")
			end
		end
	end

	H.section("shop_ui_fix 3: タブの選択枠は内側")
	do
		local src = fs.readFile("src/client/ShopController.luau")
		check("tabs use insetSelection", string.find(src, "UiUtil.insetSelection(b)", 1, true) ~= nil)
		check("UiUtil defines insetSelection", string.find(fs.readFile("src/client/UiUtil.luau"), "function UiUtil.insetSelection", 1, true) ~= nil)
	end

	H.section("shop_ui_fix 4: HUD のショップボタンは画像なしでも空にならない")
	do
		check("btn_shop real id -> image used", not UiAssets.isPlaceholder(UiAssets.get("btn_shop")))
		check("id 0 -> placeholder", UiAssets.isPlaceholder("rbxassetid://0"))
		check("btn_shop has fallback text", (UiAssets.Fallback.btn_shop or "") ~= "")
	end
end
