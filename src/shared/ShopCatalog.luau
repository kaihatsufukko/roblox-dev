--!strict
-- ショップの商品（docs/ui-spec.md §2.3、economy-and-shop.md §2・§3・§6）。純Luau（Roblox API不使用）。
-- 価格はすべて economy-and-shop.md の確定値の引用。ここで新しい価格は作らない。
-- サーバー（ShopService）はこの表の価格だけを使う。クライアントから価格は受け取らない。
-- どの商品も見た目だけ。点数・強さ・当たり判定・投げる性能は変えない。

local GameConfig = require("./GameConfig")

local ShopCatalog = {}

-- category: タブ。"Title" は economy-and-shop.md §6 の "Other"（称号）にあたる
export type Category = "Skin" | "Landing" | "Emote" | "Title"
-- rarity: "Starter" は ui-spec.md §2.3 の【新規提案】。称号はレア度なし（nil）
export type Rarity = "Default" | "Starter" | "Normal" | "Rare" | "Special"

export type ShopEntry = {
	id: string,
	category: Category,
	targetItemId: string?, -- スキンのときだけ（ThrowConfig.Items のキー）
	displayName: string,
	rarity: Rarity?,
	priceCoins: number, -- ZENII の価格。0 = 無料の標準品（最初から所持）
	sortOrder: number, -- 同じタブ（スキンは同じ物）の中の並び。安い順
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

-- ZENII で買う物（ui-spec.md §2.3 の表の順。economy-and-shop.md §2.2）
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
} :: { [string]: string }

-- 説明文（ui-spec.md §2.4.1。全スキンに必ず出す）
ShopCatalog.SkinNote = "見た目だけ変わります。性能は同じです"
ShopCatalog.OtherNote = "見た目だけです。点数や強さは変わりません"

-- そのタブ（スキンは物ごと）の商品を並び順で返す
function ShopCatalog.list(category: Category, targetItemId: string?): { ShopEntry }
	local out = {}
	for _, entry in ShopCatalog.Entries do
		if entry.category == category and (targetItemId == nil or entry.targetItemId == targetItemId) then
			table.insert(out, entry)
		end
	end
	table.sort(out, function(a, b)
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
	-- （Robux を受け取って何も渡さない事故を防ぐ）。パックとネオンスキンセットは付与処理が未実装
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
		granted = false,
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
		granted = false,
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
		granted = false,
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
