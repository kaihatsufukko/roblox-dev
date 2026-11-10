--!strict
-- ZENII 2倍パス（Game Pass）の所持確認と、30分ZENIIブーストの判定（economy-and-shop.md §3.4）。
-- 純粋な判定は MonetizationLogic。購入処理（ProcessReceipt）はまだ作らない（ShopService で作る）。
--
--   - 2倍パス: UserOwnsGamePassAsync を pcall で確認してキャッシュ（参加時と PromptGamePassPurchaseFinished で更新）。
--     確認に失敗したらキャッシュせず「所持なし」扱い（次に聞かれたときにもう一度確認）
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

local function publish(player: Player)
	local owns = passCache[player] == true
	player:SetAttribute("HasDoublePass", owns)
	local canBuy = MonetizationLogic.canBuyBoost(owns) and SessionDataService.get(player) ~= nil
	player:SetAttribute("CanBuyBoost", canBuy)
end

-- 2倍パスを持っているか（キャッシュ。未確認なら確認する。yield することがある）
function MonetizationService.ownsDoublePass(player: Player): boolean
	local passId = GameConfig.Monetization.DoublePassId
	if not MonetizationLogic.isRealId(passId) then
		return false -- 仮 ID の間は所持なし
	end
	local cached = passCache[player]
	if cached ~= nil then
		return cached
	end
	local ok, owns = pcall(function()
		return MarketplaceService:UserOwnsGamePassAsync(player.UserId, passId)
	end)
	if not ok then
		warn(`[MonetizationService] 2倍パスの確認に失敗 {player.UserId}: {owns}`)
		return false -- キャッシュしない
	end
	if player.Parent == Players then
		passCache[player] = owns == true
		publish(player)
	end
	return owns == true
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

-- RewardService の multiplierProvider。2倍パスがあればブーストは使わない（最大2倍）
function MonetizationService.multiplierFlags(player: Player): { hasDoublePass: boolean, boostActive: boolean }
	local owns = MonetizationService.ownsDoublePass(player)
	local profile = if owns then nil else SessionDataService.get(player)
	return MonetizationLogic.multiplierFlags(owns, profile, os.time())
end

local function onPlayerAdded(player: Player)
	publish(player)
	task.spawn(MonetizationService.ownsDoublePass, player)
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
