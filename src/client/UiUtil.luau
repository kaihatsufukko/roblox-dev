--!strict
-- UI をコードで組み立てるための小さな部品

local Players = game:GetService("Players")
local UserInputService = game:GetService("UserInputService")

local UiUtil = {}

UiUtil.Font = Enum.Font.GothamBold
UiUtil.MinTextSize = 18 -- スマホの最小文字サイズ（economy-and-shop.md §5）

UiUtil.Colors = {
	Panel = Color3.fromRGB(20, 22, 30),
	Text = Color3.fromRGB(255, 255, 255),
	SubText = Color3.fromRGB(190, 195, 210),
	Accent = Color3.fromRGB(255, 200, 60),
	Danger = Color3.fromRGB(255, 80, 80),
	Good = Color3.fromRGB(110, 230, 120),
	Me = Color3.fromRGB(60, 120, 220),
	Gold = Color3.fromRGB(255, 205, 60),
	Silver = Color3.fromRGB(200, 205, 215),
	Bronze = Color3.fromRGB(205, 140, 80),
}

-- タッチ主体の端末か（スマホ・タブレット）
function UiUtil.isTouch(): boolean
	return UserInputService.TouchEnabled and not UserInputService.KeyboardEnabled
end

function UiUtil.playerGui(): PlayerGui
	return Players.LocalPlayer:WaitForChild("PlayerGui") :: PlayerGui
end

-- 安全領域の内側に置く ScreenGui
function UiUtil.screenGui(name: string, displayOrder: number, ignoreInset: boolean?): ScreenGui
	local gui = Instance.new("ScreenGui")
	gui.Name = name
	gui.ResetOnSpawn = false
	gui.DisplayOrder = displayOrder
	gui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
	if ignoreInset then
		gui.IgnoreGuiInset = true
		gui.ScreenInsets = Enum.ScreenInsets.None
	else
		gui.ScreenInsets = Enum.ScreenInsets.CoreUISafeInsets
	end
	gui.Parent = UiUtil.playerGui()
	return gui
end

function UiUtil.corner(parent: Instance, radius: number?): UICorner
	local c = Instance.new("UICorner")
	c.CornerRadius = UDim.new(0, radius or 10)
	c.Parent = parent
	return c
end

function UiUtil.padding(parent: Instance, px: number)
	local p = Instance.new("UIPadding")
	p.PaddingLeft = UDim.new(0, px)
	p.PaddingRight = UDim.new(0, px)
	p.PaddingTop = UDim.new(0, px)
	p.PaddingBottom = UDim.new(0, px)
	p.Parent = parent
end

function UiUtil.panel(name: string, parent: Instance, size: UDim2, position: UDim2, anchor: Vector2?): Frame
	local f = Instance.new("Frame")
	f.Name = name
	f.Size = size
	f.Position = position
	f.AnchorPoint = anchor or Vector2.zero
	f.BackgroundColor3 = UiUtil.Colors.Panel
	f.BackgroundTransparency = 0.35
	f.BorderSizePixel = 0
	f.Parent = parent
	UiUtil.corner(f)
	return f
end

function UiUtil.label(name: string, parent: Instance, text: string, textSize: number, size: UDim2, position: UDim2?): TextLabel
	local l = Instance.new("TextLabel")
	l.Name = name
	l.Text = text
	l.TextSize = math.max(textSize, UiUtil.MinTextSize)
	l.Font = UiUtil.Font
	l.TextColor3 = UiUtil.Colors.Text
	l.BackgroundTransparency = 1
	l.Size = size
	l.Position = position or UDim2.new()
	l.TextStrokeTransparency = 0.6
	l.Parent = parent
	return l
end

-- 0..1 の横バー。戻り値の fill の Size.X.Scale を変えて使う
function UiUtil.bar(name: string, parent: Instance, size: UDim2, position: UDim2, color: Color3, anchor: Vector2?): (Frame, Frame)
	local bg = Instance.new("Frame")
	bg.Name = name
	bg.Size = size
	bg.Position = position
	bg.AnchorPoint = anchor or Vector2.zero
	bg.BackgroundColor3 = Color3.fromRGB(40, 40, 50)
	bg.BackgroundTransparency = 0.2
	bg.BorderSizePixel = 0
	bg.Parent = parent
	UiUtil.corner(bg, 6)
	local fill = Instance.new("Frame")
	fill.Name = "Fill"
	fill.Size = UDim2.fromScale(0, 1)
	fill.BackgroundColor3 = color
	fill.BorderSizePixel = 0
	fill.Parent = bg
	UiUtil.corner(fill, 6)
	return bg, fill
end

function UiUtil.formatTime(seconds: number): string
	local s = math.max(0, math.ceil(seconds))
	return string.format("%d:%02d", s // 60, s % 60)
end

return UiUtil
