--!strict
-- ZENII 2倍パス（Game Pass）の所持確認と、30分ZENIIブーストの判定（economy-and-shop.md §3.4）。
-- 純粋な判定は MonetizationLogic。購入処理（ProcessReceipt）はまだ作らない（ShopService で作る）。
--
--   - 2倍パス: 参加時に UserOwnsGamePassAsync を pcall で確認してキャッシュ（失敗したら間隔をあけて数回やり直す）。
--     PromptGamePassPurchaseFinished でも更新する。
--     報酬の計算（multiplierFlags）はキャッシュだけを見て待たない（Heartbeat の tick の中で呼ばれるため。監査 2-2）。
--     まだ確認できていなければ「所持なし」で計算し、passUnknown = true を返して裏で確認し直す
--   - ブースト: プロフィールの boostExpiresAt（os.time）で判定。重ねると延長
--   - 2倍パス所持者にはブーストを売らない・適用しない（上限が2倍なので意味がない）
--   - GameConfig.Monetization の ID が仮 ID（0）の間は、所持なし・販売なし
--
-- Player の属性（表示用。ショップ UI はこれを見てボタンを出す／隠す）:
--   HasDoublePass  2倍パスを持っている
--   CanBuyBoost    ブーストの購入ボタンを出してよい（2倍パスなし・本物の ID・データ読み込み済み）

local MarketplaceService = game:GetService("MarketplaceService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local GameConfig = require(Shared:WaitForChild("GameConfig"))
local MonetizationLogic = require(Shared:WaitForChild("MonetizationLogic"))

local SessionDataService = require(script.Parent.SessionDataService)

local MonetizationService = {}

local passCache: { [Player]: boolean } = {}
local checking: { [Player]: boolean } = {} -- 裏で確認中（同じ人の確認を重ねない）

local CHECK_ATTEMPTS = 3 -- 裏での確認のやり直し回数
local CHECK_RETRY_DELAY = 5 -- やり直しの間隔（秒）

local function publish(player: Player)
	local owns = passCache[player] == true
	player:SetAttribute("HasDoublePass", owns)
	local canBuy = MonetizationLogic.canBuyBoost(owns) and SessionDataService.get(player) ~= nil
	player:SetAttribute("CanBuyBoost", canBuy)
end

-- UserOwnsGamePassAsync を1回呼ぶ（yield する）。確認できたらキャッシュして true
local function checkOnce(player: Player, passId: number): boolean
	local ok, owns = pcall(function()
		return MarketplaceService:UserOwnsGamePassAsync(player.UserId, passId)
	end)
	if not ok then
		warn(`[MonetizationService] 2倍パスの確認に失敗 {player.UserId}: {owns}`)
		return false -- キャッシュしない
	end
	if player.Parent == Players and passCache[player] ~= true then
		-- 購入直後（PromptGamePassPurchaseFinished で true にした後）に、古い答えで false に戻さない
		passCache[player] = owns == true
		publish(player)
	end
	return true
end

-- 裏で確認する（失敗したら CHECK_RETRY_DELAY 秒あけて CHECK_ATTEMPTS 回まで）。確認中なら何もしない
local function refreshInBackground(player: Player)
	local passId = GameConfig.Monetization.DoublePassId
	if not MonetizationLogic.isRealId(passId) or checking[player] or player.Parent ~= Players then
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

-- 2倍パスを持っているか（キャッシュだけ。待たない）。まだ確認できていなければ nil
function MonetizationService.cachedOwnsDoublePass(player: Player): boolean?
	if not MonetizationLogic.isRealId(GameConfig.Monetization.DoublePassId) then
		return false -- 仮 ID の間は所持なし
	end
	return passCache[player]
end

-- 2倍パスを持っているか（キャッシュが無ければその場で確認する。yield することがある）。
-- 購入まわり専用。報酬の計算では使わない（multiplierFlags を使う）
function MonetizationService.ownsDoublePass(player: Player): boolean
	local cached = MonetizationService.cachedOwnsDoublePass(player)
	if cached ~= nil then
		return cached
	end
	checkOnce(player, GameConfig.Monetization.DoublePassId)
	return passCache[player] == true
end

-- ブーストの購入画面を出してよいか（将来の ShopService が PromptProductPurchase の前に呼ぶ）
function MonetizationService.canPromptBoost(player: Player): boolean
	if SessionDataService.get(player) == nil then
		return false -- 読み込み中・失敗中は購入させない
	end
	return MonetizationLogic.canBuyBoost(MonetizationService.ownsDoublePass(player))
end

-- ブーストを適用（将来の ProcessReceipt から呼ぶ）。2倍パス所持者・仮 ID・データ未読み込みは拒否。
-- 成功したら新しい期限、拒否したら nil と理由
function MonetizationService.tryApplyBoost(player: Player): (number?, string?)
	if SessionDataService.get(player) == nil then
		return nil, "no_data"
	end
	if MonetizationService.ownsDoublePass(player) then
		return nil, "has_double_pass"
	end
	if not MonetizationLogic.canBuyBoost(false) then
		return nil, "not_for_sale"
	end
	local expires = SessionDataService.extendBoost(player, os.time())
	if expires == nil then
		return nil, "no_data"
	end
	return expires, nil
end

-- RewardService の multiplierProvider（キャッシュだけを見て待たない）。2倍パスがあればブーストは使わない（最大2倍）。
-- 2倍パスをまだ確認できていなければ「所持なし」で計算して passUnknown = true（結果画面で知らせる）、裏で確認し直す
function MonetizationService.multiplierFlags(
	player: Player
): { hasDoublePass: boolean, boostActive: boolean, passUnknown: boolean }
	local cached = MonetizationService.cachedOwnsDoublePass(player)
	if cached == nil then
		refreshInBackground(player)
	end
	local owns = cached == true
	local profile = if owns then nil else SessionDataService.get(player)
	local flags = MonetizationLogic.multiplierFlags(owns, profile, os.time())
	return { hasDoublePass = flags.hasDoublePass, boostActive = flags.boostActive, passUnknown = cached == nil }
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
		passCache[player] = true
		publish(player)
	end)
end

return MonetizationService
