--!strict
-- プレイヤーの保存データの形と、報酬の加算（純Luau、Roblox API不使用）。
-- DataService がこのテーブルをそのまま UpdateAsync で保存する（「数値・文字列・配列だけ」で作る）。
-- 項目を足したら Version を上げ、DataLogic.validateProfile / mergeDefaults も直す。

local RewardLogic = require("./RewardLogic")

export type Profile = {
	version: number,
	zenii: number,
	lastFirstWinDay: number, -- 初勝利ボーナスを最後に受け取った日（RewardLogic.dayKey）。未受け取りは -1
	recentRewards: { number }, -- 直近の通常報酬（初勝利を除く、最大 RecentRewardsMax 件。ショップの「あと約Nラウンド」用）
	roundsPlayed: number,
	boostExpiresAt: number, -- 30分ZENIIブーストの有効期限（os.time の秒）。0 = なし（v2 で追加）
	purchaseIds: { string }, -- 付与済みの Developer Product の PurchaseId（古い順、最大 PurchaseIdsMax 件。二重付与防止。v3 で追加）
	-- 以下 v4 で追加（docs/ui-spec.md §5.2「保存データの追加」。仕様書では v3 と書いているが、v3 は purchaseIds で使用済み）
	owned: { string }, -- ZENII で買った商品の id（買った順）。無料の標準品（価格 0）は入れない（ShopLogic.isOwned が常に所持扱い）
	equippedSkins: { [string]: string }, -- 物の id（ThrowConfig.Items のキー）-> スキンの id。無い物は元の見た目
	equippedLanding: string, -- 着地エフェクトの id
	equippedTitle: string, -- 称号の id
}

local ProfileLogic = {}

-- 1: 最初の形 / 2: boostExpiresAt を追加 / 3: purchaseIds を追加 / 4: 所持品と装備（owned, equipped*）を追加
ProfileLogic.Version = 4
ProfileLogic.RecentRewardsMax = 10
ProfileLogic.PurchaseIdsMax = 50 -- 覚えておく PurchaseId の件数（超えたら古いものから捨てる）
ProfileLogic.PurchaseIdMaxLength = 128 -- PurchaseId として受け付ける文字数の上限（検証用）
ProfileLogic.ItemIdMaxLength = 64 -- 商品 id として受け付ける文字数の上限（検証用。ShopPurchase の引数と同じ）
ProfileLogic.OwnedMax = 500 -- 所持品の件数の上限（検証用。これより多いデータは壊れているとみなす）
ProfileLogic.DefaultLanding = "land_dust" -- 最初から装備している着地エフェクト（ShopCatalog の無料品）
ProfileLogic.DefaultTitle = "title_rookie" -- 最初から装備している称号（ShopCatalog の無料品）

function ProfileLogic.new(): Profile
	return {
		version = ProfileLogic.Version,
		zenii = 0,
		lastFirstWinDay = -1,
		recentRewards = {},
		roundsPlayed = 0,
		boostExpiresAt = 0,
		purchaseIds = {},
		owned = {},
		equippedSkins = {},
		equippedLanding = ProfileLogic.DefaultLanding,
		equippedTitle = ProfileLogic.DefaultTitle,
	}
end

function ProfileLogic.isFirstWinAvailable(profile: Profile, day: number): boolean
	return profile.lastFirstWinDay ~= day
end

-- 報酬を加算する。新しい残高を返す。
function ProfileLogic.applyReward(profile: Profile, breakdown: RewardLogic.RewardBreakdown, day: number): number
	local total = math.max(0, breakdown.total)
	profile.zenii += total
	profile.roundsPlayed += 1
	if breakdown.firstWin > 0 then
		profile.lastFirstWinDay = day
	end
	-- 通常分 = 倍率をかける前の合計から初勝利を除いて、同じ係数・倍率をかけた値
	local normal = RewardLogic.applyMultipliers(breakdown.base - breakdown.firstWin, breakdown.privateFactor, breakdown.multiplier)
	table.insert(profile.recentRewards, math.max(0, normal))
	while #profile.recentRewards > ProfileLogic.RecentRewardsMax do
		table.remove(profile.recentRewards, 1)
	end
	return profile.zenii
end

return ProfileLogic
