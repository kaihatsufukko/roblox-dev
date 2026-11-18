--!strict
-- 遊び方カード・目次・「あそびかた」ボタン（docs/tutorial-spec.md §3〜§6・§8）。
-- 判定は TutorialLogic、文言は TutorialText（どちらも純関数）。ここは画面とフェーズの見張りだけ。
--
--   ・カードは待ち時間だけ自動で出す（Waiting / Intermission 残り MinOpenSeconds 以上）。Countdown・Playing で閉じる
--   ・前半（1〜3）・後半（4〜5）。後半は前半を見たあと1回 Results を見てから（前半を前のセッションで見た人は最初の待ち時間）
--   ・見終わった（最後の OK / スキップ / 「ショップを見る」）ら TutorialDone(stage) を送る。途中で閉じたら送らず、
--     次の待ち時間に閉じたカードから出し直す（同じまとまりを自動で出すのは MaxAutoTries 回まで。超えたらボタンを光らせる）
--   ・暗幕なし。カードを開いていても動ける・投げられる（R2・スティックは奪わない）
--   ・報酬は付けない。サーバーに送るのは「どこまで見たか」の数字だけ
--
-- 仕様との違い（理由）:
--   ・Countdown で閉じるときのフェードは、パネルを 0.2 秒で小さくして消す（CanvasGroup を画面全体に置かないため）
--   ・自動表示の判定（WaitingLock なら出さない・Failed/Lost ならトースト）はセッションの最初に1回だけ決める。
--     WaitingLock のあと Loaded になっても、そのセッションでは自動で出さない（前に遊んだことがある人なので）

local ContextActionService = game:GetService("ContextActionService")
local GuiService = game:GetService("GuiService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")
local UserInputService = game:GetService("UserInputService")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local GameConfig = require(Shared:WaitForChild("GameConfig"))
local ShopLogic = require(Shared:WaitForChild("ShopLogic"))
local ThrowConfig = require(Shared:WaitForChild("ThrowConfig"))
local TutorialLogic = require(Shared:WaitForChild("TutorialLogic"))
local TutorialText = require(Shared:WaitForChild("TutorialText"))
local UiAssets = require(Shared:WaitForChild("UiAssets"))

local DataStatusController = require(script.Parent.DataStatusController)
local ShopController = require(script.Parent.ShopController)
local ThrowController = require(script.Parent.ThrowController)
local TutorialHintController = require(script.Parent.TutorialHintController)
local UiUtil = require(script.Parent.UiUtil)

local player = Players.LocalPlayer
local C = UiUtil.Colors
local cfg = GameConfig.Tutorial
local B = TutorialText.Buttons

local TutorialController = {}

local ACTION_BACK = "TutorialBack" -- ゲームパッド B
local ACTION_PAGE = "TutorialPage" -- ゲームパッド 十字キー左右
local INPUT_SETTLE = 0.5 -- （仮）操作の種類が変わってから操作の行を書き換えるまで

-- 仮の画像の間の文字（docs/tutorial-spec.md §9.1）
local PICTURE_FALLBACK = {
	icon_ringout = "場外",
	icon_gimmick_pad = "ボヨン",
	btn_shop = "ショップ",
} :: { [string]: string }

type View = "closed" | "card" | "menu"
type Sizes = { title: number, body: number, small: number, pic: number, btnW: number, btnH: number, row: number }

local gui: ScreenGui
local root: Frame
local panel: Frame
local panelScale: UIScale
local headerTitle: TextLabel
local headerDots: TextLabel
local skipButton: TextButton
local closeButton: TextButton
local content: ScrollingFrame
local contentList: UIListLayout
local footer: Frame
local helpButton: TextButton
local helpStroke: UIStroke

local view: View = "closed"
local currentPart: string? = nil
local currentCard = 1
local layout: UiUtil.LayoutClass = "Regular"
local inputKind = "Pc"
local controlHolder: Frame? = nil
local animFills: { Frame } = {}
local animStartedAt = 0
local throwGlow: Frame? = nil
local touchStart: Vector2? = nil
local closeToken = 0

local auto = TutorialLogic.newAuto()
local localDone = 0 -- このセッションで送った一番大きい値（サーバーが捨てても自動表示を繰り返さない）
local decided = false -- セッションの最初の判定（§2.4）を済ませた
local noAuto = false -- WaitingLock / Failed / Lost から始まった: 自動で出さない
local needFailToast = false
local windowId = 0 -- 待ち時間（Waiting / Intermission）に入るたびに +1
local autoTriedWindow = -1 -- 自動で出した待ち時間（1つの待ち時間に1回まで）
local characterSince: number? = nil
local lastSentStage = 0 -- 最後に送った値（送り直しの判定用。送る値そのものは localDone）
local lastSentAt = -math.huge
local isStudio = RunService:IsStudio() -- MemoryOnly で自動表示・ヒントを出すのは Studio のときだけ
local doneRemote: RemoteEvent? = nil

local function phase(): string?
	return Shared:GetAttribute("RoundPhase") :: string?
end

local function sizes(): Sizes
	if layout == "Compact" then
		return { title = 26, body = 22, small = 21, pic = 112, btnW = 160, btnH = 56, row = 64 }
	end
	return { title = 30, body = 24, small = 21, pic = 160, btnW = 200, btnH = 64, row = 56 }
end

---------------------------------------------------------------------------
-- 送信（TutorialDone）
---------------------------------------------------------------------------

-- 属性 TutorialDone が localDone に追いつくまで送り直す（判定は TutorialLogic.stageToSend）。
-- 送る値は送ったあとも消さない: レート制限で捨てられても、通信で落ちても、ResendSeconds 秒ごとにもう一度送る。
-- 新しい値は間隔（レート制限 + 0.1 秒）が空いていればすぐ送るので、退出の直前に見終わった値もできるだけ届く
local function flushSend()
	if doneRemote == nil then
		return
	end
	local gap = 1 / GameConfig.RateLimits.TutorialDone + 0.1
	local now = os.clock()
	local stage = TutorialLogic.stageToSend(
		localDone,
		player:GetAttribute("TutorialDone"),
		lastSentStage,
		lastSentAt,
		now,
		gap,
		cfg.ResendSeconds
	)
	if stage == nil then
		return
	end
	lastSentAt = now
	lastSentStage = stage
	;(doneRemote :: RemoteEvent):FireServer(stage)
end

local function sendDone(stage: number)
	localDone = math.max(localDone, stage)
	flushSend()
end

local function effectiveDone(): number?
	local attr = player:GetAttribute("TutorialDone")
	if type(attr) ~= "number" then
		return nil
	end
	return math.max(attr, localDone)
end

---------------------------------------------------------------------------
-- 「あそびかた」ボタンを光らせる（3回往復して止める。押したら消す）
---------------------------------------------------------------------------

local glowToken = 0
local function glowHelp()
	if not helpStroke then
		return
	end
	glowToken += 1
	local token = glowToken
	task.spawn(function()
		for _ = 1, 3 do
			if token ~= glowToken then
				break
			end
			helpStroke.Color = C.Accent
			helpStroke.Thickness = 3
			helpStroke.Transparency = 0
			TweenService:Create(helpStroke, TweenInfo.new(0.5), { Transparency = 0.8 }):Play()
			task.wait(0.5)
			TweenService:Create(helpStroke, TweenInfo.new(0.5), { Transparency = 0 }):Play()
			task.wait(0.5)
		end
		if token == glowToken then
			helpStroke.Color = C.Outline
			helpStroke.Thickness = 2
			helpStroke.Transparency = 0.3
		end
	end)
end

local function stopGlowHelp()
	glowToken += 1
	if helpStroke then
		helpStroke.Color = C.Outline
		helpStroke.Thickness = 2
		helpStroke.Transparency = 0.3
	end
end

---------------------------------------------------------------------------
-- 本物の投げるボタンのまわりの光る輪（Touch でカード1を開いている間だけ。§5.2）
---------------------------------------------------------------------------

local function removeThrowGlow()
	if throwGlow then
		throwGlow:Destroy()
		throwGlow = nil
	end
end

local function updateThrowGlow()
	local want = view == "card" and currentCard == 1 and inputKind == "Touch"
	if not want then
		removeThrowGlow()
		return
	end
	if throwGlow and throwGlow.Parent then
		return
	end
	local button = ContextActionService:GetButton(ThrowController.ActionName)
	if not button then
		return -- 見つからなければ付けない
	end
	-- ボタンには MobileControls の UIStroke がすでにあるので、子のフレームに輪を付ける
	local f = Instance.new("Frame")
	f.Name = "TutorialGlow"
	f.AnchorPoint = Vector2.new(0.5, 0.5)
	f.Position = UDim2.fromScale(0.5, 0.5)
	f.Size = UDim2.new(1, 12, 1, 12)
	f.BackgroundTransparency = 1
	f.Active = false
	f.ZIndex = 6
	f.Parent = button
	UiUtil.corner(f, 999)
	local s = UiUtil.stroke(f, C.Accent, 4)
	TweenService:Create(s, TweenInfo.new(0.8, Enum.EasingStyle.Sine, Enum.EasingDirection.InOut, -1, true), { Transparency = 0.7 }):Play()
	throwGlow = f
end

---------------------------------------------------------------------------
-- 絵
---------------------------------------------------------------------------

local function textBox(name: string, parent: Instance, text: string, size: number, color: Color3?): TextLabel
	local l = UiUtil.inkLabel(name, parent, text, size, UDim2.new(1, 0, 0, 0))
	l.AutomaticSize = Enum.AutomaticSize.Y
	l.TextWrapped = true
	l.TextXAlignment = Enum.TextXAlignment.Left
	if color then
		l.TextColor3 = color
	end
	return l
end

-- 物の絵。画像がまだ無いときは物の色の丸／四角＋名前（§9.2）
local function itemPicture(itemId: string, parent: Instance, px: number): GuiObject
	local name = UiAssets.itemIcon(itemId)
	if not UiAssets.isPlaceholder(UiAssets.get(name)) then
		return UiUtil.icon(name, parent, UDim2.fromOffset(px, px))
	end
	local def = ThrowConfig.Items[itemId]
	local f = Instance.new("Frame")
	f.Name = name
	f.Size = UDim2.fromOffset(px, px)
	f.BackgroundColor3 = if def then BrickColor.new(def.color).Color else C.Disabled
	f.BorderSizePixel = 0
	f.Parent = parent
	if def and def.shape == "Ball" then
		local c = Instance.new("UICorner")
		c.CornerRadius = UDim.new(0.5, 0)
		c.Parent = f
	else
		UiUtil.corner(f, 8)
	end
	if px >= 56 then
		local l = UiUtil.label("Name", f, TutorialText.itemName(itemId), 18, UDim2.fromScale(1, 1))
		l.TextWrapped = true
	end
	return f
end

-- 0→1 を MaxChargeTime 秒で満たして 0.5 秒止まる、をくり返すゲージ
local function gauge(parent: Instance, size: UDim2): Frame
	local bg, fill = UiUtil.bar("Gauge", parent, size, UDim2.new(), C.Accent)
	table.insert(animFills, fill)
	return bg
end

local function picture(name: string, parent: Instance, px: number)
	if string.sub(name, 1, 5) == "item:" then
		itemPicture(string.sub(name, 6), parent, px)
	elseif name == "ring" then
		-- 光る円（拾える場所）の簡単な絵
		local f = Instance.new("Frame")
		f.Name = "Ring"
		f.Size = UDim2.fromOffset(px, px)
		f.BackgroundColor3 = C.Accent
		f.BackgroundTransparency = 0.7
		f.Parent = parent
		local c = Instance.new("UICorner")
		c.CornerRadius = UDim.new(0.5, 0)
		c.Parent = f
		UiUtil.stroke(f, C.Accent, 3)
		-- 丸の中央に箱の絵（丸の6割）。「光る円の上の物を拾う」と分かるように
		local crate = UiUtil.icon("item_crate", f, UDim2.fromScale(0.6, 0.6), UDim2.fromScale(0.2, 0.2))
		crate.Name = "RingCrate"
	elseif name == "gauge" then
		local holder = Instance.new("Frame")
		holder.Name = "GaugeHolder"
		holder.BackgroundTransparency = 1
		holder.Size = UDim2.fromOffset(px, px)
		holder.Parent = parent
		local g = gauge(holder, UDim2.new(0.9, 0, 0, 20))
		g.AnchorPoint = Vector2.new(0.5, 0.5)
		g.Position = UDim2.fromScale(0.5, 0.5)
	else
		local id = UiAssets.get(name)
		local fallback = PICTURE_FALLBACK[name]
		if UiAssets.isPlaceholder(id) and fallback and UiAssets.Fallback[name] == nil then
			local l = UiUtil.inkLabel(name, parent, fallback, 21, UDim2.fromOffset(px, px))
			l.TextWrapped = true
		else
			UiUtil.icon(name, parent, UDim2.fromOffset(px, px))
		end
	end
end

local function pictureBox(card: TutorialText.Card, parent: Instance, s: Sizes): Frame?
	if #card.pictures == 0 then
		return nil
	end
	local box = Instance.new("Frame")
	box.Name = "Picture"
	box.BackgroundColor3 = C.CardBg
	box.Size = UDim2.fromOffset(s.pic, s.pic)
	box.Parent = parent
	UiUtil.corner(box, 12)
	local inner = s.pic - 12
	if #card.pictures == 1 then
		local pad = Instance.new("UIPadding")
		pad.PaddingLeft = UDim.new(0, 6)
		pad.PaddingTop = UDim.new(0, 6)
		pad.Parent = box
		picture(card.pictures[1], box, inner)
	else
		local grid = Instance.new("UIGridLayout")
		local cell = math.floor(inner / 2) - 2
		grid.CellSize = UDim2.fromOffset(cell, cell)
		grid.CellPadding = UDim2.fromOffset(4, 4)
		grid.HorizontalAlignment = Enum.HorizontalAlignment.Center
		grid.VerticalAlignment = Enum.VerticalAlignment.Center
		grid.SortOrder = Enum.SortOrder.LayoutOrder
		grid.Parent = box
		for _, name in card.pictures do
			picture(name, box, cell)
		end
	end
	local ratio = Instance.new("UIAspectRatioConstraint")
	ratio.AspectRatio = 1
	ratio.Parent = box
	return box
end

---------------------------------------------------------------------------
-- 操作の行（端末で変わる。§5.2）
---------------------------------------------------------------------------

-- 投げるボタンの小さい絵（MobileControls のボタンと同じ見た目）
local function miniThrowButton(parent: Instance): Frame
	local f = Instance.new("Frame")
	f.Name = "ThrowButton"
	f.Size = UDim2.fromOffset(56, 56)
	f.BackgroundColor3 = Color3.fromRGB(230, 90, 60)
	f.Parent = parent
	UiUtil.corner(f, 999)
	if UiUtil.hasImage("btn_throw") then
		-- 投げるボタンの画像（MobileControls と同じ）。「投げる」の文字は重ねていつも出す
		f.BackgroundTransparency = 1
		UiUtil.icon("btn_throw", f, UDim2.fromScale(1, 1))
	else
		UiUtil.stroke(f, C.Text, 3)
	end
	UiUtil.label("Title", f, "投げる", 18, UDim2.fromScale(1, 1))
	return f
end

local function controlIcon(line: TutorialText.ControlLine, parent: Instance)
	local icon = line.icon
	if icon == nil then
		return
	end
	if icon == "touch_button" then
		miniThrowButton(parent).LayoutOrder = 1
	elseif string.sub(icon, 1, 4) == "key:" then
		local keyName = string.sub(icon, 5)
		local ok, image = pcall(function()
			return UserInputService:GetImageForKeyCode((Enum.KeyCode :: any)[keyName])
		end)
		if ok and type(image) == "string" and image ~= "" then
			local img = Instance.new("ImageLabel")
			img.Name = keyName
			img.Image = image
			img.BackgroundTransparency = 1
			img.Size = UDim2.fromOffset(48, 48)
			img.ScaleType = Enum.ScaleType.Fit
			img.LayoutOrder = 1
			img.Parent = parent
		else
			local l = UiUtil.inkLabel(keyName, parent, line.keyText or keyName, 24, UDim2.fromOffset(48, 48))
			l.BackgroundColor3 = C.Ink
			l.BackgroundTransparency = 0
			l.TextColor3 = C.Text
			l.LayoutOrder = 1
			UiUtil.corner(l, 10)
		end
	elseif not UiAssets.isPlaceholder(UiAssets.get(icon)) then
		UiUtil.icon(icon, parent, UDim2.fromOffset(48, 48)).LayoutOrder = 1
	elseif icon == "icon_touch_hold" then
		miniThrowButton(parent).LayoutOrder = 1 -- 画像がまだ無い間は投げるボタンの絵
	end
	-- icon_mouse_left の画像がまだ無い間は文字だけ（代用なし）
end

local function renderControl()
	local holder = controlHolder
	if not holder then
		return
	end
	for _, child in holder:GetChildren() do
		if not child:IsA("UIListLayout") and not child:IsA("UIPadding") and not child:IsA("UICorner") then
			child:Destroy()
		end
	end
	local card = TutorialText.card(currentCard, inputKind)
	local line = card.control
	if not line then
		return
	end
	local s = sizes()
	local row = Instance.new("Frame")
	row.Name = "Main"
	row.BackgroundTransparency = 1
	row.Size = UDim2.new(1, 0, 0, 56)
	row.LayoutOrder = 1
	row.Parent = holder
	local rl = Instance.new("UIListLayout")
	rl.FillDirection = Enum.FillDirection.Horizontal
	rl.VerticalAlignment = Enum.VerticalAlignment.Center
	rl.Padding = UDim.new(0, 10)
	rl.SortOrder = Enum.SortOrder.LayoutOrder
	rl.Parent = row
	controlIcon(line, row)
	local t = UiUtil.inkLabel("Text", row, line.text, s.body, UDim2.fromOffset(0, 48))
	t.AutomaticSize = Enum.AutomaticSize.X
	t.TextXAlignment = Enum.TextXAlignment.Left
	t.LayoutOrder = 2
	if currentCard == 2 and inputKind == "Pc" then
		local g = gauge(row, UDim2.fromOffset(80, 14)) -- 長押しの横の小さいゲージ（PC だけ）
		g.LayoutOrder = 3
	end
	if card.controlSub then
		local sub = textBox("Sub", holder, card.controlSub :: string, s.small, C.InkSub)
		sub.LayoutOrder = 2
	end
	updateThrowGlow()
end

---------------------------------------------------------------------------
-- カード・目次の組み立て
---------------------------------------------------------------------------

local function clearContent()
	for _, child in content:GetChildren() do
		if child ~= contentList and not child:IsA("UIPadding") then
			child:Destroy()
		end
	end
	for _, child in footer:GetChildren() do
		child:Destroy()
	end
	controlHolder = nil
	animFills = {}
	animStartedAt = os.clock()
end

local function dotsText(part: string, card: number): string
	local list = TutorialLogic.Cards[part]
	local parts = {}
	for _, n in list do
		table.insert(parts, if n == card then "●" else "○")
	end
	return table.concat(parts, " ")
end

local renderCard: () -> ()
local closeView: (reason: string) -> ()

local function goPage(delta: number)
	if view ~= "card" or currentPart == nil then
		return
	end
	local list = TutorialLogic.Cards[currentPart :: string]
	local idx = table.find(list, currentCard) or 1
	local nextIdx = idx + delta
	if nextIdx < 1 then
		return
	end
	if nextIdx > #list then
		closeView("finished")
		return
	end
	currentCard = list[nextIdx]
	renderCard()
end

local function footerButton(name: string, text: string, color: Color3, s: Sizes, anchorRight: boolean, offset: number): TextButton
	local b = UiUtil.button(name, footer, text, color, UDim2.fromOffset(s.btnW, s.btnH))
	if anchorRight then
		b.AnchorPoint = Vector2.new(1, 0)
		b.Position = UDim2.new(1, -offset, 0, 0)
	else
		b.Position = UDim2.fromOffset(offset, 0)
	end
	return b
end

renderCard = function()
	local part = currentPart :: string
	local s = sizes()
	clearContent()
	headerTitle.Text = TutorialText.PartTitle[part]
	headerDots.Text = dotsText(part, currentCard)
	headerDots.Visible = true
	skipButton.Visible = true
	closeButton.Visible = false
	local card = TutorialText.card(currentCard, inputKind)

	if card.rows then
		-- カード4: 物ごとの表
		textBox("Title", content, card.title, s.title).LayoutOrder = 1
		for i, line in card.body do
			textBox(`Body{i}`, content, line, s.body).LayoutOrder = 1 + i
		end
		for i, r in card.rows :: { TutorialText.ItemRow } do
			local row = Instance.new("Frame")
			row.Name = `Row{i}`
			row.BackgroundTransparency = 1
			row.Size = UDim2.new(1, 0, 0, s.row)
			row.LayoutOrder = 10 + i
			row.Parent = content
			local iconPx = s.row - 8
			local pic = itemPicture(r.itemId, row, iconPx)
			pic.Position = UDim2.fromOffset(0, 4)
			local x = iconPx + 10
			local uses = UiUtil.inkLabel("Uses", row, r.uses, s.body, UDim2.new(0, 110, 1, 0))
			uses.AnchorPoint = Vector2.new(1, 0)
			uses.Position = UDim2.new(1, 0, 0, 0)
			uses.TextXAlignment = Enum.TextXAlignment.Right
			if layout == "Compact" then
				-- 「ひとこと」を名前の下に折り返す
				local nm = UiUtil.inkLabel("Name", row, r.name, s.body, UDim2.new(1, -(x + 110), 0.5, 0), UDim2.fromOffset(x, 0))
				nm.TextXAlignment = Enum.TextXAlignment.Left
				local ln = UiUtil.inkLabel("Line", row, r.line, s.small, UDim2.new(1, -(x + 110), 0.5, 0), UDim2.new(0, x, 0.5, 0))
				ln.TextXAlignment = Enum.TextXAlignment.Left
				ln.TextColor3 = C.InkSub
			else
				local nm = UiUtil.inkLabel("Name", row, r.name, s.body, UDim2.new(0, 170, 1, 0), UDim2.fromOffset(x, 0))
				nm.TextXAlignment = Enum.TextXAlignment.Left
				local ln = UiUtil.inkLabel("Line", row, r.line, s.body, UDim2.new(1, -(x + 170 + 110), 1, 0), UDim2.fromOffset(x + 170, 0))
				ln.TextXAlignment = Enum.TextXAlignment.Left
				ln.TextWrapped = true
			end
		end
		if card.footer then
			textBox("Footer", content, card.footer :: string, s.small, C.InkSub).LayoutOrder = 50
		end
	else
		-- 絵＋見出し・本文
		local top = Instance.new("Frame")
		top.Name = "Top"
		top.BackgroundTransparency = 1
		top.Size = UDim2.new(1, 0, 0, 0)
		top.AutomaticSize = Enum.AutomaticSize.Y
		top.LayoutOrder = 1
		top.Parent = content
		local pic = pictureBox(card, top, s)
		local textX = if pic then s.pic + 16 else 0
		local col = Instance.new("Frame")
		col.Name = "Text"
		col.BackgroundTransparency = 1
		col.Position = UDim2.fromOffset(textX, 0)
		col.Size = UDim2.new(1, -textX, 0, 0)
		col.AutomaticSize = Enum.AutomaticSize.Y
		col.Parent = top
		local cl = Instance.new("UIListLayout")
		cl.SortOrder = Enum.SortOrder.LayoutOrder
		cl.Padding = UDim.new(0, 6)
		cl.Parent = col
		textBox("Title", col, card.title, s.title).LayoutOrder = 1
		for i, line in card.body do
			textBox(`Body{i}`, col, line, s.body).LayoutOrder = 1 + i
		end
		if card.tiers then
			textBox("Tiers", col, card.tiers :: string, s.small, C.InkSub).LayoutOrder = 10
		end
		if card.small then
			textBox("Small", col, card.small :: string, s.small, C.InkSub).LayoutOrder = 11
		end
		if card.control then
			local holder = Instance.new("Frame")
			holder.Name = "Control"
			holder.BackgroundColor3 = C.CardBg
			holder.Size = UDim2.new(1, 0, 0, 0)
			holder.AutomaticSize = Enum.AutomaticSize.Y
			holder.LayoutOrder = 2
			holder.Parent = content
			UiUtil.corner(holder, 12)
			UiUtil.padding(holder, 8)
			local hl = Instance.new("UIListLayout")
			hl.SortOrder = Enum.SortOrder.LayoutOrder
			hl.Padding = UDim.new(0, 4)
			hl.Parent = holder
			controlHolder = holder
			renderControl()
		end
	end

	-- 下のボタン: [もどる] ... [ショップを見る] [つぎへ / OK]
	local list = TutorialLogic.Cards[part]
	local isFirst = currentCard == list[1]
	local isLast = currentCard == list[#list]
	if not isFirst then
		footerButton("Back", B.Back, C.InkSub, s, false, 0).Activated:Connect(function()
			goPage(-1)
		end)
	end
	local nextButton = footerButton("Next", if isLast then B.Ok else B.Next, C.Equip, s, true, 0)
	nextButton.Activated:Connect(function()
		goPage(1)
	end)
	if currentCard == 5 and ShopLogic.isShopPhase(phase()) and ShopLogic.isDataUsable(player:GetAttribute("DataStatus")) then
		local shop = footerButton("Shop", B.Shop, C.Buy, s, true, s.btnW + 24)
		shop.Activated:Connect(function()
			closeView("shop")
		end)
	end
	if inputKind == "Gamepad" then
		GuiService.SelectedObject = nextButton -- ゲームパッドは「つぎへ」を選んだ状態（A で進む）
	end
	updateThrowGlow()
end

local function renderMenu()
	local s = sizes()
	clearContent()
	headerTitle.Text = B.MenuTitle
	headerDots.Visible = false
	skipButton.Visible = false
	closeButton.Visible = true
	local done = effectiveDone() or localDone
	local first: TextButton? = nil
	for i, entry in { { part = "A", text = B.MenuPartA }, { part = "B", text = B.MenuPartB } } do
		local row = Instance.new("Frame")
		row.Name = `Part{entry.part}`
		row.BackgroundTransparency = 1
		row.Size = UDim2.new(1, 0, 0, 64)
		row.LayoutOrder = i
		row.Parent = content
		local b = UiUtil.button("Open", row, entry.text, C.Equip, UDim2.fromOffset(360, 64))
		b.TextXAlignment = Enum.TextXAlignment.Left
		local pad = Instance.new("UIPadding")
		pad.PaddingLeft = UDim.new(0, 16)
		pad.Parent = b
		b.Activated:Connect(function()
			TutorialController.openPart(entry.part, false)
		end)
		first = first or b
		if done >= TutorialLogic.Stage[entry.part] then
			-- 見終わった印（色だけでなく ✔ の形でも分かる）
			UiUtil.icon("icon_check", row, UDim2.fromOffset(32, 32), UDim2.fromOffset(372, 16), C.Buy)
		end
	end
	-- ヒントを出す: [オン | オフ]（選んでいる方は下線＋太字＋色）
	local row = Instance.new("Frame")
	row.Name = "Hints"
	row.BackgroundTransparency = 1
	row.Size = UDim2.new(1, 0, 0, 64)
	row.LayoutOrder = 10
	row.Parent = content
	local label = UiUtil.inkLabel("Label", row, B.MenuHints, s.body, UDim2.new(0, 200, 1, 0))
	label.TextXAlignment = Enum.TextXAlignment.Left
	local on = TutorialHintController.isEnabled()
	for i, opt in { { value = true, text = B.On }, { value = false, text = B.Off } } do
		local selected = on == opt.value
		local b = UiUtil.button(
			if opt.value then "On" else "Off",
			row,
			"",
			if selected then C.Equip else C.Disabled,
			UDim2.fromOffset(100, 56),
			UDim2.fromOffset(210 + (i - 1) * 110, 4)
		)
		b.RichText = true
		b.Text = if selected then `<u><b>{opt.text}</b></u>` else opt.text
		b.TextColor3 = if selected then C.Text else C.Ink
		b.Activated:Connect(function()
			TutorialHintController.setUserEnabled(opt.value)
			renderMenu()
		end)
	end
	if first and UiUtil.inputKind() == "Gamepad" then
		GuiService.SelectedObject = first
	end
end

---------------------------------------------------------------------------
-- 開く・閉じる
---------------------------------------------------------------------------

local function bindGamepad()
	ContextActionService:BindActionAtPriority(ACTION_BACK, function(_, state)
		if state ~= Enum.UserInputState.Begin then
			return Enum.ContextActionResult.Pass
		end
		if view == "card" then
			closeView("skip")
		elseif view == "menu" then
			closeView("menu")
		end
		return Enum.ContextActionResult.Sink
	end, false, Enum.ContextActionPriority.High.Value, Enum.KeyCode.ButtonB)
	ContextActionService:BindActionAtPriority(ACTION_PAGE, function(_, state, input)
		if state ~= Enum.UserInputState.Begin or view ~= "card" then
			return Enum.ContextActionResult.Pass
		end
		goPage(if input.KeyCode == Enum.KeyCode.DPadRight then 1 else -1)
		return Enum.ContextActionResult.Sink
	end, false, Enum.ContextActionPriority.High.Value, Enum.KeyCode.DPadRight, Enum.KeyCode.DPadLeft)
end

local function unbindGamepad()
	ContextActionService:UnbindAction(ACTION_BACK)
	ContextActionService:UnbindAction(ACTION_PAGE)
	local sel = GuiService.SelectedObject
	if sel and gui and sel:IsDescendantOf(gui) then
		GuiService.SelectedObject = nil
	end
end

local function showPanel()
	closeToken += 1
	panelScale.Scale = 1
	gui.Enabled = true
	bindGamepad()
end

-- part のカード card から開く（auto = 自動で出した）
local function openCard(part: string, card: number)
	if ShopController.isOpen() then
		ShopController.close() -- カードとショップは同時に開かない
	end
	currentPart = part
	currentCard = card
	inputKind = UiUtil.inputKind()
	view = "card"
	showPanel()
	renderCard()
end

function TutorialController.openPart(part: string, isAuto: boolean)
	if part ~= "A" and part ~= "B" then
		return
	end
	if isAuto then
		TutorialLogic.noteAutoOpened(auto, part)
	end
	openCard(part, TutorialLogic.Cards[part][1])
end

function TutorialController.openMenu()
	if ShopController.isOpen() then
		ShopController.close()
	end
	view = "menu"
	currentPart = nil
	showPanel()
	renderMenu()
	stopGlowHelp()
end

function TutorialController.isOpen(): boolean
	return view ~= "closed"
end

local function hidePanel(fade: boolean)
	closeToken += 1
	local token = closeToken
	unbindGamepad()
	removeThrowGlow()
	if fade then
		-- 0.2 秒で小さくして消す（Countdown。GO の邪魔をしない）
		TweenService:Create(panelScale, TweenInfo.new(0.2), { Scale = 0.85 }):Play()
		task.delay(0.2, function()
			if token == closeToken then
				gui.Enabled = false
				panelScale.Scale = 1
			end
		end)
	else
		gui.Enabled = false
	end
end

-- reason:
--   "finished"    最後のカードの OK -> 送る（前半 1 / 後半 2）
--   "skip"        スキップ -> Parts を送る
--   "shop"        カード5の「ショップを見る」-> 2 を送ってショップを開く
--   "interrupted" Countdown・ショップで途中で閉じた -> 送らない。次の待ち時間に閉じたカードから
--   "menu"        目次を閉じた
closeView = function(reason: string)
	if view == "closed" then
		return
	end
	local part = currentPart
	local wasCard = view == "card"
	view = "closed"
	-- フェードは Countdown・Playing で閉じるときだけ（ボタンで目次に切り替えるときはすぐ）
	hidePanel(reason == "interrupted" and not TutorialLogic.isMenuPhase(phase()))
	if not wasCard or part == nil then
		return
	end
	if reason == "finished" then
		sendDone(TutorialLogic.Stage[part])
		TutorialLogic.noteFinished(auto, part)
		if part == "A" then
			UiUtil.toast(if phase() == "Waiting" then TutorialText.Toasts.DoneAWaiting else TutorialText.Toasts.DoneA, "info")
		end
	elseif reason == "skip" then
		sendDone(cfg.Parts)
		TutorialLogic.noteFinished(auto, part)
		UiUtil.toast(TutorialText.Toasts.Skip, "info")
	elseif reason == "shop" then
		sendDone(cfg.Parts)
		TutorialLogic.noteFinished(auto, part)
		ShopController.open()
	elseif reason == "interrupted" then
		if TutorialLogic.noteInterrupted(auto, part, currentCard) then
			glowHelp() -- 自動で出すのをあきらめた: ボタンを光らせるだけ（しつこくしない）
		end
	end
end

---------------------------------------------------------------------------
-- 自動表示（§3）
---------------------------------------------------------------------------

-- セッションの最初の判定（§2.4）。1回だけ
local function resolveDecision()
	if decided then
		return
	end
	local status = player:GetAttribute("DataStatus")
	local target = TutorialLogic.hintTarget(status, player:GetAttribute("TutorialDone"), isStudio)
	if target == nil then
		return
	end
	decided = true
	TutorialHintController.setTarget(target)
	local action = TutorialLogic.fallbackAction(status)
	if action == "glow" then
		noAuto = true
		glowHelp()
	elseif action == "toast" then
		noAuto = true
		needFailToast = true
	end
end

local function tryAuto()
	if view ~= "closed" or noAuto or not decided then
		return
	end
	local ph = phase()
	if ph ~= "Waiting" and ph ~= "Intermission" then
		return
	end
	if autoTriedWindow == windowId then
		return
	end
	if characterSince == nil or os.clock() - (characterSince :: number) < cfg.ShowDelay then
		return
	end
	local part = TutorialLogic.autoPart(player:GetAttribute("DataStatus"), effectiveDone(), nil, isStudio)
	local p, card = TutorialLogic.pickAuto(auto, part)
	if p == nil or card == nil then
		return
	end
	local endsAt = Shared:GetAttribute("PhaseEndsAt")
	local remaining = if type(endsAt) == "number" then endsAt - Workspace:GetServerTimeNow() else nil
	local blocked = DataStatusController.fullScreenState() == "open"
	local spectator = player:GetAttribute("RoundSpectator") == true
	if not TutorialLogic.canAutoOpen(ph, remaining, ShopController.isOpen(), blocked, spectator) then
		return
	end
	autoTriedWindow = windowId
	TutorialLogic.noteAutoOpened(auto, p)
	openCard(p, card)
end

local function onPhaseChanged()
	local ph = phase()
	if ph == "Waiting" or ph == "Intermission" then
		windowId += 1
	elseif ph == "Results" then
		TutorialLogic.noteResults(auto)
	end
	if not TutorialLogic.isMenuPhase(ph) and view ~= "closed" then
		closeView(if view == "card" then "interrupted" else "menu") -- Countdown / Playing で閉じる
	end
end

---------------------------------------------------------------------------
-- 組み立て
---------------------------------------------------------------------------

local function applyLayout(l: UiUtil.LayoutClass)
	layout = l
	if not panel then
		return
	end
	local camera = Workspace.CurrentCamera
	local vp = if camera then camera.ViewportSize else Vector2.new(1280, 720)
	if vp.Y > vp.X then
		-- 縦長: 上半分に置き、下半分（スティック・ボタン）を空ける
		panel.Position = UDim2.fromScale(0.5, 0.3)
		panel.Size = UDim2.fromScale(0.92, 0)
	elseif l == "Compact" then
		panel.Position = UDim2.fromScale(0.47, 0.46)
		panel.Size = UDim2.fromScale(0.6, 0)
	else
		panel.Position = UDim2.fromScale(0.5, 0.48)
		panel.Size = UDim2.fromScale(0.56, 0)
	end
	if view == "card" then
		renderCard()
	elseif view == "menu" then
		renderMenu()
	end
end

-- 本文の高さ: 中身に合わせ、画面の 0.8 からヘッダー・ボタンを引いた高さを超えたらスクロール
local function fitContent()
	local camera = Workspace.CurrentCamera
	local vpY = if camera then camera.ViewportSize.Y else 720
	local scale = UiUtil.scaleFor(layout)
	local s = sizes()
	local maxH = math.max(120, vpY / scale * 0.8 - 64 - s.btnH - 60)
	local h = contentList.AbsoluteContentSize.Y / math.max(scale, 0.01) + 8
	content.Size = UDim2.new(1, 0, 0, math.min(h, maxH))
end

local function build()
	gui = UiUtil.screenGui("Tutorial", 25)
	gui.Enabled = false
	panel = Instance.new("Frame")
	root = UiUtil.scaledRoot(gui, applyLayout)
	panel.Name = "Panel"
	panel.AnchorPoint = Vector2.new(0.5, 0.5)
	panel.BackgroundColor3 = C.PanelLight
	panel.BorderSizePixel = 0
	panel.AutomaticSize = Enum.AutomaticSize.Y
	panel.Parent = root
	UiUtil.corner(panel, 16)
	UiUtil.stroke(panel, C.Outline, 2)
	UiUtil.padding(panel, 16)
	panelScale = Instance.new("UIScale")
	panelScale.Parent = panel
	local maxSize = Instance.new("UISizeConstraint")
	maxSize.MaxSize = Vector2.new(720, math.huge)
	maxSize.Parent = panel
	local list = Instance.new("UIListLayout")
	list.SortOrder = Enum.SortOrder.LayoutOrder
	list.Padding = UDim.new(0, 10)
	list.Parent = panel

	-- ヘッダー（高さ 64）: まとまりの名前・ページの点・スキップ（または目次の ×）
	local header = Instance.new("Frame")
	header.Name = "Header"
	header.BackgroundTransparency = 1
	header.Size = UDim2.new(1, 0, 0, 64)
	header.LayoutOrder = 1
	header.Parent = panel
	headerTitle = UiUtil.inkLabel("Title", header, "", 26, UDim2.new(0, 0, 1, 0))
	headerTitle.AutomaticSize = Enum.AutomaticSize.X
	headerTitle.TextXAlignment = Enum.TextXAlignment.Left
	headerDots = UiUtil.inkLabel("Dots", header, "", 24, UDim2.new(0, 120, 1, 0), UDim2.fromOffset(170, 0))
	headerDots.TextXAlignment = Enum.TextXAlignment.Left
	skipButton = UiUtil.button("Skip", header, B.Skip, C.InkSub, UDim2.fromOffset(120, 56))
	skipButton.AnchorPoint = Vector2.new(1, 0)
	skipButton.Position = UDim2.new(1, 0, 0, 4)
	skipButton.Activated:Connect(function()
		closeView("skip")
	end)
	closeButton = Instance.new("TextButton") -- 当たり枠 56×56
	closeButton.Name = "Close"
	closeButton.Text = ""
	closeButton.BackgroundTransparency = 1
	closeButton.Size = UDim2.fromOffset(56, 56)
	closeButton.AnchorPoint = Vector2.new(1, 0)
	closeButton.Position = UDim2.new(1, 0, 0, 4)
	closeButton.Visible = false
	closeButton.Parent = header
	UiUtil.icon("icon_close", closeButton, UDim2.fromOffset(32, 32), UDim2.fromOffset(12, 12))
	closeButton.Activated:Connect(function()
		closeView("menu")
	end)

	content = Instance.new("ScrollingFrame")
	content.Name = "Content"
	content.BackgroundTransparency = 1
	content.BorderSizePixel = 0
	content.Size = UDim2.new(1, 0, 0, 200)
	content.AutomaticCanvasSize = Enum.AutomaticSize.Y
	content.CanvasSize = UDim2.new()
	content.ScrollingDirection = Enum.ScrollingDirection.Y
	content.ScrollBarThickness = 6
	content.LayoutOrder = 2
	content.Parent = panel
	contentList = Instance.new("UIListLayout")
	contentList.SortOrder = Enum.SortOrder.LayoutOrder
	contentList.Padding = UDim.new(0, 8)
	contentList.Parent = content
	contentList:GetPropertyChangedSignal("AbsoluteContentSize"):Connect(fitContent)

	footer = Instance.new("Frame")
	footer.Name = "Footer"
	footer.BackgroundTransparency = 1
	footer.Size = UDim2.new(1, 0, 0, 64)
	footer.LayoutOrder = 3
	footer.Parent = panel

	-- スマホ: パネルの上で左右にスワイプしてページ送り
	panel.InputBegan:Connect(function(input)
		if input.UserInputType == Enum.UserInputType.Touch then
			touchStart = Vector2.new(input.Position.X, input.Position.Y)
		end
	end)
	panel.InputEnded:Connect(function(input)
		local start = touchStart
		touchStart = nil
		if input.UserInputType ~= Enum.UserInputType.Touch or start == nil then
			return
		end
		local dx = input.Position.X - start.X
		local dy = input.Position.Y - start.Y
		if math.abs(dx) >= 60 and math.abs(dx) > math.abs(dy) * 1.5 then
			goPage(if dx < 0 then 1 else -1)
		end
	end)

	applyLayout(UiUtil.layoutClass())
end

-- HUD の「あそびかた」ボタン（ショップボタンの下。§6.2）
local function buildHelpButton()
	local hud = ShopController.getHudFrame()
	helpButton = Instance.new("TextButton")
	helpButton.Name = "HelpButton"
	helpButton.Size = UDim2.fromOffset(72, 72)
	helpButton.Position = UDim2.fromOffset(0, 136) -- ショップボタン（54〜126）の下端から 10
	helpButton.BackgroundColor3 = C.PanelLight
	helpButton.Text = ""
	helpButton.Selectable = true
	helpButton.Parent = hud
	UiUtil.corner(helpButton, 16)
	helpStroke = UiUtil.stroke(helpButton, C.Outline, 2, 0.3)
	UiUtil.icon("btn_help", helpButton, UDim2.fromOffset(40, 40), UDim2.new(0.5, -20, 0, 4))
	local cap = UiUtil.label("Caption", helpButton, B.HelpCaption, 18, UDim2.new(1, 24, 0, 22), UDim2.new(0, -12, 1, -24))
	cap.TextColor3 = C.Ink
	cap.TextStrokeTransparency = 1
	helpButton.Activated:Connect(function()
		stopGlowHelp()
		if view == "menu" then
			closeView("menu")
		else
			if view == "card" then
				closeView("interrupted")
			end
			TutorialController.openMenu()
		end
	end)
end

function TutorialController.start()
	build()
	buildHelpButton()
	task.spawn(function()
		doneRemote = Shared:WaitForChild("TutorialDone") :: RemoteEvent
		flushSend()
	end)

	if player.Character then
		characterSince = os.clock()
	end
	player.CharacterAdded:Connect(function()
		characterSince = os.clock()
	end)
	for _, attr in { "DataStatus", "TutorialDone" } do
		player:GetAttributeChangedSignal(attr):Connect(resolveDecision)
	end
	resolveDecision()
	Shared:GetAttributeChangedSignal("RoundPhase"):Connect(onPhaseChanged)
	if phase() == "Waiting" or phase() == "Intermission" then
		windowId += 1
	end

	-- ショップが開いたらカードを閉じる（続きは次の待ち時間）
	local shopGui = ShopController.getGui()
	shopGui:GetPropertyChangedSignal("Enabled"):Connect(function()
		if shopGui.Enabled and view ~= "closed" then
			closeView(if view == "card" then "interrupted" else "menu")
		end
	end)

	-- 操作の種類が変わったら、開いているカードの操作の行だけ書き換える（INPUT_SETTLE 秒待ってちらつきを防ぐ）
	local inputToken = 0
	UserInputService.LastInputTypeChanged:Connect(function()
		inputToken += 1
		local token = inputToken
		task.delay(INPUT_SETTLE, function()
			if token ~= inputToken then
				return
			end
			local k = UiUtil.inputKind()
			if k ~= inputKind then
				inputKind = k
				if view == "card" then
					animFills = {}
					renderControl()
					-- カード2の絵のゲージは残す
					for _, d in content:GetDescendants() do
						if d.Name == "Fill" and d:IsA("Frame") and not table.find(animFills, d) then
							table.insert(animFills, d)
						end
					end
				end
			end
		end)
	end)

	-- ゲージの動き（開いている間だけ）
	RunService.RenderStepped:Connect(function()
		if view ~= "card" or #animFills == 0 then
			return
		end
		local t = (os.clock() - animStartedAt) % (ThrowConfig.MaxChargeTime + 0.5)
		local a = math.min(t / ThrowConfig.MaxChargeTime, 1)
		for _, f in animFills do
			f.Size = UDim2.fromScale(a, 1)
		end
	end)

	-- 自動表示・トースト・送信のまとめ（0.25 秒ごと）
	task.spawn(function()
		while true do
			task.wait(0.25)
			flushSend()
			if needFailToast and DataStatusController.fullScreenState() == "closed" then
				needFailToast = false
				UiUtil.toast(TutorialText.Toasts.DataFailed, "info")
			end
			tryAuto()
		end
	end)
end

return TutorialController
