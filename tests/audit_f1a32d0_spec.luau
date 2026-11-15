--!strict
-- 監査 f1a32d0:
--   ZENIIパックの名前はスペース・カッコなし（ZENIIパック小/中/大）で、狭いときは「ZENIIパック」/「小」の2行
--   【低】PassChecker の onChecked がエラーでも checking が外れる
--   【低】売る前のパス物は持っていても itemCardState が "Preparing"（装備ボタンを出さない）

local H = require("./harness")
local PassChecker = require("../src/shared/PassChecker")
local ShopCatalog = require("../src/shared/ShopCatalog")
local ShopLayout = require("../src/shared/ShopLayout")
local ShopLogic = require("../src/shared/ShopLogic")
local UiFormat = require("../src/shared/UiFormat")

return function()
	local check, eq = H.check, H.eq

	H.section("f1a32d0: ZENIIパックの名前")
	do
		local want = { pack_s = "ZENIIパック小", pack_m = "ZENIIパック中", pack_l = "ZENIIパック大" }
		for key, name in want do
			local p = ShopCatalog.getRobux(key)
			eq(`{key} displayName`, if p then p.displayName else nil, name)
			for _, width in { 60, 90, 110, 128, 160, 400 } do
				local broken = ShopLayout.breakName(name, width, 22)
				if broken ~= name then
					eq(`{key} w{width} two lines`, broken, "ZENIIパック\n" .. string.sub(name, #"ZENIIパック" + 1))
				end
			end
			check(`{key} wide: one line`, ShopLayout.breakName(name, 400, 22) == name)
		end
		eq("toast", UiFormat.robuxGrantedText({ kind = "pack", key = "pack_l", zenii = 4000 }, 0), "ZENIIパック大 を受け取りました！ +4,000 ZENII")
	end

	H.section("f1a32d0 低: onChecked がエラーでも checking が外れる")
	do
		local checker = PassChecker.new({
			passId = function(_k: string): any
				return 777
			end,
			ownsAsync = function(_p: any, _id: any): (boolean, boolean)
				return true, true
			end,
			wait = function(_s: number) end,
			isPresent = function(_p: any): boolean
				return true
			end,
			clock = function(): number
				return 0
			end,
			attempts = 1,
			onChecked = function(_p: any, _k: string)
				error("boom")
			end,
		} :: any) :: any
		local P = { name = "P" }
		local ok = pcall(function()
			checker:refresh(P, "double_pass")
		end)
		check("refresh does not throw", ok)
		check("checking cleared", (checker.checking[P] or {}).double_pass == nil)
		eq("state Owned", checker:state(P, "double_pass"), "Owned")
	end

	H.section("f1a32d0 低: 売る前のパス物は持っていても Preparing")
	do
		local neon = ShopCatalog.get("skin_ball_neonnight") :: ShopCatalog.ShopEntry
		local eqd = { skins = { Ball = neon.id }, landing = nil, title = nil }
		check("not on sale (config)", not ShopLogic.isPassItemOnSale(neon))
		eq("owned+equipped, not on sale", ShopLogic.itemCardState(neon, {}, eqd :: any, 0, true, false, "Owned", nil), "Preparing")
		eq("owned, not on sale", ShopLogic.itemCardState(neon, {}, nil, 0, true, false, "Owned", nil), "Preparing")
		H.withEffectReady(nil, function()
			H.withGranted({ "neon_set" }, function()
				eq("owned, on sale", ShopLogic.itemCardState(neon, {}, nil, 0, true, false, "Owned", nil), "Owned")
				eq("equipped, on sale", ShopLogic.itemCardState(neon, {}, eqd :: any, 0, true, false, "Owned", nil), "Equipped")
			end)
		end)
	end
end
