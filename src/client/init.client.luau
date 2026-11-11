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

ThrowController.start()
HudController.start()
DataStatusController.start() -- 読み込み中・失敗の表示（ui-spec.md §4）
ShopController.start() -- HUD の後（ショップボタン・ZENII を Hud に足す）
MobileControls.start() -- HUD の後（持ち物パネルを投げるボタンの上に動かす）
ResultController.start()
EffectsController.start()
RagdollController.start()
