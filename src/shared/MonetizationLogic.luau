--!strict
-- ZENII 2倍パス・30分ブーストの純粋な判定（economy-and-shop.md §3.4）。純Luau（Roblox API不使用）。
-- 倍率は ZENII の支給額だけ（RewardLogic.compute の hasDoublePass / boostActive）。点数・順位には使わない。

local GameConfig = require("./GameConfig")
local ProfileLogic = require("./ProfileLogic")

local MonetizationLogic = {}

-- 仮 ID（0 や未設定）ではないか。仮 ID の商品は「所持なし」「売らない」
function MonetizationLogic.isRealId(id: any): boolean
	return type(id) == "number" and id == id and id > 0 and id ~= math.huge and math.floor(id) == id
end

-- ブーストが今有効か（期限は os.time の秒）
function MonetizationLogic.isBoostActive(profile: ProfileLogic.Profile, now: number): boolean
	return profile.boostExpiresAt > now
end

-- ブーストの残り秒数（0 = なし）
function MonetizationLogic.boostRemaining(profile: ProfileLogic.Profile, now: number): number
	return math.max(0, profile.boostExpiresAt - now)
end

-- ブーストを買えるか／適用してよいか。2倍パス所持者には売らない（上限が2倍なので意味がない）
function MonetizationLogic.canBuyBoost(hasDoublePass: boolean, boostProductId: any?): boolean
	local id = if boostProductId == nil then GameConfig.Monetization.BoostProductId else boostProductId
	return not hasDoublePass and MonetizationLogic.isRealId(id)
end

-- ブーストを適用する。有効中なら今の期限から延長、切れていれば今から。新しい期限を返す
function MonetizationLogic.extendBoost(profile: ProfileLogic.Profile, now: number, seconds: number?): number
	local add = seconds or GameConfig.Monetization.BoostDurationSeconds
	local from = math.max(profile.boostExpiresAt, math.floor(now))
	profile.boostExpiresAt = from + math.max(0, math.floor(add))
	return profile.boostExpiresAt
end

-- RewardLogic に渡す倍率フラグ
function MonetizationLogic.multiplierFlags(
	hasDoublePass: boolean,
	profile: ProfileLogic.Profile?,
	now: number
): { hasDoublePass: boolean, boostActive: boolean }
	local boost = profile ~= nil and MonetizationLogic.isBoostActive(profile, now)
	return { hasDoublePass = hasDoublePass, boostActive = boost }
end

return MonetizationLogic
