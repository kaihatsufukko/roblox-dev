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

	H.section("ShopLayout: 札（タグ）がカードの幅をはみ出さない")
	do
		local cardW, inner = 128, 128 - ShopLayout.CardPadding * 2
		local texts = { "不足 あと約18ラウンド", "所持（エモートで使えます）", "装備中", "使えません", "確認中…" }
		for _, scale in { 0.86, 1, 1.25 } do
			for _, wantIcon in { true, false } do
				for _, t in texts do
					-- ShopController と同じ: アイコンを付けると折り返すときはアイコンを出さない
					local hasIcon = wantIcon and ShopLayout.stateIconFits(t, inner, 21, scale)
					local maxW = ShopLayout.tagMaxWidth(inner, hasIcon)
					local box = ShopLayout.tagBox(t, maxW, 21, scale)
					local iconW = if hasIcon then ShopLayout.StateIconWidth else 0
					local lines = ShopLayout.linesNeeded(t, maxW - ShopLayout.TagPadding * 2, box.textSize)
					local w = ShopLayout.tagWidth(t, box.textSize, maxW)
					check(`幅128 {t}（アイコン{hasIcon}・scale {scale}）: 札の幅 + アイコンがカードの中身に収まる`, w + iconW <= inner + 1e-9, `{w}`)
					check(`幅128 {t}（アイコン{hasIcon}・scale {scale}）: 全部見える（折り返しを含め {lines} 行、高さ {box.height}）`,
						box.height >= lines * ShopLayout.lineHeight(box.textSize) and lines <= ShopLayout.FallbackNameLines)
				end
			end
		end
		-- 前: 1 行のままだと 155px 前後（はみ出していた）
		check("前の作り: 「不足 あと約18ラウンド」を 1 行にするとカードより広い", ShopLayout.textWidth("不足 あと約18ラウンド", 21) + 12 > cardW)
		eq("短い札は今まで通り高さ 28", ShopLayout.tagBox("所持", ShopLayout.tagMaxWidth(inner, false), 21, 1).height, 28)
		-- 最後の行に 1〜2 文字だけ残らない（「ド」だけ次の行に落ちない）
		for _, inner2 in { 112, 130, 148 } do
			for _, scale in { 0.86, 1, 1.25 } do
				for _, wantIcon in { true, false } do
					local t = "不足 あと約18ラウンド"
					local hasIcon = wantIcon and ShopLayout.stateIconFits(t, inner2, 21, scale)
					local maxW = ShopLayout.tagMaxWidth(inner2, hasIcon)
					local box = ShopLayout.tagBox(t, maxW, 21, scale)
					local lines, tail = ShopLayout.wrapTail(t, maxW - ShopLayout.TagPadding * 2, box.textSize)
					check(`孤立文字なし 幅{inner2}・icon{hasIcon}・scale {scale}（size {box.textSize}, {lines}行, 最終行{tail}文字）`,
						lines == 1 or tail > ShopLayout.MaxOrphanChars or box.textSize == ShopLayout.minNameTextSize(scale, 21))
					check(`孤立回避後も全部入る 幅{inner2}・icon{hasIcon}・scale {scale}`, box.height >= lines * ShopLayout.lineHeight(box.textSize))
				end
			end
		end
		do
			-- 8文字のうち7文字しか入らない幅: 21px だと最後の1文字だけ落ちる
			local w = 21 * 7 / ShopLayout.LineFill + 0.1
			local lines0, tail0 = ShopLayout.wrapTail("あいうえおかきく", w, 21)
			eq("見積もり: 行数", lines0, 2)
			eq("見積もり: 最後の行は1文字", tail0, 1)
			local b = ShopLayout.tagBox("あいうえおかきく", w + ShopLayout.TagPadding * 2, 21, 1)
			local l2, t2 = ShopLayout.wrapTail("あいうえおかきく", w, b.textSize)
			check("1文字だけ落ちるときは文字を小さくして収める", b.textSize < 21 and (l2 == 1 or t2 > 2), `size {b.textSize} {l2} {t2}`)
		end
		local src = fs.readFile("src/client/ShopController.luau")
		check("ShopController: 札の最大幅を渡す（UISizeConstraint + TextWrapped）", string.find(src, "ShopLayout.tagBox(", 1, true) ~= nil
			and string.find(src, 'Instance.new("UISizeConstraint")', 1, true) ~= nil)
	end

	H.section("ShopLayout: スマホ横向き（801×413 など）で 1行目のカードが一覧に収まる")
	do
		local ShopCatalog = require("../src/shared/ShopCatalog")
		local allNames: { string } = {}
		for _, e in ShopCatalog.Entries do
			table.insert(allNames, e.displayName)
		end
		for _, p in ShopCatalog.RobuxProducts do
			table.insert(allNames, p.displayName)
		end
		-- 一番高い名前の行（その画面で）
		local function maxNameHeight(g: ShopLayout.Geometry, base: number): number
			local h = 0
			for _, n in allNames do
				h = math.max(h, ShopLayout.nameBox(n, g.cardInnerWidth, base, g.scale).height)
			end
			return h
		end

		local g = ShopLayout.geometry(801, 413)
		eq("801×413 は Compact", g.layout, "Compact")
		check("801×413 は横向き（short）", g.short and not g.portrait)
		check("844×390 も short", ShopLayout.geometry(844, 390).short)
		check("縦（390×844）は short でない", not ShopLayout.geometry(390, 844).short)
		check("PC（1280×720）は short でない", not ShopLayout.geometry(1280, 720).short)
		eq("short のときだけ絵を低く", ShopLayout.previewHeight("Compact", true), 36)
		eq("short でない Compact の絵はそのまま", ShopLayout.previewHeight("Compact", false), 56)
		eq("short の一覧はタブの行の下から", ShopLayout.listTop(true), ShopLayout.ShortListTop)
		eq("short でないときは今のまま", ShopLayout.listTop(false), 132)
		eq("short でないパネルの高さは今のまま", ShopLayout.panelHeightScale(false), 0.86)

		-- 前の作り（タブが2行目・パネル 0.86・絵 56・名前 1行）では 801×413 で 1行目のカードが入らなかった
		do
			local rootH = 413 / g.scale
			local oldList = rootH * 0.86 - 24 - 132
			local oldCard = ShopLayout.cardHeight({ 28, 56, 26, 29, 28 })
			check("前の作り: 801×413 で 1行目のカードの下が切れていた", ShopLayout.SectionHeaderHeight + ShopLayout.ListGap + oldCard > oldList, `{oldCard} vs {oldList}`)
		end

		-- 今の作り: 小見出し + 1行目のカード（一番高いもの）が一覧の見える高さに収まる
		for _, s in { { 801, 413 }, { 844, 390 }, { 800, 360 }, { 667, 375 }, { 932, 430 }, { 896, 414 } } do
			local gs = ShopLayout.geometry(s[1], s[2])
			local nameH = maxNameHeight(gs, 21)
			local item = ShopLayout.cardHeight({ 28, ShopLayout.previewHeight(gs.layout, gs.short), nameH, math.ceil(24 * 1.2), 28 })
			local robux = ShopLayout.cardHeight({ nameH, math.ceil(24 * 1.2), 30, 28 }) -- パック（名前・枚数・値段・札）
			local boost = ShopLayout.cardHeight({ nameH, 30, 26, 28 }) -- ブースト（名前・値段・残り時間・札）
			local need = ShopLayout.SectionHeaderHeight + ShopLayout.ListGap + math.max(item, robux, boost)
			check(`{s[1]}×{s[2]}: 1行目のカード全体が見える`, need <= gs.listHeight, `{need} > {string.format("%.1f", gs.listHeight)}`)
		end

		-- 名前は … で切れない（801×413・844×390 は 2 行まで。狭い画面でも 3 行までで全部見える）
		for _, s in { { 801, 413 }, { 844, 390 }, { 932, 430 }, { 1280, 720 }, { 1920, 1080 } } do
			local gs = ShopLayout.geometry(s[1], s[2])
			local base = if gs.layout == "Compact" then 21 else 22
			local bad = ""
			for _, n in allNames do
				local box = ShopLayout.nameBox(n, gs.cardInnerWidth, base, gs.scale)
				if not box.fits or box.lines > 2 then
					bad ..= n .. " "
				end
				if box.textSize * gs.scale < ShopLayout.MinRealTextSize - 1e-9 then
					bad ..= `{n}(小さすぎ) `
				end
			end
			check(`{s[1]}×{s[2]}: 名前は全部 2 行までで見える（実際の文字 18px 以上）`, bad == "", bad)
		end
		for _, s in { { 667, 375 }, { 390, 844 }, { 375, 667 } } do
			local gs = ShopLayout.geometry(s[1], s[2])
			local bad = ""
			for _, n in allNames do
				local box = ShopLayout.nameBox(n, gs.cardInnerWidth, 21, gs.scale)
				if not box.fits then
					bad ..= n .. " "
				end
			end
			check(`{s[1]}×{s[2]}（狭い）: 名前は … で切れない（3 行まで）`, bad == "", bad)
		end
		do
			local box = ShopLayout.nameBox("30分ZENIIブースト", g.cardInnerWidth, 21, g.scale)
			check("「30分ZENIIブースト」は 801×413 で 2 行・切れない", box.fits and box.lines == 2, `{box.lines} 行 {box.textSize}`)
			local one = ShopLayout.nameBox("キャンディ", g.cardInnerWidth, 21, g.scale)
			eq("短い名前は 1 行（カードを高くしない）", one.lines, 1)
			eq("1 行の高さは前と同じ 26", one.height, 26)
		end
		eq("minNameTextSize: scale 1 -> 18", ShopLayout.minNameTextSize(1, 21), 18)
		eq("minNameTextSize: scale 0.86 -> 21（小さくしない）", ShopLayout.minNameTextSize(0.86, 21), 21)
		check("textWidth: 日本語は英数字より広い", ShopLayout.textWidth("あ", 20) > ShopLayout.textWidth("a", 20))
		eq("linesNeeded 空でも 1", ShopLayout.linesNeeded("", 100, 21), 1)

		-- スクロールの印
		check("scroll hint: 下に残りあり", ShopLayout.showScrollHint(1000, 250, 0))
		check("scroll hint: 一番下では出さない", not ShopLayout.showScrollHint(1000, 250, 750))
		check("scroll hint: 中身が短いときは出さない", not ShopLayout.showScrollHint(200, 250, 0))
		check("short はスクロールバーを太く", ShopLayout.scrollBarThickness(true) > ShopLayout.scrollBarThickness(false))

		-- ShopController がこの計算を使っていること
		local src = fs.readFile("src/client/ShopController.luau")
		check("ShopController: 名前は nameBox で折り返す（TextWrapped）", string.find(src, "ShopLayout.nameBox(", 1, true) ~= nil and string.find(src, "name.TextWrapped = true", 1, true) ~= nil)
		check("ShopController: 絵の高さに short を渡す", string.find(src, "ShopLayout.previewHeight(layout, geo.short)", 1, true) ~= nil)
		check("ShopController: 一覧の上端は listTop(short)", string.find(src, "ShopLayout.listTop(short)", 1, true) ~= nil)
		check("ShopController: 「▼ 下にもあります」を出す", string.find(src, "ShopLayout.showScrollHint(", 1, true) ~= nil)
		check("ShopController: 向きが変わったら置き直す", string.find(src, 'GetPropertyChangedSignal("ViewportSize")', 1, true) ~= nil)
		-- UiUtil.scaleFor と同じ式（ずれると計算が合わなくなる）
		local ui = fs.readFile("src/client/UiUtil.luau")
		check("UiUtil.scaleFor と同じ基準（844×390 / 1280×720・0.86〜1.25）", string.find(ui, "Vector2.new(844, 390) else Vector2.new(1280, 720)", 1, true) ~= nil
			and string.find(ui, "0.86, 1.25", 1, true) ~= nil and string.find(ui, "< 500", 1, true) ~= nil)
	end
end
