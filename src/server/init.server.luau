--!strict
-- サーバーのエントリポイント。依存の少ない順に start() を呼ぶ。

local ArenaService = require(script.ArenaService)
local CollisionGroups = require(script.CollisionGroups)
local CosmeticService = require(script.CosmeticService)
local DataService = require(script.DataService)
local GimmickService = require(script.GimmickService)
local HitService = require(script.HitService)
local ItemSpawnService = require(script.ItemSpawnService)
local MonetizationService = require(script.MonetizationService)
local MovementService = require(script.MovementService)
local RagdollService = require(script.RagdollService)
local RemoteGuard = require(script.RemoteGuard)
local RewardService = require(script.RewardService)
local RoundService = require(script.RoundService)
local ScoreService = require(script.ScoreService)
local ShopService = require(script.ShopService)
local ThrowService = require(script.ThrowService)
local TutorialService = require(script.TutorialService)

ArenaService.start() -- 実行時フォルダとアリーナの寸法（ほかのサービスより先）
CollisionGroups.start()
RemoteGuard.start()
MovementService.start() -- 移動距離のチェック（テレポート対策）
DataService.start() -- 読み込み・保存（SessionDataService につなぐ）
TutorialService.start() -- 遊び方を見たか（属性 TutorialDone と Remote。DataService の後）
MonetizationService.start() -- 2倍パスの所持確認・ブースト
CosmeticService.start() -- スキンの見た目の表を確かめる（docs/cosmetic-spec.md）
ThrowService.setProjectileBuilder(CosmeticService.buildFor) -- 投げた物にスキンを付ける
RewardService.setMultiplierProvider(MonetizationService.multiplierFlags)
RewardService.setOnPassUnknownReward(MonetizationService.recordUnknownPassReward) -- 2倍パスの差額を貯める
RewardService.setPassesProvider(ShopService.passesOf) -- 称号の表示（Game Pass の所持は省略できない）
ScoreService.start()
RagdollService.start()
HitService.start()
ThrowService.start()
ItemSpawnService.start()
GimmickService.start()
RewardService.start()
ShopService.start() -- ショップの Remote（購入・装備・Robux の購入画面）
RewardService.setOnGranted(function(player)
	ShopService.pushProfile(player, "reward")
end)
RoundService.start() -- 最後（ほかのサービスのフックを設定する）
