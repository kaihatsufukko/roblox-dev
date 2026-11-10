--!strict
-- セッション中（メモリ上）のプレイヤーデータ。
-- 今回は DataStore に保存しない（次の作業）。Profile は ProfileLogic の形（数値・文字列・配列だけ）なので、
-- そのまま DataStore の UpdateAsync に渡せる。保存を足すときは load/save をここに追加する。
--
-- Player の属性: Zenii（所持 ZENII。表示用）

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local ProfileLogic = require(Shared:WaitForChild("ProfileLogic"))
local RewardLogic = require(Shared:WaitForChild("RewardLogic"))

local SessionDataService = {}

local profiles: { [Player]: ProfileLogic.Profile } = {}

function SessionDataService.get(player: Player): ProfileLogic.Profile
	local profile = profiles[player]
	if not profile then
		-- TODO(次の作業): DataStore から読み込む。読み込み失敗中は報酬の付与・購入を止める
		profile = ProfileLogic.new()
		profiles[player] = profile
		player:SetAttribute("Zenii", profile.zenii)
	end
	return profile
end

-- 報酬を加算して新しい残高を返す
function SessionDataService.applyReward(player: Player, breakdown: RewardLogic.RewardBreakdown, day: number): number
	local profile = SessionDataService.get(player)
	local balance = ProfileLogic.applyReward(profile, breakdown, day)
	player:SetAttribute("Zenii", balance)
	return balance
end

function SessionDataService.start()
	for _, p in Players:GetPlayers() do
		SessionDataService.get(p)
	end
	Players.PlayerAdded:Connect(function(player)
		SessionDataService.get(player)
	end)
	Players.PlayerRemoving:Connect(function(player)
		-- TODO(次の作業): ここで DataStore に保存してから消す
		profiles[player] = nil
	end)
end

return SessionDataService
