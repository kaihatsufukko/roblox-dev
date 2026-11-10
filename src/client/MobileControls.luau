--!strict
-- スマホの「投げる」ボタン（economy-and-shop.md §5.2）。
-- ボタン本体は ThrowController が ContextActionService:BindAction(createTouchButton=true) で作る。
-- ここでは見た目と位置だけ整える（押す・離すは ContextActionService から ThrowController に届く）。
--   直径 = max(100px, 画面の短い辺 × 0.16)
--   標準ジャンプボタンの左上に 16px 以上離して置く。見つからなければ画面の X 82%・Y 62% を中心に。
--   押している間はチャージ（下から満ちる）、クールダウン中は暗くして上から明るくなる。

local ContextActionService = game:GetService("ContextActionService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage:WaitForChild("Shared")

local HudController = require(script.Parent.HudController)
local ThrowController = require(script.Parent.ThrowController)
local UiUtil = require(script.Parent.UiUtil)

local player = Players.LocalPlayer
local C = UiUtil.Colors

local MobileControls = {}

local GAP = 16

local button: ImageButton? = nil
local chargeGradient: UIGradient? = nil
local cooldownGradient: UIGradient? = nil

local function diameter(): number
	local camera = Workspace.CurrentCamera
	local vp = if camera then camera.ViewportSize else Vector2.new(800, 400)
	return math.max(100, math.min(vp.X, vp.Y) * 0.16)
end

local function findJumpButton(): GuiObject?
	local touchGui = UiUtil.playerGui():FindFirstChild("TouchGui")
	local frame = touchGui and touchGui:FindFirstChild("TouchControlFrame")
	local jump = frame and frame:FindFirstChild("JumpButton")
	if jump and jump:IsA("GuiObject") and jump.Visible then
		return jump
	end
	return nil
end

-- 円の中を下から alpha だけ塗る UIGradient（Rotation=-90 で下→上）
local function setFill(gradient: UIGradient, alpha: number, fromTop: boolean)
	local a = math.clamp(alpha, 0, 1)
	gradient.Rotation = if fromTop then 90 else -90
	if a <= 0.001 then
		gradient.Transparency = NumberSequence.new(1)
	elseif a >= 0.999 then
		gradient.Transparency = NumberSequence.new(0)
	else
		gradient.Transparency = NumberSequence.new({
			NumberSequenceKeypoint.new(0, 0),
			NumberSequenceKeypoint.new(a, 0),
			NumberSequenceKeypoint.new(math.min(1, a + 0.001), 1),
			NumberSequenceKeypoint.new(1, 1),
		})
	end
end

local function overlay(parent: GuiObject, name: string, color: Color3, transparency: number, z: number): UIGradient
	local frame = Instance.new("Frame")
	frame.Name = name
	frame.Size = UDim2.fromScale(1, 1)
	frame.BackgroundColor3 = color
	frame.BackgroundTransparency = transparency
	frame.BorderSizePixel = 0
	frame.ZIndex = z
	frame.Active = false -- 押す判定はボタン本体（ContextActionService）に任せる
	frame.Parent = parent
	UiUtil.corner(frame, 999)
	local gradient = Instance.new("UIGradient")
	gradient.Parent = frame
	setFill(gradient, 0, false)
	return gradient
end

-- ContextActionService のボタンに見た目を付ける（作り直されたら付け直す）
local function decorate(b: ImageButton)
	button = b
	ContextActionService:SetTitle(ThrowController.ActionName, "投げる")
	b.Image = ""
	b.PressedImage = ""
	b.BackgroundColor3 = Color3.fromRGB(230, 90, 60)
	b.BackgroundTransparency = 0.15
	UiUtil.corner(b, 999)
	local stroke = Instance.new("UIStroke")
	stroke.Thickness = 3
	stroke.Color = C.Text
	stroke.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
	stroke.Parent = b
	local title = b:FindFirstChild("ActionTitle")
	if title and title:IsA("TextLabel") then
		title.Font = UiUtil.Font
		title.TextScaled = false
		title.TextSize = 22
		title.TextColor3 = C.Text
		title.ZIndex = 5
	end
	chargeGradient = overlay(b, "Charge", C.Accent, 0.35, 2)
	cooldownGradient = overlay(b, "Cooldown", Color3.new(0, 0, 0), 0.45, 3)
end

local function layout()
	local b = ContextActionService:GetButton(ThrowController.ActionName) :: ImageButton?
	if not b then
		return
	end
	if b ~= button then
		decorate(b)
	end
	local parent = b.Parent
	if not parent or not parent:IsA("GuiObject") then
		return
	end
	local d = diameter()
	b.Size = UDim2.fromOffset(d, d)
	-- ボタンの親（ContextButtonFrame）基準の座標に直して置く
	local base = parent.AbsolutePosition
	local jump = findJumpButton()
	if jump then
		-- ジャンプボタンの左上（ボタンの右下の角をジャンプの左上の角から GAP 離す）
		local jp = jump.AbsolutePosition
		b.AnchorPoint = Vector2.new(1, 1)
		b.Position = UDim2.fromOffset(jp.X - base.X - GAP, jp.Y - base.Y - GAP)
	else
		local camera = Workspace.CurrentCamera
		local vp = if camera then camera.ViewportSize else Vector2.new(800, 400)
		b.AnchorPoint = Vector2.new(0.5, 0.5)
		b.Position = UDim2.fromOffset(vp.X * 0.82 - base.X, vp.Y * 0.62 - base.Y)
	end
	-- 持ち物は投げるボタンの上（HUD の ScreenGui 基準）
	task.defer(function()
		local item = HudController.getItemPanel()
		local hudGui = item:FindFirstAncestorWhichIsA("ScreenGui")
		local origin = if hudGui then hudGui.AbsolutePosition else Vector2.zero
		local bp = b.AbsolutePosition - origin
		item.AnchorPoint = Vector2.new(0.5, 1)
		item.Position = UDim2.fromOffset(bp.X + d / 2, bp.Y - 8)
	end)
end

local function update()
	local b = button
	local cg, dg = chargeGradient, cooldownGradient
	if not b or not cg or not dg or not b.Parent then
		return
	end
	local phase = Shared:GetAttribute("RoundPhase")
	b.Visible = phase ~= "Results" and phase ~= "Countdown"
	setFill(cg, ThrowController.getChargeAlpha(), false)
	local endsAt = (player:GetAttribute("CooldownEndsAt") :: number?) or 0
	local duration = (player:GetAttribute("CooldownDuration") :: number?) or 0
	local remaining = endsAt - Workspace:GetServerTimeNow()
	setFill(dg, if duration > 0 and remaining > 0 then remaining / duration else 0, false)
end

function MobileControls.start()
	if not UiUtil.isTouch() then
		return
	end
	layout()
	-- 画面の向きの変更や TouchGui / ContextActionGui の作り直しに追従
	local camera = Workspace.CurrentCamera
	if camera then
		camera:GetPropertyChangedSignal("ViewportSize"):Connect(function()
			task.defer(layout)
		end)
	end
	UiUtil.playerGui().ChildAdded:Connect(function(child)
		if child.Name == "TouchGui" or child.Name == "ContextActionGui" then
			task.delay(0.5, layout)
		end
	end)
	task.delay(1, layout)
	RunService.RenderStepped:Connect(update)
end

return MobileControls
