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
}

local ProfileLogic = {}

-- 1: 最初の形 / 2: boostExpiresAt を追加 / 3: purchaseIds を追加
ProfileLogic.Version = 3
ProfileLogic.RecentRewardsMax = 10
ProfileLogic.PurchaseIdsMax = 50 -- 覚えておく PurchaseId の件数（超えたら古いものから捨てる）
ProfileLogic.PurchaseIdMaxLength = 128 -- PurchaseId として受け付ける文字数の上限（検証用）

function ProfileLogic.new(): Profile
	return {
		version = ProfileLogic.Version,
		zenii = 0,
		lastFirstWinDay = -1,
		recentRewards = {},
		roundsPlayed = 0,
		boostExpiresAt = 0,
		purchaseIds = {},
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
