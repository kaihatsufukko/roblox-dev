--!strict
-- クライアントのエントリポイント

local DataStatusController = require(script.DataStatusController)
local EffectsController = require(script.EffectsController)
local HudController = require(script.HudController)
local MobileControls = require(script.MobileControls)
local RagdollController = require(script.RagdollController)
local ResultController = require(script.ResultController)
local ShopController = require(script.ShopController)
local ThrowController = require(script.ThrowController)
local TutorialController = require(script.TutorialController)
local TutorialHintController = require(script.TutorialHintController)

ThrowController.start()
HudController.start()
DataStatusController.start() -- 読み込み中・失敗の表示（ui-spec.md §4）
ShopController.start() -- HUD の後（ショップボタン・ZENII を Hud に足す）
TutorialHintController.start() -- Playing 中の状況ヒント（docs/tutorial-spec.md §7）
TutorialController.start() -- ShopController の後（ShopHud に「あそびかた」ボタンを足す）
MobileControls.start() -- HUD の後（持ち物パネルを投げるボタンの上に動かす）
ResultController.start()
EffectsController.start()
RagdollController.start()
