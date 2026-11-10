--!strict
-- クライアントのエントリポイント

local EffectsController = require(script.EffectsController)
local HudController = require(script.HudController)
local MobileControls = require(script.MobileControls)
local RagdollController = require(script.RagdollController)
local ResultController = require(script.ResultController)
local ThrowController = require(script.ThrowController)

ThrowController.start()
HudController.start()
MobileControls.start() -- HUD の後（持ち物パネルを投げるボタンの上に動かす）
ResultController.start()
EffectsController.start()
RagdollController.start()
