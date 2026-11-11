--!strict
-- ショップ一覧のカード・グリッドの高さ（src/shared/ShopLayout.luau）。
-- 一覧の行が重なってつぶれて見えた件: カードの高さを幅 ÷ 0.78 で決めていたため、狭い画面では
-- 中身（px で決まった高さ）がカードより高くなり、下の行に重なっていた。今は中身から高さを計算する。

local fs = require("@lune/fs")
local H = require("./harness")
local ShopLayout = require("../src/shared/ShopLayout")

local OLD_ASPECT = 0.78 -- 前の UIAspectRatioConstraint（幅:高さ）

-- ShopController.itemCard の中身（札 28・絵・名前 26・値段 ceil(文字×1.2)・状態の行 28）
local function itemParts(layout: string, rarity: boolean): { number }
	local priceText = if layout == "Compact" then 24 else 26
	local parts = {}
	if rarity then
		table.insert(parts, 28)
	end
	table.insert(parts, ShopLayout.previewHeight(layout))
	table.insert(parts, 26)
	table.insert(parts, math.ceil(priceText * 1.2))
	table.insert(parts, 28)
	return parts
end

-- ShopController.robuxCard の中身（いちばん多いとき: 名前・ZENII・値段・残り時間・札・✔）
local function robuxPartsMax(layout: string): { number }
	local t = if layout == "Compact" then 24 else 26
	return { 26, math.ceil(t * 1.2), 30, 26, 28, 24 }
end

-- 一覧の幅（UIScale 前の設計 px）から、cols 列のときのセルの幅（UIGridLayout: 1/cols, -CellGap）
local function cellWidth(listWidth: number, cols: number): number
	return listWidth / cols - ShopLayout.CellGap
end

-- 中身が、パディングの内側に収まっているか
local function fits(parts: { number }, height: number): boolean
	local inner = height - ShopLayout.CardPadding * 2
	local sum = 0
	for _, h in parts do
		sum += h
	end
	return sum + math.max(#parts - 1, 0) * ShopLayout.CardGap <= inner + 1e-9
end

return function()
	local check, eq = H.check, H.eq

	H.section("ShopLayout（ショップ一覧の行の重なり）")
	do
		eq("cardHeight 空 = パディングだけ", ShopLayout.cardHeight({}), ShopLayout.CardPadding * 2)
		eq("cardHeight 1つ", ShopLayout.cardHeight({ 26 }), ShopLayout.CardPadding * 2 + 26)
		eq(
			"cardHeight 3つ = パディング + 中身 + 間2つ",
			ShopLayout.cardHeight({ 10, 20, 30 }),
			ShopLayout.CardPadding * 2 + 60 + ShopLayout.CardGap * 2
		)
		eq("cardHeight 端数は切り上げ", ShopLayout.cardHeight({ 10.2 }), ShopLayout.CardPadding * 2 + 11)

		eq("gridHeight 0 枚 -> 0", ShopLayout.gridHeight(0, 4, 200), 0)
		eq("gridHeight 列 0 -> 0", ShopLayout.gridHeight(3, 0, 200), 0)
		eq("gridHeight 1 枚 -> 1 行", ShopLayout.gridHeight(1, 4, 200), 200)
		eq("gridHeight 4 枚 4 列 -> 1 行", ShopLayout.gridHeight(4, 4, 200), 200)
		eq("gridHeight 5 枚 4 列 -> 2 行 + 間", ShopLayout.gridHeight(5, 4, 200), 400 + ShopLayout.CellGap)
		eq("gridHeight 7 枚 3 列 -> 3 行 + 間2つ", ShopLayout.gridHeight(7, 3, 150), 450 + ShopLayout.CellGap * 2)

		-- 前の作りで重なっていたことの確認（原因）。スマホ縦（一覧の幅 364・3列）・スマホ横 Compact（421・3列）・
		-- 1280×720 Regular（679・4列）。幅 ÷ 0.78 の高さに中身が入りきらない
		local screens = {
			{ name = "スマホ縦 Compact", layout = "Compact", width = 364, cols = 3 },
			{ name = "スマホ横 Compact", layout = "Compact", width = 421, cols = 3 },
			{ name = "PC 1280x720 Regular", layout = "Regular", width = 679, cols = 4 },
		}
		local oldOverflow = 0
		for _, s in screens do
			local oldH = cellWidth(s.width, s.cols) / OLD_ASPECT
			-- 前は絵の高さもカードの 40%（中身の高さに比例）だった
			local oldParts = itemParts(s.layout, true)
			local inner = oldH - ShopLayout.CardPadding * 2
			local previewIndex = 2
			oldParts[previewIndex] = inner * 0.4
			if not fits(oldParts, oldH) then
				oldOverflow += 1
			end
			-- 今の作り: 中身から決めた高さには必ず入る
			for _, rarity in { false, true } do
				local parts = itemParts(s.layout, rarity)
				local h = ShopLayout.cardHeight(parts)
				check(`{s.name} 商品カード（札{if rarity then "あり" else "なし"}）の中身が収まる`, fits(parts, h))
			end
			local rp = robuxPartsMax(s.layout)
			check(`{s.name} Robux カード（中身いちばん多い）の中身が収まる`, fits(rp, ShopLayout.cardHeight(rp)))
		end
		check("前の作り（幅 ÷ 0.78・絵 40%）では札ありのカードが入りきらない画面があった", oldOverflow >= 1)

		-- グリッドの高さ = 行数 × セル + 間。次の小見出しはグリッドの下から始まる（重ならない）
		for _, count in { 1, 3, 4, 5, 8, 9 } do
			local cellH = ShopLayout.cardHeight(itemParts("Compact", true))
			local gh = ShopLayout.gridHeight(count, 3, cellH)
			local rows = math.ceil(count / 3)
			local lastRowBottom = (rows - 1) * (cellH + ShopLayout.CellGap) + cellH
			eq(`{count} 枚: 最後の行の下 = グリッドの高さ`, lastRowBottom, gh)
		end

		eq("絵の高さ Regular", ShopLayout.previewHeight("Regular"), 80)
		eq("絵の高さ Compact", ShopLayout.previewHeight("Compact"), 56)
		check("絵の高さ Compact < Regular", ShopLayout.previewHeight("Compact") < ShopLayout.previewHeight("Regular"))

		-- ShopController がこの計算を使っていること（幅から高さを決める作りに戻っていない）
		local src = fs.readFile("src/client/ShopController.luau")
		check("ShopController は UIAspectRatioConstraint を使わない", string.find(src, 'Instance.new("UIAspectRatioConstraint")', 1, true) == nil)
		check("ShopController はカードを足すたびに fitGrid する", select(2, string.gsub(src, "fitGrid%(parent, parts%)", "")) == 2)
		check("ショップボタンで開く（Activated -> ShopController.open）", string.find(src, "shopButton.Activated:Connect", 1, true) ~= nil
			and string.find(src, "ShopController.open()", 1, true) ~= nil)
	end
end
