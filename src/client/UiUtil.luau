--!strict
-- UI をコードで組み立てるための小さな部品

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local TweenService = game:GetService("TweenService")
local UserInputService = game:GetService("UserInputService")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local UiAssets = require(Shared:WaitForChild("UiAssets"))
local UiFormat = require(Shared:WaitForChild("UiFormat"))
local TutorialLogic = require(Shared:WaitForChild("TutorialLogic"))

local UiUtil = {}

UiUtil.Font = Enum.Font.GothamBold
UiUtil.NumberFont = Enum.Font.FredokaOne -- 数字だけのラベル用（日本語を含む文字列には使わない。ui-spec.md §1.3.2）
UiUtil.MinTextSize = 18 -- スマホの最小文字サイズ（economy-and-shop.md §5）
UiUtil.ScaledMinTextSize = 21 -- UIScale を使う画面の設計値の最小（21 × 0.86 ≒ 18。ui-spec.md §1.2.3）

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
	-- 明るいパネル（ショップ・結果・ダイアログ・案内。ui-spec.md §1.3.1）
	PanelLight = Color3.fromRGB(255, 248, 235),
	Ink = Color3.fromRGB(31, 35, 64),
	InkSub = Color3.fromRGB(88, 94, 120),
	CardBg = Color3.fromRGB(255, 255, 255),
	Buy = Color3.fromRGB(30, 158, 90),
	Equip = Color3.fromRGB(47, 111, 219),
	Short = Color3.fromRGB(198, 40, 40),
	Limited = Color3.fromRGB(123, 63, 228),
	Disabled = Color3.fromRGB(184, 188, 200),
	MeRow = Color3.fromRGB(255, 224, 138),
	Outline = Color3.fromRGB(31, 35, 64),
}

-- 1175 -> "1,175"（UiFormat.number と同じ）
UiUtil.formatNumber = UiFormat.number

-- 画面の広さ（ui-spec.md §1.2.1）。短い辺が 500 未満ならスマホ横持ち
export type LayoutClass = "Compact" | "Regular"
function UiUtil.layoutClass(): LayoutClass
	local camera = Workspace.CurrentCamera
	local v = if camera then camera.ViewportSize else Vector2.new(1280, 720)
	return if math.min(v.X, v.Y) < 500 then "Compact" else "Regular"
end

-- 画面の大きさに合わせた UIScale の値（ui-spec.md §1.2.2）
function UiUtil.scaleFor(layout: LayoutClass): number
	local camera = Workspace.CurrentCamera
	local v = if camera then camera.ViewportSize else Vector2.new(1280, 720)
	local base = if layout == "Compact" then Vector2.new(844, 390) else Vector2.new(1280, 720)
	return math.clamp(math.min(v.X / base.X, v.Y / base.Y), 0.86, 1.25)
end

-- root に UIScale を付け、画面の大きさが変わったら更新する。onLayout は Compact/Regular が変わったときに呼ぶ
function UiUtil.autoScale(root: GuiObject, onLayout: ((LayoutClass) -> ())?): UIScale
	local scale = Instance.new("UIScale")
	scale.Parent = root
	local last: LayoutClass? = nil
	local function update()
		local layout = UiUtil.layoutClass()
		scale.Scale = UiUtil.scaleFor(layout)
		if layout ~= last then
			last = layout
			if onLayout then
				onLayout(layout)
			end
		end
	end
	update()
	local camera = Workspace.CurrentCamera
	if camera then
		camera:GetPropertyChangedSignal("ViewportSize"):Connect(update)
	end
	return scale
end

-- ScreenGui の一番上に置く透明なフレーム。UIScale をかけても画面全体の大きさになるよう 1/scale の大きさにする。
-- 子の区画は Scale（この Root に対する割合）、部品は設計値の Offset で置けば、Offset だけが拡大縮小される
function UiUtil.scaledRoot(gui: ScreenGui, onLayout: ((LayoutClass) -> ())?): Frame
	local root = Instance.new("Frame")
	root.Name = "Root"
	root.BackgroundTransparency = 1
	root.AnchorPoint = Vector2.new(0.5, 0.5)
	root.Position = UDim2.fromScale(0.5, 0.5)
	root.Size = UDim2.fromScale(1, 1)
	root.Parent = gui
	local scale: UIScale
	scale = UiUtil.autoScale(root, onLayout)
	local function fit()
		root.Size = UDim2.fromScale(1 / scale.Scale, 1 / scale.Scale)
	end
	fit()
	scale:GetPropertyChangedSignal("Scale"):Connect(fit)
	return root
end

function UiUtil.stroke(parent: Instance, color: Color3, thickness: number, transparency: number?): UIStroke
	local s = Instance.new("UIStroke")
	s.Color = color
	s.Thickness = thickness
	s.Transparency = transparency or 0
	s.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
	s.Parent = parent
	return s
end

-- ゲームパッド／キーボードで選んだときの青い枠（既定の SelectionImage）は、物の外側に描かれてスクロール枠からはみ出して見える。
-- 内側に収まる枠（SelectionImageObject）に差し替える。3 px 内側
function UiUtil.insetSelection(target: GuiObject, color: Color3?)
	local margin = 3
	local frame = Instance.new("Frame")
	frame.Name = "SelectionInset"
	frame.BackgroundTransparency = 1
	frame.BorderSizePixel = 0
	frame.Size = UDim2.fromScale(1, 1)
	local inner = Instance.new("Frame")
	inner.Name = "Ring"
	inner.BackgroundTransparency = 1
	inner.BorderSizePixel = 0
	inner.Position = UDim2.fromOffset(margin, margin)
	inner.Size = UDim2.new(1, -margin * 2, 1, -margin * 2)
	inner.Parent = frame
	UiUtil.corner(inner, 10)
	UiUtil.stroke(inner, color or UiUtil.Colors.Equip, 3)
	target.SelectionImageObject = frame
end

-- 明るいパネル用の文字（UIScale 前の設計値で最小 21）
function UiUtil.inkLabel(name: string, parent: Instance, text: string, textSize: number, size: UDim2, position: UDim2?): TextLabel
	local l = UiUtil.label(name, parent, text, math.max(textSize, UiUtil.ScaledMinTextSize), size, position)
	l.TextColor3 = UiUtil.Colors.Ink
	l.TextStrokeTransparency = 1
	return l
end

-- 押したとき 0.94 -> 1.0 に跳ねる（ui-spec.md §1.3.1）
local function pressBounce(button: GuiButton)
	local s = Instance.new("UIScale")
	s.Parent = button
	button.Activated:Connect(function()
		s.Scale = 0.94
		TweenService:Create(s, TweenInfo.new(0.12), { Scale = 1 }):Play()
	end)
end

-- 明るい画面のボタン（白文字は縁取り付き）。設計 56 以上の高さで使う
function UiUtil.button(name: string, parent: Instance, text: string, color: Color3, size: UDim2, position: UDim2?): TextButton
	local b = Instance.new("TextButton")
	b.Name = name
	b.Text = text
	b.Font = UiUtil.Font
	b.TextSize = 24
	b.TextColor3 = UiUtil.Colors.Text
	b.BackgroundColor3 = color
	b.BorderSizePixel = 0
	b.AutoButtonColor = true
	b.Size = size
	b.Position = position or UDim2.new()
	b.TextWrapped = true
	b.Selectable = true
	b.Parent = parent
	UiUtil.corner(b, 12)
	local textStroke = Instance.new("UIStroke")
	textStroke.ApplyStrokeMode = Enum.ApplyStrokeMode.Contextual
	textStroke.Thickness = 1.5
	textStroke.Color = UiUtil.Colors.Outline
	textStroke.Transparency = 0.4
	textStroke.Parent = b
	pressBounce(b)
	return b
end

-- 押せる／押せない（押せないボタンは灰色・Ink の文字・反応しない）
function UiUtil.setEnabled(b: TextButton, enabled: boolean, color: Color3?)
	b.Active = enabled
	b.AutoButtonColor = enabled
	b.Selectable = enabled
	if enabled then
		b.BackgroundColor3 = color or b.BackgroundColor3
		b.TextColor3 = UiUtil.Colors.Text
	else
		b.BackgroundColor3 = UiUtil.Colors.Disabled
		b.TextColor3 = UiUtil.Colors.Ink
	end
	local stroke = b:FindFirstChildOfClass("UIStroke")
	if stroke then
		stroke.Enabled = enabled
	end
end

-- アイコン（assets/ui の名前）。仮 ID の間は文字の代用表示（ui-spec.md §1.5）
function UiUtil.icon(name: string, parent: Instance, size: UDim2, position: UDim2?, fallbackColor: Color3?): GuiObject
	local id = UiAssets.get(name)
	if not UiAssets.isPlaceholder(id) then
		local img = Instance.new("ImageLabel")
		img.Name = name
		img.Image = id
		img.BackgroundTransparency = 1
		img.Size = size
		img.Position = position or UDim2.new()
		img.ScaleType = Enum.ScaleType.Fit
		img.Parent = parent
		return img
	end
	local text = UiAssets.Fallback[name] or ""
	local l = Instance.new("TextLabel")
	l.Name = name
	l.Text = text
	l.Font = UiUtil.Font
	l.TextScaled = true
	l.Size = size
	l.Position = position or UDim2.new()
	l.BorderSizePixel = 0
	l.TextColor3 = UiUtil.Colors.Ink
	if name == "icon_coin" then
		-- 黄色い丸に「Z」
		l.BackgroundColor3 = UiUtil.Colors.Gold
		l.BackgroundTransparency = 0
		local c = Instance.new("UICorner")
		c.CornerRadius = UDim.new(0.5, 0)
		c.Parent = l
	else
		l.BackgroundTransparency = 1
		l.TextColor3 = fallbackColor or UiUtil.Colors.Ink
	end
	l.Parent = parent
	return l
end

-- 本物の画像 ID が入っているか（仮 ID・空・知らない名前は false）。false の間は今までの文字・図形のまま出す
function UiUtil.hasImage(name: string): boolean
	return not UiAssets.isPlaceholder(UiAssets.get(name))
end

-- 文字のラベル・ボタンの左に小さいアイコンを足す（画像があるときだけ。無いときは何もしないので文字だけのまま）。
-- 文字は UIPadding の左を広げてずらす（今ある UIPadding があればそれを広げる）
function UiUtil.leadingIcon(target: GuiObject, name: string, px: number): ImageLabel?
	if not UiUtil.hasImage(name) then
		return nil
	end
	local gap = 6
	local pad = target:FindFirstChildOfClass("UIPadding")
	if pad == nil then
		pad = Instance.new("UIPadding")
		pad.Parent = target
	end
	local p = pad :: UIPadding
	p.PaddingLeft = UDim.new(p.PaddingLeft.Scale, p.PaddingLeft.Offset + px + gap)
	local img = UiUtil.icon(name, target, UDim2.fromOffset(px, px), UDim2.new(0, -(px + gap), 0.5, 0)) :: ImageLabel
	img.Name = "LeadingIcon"
	img.AnchorPoint = Vector2.new(0, 0.5)
	return img
end

-- 9スライスの枠の画像を target の背面に敷く（画像があるときだけ。target の背景は透明にする）。
-- inset = target の UIPadding（子は UIPadding の内側に置かれるので、その分だけ外へ広げる）。
-- UIListLayout を持つ物には使わない（枠の画像も並べられてしまう）
function UiUtil.nineSlice(target: GuiObject, name: string, inset: number?): ImageLabel?
	if not UiUtil.hasImage(name) then
		return nil
	end
	local i = inset or 0
	local sc = UiAssets.SliceCenter
	local img = Instance.new("ImageLabel")
	img.Name = "Frame9Slice"
	img.Image = UiAssets.get(name)
	img.BackgroundTransparency = 1
	img.ScaleType = Enum.ScaleType.Slice
	img.SliceCenter = Rect.new(sc.x0, sc.y0, sc.x1, sc.y1)
	img.Position = UDim2.fromOffset(-i, -i)
	img.Size = UDim2.new(1, i * 2, 1, i * 2)
	img.ZIndex = 0 -- 中身（ZIndex 1）より後ろ
	img.Parent = target
	target.BackgroundTransparency = 1
	return img
end

-- 「[coin] 1,175」の横並び（AutomaticSize=X で桁が増えても切れない）。戻り値の数字ラベルの Text を変えて使う
function UiUtil.coinAmount(name: string, parent: Instance, textSize: number, color: Color3?): (Frame, TextLabel)
	local f = Instance.new("Frame")
	f.Name = name
	f.BackgroundTransparency = 1
	f.AutomaticSize = Enum.AutomaticSize.X
	f.Size = UDim2.fromOffset(0, math.ceil(textSize * 1.2))
	f.Parent = parent
	local list = Instance.new("UIListLayout")
	list.FillDirection = Enum.FillDirection.Horizontal
	list.VerticalAlignment = Enum.VerticalAlignment.Center
	list.Padding = UDim.new(0, 6)
	list.SortOrder = Enum.SortOrder.LayoutOrder
	list.Parent = f
	local iconSize = math.ceil(textSize * 1.1)
	local ic = UiUtil.icon("icon_coin", f, UDim2.fromOffset(iconSize, iconSize))
	ic.LayoutOrder = 1
	local n = Instance.new("TextLabel")
	n.Name = "Amount"
	n.Text = "—"
	n.Font = UiUtil.NumberFont
	n.TextSize = textSize
	n.TextColor3 = color or UiUtil.Colors.Ink
	n.BackgroundTransparency = 1
	n.AutomaticSize = Enum.AutomaticSize.X
	n.Size = UDim2.fromOffset(0, math.ceil(textSize * 1.2))
	n.LayoutOrder = 2
	n.Parent = f
	return f, n
end

-- 短いお知らせ（ui-spec.md §2.9）。画面上部中央に 2.5 秒、同時に1つ
export type ToastKind = "ok" | "equip" | "robux" | "error" | "info"
local toastGui: ScreenGui? = nil
local toastToken = 0
function UiUtil.toast(text: string, kind: ToastKind?)
	local k = kind or "info"
	if toastGui == nil then
		toastGui = UiUtil.screenGui("Toast", 40)
	end
	local gui = toastGui :: ScreenGui
	gui:ClearAllChildren()
	toastToken += 1
	local token = toastToken
	local C = UiUtil.Colors
	local bg = if k == "ok" then C.Buy elseif k == "equip" then C.Equip elseif k == "robux" then C.Limited elseif k == "error" then C.Short else C.CardBg
	local y = if UiUtil.layoutClass() == "Compact" then UDim2.new(0.5, 0, 0.18, 0) else UDim2.new(0.5, 0, 0, 150)
	local f = Instance.new("Frame")
	f.Name = "Toast"
	f.AnchorPoint = Vector2.new(0.5, 0)
	f.Position = y
	f.Size = UDim2.fromOffset(0, 52)
	f.AutomaticSize = Enum.AutomaticSize.X
	f.BackgroundColor3 = bg
	f.BorderSizePixel = 0
	f.Parent = gui
	UiUtil.corner(f, 12)
	UiUtil.stroke(f, C.Outline, 2, 0.3)
	UiUtil.padding(f, 10)
	local list = Instance.new("UIListLayout")
	list.FillDirection = Enum.FillDirection.Horizontal
	list.VerticalAlignment = Enum.VerticalAlignment.Center
	list.Padding = UDim.new(0, 8)
	list.SortOrder = Enum.SortOrder.LayoutOrder
	list.Parent = f
	local textColor = if k == "info" then C.Ink else C.Text
	-- 色だけで区別しない: 先頭のアイコン（✔ / 🔒）と文言（ui-spec.md §7）
	local iconName = if k == "ok" or k == "equip" or k == "robux" then "icon_check" elseif k == "error" then "icon_lock" else nil
	if iconName then
		local ic = UiUtil.icon(iconName, f, UDim2.fromOffset(28, 28), nil, textColor)
		ic.LayoutOrder = 1
	end
	local l = UiUtil.label("Text", f, text, 21, UDim2.fromOffset(0, 32))
	l.AutomaticSize = Enum.AutomaticSize.X
	l.TextColor3 = textColor
	l.TextStrokeTransparency = 1
	l.LayoutOrder = 2
	local sizeLimit = Instance.new("UISizeConstraint")
	sizeLimit.MaxSize = Vector2.new(720, math.huge)
	sizeLimit.Parent = f
	task.delay(2.5, function()
		if toastToken == token and f.Parent then
			f:Destroy()
		end
	end)
end

-- タッチ主体の端末か（スマホ・タブレット）
function UiUtil.isTouch(): boolean
	return UserInputService.TouchEnabled and not UserInputService.KeyboardEnabled
end

-- 今の操作の種類 "Pc" / "Touch" / "Gamepad"（最後の入力で決める。docs/tutorial-spec.md §5.1。判定は TutorialLogic）
-- 表にない入力の種類（Focus・TextInput・None など）のときは、前に表にある種類から決まった結果を使う
local lastKnownInputKind: string? = TutorialLogic.rememberInputKind(UserInputService:GetLastInputType().Name, nil)
-- 入力が変わったその場で覚える（inputKind が呼ばれる前に Focus などへ変わっても取りこぼさない）
UserInputService.LastInputTypeChanged:Connect(function(inputType: Enum.UserInputType)
	lastKnownInputKind = TutorialLogic.rememberInputKind(inputType.Name, lastKnownInputKind)
end)

function UiUtil.inputKind(): string
	local name = UserInputService:GetLastInputType().Name
	lastKnownInputKind = TutorialLogic.rememberInputKind(name, lastKnownInputKind)
	return TutorialLogic.inputKind(
		name,
		UserInputService.TouchEnabled,
		UserInputService.KeyboardEnabled,
		UserInputService.GamepadEnabled,
		lastKnownInputKind
	)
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
