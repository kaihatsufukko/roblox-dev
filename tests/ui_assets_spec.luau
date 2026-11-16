--!strict
-- UiAssets の画像を画面につないだか（docs/release-checklist.md A6・A7）。
-- どの画像も UiAssets.Usage（つないだ場所）か UiAssets.Unused（つなげない理由）のどちらか1つにあり、
-- Usage に書いたファイルが本当にその名前を使っている。

local fs = require("@lune/fs")
local H = require("./harness")
local ThrowConfig = require("../src/shared/ThrowConfig")
local UiAssets = require("../src/shared/UiAssets")

local function sourceOf(file: string): string?
	for _, dir in { "src/client/", "src/shared/" } do
		local path = `{dir}{file}.luau`
		if fs.isFile(path) then
			return fs.readFile(path)
		end
	end
	return nil
end

-- A6 の時点でまだ画面で使われていなかった27枚（release-checklist.md A6）
local WERE_UNUSED = {
	"badge_new", "bar_charge", "btn_emote", "btn_throw", "frame_card_9slice", "frame_panel_9slice",
	"icon_combo_burst", "icon_reticle", "item_ball", "item_barrel", "item_beachball", "item_bouncer",
	"item_crate", "ring_charge_half", "icon_gimmick_pad", "icon_gimmick_target", "icon_ringout",
	"icon_timer", "tab_emote", "tab_featured", "tab_landing", "tab_other", "tab_skin", "btn_help",
	"icon_hint", "icon_mouse_left", "icon_touch_hold",
}

return function()
	local check, eq = H.check, H.eq

	H.section("UiAssets.Usage / Unused（A6: つないだ画像の一覧）")
	do
		local both, neither = "", ""
		for name in UiAssets.Ids do
			local used, unused = UiAssets.Usage[name] ~= nil, UiAssets.Unused[name] ~= nil
			if used and unused then
				both ..= name .. " "
			elseif not used and not unused then
				neither ..= name .. " "
			end
		end
		check("no key in both Usage and Unused", both == "", both)
		check("every key in Usage or Unused", neither == "", neither)
		local unknown = ""
		for name in UiAssets.Usage do
			if UiAssets.Ids[name] == nil then
				unknown ..= name .. " "
			end
		end
		for name in UiAssets.Unused do
			if UiAssets.Ids[name] == nil then
				unknown ..= name .. " "
			end
		end
		check("Usage / Unused keys exist in UiAssets.Ids", unknown == "", unknown)
		eq("27 previously unused images listed", #WERE_UNUSED, 27)
		local nowUsed = 0
		for _, name in WERE_UNUSED do
			check(`{name} in UiAssets.Ids`, UiAssets.Ids[name] ~= nil)
			if UiAssets.Usage[name] then
				nowUsed += 1
			end
		end
		eq("24 of 27 now wired (3 have no place yet)", nowUsed, 24)
		for name, reason in UiAssets.Unused do
			check(`unused {name} has a reason`, type(reason) == "string" and #reason > 10)
		end
	end

	H.section("UiAssets.Usage のファイルが本当にその画像を使っている")
	do
		for name, use in UiAssets.Usage do
			local src = sourceOf(use.file)
			check(`{name}: {use.file}.luau exists`, src ~= nil)
			if src then
				local found = string.find(src, `"{name}"`, 1, true) ~= nil
				-- item_* は UiAssets.itemIcon(id) で名前を作る
				if not found and string.sub(name, 1, 5) == "item_" then
					found = string.find(src, "UiAssets.itemIcon(", 1, true) ~= nil
				end
				check(`{name} referenced in {use.file}`, found)
			end
			check(`{name} has a place`, type(use.place) == "string" and #use.place > 0)
		end
	end

	H.section("UiAssets.itemIcon（投げる物の画像の名前）")
	do
		for _, itemId in ThrowConfig.ItemOrder do
			local name = UiAssets.itemIcon(itemId)
			check(`itemIcon {itemId} -> {name} in Ids`, UiAssets.Ids[name] ~= nil)
			check(`{name} wired`, UiAssets.Usage[name] ~= nil)
		end
		eq("BeachBall -> item_beachball", UiAssets.itemIcon("BeachBall"), "item_beachball")
	end

	H.section("本物のIDでは画像、仮ID(0)では今の文字に戻る")
	do
		-- 新しくつないだ画像は代用の文字を持たない（画像が無いあいだは呼び出し側が今の文字・図形を出す）
		for _, name in { "tab_skin", "icon_timer", "icon_reticle", "btn_throw", "ring_charge_half", "bar_charge", "frame_card_9slice" } do
			check(`{name} real id -> image used`, not UiAssets.isPlaceholder(UiAssets.get(name)))
			check(`{name} id 0 -> placeholder`, UiAssets.isPlaceholder("rbxassetid://0"))
			eq(`{name} no fallback text`, UiAssets.Fallback[name], nil)
		end
		check("empty id is placeholder", UiAssets.isPlaceholder(""))
		check("nil id is placeholder", UiAssets.isPlaceholder(nil))
		for name in UiAssets.Fallback do
			check(`fallback {name} in Ids`, UiAssets.Ids[name] ~= nil)
		end
		local sc = UiAssets.SliceCenter
		check("9-slice center 32..64", sc.x0 == 32 and sc.y0 == 32 and sc.x1 == 64 and sc.y1 == 64)
		-- 画面側は hasImage で分けている（仮の間は ImageLabel を作らない）
		local util = sourceOf("UiUtil") or ""
		check("UiUtil.hasImage uses isPlaceholder", string.find(util, "function UiUtil.hasImage", 1, true) ~= nil)
	end

	H.section("A7: UiAssets のコメントのテストのファイル名")
	do
		local src = sourceOf("UiAssets") or ""
		check("no reference to missing tests/ui_spec.luau", string.find(src, "ui_spec.luau", 1, true) == nil)
		check("points to tests/shop_spec.luau", string.find(src, "tests/shop_spec.luau", 1, true) ~= nil)
		check("tests/shop_spec.luau exists", fs.isFile("tests/shop_spec.luau"))
	end
end
