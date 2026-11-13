--!strict
-- ZENII 2倍パス・30分ブースト・ZENIIパック・Game Pass の所持の純粋な判定（economy-and-shop.md §3.4、purchase-grant-spec.md）。
-- 純Luau（Roblox API不使用）。
-- 倍率は ZENII のラウンド報酬だけ（RewardLogic.compute の hasDoublePass / boostActive）。点数・順位には使わない。
-- ZENIIパックには倍率もプライベートサーバーの係数もかけない（applyPackPurchase）。

local GameConfig = require("./GameConfig")
local ProfileLogic = require("./ProfileLogic")
local ShopCatalog = require("./ShopCatalog")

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

-- 差額の精算で settlePendingPassBonus に順に渡す state と、「捨てる」印を残すか（監査 7a2d3ab 低1・低2）。
--   profileReady  プロフィールが使える（Loading / WaitingLock などでは false）
--   confirming    2倍パスの購入の確認中
--   discardMarked 捨てたいのにまだ捨てられていない（確認の開始・確認中の分を捨てようとしたときに使えなかった）
-- プロフィールが使えないときは何もせず、印はそのまま残す。使えるときは印の分を先に捨ててから精算し、印を消す。
-- 確認中に Owned になっていても払わない（捨てる。確認が自分で Owned を書いたときと同じ扱いにそろえる）
function MonetizationLogic.passBonusSteps(
	profileReady: boolean,
	state: PassState,
	confirming: boolean,
	discardMarked: boolean
): ({ PassState }, boolean)
	if not profileReady then
		return {}, discardMarked
	end
	local steps: { PassState } = {}
	if discardMarked then
		table.insert(steps, "NotOwned")
	end
	table.insert(steps, if confirming and state == "Owned" then "NotOwned" else state)
	return steps, false
end

-- 精算の1手（step）のあと、まとめ保存を待たずに裏ですぐ保存するか（監査 1da0dff 低1）。
-- 購入のために捨てた（purchaseDiscard = 捨てる指示・捨てる印・購入の確認中）ときに、実際に捨てた（changed）ときだけ。
-- まとめ保存の前に落ちると DataStore に買う前の差額が残り、次のセッションの参加時の確認（Owned）で払われてしまうため。
-- ふつうの NotOwned で捨てたとき・Owned で払ったときは今まで通りまとめ保存
function MonetizationLogic.saveNowAfterSettle(purchaseDiscard: boolean, step: PassState, changed: boolean): boolean
	return purchaseDiscard and step == "NotOwned" and changed
end

-- 購入で差額を捨てたあとのすぐ保存の「保存待ち」の印（人ごとに1つ。監査 ce8ddbe 低1）。
-- 保存中にもう一度頼まれても新しく始めず、終わったあとにもう1回だけ保存する（順番に重ならない）
export type SaveGate = { running: boolean, again: boolean }

function MonetizationLogic.newSaveGate(): SaveGate
	return { running = false, again = false }
end

-- すぐ保存を頼む。true = いま始めてよい。false = 保存中なので、終わったあとの1回に回した
function MonetizationLogic.gateRequest(g: SaveGate): boolean
	if g.running then
		g.again = true
		return false
	end
	g.running = true
	return true
end

-- 保存が1回終わった。true = 保存中に頼まれていたので、もう1回保存する（印は保存中のまま）
function MonetizationLogic.gateFinish(g: SaveGate): boolean
	if g.again then
		g.again = false
		return true
	end
	g.running = false
	return false
end

-- warn をキーごと（Game Pass の ID）に interval 秒に1回までにまとめる（監査 4852d50【中】）。
-- 出さなかった分は数えておき、次に出す warn に「ほか N 回」として付ける
export type WarnThrottle = { lastAt: { [any]: number }, suppressed: { [any]: number } }

function MonetizationLogic.newWarnThrottle(): WarnThrottle
	return { lastAt = {}, suppressed = {} }
end

-- 失敗を1回記録する。(出すか, 前に出してから出さなかった回数)。出すときは数を 0 に戻す
function MonetizationLogic.warnThrottleHit(t: WarnThrottle, key: any, now: number, interval: number): (boolean, number)
	local last = t.lastAt[key]
	if last ~= nil and now - last < interval then
		t.suppressed[key] = (t.suppressed[key] or 0) + 1
		return false, 0
	end
	local skipped = t.suppressed[key] or 0
	t.lastAt[key] = now
	t.suppressed[key] = nil
	return true, skipped
end

-- PassChecker の deps.ownsAsync を作る（MonetizationService が使う。Lune では call・clock・warn を差し替えて試す）。
--   call(player, passId) が持っているかを返す（エラーを投げてよい。pcall で包む）。成功なら (true, 結果 == true)
--   失敗したら (false, false)。warn はパスの ID ごとに interval 秒（既定 GameConfig.Monetization.PassCheckWarnInterval）に
--   1回まで。間に出さなかった回数は次の warn に付ける（監査 4852d50【中】・074b98a【低】）
export type OwnsAsyncOptions = {
	call: (player: any, passId: number) -> any,
	warn: (message: string) -> (),
	clock: () -> number,
	interval: number?,
	throttle: WarnThrottle?,
}

function MonetizationLogic.makeOwnsAsync(opts: OwnsAsyncOptions): (player: any, passId: number) -> (boolean, boolean)
	local throttle = opts.throttle or MonetizationLogic.newWarnThrottle()
	return function(player: any, passId: number): (boolean, boolean)
		local ok, owns = pcall(opts.call, player, passId)
		if ok then
			return true, owns == true
		end
		local interval = opts.interval or GameConfig.Monetization.PassCheckWarnInterval
		local show, skipped = MonetizationLogic.warnThrottleHit(throttle, passId, opts.clock(), interval)
		if show then
			local more = if skipped > 0 then `（前の warn のあと、ほか {skipped} 回失敗）` else ""
			opts.warn(`[MonetizationService] Game Pass {passId} の確認に失敗 {(player :: any).UserId}: {owns}{more}`)
		end
		return false, false
	end
end

-- その PurchaseId をもう付与したか
function MonetizationLogic.hasPurchase(profile: ProfileLogic.Profile, purchaseId: string): boolean
	return table.find(profile.purchaseIds, purchaseId) ~= nil
end

local function isValidPurchaseId(v: any): boolean
	return type(v) == "string" and #v > 0 and #v <= ProfileLogic.PurchaseIdMaxLength
end

MonetizationLogic.isValidPurchaseId = isValidPurchaseId

-- ProcessReceipt で扱う Developer Product（purchase-grant-spec.md §10.1）
--   kind "boost": 30分ブースト（延長）
--   kind "pack" : ZENIIパック（zenii を足す。量は ShopCatalog.RobuxProducts の zenii だけを使う）
export type ProductKind = "boost" | "pack"
export type Product = { kind: ProductKind, key: string, zenii: number? }
export type ProductTable = { [number]: Product }

-- 商品 ID -> 商品 の表を作る。ShopCatalog.RobuxProducts の Developer Product のうち、付与処理がある（granted）ものだけ。
-- 仮 ID（0）は入れない（その ID のレシートは "unknown_product"）。同じ本物の ID が2つの商品にあったらエラー（設定ミス）。
-- ids: キー -> ID の差し替え（テスト用。nil なら GameConfig.Monetization の値 = product.idOf()）
function MonetizationLogic.productTable(ids: { [string]: any }?): ProductTable
	local out: ProductTable = {}
	for _, p in ShopCatalog.RobuxProducts do
		if p.kind ~= "Product" or not p.granted then
			continue
		end
		local id = if ids and ids[p.key] ~= nil then ids[p.key] else p.idOf()
		if not MonetizationLogic.isRealId(id) then
			continue
		end
		if out[id] ~= nil then
			error(`同じ商品 ID {id} が {out[id].key} と {p.key} に入っています`)
		end
		local kind: ProductKind
		if p.group == "Boost" then
			kind = "boost"
		elseif p.group == "Pack" then
			kind = "pack"
			assert(type(p.zenii) == "number" and p.zenii >= 1 and math.floor(p.zenii) == p.zenii, `{p.key} の zenii が正しくない`)
		else
			error(`{p.key} の付与のしかたが決まっていません（group {p.group}）`)
		end
		out[id] = { kind = kind, key = p.key, zenii = p.zenii }
	end
	return out
end

-- 前からある呼び方（5つ目の引数に 30分ブーストの ID を数値で渡す）を表に直す
local function toProducts(products: any): ProductTable
	if products == nil then
		return MonetizationLogic.productTable()
	elseif type(products) == "number" then
		return MonetizationLogic.productTable({ boost_30m = products })
	end
	return products :: ProductTable
end

-- ProcessReceipt でどうするか（2倍パスの所持は見ない: 所持者の購入も断らず付与する）
--   "AlreadyGranted": この PurchaseId は付与済み（保存済みのプロフィールにある）-> PurchaseGranted
--   "Apply"         : 付与して保存する。保存が成功したら PurchaseGranted
--   "Retry"         : NotProcessedYet（reason: "bad_purchase_id" / "unknown_product" / "not_loaded"）
-- 3つ目の戻り値 = どの商品か（"unknown_product" 以外）。
-- products: productTable() の表（nil なら GameConfig から作る）。数値なら 30分ブーストの ID（前からある呼び方）
export type ReceiptAction = "AlreadyGranted" | "Apply" | "Retry"
function MonetizationLogic.receiptAction(
	productId: any,
	purchaseId: any,
	profile: ProfileLogic.Profile?,
	canSave: boolean,
	products: (ProductTable | number)?
): (ReceiptAction, string?, Product?)
	if not isValidPurchaseId(purchaseId) then
		return "Retry", "bad_purchase_id", nil
	end
	local product = if MonetizationLogic.isRealId(productId) then toProducts(products)[productId] else nil
	if product == nil then
		return "Retry", "unknown_product", nil
	end
	if profile == nil or not canSave then
		return "Retry", "not_loaded", product
	end
	if MonetizationLogic.hasPurchase(profile, purchaseId) then
		return "AlreadyGranted", nil, product
	end
	return "Apply", nil, product
end

-- ProcessReceipt でデータの読み込みを待つか（purchase-grant-spec.md §2.3）
--   "wait"   : nil / Loading / WaitingLock で、まだ maxWait 秒たっていない
--   "go"     : Loaded（保存できる）
--   "give_up": 上限を過ぎた・Failed / Lost / Released / MemoryOnly（このサーバーでは保存できない）-> NotProcessedYet
export type WaitDecision = "wait" | "go" | "give_up"
function MonetizationLogic.receiptWaitDecision(status: any, waited: number, maxWait: number?): WaitDecision
	if status == "Loaded" then
		return "go"
	end
	if status == nil or status == "Loading" or status == "WaitingLock" then
		local limit = maxWait or GameConfig.Monetization.ReceiptDataWaitMax
		return if waited < limit then "wait" else "give_up"
	end
	return "give_up"
end

-- 取り消し用の情報（applyBoostPurchase / applyPackPurchase が返す）。
-- added = ブーストは延びた秒数、パックは足した ZENII。どちらの取り消しかは呼ぶ側が商品の種類で決める
export type PurchaseUndo = { purchaseId: string, added: number, dropped: { string } }

-- PurchaseId を記録する（上限を超えたら古いものから捨てる）。捨てたものを返す
local function recordPurchaseId(profile: ProfileLogic.Profile, purchaseId: string): { string }
	table.insert(profile.purchaseIds, purchaseId)
	local dropped = {}
	while #profile.purchaseIds > ProfileLogic.PurchaseIdsMax do
		table.insert(dropped, table.remove(profile.purchaseIds, 1) :: string)
	end
	return dropped
end

-- 記録した PurchaseId を消し、捨てたものを先頭に戻す
local function unrecordPurchaseId(profile: ProfileLogic.Profile, undo: PurchaseUndo)
	local i = table.find(profile.purchaseIds, undo.purchaseId)
	if i then
		table.remove(profile.purchaseIds, i)
	end
	for k = #undo.dropped, 1, -1 do
		table.insert(profile.purchaseIds, 1, undo.dropped[k])
	end
end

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
	local dropped = recordPurchaseId(profile, purchaseId)
	return expires, { purchaseId = purchaseId, added = expires - before, dropped = dropped }
end

-- applyBoostPurchase を取り消す（保存に失敗したとき）。延長分を戻し、PurchaseId を消し、捨てたものを先頭に戻す
function MonetizationLogic.undoBoostPurchase(profile: ProfileLogic.Profile, undo: PurchaseUndo)
	profile.boostExpiresAt = math.max(0, profile.boostExpiresAt - undo.added)
	unrecordPurchaseId(profile, undo)
end

-- ZENIIパックの付与と PurchaseId の記録を同時に行う（purchase-grant-spec.md §3.3）。新しい残高と取り消し用の情報を返す。
-- 倍率（2倍パス・ブースト）・プライベートサーバーの係数はかけない。初勝利・recentRewards・roundsPlayed も変えない
-- （「あと約Nラウンド」の平均はラウンド報酬だけで計算する）。amount は 1 以上の整数だけ（設定ミスで変な量を渡さない）
function MonetizationLogic.applyPackPurchase(
	profile: ProfileLogic.Profile,
	purchaseId: string,
	amount: number
): (number, PurchaseUndo)
	if type(amount) ~= "number" or amount ~= amount or amount < 1 or amount == math.huge or math.floor(amount) ~= amount then
		error(`パックの量が正しくない: {tostring(amount)}`)
	end
	profile.zenii += amount
	local dropped = recordPurchaseId(profile, purchaseId)
	return profile.zenii, { purchaseId = purchaseId, added = amount, dropped = dropped }
end

-- applyPackPurchase を取り消す（保存に失敗したとき）。足した量だけ引く（間にラウンド報酬・差額が足されていても正しい）。
-- 0 未満にはしない（なりそうなら 0 で止めて false を返す。呼ぶ側でログ）。PurchaseId を消し、捨てたものを先頭に戻す
function MonetizationLogic.undoPackPurchase(profile: ProfileLogic.Profile, undo: PurchaseUndo): boolean
	local clean = profile.zenii >= undo.added
	profile.zenii = math.max(0, profile.zenii - undo.added)
	unrecordPurchaseId(profile, undo)
	return clean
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
