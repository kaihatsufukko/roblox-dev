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

function ShopCatalog.isListed(entry: ShopEntry): boolean
	return ShopCatalog.isCategoryListed(entry.category)
end

-- Robux 商品をショップに出すか。限定スキン（ネオンスキンセット）はスキンの効果ができるまで出さない
function ShopCatalog.isRobuxListed(product: RobuxProduct): boolean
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
	priceRobux: number,
	description: string,
	zenii: number?, -- ZENII パックの枚数
	-- 付与の処理がサーバーにあるか。無い商品は、本物の ID を入れても購入画面を出さない
	-- （Robux を受け取って何も渡さない事故を防ぐ）。ID が 0 のあいだは granted = true でも売らない（ShopLogic.isRobuxForSale）
	granted: boolean,
	idOf: () -> number, -- GameConfig.Monetization から ID を引く（あとで差し替えられるように毎回読む）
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
		displayName = "ZENIIパック（小）",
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
		displayName = "ZENIIパック（中）",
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
		displayName = "ZENIIパック（大）",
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

return ShopCatalog
