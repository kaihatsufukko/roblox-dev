--!strict
-- 遊び方を見たかどうか（docs/tutorial-spec.md §2.3・§10.2・§11）。
--
--   TutorialDone (RemoteEvent C->S) stage: number   1 = 前半を見た / 2 = 全部見た・スキップ
--   Player 属性 TutorialDone: number（0〜Parts）    nil = データ未読み込み・失敗・使えない状態
--
-- 決まり:
--   - require の向きは TutorialService -> SessionDataService / DataService だけ（逆向きはしない。DataService と輪を作らない）。
--     SessionDataService には属性も Remote も置かない
--   - 属性はデータの状態（Player 属性 DataStatus）の変化を見て書く: 使える（get(player) ~= nil）なら profile.tutorialDone、
--     使えない（Loading / WaitingLock / Failed / Lost / Released）なら消す（古い値で自動表示を間違えないように）
--   - Remote: レート制限（RateLimits.TutorialDone、超えたら黙って捨てる）-> 値の確認（整数 1〜Parts。だめなら
--     RemoteGuard.reject "bad_stage"）-> データが使えなければ黙って捨てる -> 今より大きいときだけ反映して保存の印。
--     フェーズは見ない（Results 中に手で見終わることもある）
--   - 報酬は付けない。点数・ZENII・所持品・投げる性能のどれにも使わない（表示を出すかどうかだけ）

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local GameConfig = require(Shared:WaitForChild("GameConfig"))
local TutorialLogic = require(Shared:WaitForChild("TutorialLogic"))

local DataService = require(script.Parent.DataService)
local RemoteGuard = require(script.Parent.RemoteGuard)
local Remotes = require(script.Parent.Remotes)
local SessionDataService = require(script.Parent.SessionDataService)

local TutorialService = {}

local ATTR = "TutorialDone"
local REMOTE = "TutorialDone"

-- 属性を今のデータに合わせる（使えないときは消す）
local function publish(player: Player)
	local profile = SessionDataService.get(player)
	if profile then
		-- 保存データは Parts を超える値（将来の版が書いた値）もそのまま持つ。属性に出すときだけ丸める
		player:SetAttribute(ATTR, math.min(profile.tutorialDone, GameConfig.Tutorial.Parts))
	else
		player:SetAttribute(ATTR, nil)
	end
end

local function onDone(player: Player, stage: any)
	if not TutorialLogic.validStage(stage) then
		RemoteGuard.reject(player, REMOTE, "bad_stage")
		return
	end
	local profile = SessionDataService.get(player)
	if not profile then
		return -- データが使えない: 黙って捨てる（次のセッションでもう一度出るだけ）
	end
	local nextValue = TutorialLogic.applyDone(profile.tutorialDone, stage)
	if nextValue == nil then
		return -- 減らさない・同じ値は保存しない
	end
	profile.tutorialDone = nextValue
	player:SetAttribute(ATTR, nextValue)
	DataService.markDirty(player) -- まとめ保存（FlushInterval 秒ごと）
end

local function onPlayerAdded(player: Player)
	player:GetAttributeChangedSignal("DataStatus"):Connect(function()
		publish(player)
	end)
	publish(player) -- start より前に読み込みが終わっていた人
end

function TutorialService.start()
	RemoteGuard.connect(Remotes.event(REMOTE), GameConfig.RateLimits.TutorialDone, onDone)
	for _, p in Players:GetPlayers() do
		onPlayerAdded(p)
	end
	Players.PlayerAdded:Connect(onPlayerAdded)
end

return TutorialService
