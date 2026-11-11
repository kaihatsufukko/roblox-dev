--!strict
-- Playing 中の状況ヒント（docs/tutorial-spec.md §7）。1行・4秒・同時に1つ。押せない（タップ・クリックを吸わない）。
-- 判定は TutorialHintLogic（純関数）。ここは属性・Remote・自分の位置から出来事と facts を集めるだけ。
-- 何もサーバーに送らない。回数はセッション中だけ覚える。
--
-- 出す人: TutorialController が決める（setTarget）。決まるまでは「不明」として出す（§2.4）。
-- 目次の「ヒントを出す」（setUserEnabled）はそれより優先する。

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local TweenService = game:GetService("TweenService")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local ArenaLogic = require(Shared:WaitForChild("ArenaLogic"))
local GameConfig = require(Shared:WaitForChild("GameConfig"))
local TutorialHintLogic = require(Shared:WaitForChild("TutorialHintLogic"))
local TutorialText = require(Shared:WaitForChild("TutorialText"))

local ThrowController = require(script.Parent.ThrowController)
local UiUtil = require(script.Parent.UiUtil)

local player = Players.LocalPlayer
local C = UiUtil.Colors

local TutorialHintController = {}

local TICK = 0.2 -- 判定の間隔（H3 の場外判定もこの間隔）

local state = TutorialHintLogic.new(true)
local target: boolean? = nil -- §2.4 の判定（nil = まだ決まらない → 出す）
local userEnabled: boolean? = nil -- 目次で選んだ値（nil = 選んでいない）

local gui: ScreenGui
local panel: Frame
local textLabel: TextLabel
local hideToken = 0

local bounds = ArenaLogic.defaultBounds()
local wasOut = false
local lastRagdollAt: number? = nil
local participatedThisRound = false

local function applyEnabled()
	local on = if userEnabled ~= nil then userEnabled else (target ~= false)
	TutorialHintLogic.setEnabled(state, on)
end

-- §2.4 の判定（セッションの最初に1回だけ。2回目以降は無視）
function TutorialHintController.setTarget(isTarget: boolean)
	if target ~= nil then
		return
	end
	target = isTarget
	applyEnabled()
end

-- 目次の「ヒントを出す: オン / オフ」（セッション中だけ）
function TutorialHintController.setUserEnabled(on: boolean)
	userEnabled = on
	applyEnabled()
end

function TutorialHintController.isEnabled(): boolean
	return state.enabled
end

local function placePanel()
	if UiUtil.layoutClass() == "Compact" then
		panel.AnchorPoint = Vector2.new(0.5, 0.5)
		panel.Position = UDim2.new(0.5, 0, 0.78, 0)
	else
		panel.AnchorPoint = Vector2.new(0.5, 1)
		panel.Position = UDim2.new(0.5, 0, 1, -120)
	end
end

local function hide()
	hideToken += 1
	panel.Visible = false
end

local function show(id: string, arg: any)
	local text = TutorialText.hint(id, UiUtil.inputKind(), arg)
	if text == "" then
		return
	end
	hideToken += 1
	local token = hideToken
	textLabel.Text = text
	placePanel()
	local base = panel.Position
	panel.Position = base + UDim2.fromOffset(0, 12)
	panel.Visible = true
	TweenService:Create(panel, TweenInfo.new(0.15, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), { Position = base }):Play()
	task.delay(GameConfig.Tutorial.HintSeconds, function()
		if token == hideToken then
			panel.Visible = false
		end
	end)
end

local function itemsOnField(): number
	local folder = Workspace:FindFirstChild(GameConfig.RuntimeFolders.Items)
	return if folder then #folder:GetChildren() else 0
end

local function facts(): TutorialHintLogic.Facts
	return {
		phase = Shared:GetAttribute("RoundPhase") :: string?,
		participant = player:GetAttribute("RoundParticipant") == true,
		spectator = player:GetAttribute("RoundSpectator") == true,
		lastSpurt = Shared:GetAttribute("LastSpurt") == true,
		ragdolled = player:GetAttribute("Ragdolled") == true,
		charging = ThrowController.isCharging(),
		itemsOnField = itemsOnField(),
	}
end

local function decideNow()
	local id, arg = TutorialHintLogic.decide(state, facts(), os.clock())
	if id then
		show(id, arg)
	end
end

local function rootPosition(): Vector3?
	local character = player.Character
	local root = character and character:FindFirstChild("HumanoidRootPart")
	if root and root:IsA("BasePart") then
		return root.Position
	end
	return nil
end

-- 場外になった瞬間（false -> true）を見る（H3）
local function checkRingOut(now: number)
	local pos = rootPosition()
	if not pos then
		return
	end
	local out = ArenaLogic.isRingOut(bounds, { x = pos.X, y = pos.Y, z = pos.Z })
	if out and not wasOut then
		TutorialHintLogic.noteRingOut(state, now, lastRagdollAt)
	end
	wasOut = out
end

local function build()
	gui = UiUtil.screenGui("TutorialHint", 7)
	panel = UiUtil.panel("Hint", gui, UDim2.fromOffset(0, 48), UDim2.new(0.5, 0, 1, -120), Vector2.new(0.5, 1))
	panel.AutomaticSize = Enum.AutomaticSize.X
	panel.Active = false
	panel.Interactable = false -- タップ・クリックを吸わない（カメラ操作も邪魔しない）
	panel.Visible = false
	UiUtil.padding(panel, 10)
	local limit = Instance.new("UISizeConstraint")
	limit.MaxSize = Vector2.new(560, math.huge)
	limit.Parent = panel
	local list = Instance.new("UIListLayout")
	list.FillDirection = Enum.FillDirection.Horizontal
	list.VerticalAlignment = Enum.VerticalAlignment.Center
	list.Padding = UDim.new(0, 8)
	list.SortOrder = Enum.SortOrder.LayoutOrder
	list.Parent = panel
	local icon = UiUtil.icon("icon_hint", panel, UDim2.fromOffset(28, 28), nil, C.Accent)
	icon.LayoutOrder = 1
	textLabel = UiUtil.label("Text", panel, "", 22, UDim2.fromOffset(0, 28))
	textLabel.AutomaticSize = Enum.AutomaticSize.XY
	textLabel.TextWrapped = true
	textLabel.LayoutOrder = 2
	local textLimit = Instance.new("UISizeConstraint")
	textLimit.MaxSize = Vector2.new(500, math.huge)
	textLimit.Parent = textLabel
end

function TutorialHintController.start()
	build()
	applyEnabled()
	if Shared:GetAttribute("RoundPhase") == "Playing" then
		-- Playing の途中で入った（途中参加）: 今を GO として数える
		participatedThisRound = player:GetAttribute("RoundParticipant") == true
		TutorialHintLogic.startRound(state, os.clock())
	end

	Shared:GetAttributeChangedSignal("RoundPhase"):Connect(function()
		local phase = Shared:GetAttribute("RoundPhase")
		if phase == "Playing" then
			participatedThisRound = player:GetAttribute("RoundParticipant") == true
			wasOut = false
			TutorialHintLogic.startRound(state, os.clock())
		elseif state.playingSince ~= nil then
			TutorialHintLogic.endRound(state, participatedThisRound)
			hide()
		else
			hide()
		end
	end)
	player:GetAttributeChangedSignal("RoundParticipant"):Connect(function()
		if player:GetAttribute("RoundParticipant") == true and Shared:GetAttribute("RoundPhase") == "Playing" then
			participatedThisRound = true -- 途中参加
		end
	end)
	-- 本当に投げられた（サーバーが CooldownEndsAt を書いた）ときだけ数える
	player:GetAttributeChangedSignal("CooldownEndsAt"):Connect(function()
		TutorialHintLogic.noteThrow(state, ThrowController.lastReleaseAlpha, os.clock())
		decideNow()
	end)
	player:GetAttributeChangedSignal("Ragdolled"):Connect(function()
		if player:GetAttribute("Ragdolled") == true then
			lastRagdollAt = os.clock()
		end
	end)
	task.spawn(function()
		local scoreEvent = Shared:WaitForChild("ScoreEvent") :: RemoteEvent
		scoreEvent.OnClientEvent:Connect(function(payload)
			if type(payload) ~= "table" then
				return
			end
			if payload.kind == "SelfFall" then
				TutorialHintLogic.noteSelfFall(state)
				decideNow()
			elseif payload.kind == "RingOut" then
				TutorialHintLogic.noteScoredRingOut(state)
				decideNow()
			end
		end)
	end)
	task.spawn(function()
		local fx = Shared:WaitForChild("GameFx") :: RemoteEvent
		fx.OnClientEvent:Connect(function(payload)
			if type(payload) == "table" and payload.kind == "Pickup" then
				TutorialHintLogic.notePickup(state, payload.itemId)
				decideNow()
			end
		end)
	end)
	task.spawn(function()
		while true do
			task.wait(TICK)
			if Shared:GetAttribute("RoundPhase") == "Playing" then
				checkRingOut(os.clock())
				decideNow()
			end
		end
	end)
end

return TutorialHintController
