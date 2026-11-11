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

-- 2倍パスの所持状態。確認に失敗した・まだ確認していないときは "Unknown"（「持っていない」とは区別する。監査 c4596c9 中2）
export type PassState = "Owned" | "NotOwned" | "Unknown"

-- キャッシュ（true / false / nil = 未確認）から所持状態を決める。仮 ID の間は "NotOwned"
function MonetizationLogic.passState(cached: boolean?, passId: any?): PassState
	local id = if passId == nil then GameConfig.Monetization.DoublePassId else passId
	if not MonetizationLogic.isRealId(id) then
		return "NotOwned"
	end
	if cached == nil then
		return "Unknown"
	end
	return if cached then "Owned" else "NotOwned"
end

-- 確認結果をキャッシュに入れるときの値。すでに true（購入直後など）なら、遅れて返ってきた false で消さない
function MonetizationLogic.mergePassCheck(cached: boolean?, result: boolean): boolean
	return cached == true or result
end

-- ブーストの購入画面を出してよいか。「持っていない」と確認できたときだけ（"Unknown" では出さない）。
-- dataReady = プロフィールが読み込み済み（保存できる）
function MonetizationLogic.canPromptBoost(state: PassState, dataReady: boolean, boostProductId: any?): boolean
	return state == "NotOwned" and dataReady and MonetizationLogic.canBuyBoost(false, boostProductId)
end

-- 報酬の倍率で「2倍パスあり」とするか（"Unknown" は「持っていない」扱い）
function MonetizationLogic.passForReward(state: PassState): boolean
	return state == "Owned"
end

-- 2倍パスの差額（Profile.pendingPassBonus）を精算する。
--   "Owned"   : ZENII に足して 0 に戻す（足した額を返す）
--   "NotOwned": 0 に捨てる（0 を返す）
--   "Unknown" : 何もしない（0 を返す）
-- 2つ目の戻り値 = プロフィールを書き換えたか（保存が必要か）。足すのと 0 に戻すのを同時に行うので、
-- 同じプロフィールで2回呼んでも二重には足さない（保存はこの2つが必ず一緒に書かれる）
function MonetizationLogic.settlePendingPassBonus(profile: ProfileLogic.Profile, state: PassState): (number, boolean)
	local pending = profile.pendingPassBonus
	if state == "Unknown" or pending <= 0 then
		return 0, false
	end
	profile.pendingPassBonus = 0
	if state == "Owned" then
		profile.zenii += pending
		return pending, true
	end
	return 0, true
end

-- その PurchaseId をもう付与したか
function MonetizationLogic.hasPurchase(profile: ProfileLogic.Profile, purchaseId: string): boolean
	return table.find(profile.purchaseIds, purchaseId) ~= nil
end

local function isValidPurchaseId(v: any): boolean
	return type(v) == "string" and #v > 0 and #v <= ProfileLogic.PurchaseIdMaxLength
end

-- ProcessReceipt でどうするか（2倍パスの所持は見ない: 所持者の購入も断らず付与する）
--   "AlreadyGranted": この PurchaseId は付与済み（保存済みのプロフィールにある）-> PurchaseGranted
--   "Apply"         : 付与して保存する。保存が成功したら PurchaseGranted
--   "Retry"         : NotProcessedYet（reason: "bad_purchase_id" / "unknown_product" / "not_loaded"）
export type ReceiptAction = "AlreadyGranted" | "Apply" | "Retry"
function MonetizationLogic.receiptAction(
	productId: any,
	purchaseId: any,
	profile: ProfileLogic.Profile?,
	canSave: boolean,
	boostProductId: any?
): (ReceiptAction, string?)
	if not isValidPurchaseId(purchaseId) then
		return "Retry", "bad_purchase_id"
	end
	local boostId = if boostProductId == nil then GameConfig.Monetization.BoostProductId else boostProductId
	if not MonetizationLogic.isRealId(boostId) or productId ~= boostId then
		return "Retry", "unknown_product"
	end
	if profile == nil or not canSave then
		return "Retry", "not_loaded"
	end
	if MonetizationLogic.hasPurchase(profile, purchaseId) then
		return "AlreadyGranted", nil
	end
	return "Apply", nil
end

-- 取り消し用の情報（applyBoostPurchase が返す）
export type PurchaseUndo = { purchaseId: string, added: number, dropped: { string } }

-- ブーストの延長と PurchaseId の記録を同時に行う（上限を超えたら古い PurchaseId から捨てる）。
-- 新しい期限と、保存に失敗したときの取り消し用の情報を返す
function MonetizationLogic.applyBoostPurchase(
	profile: ProfileLogic.Profile,
	purchaseId: string,
	now: number,
	seconds: number?
): (number, PurchaseUndo)
	local before = profile.boostExpiresAt
	local expires = MonetizationLogic.extendBoost(profile, now, seconds)
	table.insert(profile.purchaseIds, purchaseId)
	local dropped = {}
	while #profile.purchaseIds > ProfileLogic.PurchaseIdsMax do
		table.insert(dropped, table.remove(profile.purchaseIds, 1) :: string)
	end
	return expires, { purchaseId = purchaseId, added = expires - before, dropped = dropped }
end

-- applyBoostPurchase を取り消す（保存に失敗したとき）。延長分を戻し、PurchaseId を消し、捨てたものを先頭に戻す
function MonetizationLogic.undoBoostPurchase(profile: ProfileLogic.Profile, undo: PurchaseUndo)
	profile.boostExpiresAt = math.max(0, profile.boostExpiresAt - undo.added)
	local i = table.find(profile.purchaseIds, undo.purchaseId)
	if i then
		table.remove(profile.purchaseIds, i)
	end
	for k = #undo.dropped, 1, -1 do
		table.insert(profile.purchaseIds, 1, undo.dropped[k])
	end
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
