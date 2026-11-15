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

ShopLayout.SectionHeaderHeight = 32 -- 一覧の小見出し（ShopController.section）
ShopLayout.ListGap = 8 -- 一覧の UIListLayout.Padding（小見出しとグリッドの間など）

-- 商品の絵（preview）の高さ（px）。幅に比例させない（比例させると縦長のカードで中身があふれる）。
-- short = スマホ横向き（isShortLandscape）。一覧の高さが足りないので低くする（1行目のカードが一覧に収まるように）
function ShopLayout.previewHeight(layout: string, short: boolean?): number
	if short then
		return 36
	end
	return if layout == "Compact" then 56 else 80
end

---------------------------------------------------------------------------
-- 画面の大きさから一覧の大きさ（UIScale 前の設計 px）を出す。
-- UiUtil.layoutClass / UiUtil.scaleFor と同じ式（ui-spec.md §1.2）。ShopController.applyLayout もこの値で置く
---------------------------------------------------------------------------

-- スマホ横向き（801×413・844×390 など）は一覧の高さが足りず、1行目のカードの下が切れていた（スクロールできることも
-- 分かりにくかった）。横向きのときだけ: パネルを少し高く、タブをタイトルの行に入れて（「ショップ」の文字は出さない）
-- 一覧を上から始め、商品の絵を低くする。これで 1行目のカードが全部見える（tests/shop_layout_spec）
ShopLayout.PanelWidthScale = 0.9
ShopLayout.PanelHeightScale = 0.86
ShopLayout.ShortPanelHeightScale = 0.9
ShopLayout.PanelPadding = 12
ShopLayout.ListTop = 132 -- タイトル 56 + タブ 64 + すき間
ShopLayout.ShortListTop = 68 -- 横向き: タブ 64（タイトルと同じ行）+ すき間
ShopLayout.ShortTabsRightInset = 240 -- 横向き: タブの右に ZENII と閉じるボタンの場所を空ける
ShopLayout.ListPadRight = 12
ShopLayout.PortraitDetailScale = 0.35 -- 縦長: 上の詳細の割合
ShopLayout.PortraitListOffset = 84

export type Geometry = {
	layout: string, -- "Compact" / "Regular"
	portrait: boolean,
	short: boolean, -- スマホ横向き（Compact かつ横長）
	scale: number,
	cols: number,
	listWidth: number, -- 一覧（ScrollingFrame）の幅
	listHeight: number, -- 一覧の見える高さ
	cellWidth: number, -- カード1枚の幅
	cardInnerWidth: number, -- カードの中身の幅（パディングの内側。名前の折り返しに使う）
}

-- 短い辺が 500 未満ならスマホ（Compact）
function ShopLayout.layoutClass(viewW: number, viewH: number): string
	return if math.min(viewW, viewH) < 500 then "Compact" else "Regular"
end

function ShopLayout.designScale(viewW: number, viewH: number, layout: string): number
	local bw, bh = if layout == "Compact" then 844 else 1280, if layout == "Compact" then 390 else 720
	return math.clamp(math.min(viewW / bw, viewH / bh), 0.86, 1.25)
end

function ShopLayout.isShortLandscape(viewW: number, viewH: number): boolean
	return ShopLayout.layoutClass(viewW, viewH) == "Compact" and viewW >= viewH
end

function ShopLayout.panelHeightScale(short: boolean): number
	return if short then ShopLayout.ShortPanelHeightScale else ShopLayout.PanelHeightScale
end

function ShopLayout.listTop(short: boolean): number
	return if short then ShopLayout.ShortListTop else ShopLayout.ListTop
end

function ShopLayout.listWidthScale(layout: string): number
	return if layout == "Compact" then 0.6 else 0.62
end

function ShopLayout.columns(layout: string): number
	return if layout == "Compact" then 3 else 4
end

function ShopLayout.geometry(viewW: number, viewH: number): Geometry
	local layout = ShopLayout.layoutClass(viewW, viewH)
	local scale = ShopLayout.designScale(viewW, viewH, layout)
	local portrait = viewH > viewW
	local short = ShopLayout.isShortLandscape(viewW, viewH)
	local rootW, rootH = viewW / scale, viewH / scale
	local pad = ShopLayout.PanelPadding * 2
	local panelW = rootW * ShopLayout.PanelWidthScale - pad
	local panelH = rootH * ShopLayout.panelHeightScale(short) - pad
	local listW, listH
	if portrait then
		listW = panelW
		listH = panelH * (1 - ShopLayout.PortraitDetailScale) - ShopLayout.PortraitListOffset
	else
		listW = panelW * ShopLayout.listWidthScale(layout)
		listH = panelH - ShopLayout.listTop(short)
	end
	local cols = ShopLayout.columns(layout)
	local cellW = (listW - ShopLayout.ListPadRight) / cols - ShopLayout.CellGap
	return {
		layout = layout,
		portrait = portrait,
		short = short,
		scale = scale,
		cols = cols,
		listWidth = listW,
		listHeight = listH,
		cellWidth = cellW,
		cardInnerWidth = cellW - ShopLayout.CardPadding * 2,
	}
end

-- 窓の大きさが変わったあと、一覧を作り直す必要があるか（向き・高さの区分・カード幅が1px超変わったとき）
function ShopLayout.needsRelayout(old: Geometry, new: Geometry): boolean
	return new.short ~= old.short or new.portrait ~= old.portrait or math.abs(new.cardInnerWidth - old.cardInnerWidth) > 1
end

-- 一覧の太いスクロールバー（スマホ横向きは「下にもある」と分かるように太くする）
function ShopLayout.scrollBarThickness(short: boolean): number
	return if short then 12 else 8
end

-- 「▼ 下にもあります」を出すか（まだ下に見えていない中身がある）
function ShopLayout.showScrollHint(canvasHeight: number, windowHeight: number, scrollY: number): boolean
	return canvasHeight - (scrollY + windowHeight) > 4
end

---------------------------------------------------------------------------
-- 商品名の折り返し（「30分ZENIIブースト」などが … で切れていた）。
-- 名前は最大 MaxNameLines 行まで折り返し、文字の大きさは変えない（設計値の最小 21 を守る。ui-spec.md §1.2.3）。
-- 文字の幅は見積もり（GothamBold。日本語は 1 文字 = 文字の大きさ、英数字は少し狭い）。少し大きめに見積もる
---------------------------------------------------------------------------

ShopLayout.MaxNameLines = 2
ShopLayout.LineFill = 0.92 -- 1行に使える幅の割合（単語の途中で折り返す分の余裕）

function ShopLayout.lineHeight(textSize: number): number
	return math.ceil(textSize * 1.2)
end

function ShopLayout.textWidth(text: string, textSize: number): number
	local w = 0
	for _, cp in utf8.codes(text) do
		local f
		if cp == 32 then
			f = 0.3
		elseif cp >= 48 and cp <= 57 or cp >= 65 and cp <= 90 then
			f = 0.7 -- 数字・大文字
		elseif cp >= 97 and cp <= 122 then
			f = 0.6 -- 小文字
		elseif cp < 128 then
			f = 0.45 -- 記号
		else
			f = 1.0 -- 日本語・全角
		end
		w += f * textSize
	end
	return w
end

-- 何行いるか（1 以上。MaxNameLines を超えることもある = 入りきらない）
function ShopLayout.linesNeeded(text: string, width: number, textSize: number): number
	local usable = math.max(width * ShopLayout.LineFill, textSize)
	return math.max(1, math.ceil(ShopLayout.textWidth(text, textSize) / usable - 1e-9))
end

ShopLayout.MinRealTextSize = 18 -- 実際の画面での文字の最小（ui-spec.md §1.2.3）
ShopLayout.FallbackNameLines = 3 -- 文字を最小まで小さくしても2行に入らないときだけ 3 行（狭いスマホ。… で切らない）

-- UIScale（scale）をかけても実際の画面で MinRealTextSize 以上になる、設計値の最小
function ShopLayout.minNameTextSize(scale: number, baseSize: number): number
	return math.min(baseSize, math.ceil(ShopLayout.MinRealTextSize / scale - 1e-9))
end

export type NameBox = { textSize: number, lines: number, height: number, fits: boolean }

-- 名前のラベルの大きさ: まず baseSize のまま 2 行まで折り返す。入らなければ 1 ずつ小さくする（実際の画面で 18 px まで）。
-- それでも 2 行に入らなければ baseSize で 3 行（fits = false は 3 行でも入らない = … で切れる）
function ShopLayout.nameBox(text: string, width: number, baseSize: number, scale: number?): NameBox
	local minSize = ShopLayout.minNameTextSize(scale or 1, baseSize)
	for size = baseSize, minSize, -1 do
		local need = ShopLayout.linesNeeded(text, width, size)
		if need <= ShopLayout.MaxNameLines then
			return { textSize = size, lines = need, height = need * ShopLayout.lineHeight(size), fits = true }
		end
	end
	local need = ShopLayout.linesNeeded(text, width, baseSize)
	local lines = math.min(need, ShopLayout.FallbackNameLines)
	return { textSize = baseSize, lines = lines, height = lines * ShopLayout.lineHeight(baseSize), fits = need <= ShopLayout.FallbackNameLines }
end

-- 名前の途中で割れないように、改行する場所を決める（「ZENIIパック（」/「小）」のように割れていた）。
-- 全体が 1 行に入るならそのまま。入らないときは、かっこ（（）()「」【】）の外にある最後の半角スペースを改行にする
-- （両方の行がそれぞれ 1 行に入るときだけ）。そうでなければ元の文字のまま返す
local OPEN_BRACKETS = { ["（"] = true, ["("] = true, ["「"] = true, ["【"] = true }
local CLOSE_BRACKETS = { ["）"] = true, [")"] = true, ["」"] = true, ["】"] = true }

local PACK_PREFIX = "ZENIIパック"

function ShopLayout.breakName(text: string, width: number, textSize: number): string
	if ShopLayout.linesNeeded(text, width, textSize) <= 1 then
		return text
	end
	local depth, best = 0, nil
	for pos, cp in utf8.codes(text) do
		local ch = utf8.char(cp)
		if OPEN_BRACKETS[ch] then
			depth += 1
		elseif CLOSE_BRACKETS[ch] then
			depth = math.max(depth - 1, 0)
		elseif ch == " " and depth == 0 then
			best = pos
		end
	end
	local head, tail
	if best ~= nil then
		head, tail = string.sub(text, 1, best - 1), string.sub(text, best + 1)
	elseif string.sub(text, 1, #PACK_PREFIX) == PACK_PREFIX and #text > #PACK_PREFIX then
		-- スペースなしの「ZENIIパック小」は「ZENIIパック」と「小」の間で割る
		head, tail = PACK_PREFIX, string.sub(text, #PACK_PREFIX + 1)
	else
		return text
	end
	if head == "" or tail == "" then
		return text
	end
	return head .. "\n" .. tail
end

-- breakName で割った 2 行が、それぞれ 1 行に入る文字の大きさ（baseSize から minSize まで 1 ずつ下げる）。無ければ nil
function ShopLayout.brokenNameSize(text: string, width: number, baseSize: number, minSize: number): number?
	for s = baseSize, minSize, -1 do
		local parts = string.split(ShopLayout.breakName(text, width, s), "\n")
		if #parts == 2 and ShopLayout.linesNeeded(parts[1], width, s) <= 1 and ShopLayout.linesNeeded(parts[2], width, s) <= 1 then
			return s
		end
	end
	return nil
end

---------------------------------------------------------------------------
-- 札（タグ）。「不足 あと約18ラウンド」のような長い文字が 1 行で幅 155px になり、カード（128px）をはみ出していた。
-- 札の幅はカードの中身の幅（アイコンがあればその分も引く）までに抑え、入らないときは折り返す／文字を小さくする
---------------------------------------------------------------------------

ShopLayout.TagPadding = 6 -- 札の UIPadding（左右それぞれ）
ShopLayout.TagBaseHeight = 28
ShopLayout.StateIconWidth = 24 + 4 -- 状態の行のアイコン + 間

-- 札の文字が使える幅（maxWidth = 札の最大の幅）
function ShopLayout.tagMaxWidth(innerWidth: number, hasIcon: boolean): number
	return math.max(innerWidth - (if hasIcon then ShopLayout.StateIconWidth else 0), 1)
end

export type TagBox = { textSize: number, height: number, maxWidth: number, wrapped: boolean }

-- 文字を 1 文字ずつ詰めて折り返したときの（行数, 最後の行の文字数）。LineFill をかけた幅で見積もる
function ShopLayout.wrapTail(text: string, width: number, textSize: number): (number, number)
	local usable = math.max(width * ShopLayout.LineFill, textSize)
	local lines, count, used = 1, 0, 0
	for _, cp in utf8.codes(text) do
		local w = ShopLayout.textWidth(utf8.char(cp), textSize)
		if used + w > usable + 1e-9 and count > 0 then
			lines += 1
			count, used = 0, 0
		end
		count += 1
		used += w
	end
	return lines, count
end

ShopLayout.MaxOrphanChars = 2 -- 最後の行がこの文字数以下（「ド」だけ落ちる）なら、文字を小さくして前の行に収める

function ShopLayout.tagBox(text: string, maxWidth: number, baseSize: number, scale: number?): TagBox
	local avail = math.max(maxWidth - ShopLayout.TagPadding * 2, 1)
	local box = ShopLayout.nameBox(text, avail, baseSize, scale)
	local size = box.textSize
	local lines, tail = ShopLayout.wrapTail(text, avail, size)
	if lines > 1 and tail <= ShopLayout.MaxOrphanChars then
		local minSize = ShopLayout.minNameTextSize(scale or 1, baseSize)
		for s = size - 1, minSize, -1 do
			local l, t = ShopLayout.wrapTail(text, avail, s)
			if l == 1 or t > ShopLayout.MaxOrphanChars then
				if l <= lines then
					size, lines = s, l
				end
				break
			end
		end
	end
	local n = math.max(box.lines, lines)
	if size ~= box.textSize then
		n = lines
	end
	-- 1文字ずつの見積もり（wrapTail）が 4 行以上でも、札は最後の手段の 3 行まで（監査 1da0dff 低2）
	n = math.min(n, ShopLayout.FallbackNameLines)
	return {
		textSize = size,
		height = math.max(ShopLayout.TagBaseHeight, n * ShopLayout.lineHeight(size)),
		maxWidth = maxWidth,
		wrapped = n > 1,
	}
end

-- アイコン（飾り）を付けるか。付けると札が折り返すなら付けない（札の文字が読めるほうを優先）
function ShopLayout.stateIconFits(text: string, innerWidth: number, baseSize: number, scale: number?): boolean
	return not ShopLayout.tagBox(text, ShopLayout.tagMaxWidth(innerWidth, true), baseSize, scale).wrapped
end

-- 札の幅の見積もり（パディング込み。maxWidth を超えない）
function ShopLayout.tagWidth(text: string, textSize: number, maxWidth: number): number
	return math.min(ShopLayout.textWidth(text, textSize) + ShopLayout.TagPadding * 2, maxWidth)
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
