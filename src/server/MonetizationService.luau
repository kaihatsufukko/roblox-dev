--!strict
-- Robux 商品の付与（economy-and-shop.md §3.4、game-spec.md §10.3 §11、purchase-grant-spec.md）。
-- 純粋な判定は MonetizationLogic、ProcessReceipt の流れは ReceiptFlow、Game Pass の所持の確認は PassChecker（どれも Lune でテスト）。
--
--   - Game Pass（2倍パス "double_pass"・ネオンスキンセット "neon_set"）: 所持は「持っている / 持っていない / わからない」の3つ
--     （MonetizationLogic.PassState）。参加時にキーごとに UserOwnsGamePassAsync を pcall で確認してキャッシュ
--     （失敗したら間隔をあけて数回やり直す）。PromptGamePassPurchaseFinished の wasPurchased だけでは Owned にせず、
--     裏で UserOwnsGamePassAsync を聞き直して true なら Owned（その間は Unknown。PassChecker.confirmPurchase）。
--     一度 Owned になったら遅れて来た false で消さない。
--     所持は保存データに書かない（毎回 Roblox に聞く。§4.3）。わからない間に必要になったら裏で確認し直す（待たない）
--   - 2倍パスが「わからない」: ブーストの購入画面は出さない、報酬の倍率は「持っていない」扱い（Heartbeat の中なので待たない。監査 2-2）。
--     そのラウンドの差額は pendingPassBonus に貯め、あとで Owned と確定したら ZENII に足し、NotOwned なら捨てる
--     （購入の確認を始めたときに捨て、確認中に貯まった分も捨てる。確認のあとの refresh で Owned になっても（確認中に貯まった分は）払わない。
--     購入で捨てたら裏ですぐ保存する。前のセッションの差額が次のセッションで払われないように。監査 1da0dff 低1）
--   - ネオンスキンセットが「わからない」: 装備は "checking"、購入画面も "checking"、見た目は元のまま（保存した装備は消さない）
--   - ProcessReceipt（30分ブースト・ZENIIパック）: ReceiptFlow.process。PurchaseId をプロフィールに記録して二重付与しない。
--     データの読み込み中は最大 ReceiptDataWaitMax 秒待つ。すぐ保存（DataService.saveNow）が成功してから PurchaseGranted、
--     失敗したら取り消して NotProcessedYet（Roblox があとで再試行する）。パックに倍率・プライベート係数はかけない。
--     2倍パス所持者のブースト購入も断らずに付与する。付与して保存できたら、別の DataStore「PurchaseLog」
--     （Studio は _studio 付き）に記録する（PurchaseLog。失敗しても購入は止めない）。返金で ZENII は引かない
--     （その処理は作らない。§12.1）
--   - GameConfig.Monetization の ID が仮 ID（0）の間は、所持なし・販売なし・レシートは知らない商品として NotProcessedYet
--
-- Player の属性（表示用。ショップ UI はこれを見てボタンを出す／隠す）:
--   DoublePassState "Owned" / "NotOwned" / "Unknown"（ui-spec.md §2.6.1。Unknown のあいだ UI はブーストを「確認中…」にする）
--   HasDoublePass  2倍パスを持っている（確認できたときだけ true）
--   CanBuyBoost    ブーストの購入ボタンを出してよい（2倍パスを持っていないと確認済み・本物の ID・データ読み込み済み）
--   NeonSetState   ネオンスキンセットの "Owned" / "NotOwned" / "Unknown"（purchase-grant-spec.md §8.2）
--   PassState_<スキンの id>  単品限定スキンの Game Pass の3状態（cosmetic-spec.md §4.3。キーは LimitedSkinPassIds）
--   Zenii / BoostExpiresAt  購入の付与は、保存が成功してから更新する（§2.6）
--
-- Remote:
--   RobuxGranted (RemoteEvent S->C) { kind = "pack" | "boost" | "pass", key, zenii?, balance?, boostExpiresAt? }（§8.1）

local DataStoreService = game:GetService("DataStoreService")
local MarketplaceService = game:GetService("MarketplaceService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local GameConfig = require(Shared:WaitForChild("GameConfig"))
local MonetizationLogic = require(Shared:WaitForChild("MonetizationLogic"))
local PassChecker = require(Shared:WaitForChild("PassChecker"))
local PurchaseLog = require(Shared:WaitForChild("PurchaseLog"))
local ReceiptFlow = require(Shared:WaitForChild("ReceiptFlow"))

local DataService = require(script.Parent.DataService)
local Remotes = require(script.Parent.Remotes)
local SessionDataService = require(script.Parent.SessionDataService)

local MonetizationService = {}

-- 確かめる Game Pass（キー -> GameConfig.Monetization の ID を毎回読む）
local PASS_IDS: { [string]: () -> number } = {
	double_pass = function()
		return GameConfig.Monetization.DoublePassId
	end,
	neon_set = function()
		return GameConfig.Monetization.NeonSetPassId
	end,
}
local PASS_KEYS = { "double_pass", "neon_set" }
-- 単品限定スキン（Game Pass のキー = スキンの id。docs/cosmetic-spec.md §4.3）。id はコードに書かず、
-- GameConfig.Monetization.LimitedSkinPassIds のキーから足す（ID 0 のあいだは いつも NotOwned）
local LIMITED_KEYS: { string } = {}
for skinId in GameConfig.Monetization.LimitedSkinPassIds do
	table.insert(LIMITED_KEYS, skinId)
end
table.sort(LIMITED_KEYS)
for _, skinId in LIMITED_KEYS do
	assert(PASS_IDS[skinId] == nil, `単品限定スキンのキー {skinId} がほかの Game Pass と重なっています`)
	PASS_IDS[skinId] = function()
		return GameConfig.Monetization.LimitedSkinPassIds[skinId] or 0
	end
	table.insert(PASS_KEYS, skinId)
end
-- 単品限定スキンの所持の属性名（表示用。ShopController が読む）
local function limitedAttr(skinId: string): string
	return `PassState_{skinId}`
end

local receiptBusy: { [number]: boolean } = {} -- UserId ごとに購入処理を1つずつ流す
local robuxGranted: RemoteEvent? = nil

local passChangedHandlers: { (Player) -> () } = {}
local grantedHandlers: { (Player, { [string]: any }) -> () } = {}

local function isPresent(player: any): boolean
	return player.Parent == Players
end

local publish: (Player) -> ()

-- 所持の確認の失敗の warn はパスごとに1分1回まで（API 不調のときにあふれないように。監査 4852d50【中】）
local passWarnThrottle = MonetizationLogic.newWarnThrottle()

local checker = PassChecker.new({
	passId = function(key: string): any
		local f = PASS_IDS[key]
		return if f then f() else 0
	end,
	ownsAsync = function(player: any, passId: number): (boolean, boolean)
		local ok, owns = pcall(function()
			return MarketplaceService:UserOwnsGamePassAsync(player.UserId, passId)
		end)
		if not ok then
			local show, skipped = MonetizationLogic.warnThrottleHit(
				passWarnThrottle,
				passId,
				os.clock(),
				GameConfig.Monetization.PassCheckWarnInterval
			)
			if show then
				local more = if skipped > 0 then `（前の warn のあと、ほか {skipped} 回失敗）` else ""
				warn(`[MonetizationService] Game Pass {passId} の確認に失敗 {player.UserId}: {owns}{more}`)
			end
			return false, false
		end
		return true, owns == true
	end,
	wait = function(seconds: number)
		task.wait(seconds)
	end,
	isPresent = isPresent,
	onChecked = function(player: any, _key: string)
		publish(player)
	end,
	attempts = 3,
	retryDelay = 5,
	-- 購入の確認の待ちを区切って、確認中にほかの確認が Owned を書いたらすぐお知らせ（RobuxGranted）を出す
	confirmPollInterval = GameConfig.Monetization.PassConfirmPollInterval,
	clock = os.clock,
	failCooldown = GameConfig.Monetization.PassCheckFailCooldown,
})

local function stateOf(player: Player, key: string): MonetizationLogic.PassState
	return checker:state(player, key)
end

-- 2倍パスの差額（Profile.pendingPassBonus）の精算。所持が確定していて、プロフィールが使えるときだけ
-- （Loading / WaitingLock / Failed / Lost では SessionDataService が何もしない）。
-- ZENII を足すのと 0 に戻すのは同じプロフィールへの同時の書き換えなので、保存に失敗しても二重にはならない
-- （次の保存で両方一緒に書かれる。一度も書けなければ DataStore 側は精算前のままで、次のセッションで1回だけ精算される）
-- 捨てたいのにプロフィールが使えず捨てられなかった人（データの読み込み中に買ったとき。監査 7a2d3ab 低2）。
-- 次にプロフィールが使えたときの精算で、精算より先に捨てる（MonetizationLogic.passBonusSteps）
local discardMarks: { [Player]: boolean } = {}

-- 購入で捨てたあとのすぐ保存。人ごとに「保存待ち」の印を1つ持ち、保存中は新しく始めない
-- （終わったあとに頼まれていたらもう1回だけ保存する。監査 ce8ddbe 低1）
local saveGates: { [Player]: MonetizationLogic.SaveGate } = setmetatable({}, { __mode = "k" }) :: any

local function requestSaveNow(player: Player)
	local gate = saveGates[player]
	if not gate then
		gate = MonetizationLogic.newSaveGate()
		saveGates[player] = gate
	end
	if not MonetizationLogic.gateRequest(gate) then
		return
	end
	task.spawn(function()
		repeat
			local ok, err = pcall(DataService.saveNow, player)
			if not ok then
				warn(`[MonetizationService] すぐ保存に失敗 {player.UserId}: {err}`)
			end
		until not MonetizationLogic.gateFinish(gate)
	end)
end

-- discard = 貯めた差額を捨てる（使えなければ印を付けて、読み込めたときに捨てる）。
-- 購入の確認中は Owned でも払わずに捨てる（どの確認が Owned を書いても同じ扱い。監査 7a2d3ab 低1）
local function settlePassBonus(player: Player, state: MonetizationLogic.PassState, save: boolean, discard: boolean?)
	local confirming = checker:isConfirming(player, "double_pass")
	local discardMarked = discard == true or discardMarks[player] == true
	local steps, keepMark = MonetizationLogic.passBonusSteps(
		SessionDataService.get(player) ~= nil,
		state,
		confirming,
		discardMarked
	)
	discardMarks[player] = if keepMark then true else nil
	local granted, changed, saveNow = 0, false, false
	for _, step in steps do
		local g, c = SessionDataService.settlePendingPassBonus(player, step)
		granted += g
		changed = changed or c
		saveNow = saveNow or MonetizationLogic.saveNowAfterSettle(discardMarked or confirming, step, c)
	end
	if saveNow then
		-- 購入のために捨てた: まとめ保存を待たずに裏ですぐ書く（失敗したら DataService がまとめ保存の印を付け直す。監査 1da0dff 低1）
		requestSaveNow(player)
	end
	if granted > 0 then
		print(`[MonetizationService] 2倍パスの差額を付与 {player.UserId}: {granted}`)
	end
	if changed and save then
		DataService.markDirty(player) -- まとめ保存で書く
	end
end

publish = function(player: Player)
	local state = stateOf(player, "double_pass")
	-- 所持の確認ができた・データが読み込めたときに、貯めた差額を精算する
	settlePassBonus(player, state, true)
	local before = player:GetAttribute("DoublePassState")
	local neonBefore = player:GetAttribute("NeonSetState")
	local neon = stateOf(player, "neon_set")
	player:SetAttribute("DoublePassState", state)
	player:SetAttribute("HasDoublePass", state == "Owned")
	player:SetAttribute("CanBuyBoost", MonetizationLogic.canPromptBoost(state, DataService.canSave(player)))
	player:SetAttribute("NeonSetState", neon)
	local limitedChanged = false
	for _, skinId in LIMITED_KEYS do
		local attr = limitedAttr(skinId)
		local old = player:GetAttribute(attr)
		local now = stateOf(player, skinId)
		player:SetAttribute(attr, now)
		if old ~= nil and old ~= now then
			limitedChanged = true
		end
	end
	if (before ~= nil and before ~= state) or (neonBefore ~= nil and neonBefore ~= neon) or limitedChanged then
		for _, handler in passChangedHandlers do
			task.spawn(handler, player)
		end
	end
end

-- Game Pass の所持状態が変わったとき（購入・確認できた）に呼ぶ（ShopService が ProfileUpdated(reason="robux") を送る）
function MonetizationService.onPassChanged(handler: (Player) -> ())
	table.insert(passChangedHandlers, handler)
end

-- Robux の購入を渡したとき（パック・ブーストは保存の成功後、Game Pass は購入で Owned にしたとき）
function MonetizationService.onRobuxGranted(handler: (Player, { [string]: any }) -> ())
	table.insert(grantedHandlers, handler)
end

local function fireGranted(player: Player, payload: { [string]: any })
	if robuxGranted and isPresent(player) then
		robuxGranted:FireClient(player, payload)
	end
	for _, handler in grantedHandlers do
		task.spawn(handler, player, payload)
	end
end

local function refreshInBackground(player: Player, key: string)
	-- 前の確認が全部失敗して休み中なら、裏の確認を始めない（PassChecker.refresh も同じ判定で止まる。監査 4852d50【中】）
	if checker:state(player, key) ~= "Unknown" or not isPresent(player) or checker:isCoolingDown(player, key) then
		return
	end
	task.spawn(function()
		checker:refresh(player, key)
	end)
end

-- その Game Pass の所持状態（キャッシュだけ。待たない）。わからなければ裏で確認を始める
function MonetizationService.passStateFor(player: Player, key: string): MonetizationLogic.PassState
	local state = stateOf(player, key)
	if state == "Unknown" then
		refreshInBackground(player, key)
	end
	return state
end

-- その Game Pass の所持状態（覚えている結果を読むだけ。待たない・裏の確認も始めない）。
-- 何度も呼ぶ所（投げるたびの CosmeticService）用。Unknown のままでも確認は参加時・購入時・ほかの呼び出しに任せる
function MonetizationService.peekPassState(player: Player, key: string): MonetizationLogic.PassState
	return stateOf(player, key)
end

-- 2倍パスの所持状態（前からある名前）
function MonetizationService.passState(player: Player): MonetizationLogic.PassState
	return MonetizationService.passStateFor(player, "double_pass")
end

-- 全 Game Pass の3状態（ShopEquip の判定用）。Unknown のものは裏で確認を始める
function MonetizationService.passStates(player: Player): { [string]: MonetizationLogic.PassState }
	local out = {}
	for _, key in PASS_KEYS do
		out[key] = MonetizationService.passStateFor(player, key)
	end
	return out
end

-- その人の購入（ProcessReceipt の付与〜保存）を処理中か。処理中は ShopPurchase を busy で断る
-- （パックの ZENII を保存の結果待ちの間に使われると、保存失敗の取り消しで残高が合わなくなるため。§2.4）
function MonetizationService.isGranting(player: Player): boolean
	return receiptBusy[player.UserId] == true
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
	-- 捨てる印が残っていれば、今回の差額を足す前に捨てる（今回の分まで捨てないように。印が無ければ何もしない）
	settlePassBonus(player, "Unknown", false)
	SessionDataService.addPendingPassBonus(player, shortfall)
	settlePassBonus(player, stateOf(player, "double_pass"), false)
end

-- 購入の記録（§12.1）の DataStore。初めて書くときに取る（Studio は _studio 付き）
local purchaseLogStore: DataStore? = nil
local function getPurchaseLogStore(): DataStore
	if purchaseLogStore == nil then
		purchaseLogStore = DataStoreService:GetDataStore(PurchaseLog.storeName(RunService:IsStudio()))
	end
	return purchaseLogStore :: DataStore
end

-- 付与して保存が成功した購入を PurchaseLog に1件書く（裏で。失敗しても購入は止めない。pcall＋警告、3回まで）。
-- 返金されても ZENII は引かない（記録だけ。プロデューサー決定）
local function writePurchaseLog(userId: number, info: ReceiptFlow.GrantInfo)
	local entry = PurchaseLog.entry(userId, info :: any, os.time())
	task.spawn(function()
		PurchaseLog.write(entry, {
			write = function(key: string, value: PurchaseLog.Entry)
				-- 再送の記録は、もう記録があれば上書きしない（PurchaseLog.merge が nil を返すと書かない）
				getPurchaseLogStore():UpdateAsync(key, function(old: any)
					local merged = PurchaseLog.merge(old, value)
					if merged == nil then
						return nil
					end
					return merged, { userId }
				end)
			end,
			wait = function(seconds: number)
				task.wait(seconds)
			end,
			log = function(message: string)
				warn(`[MonetizationService] {message}`)
			end,
		})
	end)
end

-- 保存が成功したあと: 購入を記録し、属性を新しい値にして、クライアントに知らせる
local function onReceiptGranted(player: any, info: ReceiptFlow.GrantInfo)
	local okLog, errLog = pcall(writePurchaseLog, player.UserId, info)
	if not okLog then
		warn(`[MonetizationService] 購入の記録を始められなかった {info.purchaseId}: {errLog}`)
	end
	if not isPresent(player) then
		return
	end
	local payload: { [string]: any } = { kind = info.kind, key = info.key }
	if info.kind == "pack" then
		player:SetAttribute("Zenii", info.balance)
		payload.zenii = info.zenii
		payload.balance = info.balance
		print(`[MonetizationService] ZENIIパックを付与 {player.UserId} {info.key} +{info.zenii} ({info.purchaseId})`)
	else
		player:SetAttribute("BoostExpiresAt", info.boostExpiresAt)
		payload.boostExpiresAt = info.boostExpiresAt
	end
	fireGranted(player, payload)
end

-- MarketplaceService.ProcessReceipt。PurchaseGranted を返すのは「付与済み」か「付与して保存が成功した」ときだけ
function MonetizationService.processReceipt(receipt: { [string]: any }): Enum.ProductPurchaseDecision
	local decision = ReceiptFlow.process(receipt, {
		findPlayer = function(userId: number): any?
			return Players:GetPlayerByUserId(userId)
		end,
		isPresent = isPresent,
		status = function(player: any): string?
			return SessionDataService.status(player)
		end,
		profile = function(player: any)
			return SessionDataService.get(player)
		end,
		canSave = function(player: any): boolean
			return DataService.canSave(player)
		end,
		save = function(player: any): boolean
			return DataService.saveNow(player)
		end,
		wait = function(seconds: number)
			task.wait(seconds)
		end,
		clock = os.clock,
		now = os.time,
		lock = function(userId: number)
			while receiptBusy[userId] do
				task.wait()
			end
			receiptBusy[userId] = true
		end,
		unlock = function(userId: number)
			receiptBusy[userId] = nil
		end,
		products = MonetizationLogic.productTable(),
		onGranted = onReceiptGranted,
		-- 付与済みの再送も記録する（保存のあと Granted を返す前に落ちた購入。監査 新9）
		onAlreadyGranted = function(player: any, info: ReceiptFlow.GrantInfo)
			writePurchaseLog(player.UserId, info)
		end,
		onReverted = function(player: any, profile)
			if isPresent(player) then
				player:SetAttribute("Zenii", profile.zenii)
				player:SetAttribute("BoostExpiresAt", profile.boostExpiresAt)
			end
		end,
		log = function(message: string)
			warn(`[MonetizationService] {message}`)
		end,
	})
	if decision == "Granted" then
		return Enum.ProductPurchaseDecision.PurchaseGranted
	end
	return Enum.ProductPurchaseDecision.NotProcessedYet
end

local function onPlayerAdded(player: Player)
	publish(player)
	for _, key in PASS_KEYS do
		refreshInBackground(player, key)
	end
	-- データの読み込み状態が変わったら CanBuyBoost を更新（読み込めたら差額も精算）
	player:GetAttributeChangedSignal("DataStatus"):Connect(function()
		publish(player)
	end)
end

local function onGamePassPurchased(player: Player, passId: any, wasPurchased: boolean)
	if not wasPurchased or not MonetizationLogic.isRealId(passId) or not isPresent(player) then
		return
	end
	for _, key in PASS_KEYS do
		if passId == PASS_IDS[key]() then
			-- wasPurchased だけでは Owned にしない（監査 中2）。裏で UserOwnsGamePassAsync を聞き直し、true なら Owned。
			-- 確かめている間は Unknown（失敗・false は少し待ってやり直す。PassChecker.confirmPurchase）
			task.spawn(function()
				local newlyOwned = checker:confirmPurchase(player, key, function()
					if key == "double_pass" then
						-- 確認中に「わからない」で貯めた差額は捨てる。Owned を書く直前（確認でも、確認中の refresh でも）か、
						-- Owned にならずに確認が終わったときに1回だけ呼ばれる（Owned 後の publish・あとの refresh で払わないように）。
						-- データの読み込み中なら印を付けて、読み込めたときに精算より先に捨てる
						settlePassBonus(player, "Unknown", true, true)
					end
				end, function()
					if key == "double_pass" then
						-- 確認を始めた時点で、買う前に貯めた差額を捨てる（確認が長く失敗したあと、あとの refresh で
						-- Owned になったときに、買う前の分まで払わないように。監査 新8 の残り）。
						-- データの読み込み中（Loading / WaitingLock）なら印を付けて、読み込めたときに精算より先に捨てる（監査 7a2d3ab 低2）
						settlePassBonus(player, "Unknown", true, true)
					end
				end)
				if newlyOwned and isPresent(player) then
					fireGranted(player, { kind = "pass", key = key })
				end
			end)
			return
		end
	end
end

function MonetizationService.start()
	-- 本物の ID が2つの商品に入っていたら、ここでエラーにして気づけるようにする（productTable が確かめる）
	MonetizationLogic.productTable()
	robuxGranted = Remotes.event("RobuxGranted")
	for _, p in Players:GetPlayers() do
		onPlayerAdded(p)
	end
	Players.PlayerAdded:Connect(onPlayerAdded)
	Players.PlayerRemoving:Connect(function(player)
		checker:forget(player)
		discardMarks[player] = nil
		saveGates[player] = nil
	end)
	MarketplaceService.PromptGamePassPurchaseFinished:Connect(onGamePassPurchased)
	MarketplaceService.ProcessReceipt = MonetizationService.processReceipt
end

return MonetizationService
