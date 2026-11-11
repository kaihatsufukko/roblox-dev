--!strict
-- MarketplaceService.ProcessReceipt の流れ（purchase-grant-spec.md §2）。純Luau（Roblox API を直接さわらない）。
-- MonetizationService が deps に本物（Players・SessionDataService・DataService・task.wait …）を入れて呼ぶ。
-- Lune のテストでは偽の deps を入れて、待つ・保存の失敗・二重付与なしを確かめる。
--
--   ① PurchaseId が正しい文字列か（1〜128 文字）             → ダメなら NotYet
--   ② ProductId がどの商品か（ブースト／パック小・中・大）    → 知らない ID（仮 ID 0 も）なら NotYet
--   ③ プレイヤーがこのサーバーにいるか                       → いないなら NotYet
--   ④ データの読み込みを待つ（最大 ReceiptDataWaitMax 秒）    → 使えないなら NotYet
--   ⑤ 同じ人の購入処理が終わるまで待つ（lock）
--   ⑥ PurchaseId がもう記録されているか                      → あれば onAlreadyGranted（記録用）→ Granted（渡さない）
--   ⑦ 渡す（ブースト延長 or ZENII 加算）＋ PurchaseId を記録（同じ表に同時に書く）
--   ⑧ save（すぐ保存）: 成功 → onGranted → Granted / 失敗 → ⑦ を取り消して NotYet
--   （途中でエラー → NotYet）
--
-- 倍率（2倍パス・ブースト）とプライベートサーバーの係数はパックにかけない（MonetizationLogic.applyPackPurchase）。
-- 属性（Zenii / BoostExpiresAt）は onGranted で、保存が成功してから更新する（§2.6）。

local GameConfig = require("./GameConfig")
local MonetizationLogic = require("./MonetizationLogic")
local ProfileLogic = require("./ProfileLogic")

local ReceiptFlow = {}

export type Deps = {
	findPlayer: (userId: number) -> any?, -- Players:GetPlayerByUserId
	isPresent: (player: any) -> boolean, -- player.Parent == Players
	status: (player: any) -> string?, -- SessionDataService.status
	profile: (player: any) -> ProfileLogic.Profile?, -- SessionDataService.get
	canSave: (player: any) -> boolean, -- DataService.canSave
	save: (player: any) -> boolean, -- DataService.saveNow（yield してよい）
	wait: (seconds: number) -> (), -- task.wait（テストでは時計を進めるだけ）
	clock: () -> number, -- os.clock
	now: () -> number, -- os.time（ブーストの期限）
	lock: (userId: number) -> (), -- 同じ人の購入を1つずつ（receiptBusy を取る。yield してよい）
	unlock: (userId: number) -> (),
	products: MonetizationLogic.ProductTable, -- MonetizationLogic.productTable()
	-- 保存が成功したあと（Granted を返す直前）に呼ぶ。属性・ProfileUpdated・RobuxGranted。
	-- ここでエラーが出ても購入は保存済みなので Granted を返す
	onGranted: (player: any, info: GrantInfo) -> (),
	-- 保存に失敗して取り消したあと（任意）。保存を待つ間にほかの処理（ラウンド報酬）が属性を付与後の値で
	-- 書いていることがあるので、取り消した後の値に直す
	onReverted: ((player: any, profile: ProfileLogic.Profile) -> ())?,
	-- ⑥ 付与済み（AlreadyGranted）で Granted を返す直前（任意）。購入の記録用（保存のあと Granted を返す前に
	-- サーバーが落ちて再送された購入も記録する。監査 新9）。info.resent = true、前後の値はどちらも今の値。
	-- ここでエラーが出ても Granted を返す
	onAlreadyGranted: ((player: any, info: GrantInfo) -> ())?,
	log: ((message: string) -> ())?, -- warn（無ければ出さない）
	maxWait: number?, -- 待つ上限（nil = GameConfig.Monetization.ReceiptDataWaitMax）
	pollInterval: number?, -- 待つ間隔（nil = 1 秒）
}

export type GrantInfo = {
	kind: MonetizationLogic.ProductKind,
	key: string,
	purchaseId: string,
	zenii: number?, -- パックで足した量
	balance: number?, -- パックを足したあとの残高
	boostExpiresAt: number?, -- ブーストの新しい期限
	-- 購入の記録（PurchaseLog、§12.1）用。付与の直前・直後の値（保存を待つ間のラウンド報酬は入らない）
	amount: number, -- ZENII の枚数、ブーストは秒数
	zeniiBefore: number,
	zeniiAfter: number,
	boostExpiresBefore: number,
	boostExpiresAfter: number,
	resent: boolean?, -- true = 付与済みの再送（AlreadyGranted）。前後の値は再送を受けたときの値
}

export type Decision = "Granted" | "NotYet"

local function log(deps: Deps, message: string)
	local f = deps.log
	if f then
		pcall(f, message)
	end
end

-- ⑤〜⑧（lock の中）。pcall の中で呼ぶ
local function grant(receipt: { [string]: any }, deps: Deps, player: any): (Decision, string?)
	local purchaseId = receipt.PurchaseId :: string
	if not deps.isPresent(player) then
		return "NotYet", "left"
	end
	local profile = deps.profile(player)
	local action, reason, product = MonetizationLogic.receiptAction(
		receipt.ProductId,
		purchaseId,
		profile,
		deps.canSave(player),
		deps.products
	)
	if action == "AlreadyGranted" then
		local f = deps.onAlreadyGranted
		if f and product and profile then
			local info: GrantInfo = {
				kind = product.kind,
				key = product.key,
				purchaseId = purchaseId,
				amount = if product.kind == "pack"
					then product.zenii :: number
					else GameConfig.Monetization.BoostDurationSeconds,
				zeniiBefore = profile.zenii,
				zeniiAfter = profile.zenii,
				boostExpiresBefore = profile.boostExpiresAt,
				boostExpiresAfter = profile.boostExpiresAt,
				resent = true,
			}
			local okNotify, err = pcall(f, player, info)
			if not okNotify then
				log(deps, `[ReceiptFlow] 付与済みの通知でエラー {purchaseId}: {err}`)
			end
		end
		return "Granted", "already_granted"
	elseif action ~= "Apply" or product == nil or profile == nil then
		return "NotYet", reason or "not_loaded"
	end

	-- ⑦ 渡す＋記録（同じ表に同時に）。取り消しは同じ表に対して行う（途中で get() が nil になっても戻せるように）
	local info: GrantInfo = {
		kind = product.kind,
		key = product.key,
		purchaseId = purchaseId,
		amount = 0,
		zeniiBefore = profile.zenii,
		zeniiAfter = profile.zenii,
		boostExpiresBefore = profile.boostExpiresAt,
		boostExpiresAfter = profile.boostExpiresAt,
	}
	local undo: MonetizationLogic.PurchaseUndo
	if product.kind == "pack" then
		local balance
		balance, undo = MonetizationLogic.applyPackPurchase(profile, purchaseId, product.zenii :: number)
		info.zenii = product.zenii
		info.balance = balance
		info.amount = product.zenii :: number
	else
		local expires
		expires, undo = MonetizationLogic.applyBoostPurchase(profile, purchaseId, deps.now())
		info.boostExpiresAt = expires
		info.amount = GameConfig.Monetization.BoostDurationSeconds
	end
	info.zeniiAfter = profile.zenii
	info.boostExpiresAfter = profile.boostExpiresAt

	-- ⑧ すぐ保存。save がエラーを投げても取り消す
	local okSave, saved = pcall(deps.save, player)
	if okSave and saved == true then
		-- 保存を待つ間にラウンド報酬などが足されていることがあるので、今の値を知らせる
		if product.kind == "pack" then
			info.balance = profile.zenii
		else
			info.boostExpiresAt = profile.boostExpiresAt
		end
		local okNotify, err = pcall(deps.onGranted, player, info)
		if not okNotify then
			log(deps, `[ReceiptFlow] 付与後の通知でエラー {purchaseId}: {err}`)
		end
		return "Granted", nil
	end
	if product.kind == "pack" then
		if not MonetizationLogic.undoPackPurchase(profile, undo) then
			log(deps, `[ReceiptFlow] パックの取り消しで残高が足りず 0 で止めた {purchaseId}`)
		end
	else
		MonetizationLogic.undoBoostPurchase(profile, undo)
	end
	if not okSave then
		log(deps, `[ReceiptFlow] 保存でエラー {purchaseId}: {saved}`)
	end
	local reverted = deps.onReverted
	if reverted then
		pcall(reverted, player, profile)
	end
	return "NotYet", "save_failed"
end

-- レシートを1つ処理する。"Granted" なら PurchaseGranted、"NotYet" なら NotProcessedYet を返すこと。
-- 2つ目の戻り値は理由（ログ・テスト用）
function ReceiptFlow.process(receipt: { [string]: any }, deps: Deps): (Decision, string?)
	if type(receipt) ~= "table" then
		return "NotYet", "bad_receipt"
	end
	-- ① ②
	if not MonetizationLogic.isValidPurchaseId(receipt.PurchaseId) then
		log(deps, `[ReceiptFlow] PurchaseId が正しくない {tostring(receipt.PurchaseId)}`)
		return "NotYet", "bad_purchase_id"
	end
	local productId = receipt.ProductId
	if not MonetizationLogic.isRealId(productId) or deps.products[productId] == nil then
		log(deps, `[ReceiptFlow] 知らない商品 ID {tostring(productId)}（{receipt.PurchaseId}）`)
		return "NotYet", "unknown_product"
	end

	local ok, decision, why = pcall(function(): (Decision, string?)
		-- ③
		local userId = receipt.PlayerId
		local player = if type(userId) == "number" then deps.findPlayer(userId) else nil
		if player == nil then
			return "NotYet", "no_player"
		end
		-- ④ 読み込みを待つ（lock を取る前。同じ人のほかのレシートを止めない）
		local started = deps.clock()
		local maxWait = deps.maxWait or GameConfig.Monetization.ReceiptDataWaitMax
		while true do
			if not deps.isPresent(player) then
				return "NotYet", "left"
			end
			local d = MonetizationLogic.receiptWaitDecision(deps.status(player), deps.clock() - started, maxWait)
			if d == "go" then
				break
			elseif d == "give_up" then
				return "NotYet", "not_loaded"
			end
			deps.wait(deps.pollInterval or 1)
		end
		-- ⑤〜⑧
		deps.lock(userId)
		local okGrant, d, reason = pcall(grant, receipt, deps, player)
		deps.unlock(userId)
		if not okGrant then
			error(d, 0)
		end
		return d, reason
	end)
	if not ok then
		log(deps, `[ReceiptFlow] 購入処理でエラー {receipt.PurchaseId}: {decision}`)
		return "NotYet", "error"
	end
	if decision == "NotYet" then
		log(deps, `[ReceiptFlow] 購入を保留 {receipt.PurchaseId}: {why}`)
	end
	return decision, why
end

return ReceiptFlow
