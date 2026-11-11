--!strict
-- ZENII 2倍パス（Game Pass）の所持確認と、30分ZENIIブーストの購入処理（economy-and-shop.md §3.4、game-spec.md §10.3 §11）。
-- 純粋な判定は MonetizationLogic。
--
--   - 2倍パス: 所持は「持っている / 持っていない / わからない」の3つ（MonetizationLogic.PassState）。
--     参加時に UserOwnsGamePassAsync を pcall で確認してキャッシュ（失敗したら間隔をあけて数回やり直す）。
--     確認できていない間は「わからない」: ブーストの購入画面は出さない（CanBuyBoost = false）、
--     報酬の倍率は「持っていない」扱い。報酬の計算や購入画面の判定のたびに、裏で確認し直す。
--     PromptGamePassPurchaseFinished でも更新する（遅れて返ってきた false で true を消さない）。
--     報酬の計算（multiplierFlags）はキャッシュだけを見て待たない（Heartbeat の tick の中で呼ばれるため。監査 2-2）
--     「わからない」で渡したラウンドは、2倍パスだった場合との差額をプロフィール（pendingPassBonus、上限あり）に貯め、
--     あとで Owned と確定したら ZENII に足して保存、NotOwned と確定したら捨てる（ここで今買えたときも捨てる）
--   - ブースト: プロフィールの boostExpiresAt（os.time）で判定。重ねると延長
--   - ProcessReceipt: PurchaseId をプロフィールに記録して二重付与しない。保存が成功してから PurchaseGranted。
--     読み込み済みでない・保存できない・保存に失敗したら NotProcessedYet（Roblox があとで再試行する）。
--     2倍パス所持者の購入も断らずに付与する（倍率は最大2倍なので効果はないが、お金を受け取って何もしないよりよい）
--   - GameConfig.Monetization の ID が仮 ID（0）の間は、所持なし・販売なし
--
-- Player の属性（表示用。ショップ UI はこれを見てボタンを出す／隠す）:
--   DoublePassState "Owned" / "NotOwned" / "Unknown"（ui-spec.md §2.6.1。Unknown のあいだ UI はブーストを「確認中…」にする）
--   HasDoublePass  2倍パスを持っている（確認できたときだけ true）
--   CanBuyBoost    ブーストの購入ボタンを出してよい（2倍パスを持っていないと確認済み・本物の ID・データ読み込み済み）

local MarketplaceService = game:GetService("MarketplaceService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local GameConfig = require(Shared:WaitForChild("GameConfig"))
local MonetizationLogic = require(Shared:WaitForChild("MonetizationLogic"))

local DataService = require(script.Parent.DataService)
local SessionDataService = require(script.Parent.SessionDataService)

local MonetizationService = {}

local passCache: { [Player]: boolean } = {} -- nil = わからない（未確認・確認失敗）
local checking: { [Player]: boolean } = {} -- 裏で確認中（同じ人の確認を重ねない）
local receiptBusy: { [number]: boolean } = {} -- UserId ごとに購入処理を1つずつ流す

local CHECK_ATTEMPTS = 3 -- 裏での確認のやり直し回数
local CHECK_RETRY_DELAY = 5 -- やり直しの間隔（秒）

local function passStateOf(player: Player): MonetizationLogic.PassState
	return MonetizationLogic.passState(passCache[player])
end

local passChangedHandlers: { (Player) -> () } = {}

-- 2倍パスの差額（Profile.pendingPassBonus）の精算。所持が確定していて、プロフィールが使えるときだけ
-- （Loading / WaitingLock / Failed / Lost では SessionDataService が何もしない）。
-- ZENII を足すのと 0 に戻すのは同じプロフィールへの同時の書き換えなので、保存に失敗しても二重にはならない
-- （次の保存で両方一緒に書かれる。一度も書けなければ DataStore 側は精算前のままで、次のセッションで1回だけ精算される）
local function settlePassBonus(player: Player, state: MonetizationLogic.PassState, save: boolean)
	local granted, changed = SessionDataService.settlePendingPassBonus(player, state)
	if granted > 0 then
		print(`[MonetizationService] 2倍パスの差額を付与 {player.UserId}: {granted}`)
	end
	if changed and save then
		DataService.markDirty(player) -- まとめ保存で書く
	end
end

local function publish(player: Player)
	local state = passStateOf(player)
	-- 所持の確認ができた・データが読み込めたときに、貯めた差額を精算する
	settlePassBonus(player, state, true)
	local before = player:GetAttribute("DoublePassState")
	player:SetAttribute("DoublePassState", state)
	player:SetAttribute("HasDoublePass", state == "Owned")
	player:SetAttribute("CanBuyBoost", MonetizationLogic.canPromptBoost(state, DataService.canSave(player)))
	if before ~= nil and before ~= state then
		for _, handler in passChangedHandlers do
			task.spawn(handler, player)
		end
	end
end

-- 2倍パスの所持状態が変わったとき（購入・確認できた）に呼ぶ（ShopService が ProfileUpdated を送る）
function MonetizationService.onPassChanged(handler: (Player) -> ())
	table.insert(passChangedHandlers, handler)
end

-- UserOwnsGamePassAsync を1回呼ぶ（yield する）。確認できたらキャッシュして true
local function checkOnce(player: Player, passId: number): boolean
	local ok, owns = pcall(function()
		return MarketplaceService:UserOwnsGamePassAsync(player.UserId, passId)
	end)
	if not ok then
		warn(`[MonetizationService] 2倍パスの確認に失敗 {player.UserId}: {owns}`)
		return false -- キャッシュしない（わからないのまま）
	end
	if player.Parent == Players then
		-- 購入直後（PromptGamePassPurchaseFinished で true にした後）に、古い答えで false に戻さない
		passCache[player] = MonetizationLogic.mergePassCheck(passCache[player], owns == true)
		publish(player)
	end
	return true
end

-- 裏で確認する（失敗したら CHECK_RETRY_DELAY 秒あけて CHECK_ATTEMPTS 回まで）。確認中・確認済みなら何もしない
local function refreshInBackground(player: Player)
	local passId = GameConfig.Monetization.DoublePassId
	if passStateOf(player) ~= "Unknown" or checking[player] or player.Parent ~= Players then
		return
	end
	checking[player] = true
	task.spawn(function()
		for attempt = 1, CHECK_ATTEMPTS do
			if player.Parent ~= Players or checkOnce(player, passId) then
				break
			end
			if attempt < CHECK_ATTEMPTS then
				task.wait(CHECK_RETRY_DELAY)
			end
		end
		checking[player] = nil
	end)
end

-- 2倍パスの所持状態（キャッシュだけ。待たない）。わからなければ裏で確認を始める
function MonetizationService.passState(player: Player): MonetizationLogic.PassState
	local state = passStateOf(player)
	if state == "Unknown" then
		refreshInBackground(player)
	end
	return state
end

-- ブーストの購入画面を出してよいか（ShopService が PromptProductPurchase の前に呼ぶ。待たない）。
-- 2倍パスが「わからない」ときは出さない
function MonetizationService.canPromptBoost(player: Player): boolean
	return MonetizationLogic.canPromptBoost(MonetizationService.passState(player), DataService.canSave(player))
end

-- RewardService の multiplierProvider（キャッシュだけを見て待たない）。2倍パスがあればブーストは使わない（最大2倍）。
-- 2倍パスが「わからない」ときは「持っていない」で計算して passUnknown = true（結果画面で知らせる）、裏で確認し直す
function MonetizationService.multiplierFlags(
	player: Player
): { hasDoublePass: boolean, boostActive: boolean, passUnknown: boolean }
	local state = MonetizationService.passState(player)
	local owns = MonetizationLogic.passForReward(state)
	local profile = if owns then nil else SessionDataService.get(player)
	local flags = MonetizationLogic.multiplierFlags(owns, profile, os.time())
	return { hasDoublePass = flags.hasDoublePass, boostActive = flags.boostActive, passUnknown = state == "Unknown" }
end

-- RewardService から: 2倍パスが「わからない」まま報酬を渡したので、差額（shortfall）を貯める。
-- 所持がもう確定していればその場で精算する（保存は呼んだ側の報酬の保存でまとめて行う）。待たない
function MonetizationService.recordUnknownPassReward(player: Player, shortfall: number)
	SessionDataService.addPendingPassBonus(player, shortfall)
	settlePassBonus(player, passStateOf(player), false)
end

-- MarketplaceService.ProcessReceipt。PurchaseGranted を返すのは「付与済み」か「付与して保存が成功した」ときだけ
function MonetizationService.processReceipt(receipt: { [string]: any }): Enum.ProductPurchaseDecision
	local NotYet = Enum.ProductPurchaseDecision.NotProcessedYet
	local Granted = Enum.ProductPurchaseDecision.PurchaseGranted

	local userId = receipt.PlayerId
	local player = if type(userId) == "number" then Players:GetPlayerByUserId(userId) else nil
	if not player then
		return NotYet -- このサーバーにいない（次に入ったサーバーで処理される）
	end

	-- 同じ人の購入は1つずつ（延長と取り消しが混ざらないように）
	while receiptBusy[userId] do
		task.wait()
	end
	if player.Parent ~= Players then
		return NotYet
	end
	receiptBusy[userId] = true

	local ok, result = pcall(function(): Enum.ProductPurchaseDecision
		local purchaseId = receipt.PurchaseId
		local action, reason = MonetizationLogic.receiptAction(
			receipt.ProductId,
			purchaseId,
			SessionDataService.get(player),
			DataService.canSave(player)
		)
		if action == "AlreadyGranted" then
			return Granted
		elseif action == "Apply" then
			local undo = SessionDataService.applyBoostPurchase(player, purchaseId, os.time())
			if not undo then
				return NotYet
			end
			if DataService.saveNow(player) then
				return Granted
			end
			-- 保存できなかった: 延長と記録を戻して、あとで Roblox に再試行してもらう
			SessionDataService.undoBoostPurchase(player, undo)
			warn(`[MonetizationService] 購入の保存に失敗 {userId} {purchaseId}`)
			return NotYet
		end
		warn(`[MonetizationService] 購入を保留 {userId} {tostring(purchaseId)}: {reason}`)
		return NotYet
	end)

	receiptBusy[userId] = nil
	if not ok then
		warn(`[MonetizationService] 購入処理でエラー {userId}: {result}`)
		return NotYet
	end
	return result
end

local function onPlayerAdded(player: Player)
	publish(player)
	refreshInBackground(player)
	-- データの読み込み状態が変わったら CanBuyBoost を更新
	player:GetAttributeChangedSignal("DataStatus"):Connect(function()
		publish(player)
	end)
end

function MonetizationService.start()
	for _, p in Players:GetPlayers() do
		onPlayerAdded(p)
	end
	Players.PlayerAdded:Connect(onPlayerAdded)
	Players.PlayerRemoving:Connect(function(player)
		passCache[player] = nil
		checking[player] = nil
	end)
	MarketplaceService.PromptGamePassPurchaseFinished:Connect(function(player, passId, wasPurchased)
		if not wasPurchased or passId ~= GameConfig.Monetization.DoublePassId then
			return
		end
		if not MonetizationLogic.isRealId(passId) or player.Parent ~= Players then
			return
		end
		if passCache[player] ~= true then
			-- 今買えた = それまでは持っていなかった: 「わからない」の間に貯めた差額は捨てる
			settlePassBonus(player, "NotOwned", true)
		end
		passCache[player] = true
		publish(player)
	end)
	MarketplaceService.ProcessReceipt = MonetizationService.processReceipt
end

return MonetizationService
