--!strict
-- ショップの商品（docs/ui-spec.md §2.3、economy-and-shop.md §2・§3・§6）。純Luau（Roblox API不使用）。
-- 価格はすべて economy-and-shop.md の確定値の引用。ここで新しい価格は作らない。
-- サーバー（ShopService）はこの表の価格だけを使う。クライアントから価格は受け取らない。
-- どの商品も見た目だけ。点数・強さ・当たり判定・投げる性能は変えない。

local GameConfig = require("./GameConfig")

local ShopCatalog = {}

-- category: タブ。"Title" は economy-and-shop.md §6 の "Other"（称号）にあたる
export type Category = "Skin" | "Landing" | "Emote" | "Title"
-- rarity: "Starter" は ui-spec.md §2.3 の【新規提案】。称号はレア度なし（nil）。
-- "Limited" は Robux（Game Pass）で持てる物（purchase-grant-spec.md §4.4）
export type Rarity = "Default" | "Starter" | "Normal" | "Rare" | "Special" | "Limited"

export type ShopEntry = {
	id: string,
	category: Category,
	targetItemId: string?, -- スキンのときだけ（ThrowConfig.Items のキー）
	displayName: string,
	rarity: Rarity?,
	priceCoins: number, -- ZENII の価格。0 = 無料の標準品（最初から所持）。ただし pass がある物は 0 でも無料ではない
	sortOrder: number, -- 同じタブ（スキンは同じ物）の中の並び。安い順
	-- この Game Pass のキー（RobuxProducts の key。"neon_set"）を持っていれば所持。ZENII では買えない。
	-- 所持は保存データに書かず、毎回 Roblox に聞く（purchase-grant-spec.md §4.3・§4.4）
	pass: string?,
}

local function e(
	id: string,
	category: Category,
	target: string?,
	name: string,
	rarity: Rarity?,
	price: number,
	order: number
): ShopEntry
	return {
		id = id,
		category = category,
		targetItemId = target,
		displayName = name,
		rarity = rarity,
		priceCoins = price,
		sortOrder = order,
	}
end

-- Game Pass で持てる物（ZENII では買えない。priceCoins は 0 だが「無料の標準品」ではない）
local function limited(id: string, target: string, name: string, passKey: string): ShopEntry
	local entry = e(id, "Skin", target, name, "Limited", 0, 99)
	entry.pass = passKey
	return entry
end

-- ZENII で買う物（ui-spec.md §2.3 の表の順。economy-and-shop.md §2.2）＋ネオンスキンセットの5つ
ShopCatalog.Entries = {
	e("skin_ball_melon", "Skin", "Ball", "スイカボール", "Starter", 150, 1),
	e("skin_ball_neon", "Skin", "Ball", "ネオンボール", "Rare", 1200, 2),
	e("skin_ball_planet", "Skin", "Ball", "わくせい", "Special", 3000, 3),
	e("skin_bouncer_candy", "Skin", "Bouncer", "キャンディ", "Normal", 300, 1),
	e("skin_bouncer_mirror", "Skin", "Bouncer", "ミラーボール", "Rare", 1200, 2),
	e("skin_beach_dot", "Skin", "BeachBall", "水玉", "Normal", 300, 1),
	e("skin_beach_moon", "Skin", "BeachBall", "おつきさま", "Rare", 1200, 2),
	e("skin_barrel_drum", "Skin", "Barrel", "ドラム缶", "Normal", 300, 1),
	e("skin_barrel_cake", "Skin", "Barrel", "ロールケーキ", "Rare", 1200, 2),
	e("skin_crate_gift", "Skin", "Crate", "プレゼント箱", "Normal", 300, 1),
	e("skin_crate_treasure", "Skin", "Crate", "たからばこ", "Rare", 1200, 2),
	e("land_dust", "Landing", nil, "土けむり", "Default", 0, 1),
	e("land_confetti", "Landing", nil, "紙ふぶき", "Normal", 500, 2),
	e("land_stars", "Landing", nil, "星くず", "Normal", 500, 3),
	e("land_hearts", "Landing", nil, "ハート", "Normal", 500, 4),
	e("land_rainbow", "Landing", nil, "にじ", "Rare", 1500, 5),
	e("land_firework", "Landing", nil, "はなび", "Rare", 1500, 6),
	e("emote_wave", "Emote", nil, "手をふる", "Default", 0, 1),
	e("emote_fistpump", "Emote", nil, "ガッツポーズ", "Normal", 400, 2),
	e("emote_bow", "Emote", nil, "おじぎ", "Normal", 400, 3),
	e("emote_spin", "Emote", nil, "くるくる", "Rare", 1000, 4),
	e("emote_dance", "Emote", nil, "ふっとびダンス", "Rare", 1000, 5),
	e("title_rookie", "Title", nil, "ルーキー", nil, 0, 1),
	e("title_slugger", "Title", nil, "スラッガー", nil, 800, 2),
	e("title_bouncer", "Title", nil, "ボヨンマスター", nil, 800, 3),
	-- ネオンスキンセット（Game Pass "neon_set"。purchase-grant-spec.md §4.1 の【新規提案】。名前・色は差し替えてよい、id は変えない）。
	-- ZENII の「ネオンボール」（skin_ball_neon）とは別の商品。単品では売らない（単品限定スキンの id に neonnight は使わない）
	limited("skin_ball_neonnight", "Ball", "ネオンナイト・ボール", "neon_set"),
	limited("skin_bouncer_neonnight", "Bouncer", "ネオンナイト・はねっこ", "neon_set"),
	limited("skin_beach_neonnight", "BeachBall", "ネオンナイト・ビーチ", "neon_set"),
	limited("skin_barrel_neonnight", "Barrel", "ネオンナイト・タル", "neon_set"),
	limited("skin_crate_neonnight", "Crate", "ネオンナイト・ボックス", "neon_set"),
	-- 単品限定スキン（Game Pass 75 R$。Game Pass のキー = スキンの id）。【決定 2026-11-12】ゴールデンボール 1種
	-- （docs/cosmetic-spec.md §4.3.1・§12 #4）。名前・色・飾りはここ、SkinLooks、RobuxProducts、
	-- GameConfig.Monetization.LimitedSkinPassIds の4か所だけに書く（コードに id は書かない）。
	-- ID が 0 のあいだはショップに出さない（isListed / isRobuxListed）。id に neonnight は使わない
	limited("skin_ball_golden", "Ball", "ゴールデンボール", "skin_ball_golden"),
} :: { ShopEntry }

local byId: { [string]: ShopEntry } = {}
for _, entry in ShopCatalog.Entries do
	byId[entry.id] = entry
end

function ShopCatalog.get(id: any): ShopEntry?
	if type(id) ~= "string" then
		return nil
	end
	return byId[id]
end

-- タブの並び（ui-spec.md §2.2）
ShopCatalog.Tabs = {
	{ key = "Skin", label = "スキン" },
	{ key = "Landing", label = "着地エフェクト" },
	{ key = "Emote", label = "エモート" },
	{ key = "Title", label = "称号" },
	{ key = "Robux", label = "Robux商品" },
}

ShopCatalog.RarityLabel = {
	Default = "標準",
	Starter = "スターター",
	Normal = "ノーマル",
	Rare = "レア",
	Special = "スペシャル",
	Limited = "限定",
} :: { [string]: string }

-- 説明文（ui-spec.md §2.4.1。全スキンに必ず出す）
ShopCatalog.SkinNote = "見た目だけ変わります。性能は同じです"
ShopCatalog.OtherNote = "見た目だけです。点数や強さは変わりません"

-- 無料の標準品（最初から所持）か。Game Pass で持てる物は priceCoins が 0 でも無料ではない
function ShopCatalog.isFree(entry: ShopEntry): boolean
	return entry.pass == nil and entry.priceCoins <= 0
end

-- ショップに出すか（GameConfig.Shop.EffectReady。効果がまだ無いカテゴリは出さない・ZENII で買えない。release-checklist.md I5）。
-- 毎回 GameConfig を読む（true にすればすぐ戻る）。カタログ（Entries・get）からは消さないので、持っている人のデータはそのまま
function ShopCatalog.isCategoryListed(category: any): boolean
	return GameConfig.Shop.EffectReady[category] == true
end

-- Game Pass の物は、その Robux 商品も出すとき（単品限定スキンは本物の ID が入るまで出さない）
function ShopCatalog.isListed(entry: ShopEntry): boolean
	if not ShopCatalog.isCategoryListed(entry.category) then
		return false
	end
	if entry.pass ~= nil then
		local product = ShopCatalog.getRobux(entry.pass)
		return product ~= nil and ShopCatalog.isRobuxListed(product)
	end
	return true
end

-- Robux 商品をショップに出すか。限定スキン（ネオンスキンセット・単品限定）はスキンの効果ができるまで出さない。
-- hideUntilRealId の商品（単品限定スキン）は、本物の ID（1 以上の整数）が入るまで「準備中」でも出さない（cosmetic-spec.md §4.3.1）
function ShopCatalog.isRobuxListed(product: RobuxProduct): boolean
	if product.hideUntilRealId == true then
		local id = product.idOf()
		if not (type(id) == "number" and id >= 1 and id == math.floor(id)) then
			return false
		end
	end
	if product.group == "Limited" then
		return ShopCatalog.isCategoryListed("Skin")
	end
	return true
end

-- ショップに出すタブ（Robux商品タブはいつも出す）
function ShopCatalog.listedTabs(): { { key: string, label: string } }
	local out = {}
	for _, t in ShopCatalog.Tabs do
		if t.key == "Robux" or ShopCatalog.isCategoryListed(t.key) then
			table.insert(out, t)
		end
	end
	return out
end

-- そのタブ（スキンは物ごと）の商品を並び順で返す（ZENII の安い順。Game Pass の物は同じ物の中で最後。economy-and-shop.md §4.1）。
-- ショップに出さない物（isListed が false）は入れない
function ShopCatalog.list(category: Category, targetItemId: string?): { ShopEntry }
	local out = {}
	for _, entry in ShopCatalog.Entries do
		if
			entry.category == category
			and (targetItemId == nil or entry.targetItemId == targetItemId)
			and ShopCatalog.isListed(entry)
		then
			table.insert(out, entry)
		end
	end
	table.sort(out, function(a, b)
		local aPass, bPass = a.pass ~= nil, b.pass ~= nil
		if aPass ~= bPass then
			return bPass
		end
		if a.priceCoins ~= b.priceCoins then
			return a.priceCoins < b.priceCoins
		end
		return a.sortOrder < b.sortOrder
	end)
	return out
end

---------------------------------------------------------------------------
-- Robux 商品（ui-spec.md §2.3・§2.6。economy-and-shop.md §3.1・§3.4）
---------------------------------------------------------------------------

export type RobuxKind = "GamePass" | "Product"
export type RobuxGroup = "Boost" | "Pack" | "Limited"

export type RobuxProduct = {
	key: string, -- ShopPromptRobux の引数
	kind: RobuxKind,
	group: RobuxGroup,
	displayName: string,
	shortDisplayName: string?, -- スマホ幅（Compact）のカードだけで使う短い名前（「Zパック小」等）
	priceRobux: number,
	description: string,
	zenii: number?, -- ZENII パックの枚数
	-- 付与の処理がサーバーにあるか。無い商品は、本物の ID を入れても購入画面を出さない
	-- （Robux を受け取って何も渡さない事故を防ぐ）。ID が 0 のあいだは granted = true でも売らない（ShopLogic.isRobuxForSale）
	granted: boolean,
	idOf: () -> number, -- GameConfig.Monetization から ID を引く（あとで差し替えられるように毎回読む）
	hideUntilRealId: boolean?, -- true なら本物の ID が入るまでショップに出さない（単品限定スキン。isRobuxListed）
}

local M = GameConfig.Monetization

ShopCatalog.RobuxProducts = {
	{
		key = "double_pass",
		kind = "GamePass",
		group = "Boost",
		displayName = "ZENII 2倍パス",
		priceRobux = 199,
		description = "ラウンド報酬の ZENII が2倍（初勝利ボーナスも2倍）。点数・順位は変わりません",
		granted = true,
		idOf = function()
			return M.DoublePassId
		end,
	},
	{
		key = "boost_30m",
		kind = "Product",
		group = "Boost",
		displayName = "30分ZENIIブースト",
		priceRobux = 25,
		description = "30分間、ラウンド報酬の ZENII が1.5倍。2倍パスと重ねても最大2倍",
		granted = true,
		idOf = function()
			return M.BoostProductId
		end,
	},
	{
		key = "pack_s",
		kind = "Product",
		group = "Pack",
		displayName = "ZENIIパック小",
		shortDisplayName = "Zパック小",
		priceRobux = 49,
		description = "ZENII は見た目アイテムにだけ使えます",
		zenii = 500,
		granted = true, -- ProcessReceipt（ReceiptFlow）で付与する
		idOf = function()
			return M.PackSmallProductId
		end,
	},
	{
		key = "pack_m",
		kind = "Product",
		group = "Pack",
		displayName = "ZENIIパック中",
		shortDisplayName = "Zパック中",
		priceRobux = 129,
		description = "ZENII は見た目アイテムにだけ使えます",
		zenii = 1500,
		granted = true,
		idOf = function()
			return M.PackMediumProductId
		end,
	},
	{
		key = "pack_l",
		kind = "Product",
		group = "Pack",
		displayName = "ZENIIパック大",
		shortDisplayName = "Zパック大",
		priceRobux = 299,
		description = "ZENII は見た目アイテムにだけ使えます",
		zenii = 4000,
		granted = true,
		idOf = function()
			return M.PackLargeProductId
		end,
	},
	{
		key = "neon_set",
		kind = "GamePass",
		group = "Limited",
		displayName = "ネオンスキンセット",
		priceRobux = 199,
		description = "5種すべての物に Robux 限定のネオン系スキン（見た目のみ）",
		-- 所持の確認（MonetizationService・PassChecker）と装備の判定は入れたが、スキンを実際に付ける処理（CosmeticService）が
		-- まだ無いので売らない（purchase-grant-spec.md §12 #8「本物の ID で売るのは CosmeticService ができてから」）。
		-- CosmeticService を入れたら true にする
		granted = false,
		idOf = function()
			return M.NeonSetPassId
		end,
	},
	-- 単品限定スキン: ゴールデンボール（cosmetic-spec.md §4.3.1。key = スキンの id）。付ける処理（CosmeticService）と所持の確認は
	-- ネオンスキンセットと同じしくみ。売るのもネオンスキンセットと同じ手順（§6.2 手順 4）で granted = true にする
	{
		key = "skin_ball_golden",
		kind = "GamePass",
		group = "Limited",
		displayName = "ゴールデンボール",
		priceRobux = 75,
		description = "ボールに Robux 限定の金色のスキン（見た目のみ）",
		granted = false,
		hideUntilRealId = true,
		idOf = function()
			return M.LimitedSkinPassIds.skin_ball_golden or 0
		end,
	},
} :: { RobuxProduct }

local robuxByKey: { [string]: RobuxProduct } = {}
for _, p in ShopCatalog.RobuxProducts do
	robuxByKey[p.key] = p
end

function ShopCatalog.getRobux(key: any): RobuxProduct?
	if type(key) ~= "string" then
		return nil
	end
	return robuxByKey[key]
end

---------------------------------------------------------------------------
-- スキンの見た目（docs/cosmetic-spec.md §3.4・§4。economy-and-shop.md §6 の CosmeticDefs にあたる）。
-- 純Luau: Color3 や Enum は使わず、数と文字だけで書く。付けるのはサーバーの CosmeticService だけ。
-- 書いてよい項目は型にある物だけ（透明度・反射・本体の大きさ・形・密度などの物理は書かない。tests/cosmetic_spec が落とす）。
-- 大きさ・位置は本体の Size に対する比（1 = 本体と同じ）。studs になおすのは CosmeticLogic.toStuds。
-- 色・素材はオーナーが差しかえてよい（id は変えない）。差しかえたら tests/cosmetic_spec を通して実機で見え方を確かめる。
---------------------------------------------------------------------------

export type Rgb = { number } -- { r, g, b }（0〜255 の整数）
export type DecoShape = "Ball" | "Block" | "Cylinder"

export type DecoDef = {
	shape: DecoShape,
	size: { number }, -- { x, y, z }。本体の Size に対する比。Ball は3つとも同じ値。Cylinder は X が長さの向き
	offset: { number }?, -- { x, y, z }。本体の中心からの位置（本体比）。nil = 中心
	rotation: { number }?, -- { rx, ry, rz }（度）。CFrame.Angles(math.rad(rx), math.rad(ry), math.rad(rz)) と同じ意味
	color: Rgb,
	material: string, -- AllowedMaterials の名前
}

export type TextureDef = {
	kind: "Decal" | "Texture",
	image: string, -- "rbxassetid://..."（"rbxassetid://0" は未アップロード。そのときは貼らない）
	faces: { string }, -- "Front" / "Back" / "Top" / "Bottom" / "Left" / "Right"（平らな面だけ）
	studsPerTile: number?, -- Texture のときだけ
}

export type SkinLook = {
	body: { color: Rgb, material: string },
	decorations: { DecoDef }, -- 元の見た目の飾りは使わない（置きかえる。§3.5）
	textures: { TextureDef }?,
}

-- 使ってよい素材（§3.1）。Glass・ForceField（すけて見える）は入れない
ShopCatalog.AllowedMaterials = {
	"SmoothPlastic",
	"Plastic",
	"Neon",
	"Metal",
	"Foil",
	"Wood",
	"WoodPlanks",
	"Fabric",
	"Slate",
	"Marble",
	"Granite",
	"Brick",
	"Concrete",
	"DiamondPlate",
	"Ice",
} :: { string }

-- 立方体の角の向き（斜め）の表面（半径 0.5）に中心を置くときの各軸の位置: 0.5 / √3（§3.3）
local DIAG = 0.2887
-- 円柱の X 軸（長さの向き）を斜め (sx, sy, sz)/√3 に向ける回転（度）。
-- CFrame.Angles(0, β, γ) の X 軸は (cosβ·cosγ, sinγ, −sinβ·cosγ) なので γ = sy·asin(1/√3)、β = atan2(−sz, sx)
local function diagRotation(sx: number, sy: number, sz: number): { number }
	return { 0, math.deg(math.atan2(-sz, sx)), sy * 35.2644 }
end

local function ball(d: number, sx: number, sy: number, sz: number, color: Rgb, material: string): DecoDef
	return { shape = "Ball", size = { d, d, d }, offset = { sx * DIAG, sy * DIAG, sz * DIAG }, color = color, material = material }
end

-- 縦の帯（うすい円柱を中心を通る面に置く）。ry / rz で向きを変える（度）
local function band(ry: number, rz: number, color: Rgb, material: string): DecoDef
	return { shape = "Cylinder", size = { 0.04, 1.01, 1.01 }, rotation = { 0, ry, rz }, color = color, material = material }
end

-- タルの胴の帯（x = ±0.3、直径 1.02）
local function barrelBands(color: Rgb, material: string): { DecoDef }
	local out = {}
	for _, sign in { 1, -1 } do
		table.insert(out, { shape = "Cylinder", size = { 0.06, 1.02, 1.02 }, offset = { sign * 0.3, 0, 0 }, color = color, material = material })
	end
	return out
end

-- 木箱の枠 12本（元の枠と同じ位置。太さ 0.07、長さ 1.012、辺の位置 0.472）
local function crateFrame(color: Rgb, material: string): { DecoDef }
	local t, len, h = 0.07, 1.012, 0.472
	local out = {}
	for _, a in { -1, 1 } do
		for _, b in { -1, 1 } do
			table.insert(out, { shape = "Block", size = { len, t, t }, offset = { 0, a * h, b * h }, color = color, material = material })
			table.insert(out, { shape = "Block", size = { t, len, t }, offset = { a * h, 0, b * h }, color = color, material = material })
			table.insert(out, { shape = "Block", size = { t, t, len }, offset = { a * h, b * h, 0 }, color = color, material = material })
		end
	end
	return out
end

local RED, BLUE, YELLOW, GREEN = { 230, 60, 60 }, { 50, 110, 230 }, { 250, 200, 40 }, { 60, 180, 80 }
local GOLD = { 230, 180, 40 }
local NEON_YELLOW = { 255, 230, 40 }

-- キー = スキンの id（Entries の category = "Skin" と同じ集合。tests/cosmetic_spec で確かめる）
ShopCatalog.SkinLooks = {
	-- ZENII のスキン 11種（§4.1）
	skin_ball_melon = {
		body = { color = { 60, 170, 70 }, material = "SmoothPlastic" },
		decorations = {
			band(0, 0, { 20, 90, 35 }, "SmoothPlastic"),
			band(60, 0, { 20, 90, 35 }, "SmoothPlastic"),
			band(120, 0, { 20, 90, 35 }, "SmoothPlastic"),
		},
	},
	skin_ball_neon = {
		body = { color = { 80, 220, 255 }, material = "Neon" },
		decorations = {},
	},
	skin_ball_planet = {
		body = { color = { 130, 70, 200 }, material = "SmoothPlastic" },
		decorations = {
			band(0, 90, { 230, 190, 110 }, "SmoothPlastic"), -- 赤道
			-- 上下のしま: その高さ（y = ±0.2）の球の太さ × 1.01 = 2·√(0.5² − 0.2²) × 1.01 ≒ 0.926
			{ shape = "Cylinder", size = { 0.04, 0.926, 0.926 }, offset = { 0, 0.2, 0 }, rotation = { 0, 0, 90 }, color = { 190, 160, 240 }, material = "SmoothPlastic" },
			{ shape = "Cylinder", size = { 0.04, 0.926, 0.926 }, offset = { 0, -0.2, 0 }, rotation = { 0, 0, 90 }, color = { 190, 160, 240 }, material = "SmoothPlastic" },
		},
	},
	skin_bouncer_candy = {
		body = { color = { 255, 120, 180 }, material = "SmoothPlastic" },
		decorations = {
			-- 棒: 斜め下 (1, −1, 1) の向き、中心は本体の中心から 0.55（各軸 0.55/√3 ≒ 0.3175）
			{ shape = "Cylinder", size = { 0.42, 0.12, 0.12 }, offset = { 0.3175, -0.3175, 0.3175 }, rotation = diagRotation(1, -1, 1), color = { 250, 250, 250 }, material = "SmoothPlastic" },
			-- うず（ななめの白い帯 2本）
			band(0, 30, { 250, 250, 250 }, "SmoothPlastic"),
			band(90, 30, { 250, 250, 250 }, "SmoothPlastic"),
		},
	},
	skin_bouncer_mirror = {
		body = { color = { 200, 205, 215 }, material = "Foil" }, -- Reflectance は使わない
		decorations = {},
	},
	skin_beach_dot = {
		body = { color = { 245, 245, 245 }, material = "SmoothPlastic" },
		decorations = {
			-- 斜め 8 か所の表面に半分うめた球（§3.3）。同じ色は反対側に置く
			ball(0.28, 1, 1, 1, RED, "SmoothPlastic"),
			ball(0.28, -1, -1, -1, RED, "SmoothPlastic"),
			ball(0.28, -1, 1, 1, BLUE, "SmoothPlastic"),
			ball(0.28, 1, -1, -1, BLUE, "SmoothPlastic"),
			ball(0.28, 1, 1, -1, YELLOW, "SmoothPlastic"),
			ball(0.28, -1, -1, 1, YELLOW, "SmoothPlastic"),
			ball(0.28, -1, 1, -1, GREEN, "SmoothPlastic"),
			ball(0.28, 1, -1, 1, GREEN, "SmoothPlastic"),
		},
	},
	skin_beach_moon = {
		body = { color = { 250, 235, 150 }, material = "SmoothPlastic" },
		-- クレーター: うすい円柱（直径 0.2・厚さ 0.05）を、斜めの表面 4 か所に表面の向き（X 軸を外向き）で置く
		decorations = (function(): { DecoDef }
			local out = {}
			for _, s in { { 1, 1, 1 }, { -1, 1, -1 }, { 1, -1, -1 }, { -1, -1, 1 } } do
				table.insert(out, {
					shape = "Cylinder",
					size = { 0.05, 0.2, 0.2 },
					offset = { s[1] * DIAG, s[2] * DIAG, s[3] * DIAG },
					rotation = diagRotation(s[1], s[2], s[3]),
					color = { 150, 150, 150 },
					material = "Slate",
				} :: DecoDef)
			end
			return out
		end)(),
	},
	skin_barrel_drum = {
		body = { color = { 120, 125, 130 }, material = "Metal" },
		decorations = barrelBands({ 70, 72, 75 }, "Metal"),
	},
	skin_barrel_cake = {
		body = { color = { 150, 95, 50 }, material = "Fabric" },
		decorations = {
			-- 両端の白い円（端の面から 0.01 × 2.5 = 0.025 studs だけ出す）
			{ shape = "Cylinder", size = { 0.02, 0.85, 0.85 }, offset = { 0.5, 0, 0 }, color = { 250, 245, 235 }, material = "SmoothPlastic" },
			{ shape = "Cylinder", size = { 0.02, 0.85, 0.85 }, offset = { -0.5, 0, 0 }, color = { 250, 245, 235 }, material = "SmoothPlastic" },
		},
	},
	skin_crate_gift = {
		body = { color = { 210, 40, 50 }, material = "SmoothPlastic" },
		decorations = {
			-- リボン 2本（4つの面をぐるっと回る）
			{ shape = "Block", size = { 1.02, 1.02, 0.12 }, color = { 255, 210, 40 }, material = "SmoothPlastic" },
			{ shape = "Block", size = { 0.12, 1.02, 1.02 }, color = { 255, 210, 40 }, material = "SmoothPlastic" },
		},
	},
	skin_crate_treasure = {
		body = { color = { 110, 70, 35 }, material = "WoodPlanks" },
		decorations = crateFrame(GOLD, "Foil"),
	},

	-- ネオンナイト 5種（§4.2。Game Pass neon_set）
	skin_ball_neonnight = {
		body = { color = { 255, 40, 200 }, material = "Neon" },
		decorations = { band(0, 90, NEON_YELLOW, "Neon") }, -- 赤道の帯
	},
	skin_bouncer_neonnight = {
		body = { color = { 150, 255, 60 }, material = "Neon" },
		decorations = {
			-- 白い小さい球を斜めの表面 3 か所に半分うめる（本体の中に入れると見えないため。§4.2 の変更提案）
			ball(0.28, 1, 1, 1, { 255, 255, 255 }, "Neon"),
			ball(0.28, -1, 1, -1, { 255, 255, 255 }, "Neon"),
			ball(0.28, 1, -1, -1, { 255, 255, 255 }, "Neon"),
		},
	},
	skin_beach_neonnight = {
		body = { color = { 255, 140, 30 }, material = "Neon" },
		decorations = {
			band(0, 0, { 60, 220, 255 }, "Neon"),
			band(90, 0, { 60, 220, 255 }, "Neon"),
		},
	},
	skin_barrel_neonnight = {
		body = { color = { 140, 50, 255 }, material = "Neon" },
		decorations = barrelBands({ 255, 80, 180 }, "Neon"),
	},
	skin_crate_neonnight = {
		body = { color = { 40, 90, 255 }, material = "Neon" },
		decorations = crateFrame(NEON_YELLOW, "Neon"),
	},

	-- 単品限定スキン（§4.3.1。Game Pass skin_ball_golden）
	skin_ball_golden = {
		body = { color = { 255, 195, 40 }, material = "Foil" },
		decorations = {
			-- 白い小さい球（星）直径 0.24 を斜めの表面 4 か所に半分うめる（§3.3。外形は各軸 0.2887 + 0.12 = 0.409 < 0.5）
			ball(0.24, 1, 1, 1, { 255, 255, 255 }, "Neon"),
			ball(0.24, -1, 1, -1, { 255, 255, 255 }, "Neon"),
			ball(0.24, 1, -1, -1, { 255, 255, 255 }, "Neon"),
			ball(0.24, -1, -1, 1, { 255, 255, 255 }, "Neon"),
		},
	},
} :: { [string]: SkinLook }

return ShopCatalog
