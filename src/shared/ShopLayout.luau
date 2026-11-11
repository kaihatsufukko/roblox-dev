--!strict
-- ショップ一覧のカードとグリッドの高さ（純Luau。Lune でテスト）。
--
-- 前は「カードの高さ = 幅 ÷ 0.78」（UIGridLayout の UIAspectRatioConstraint）で決め、グリッドの高さは
-- AutomaticSize に任せていた。カードの中身（札・絵・名前・値段・状態の行）は px で決まった高さなので、
-- 幅が狭いとき（Compact・スマホ縦・4列）は中身がカードより高くなり、下の行のカードの上にはみ出して重なっていた。
-- ここでは中身の高さを足してカードの高さにし、グリッドの高さも行数から計算する（AutomaticSize に頼らない）。

local ShopLayout = {}

ShopLayout.CardPadding = 8 -- カードの UIPadding（上下左右）
ShopLayout.CardGap = 4 -- カードの中の UIListLayout.Padding
ShopLayout.CellGap = 8 -- グリッドのカードとカードの間（UIGridLayout.CellPadding）

-- 商品の絵（preview）の高さ（px）。幅に比例させない（比例させると縦長のカードで中身があふれる）
function ShopLayout.previewHeight(layout: string): number
	return if layout == "Compact" then 56 else 80
end

-- 縦に並べた中身の高さから、カードの高さ（UIPadding 上下 + 中身 + 中身の間）
function ShopLayout.cardHeight(parts: { number }): number
	local sum = 0
	for _, h in parts do
		sum += h
	end
	local gaps = math.max(#parts - 1, 0) * ShopLayout.CardGap
	return math.ceil(ShopLayout.CardPadding * 2 + sum + gaps)
end

-- count 枚を cols 列に並べたグリッドの高さ（0 枚なら 0）
function ShopLayout.gridHeight(count: number, cols: number, cellHeight: number): number
	if count <= 0 or cols <= 0 then
		return 0
	end
	local rows = math.ceil(count / cols)
	return rows * cellHeight + (rows - 1) * ShopLayout.CellGap
end

return ShopLayout
