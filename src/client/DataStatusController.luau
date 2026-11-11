--!strict
-- データの読み込み待ち・読み込み失敗の表示（docs/ui-spec.md §4）。Player 属性 DataStatus を見るだけ。
--   Loading（属性なしも）: 参加から 0.5 秒たっても読めていなければ、上部中央に小さい「データを読み込み中…」
--   WaitingLock         : 同じ場所の文を「前のサーバーのデータを待っています…」に切り替える（自動で読み直すので入り直さなくてよい）
--   Failed / Lost       : 全画面の案内を1回だけ出す。「このまま遊ぶ」で閉じる（上部の dataNotice は HudController が出し続ける）
--   MemoryOnly          : Studio だけ、左下に小さく「Studio: 保存しません」
-- 報酬は付与されない（保留もしない）ので、「保留」「あとで受け取れます」とは書かない（§4.4）。

local ContextActionService = game:GetService("ContextActionService")
local GuiService = game:GetService("GuiService")
local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Shared = ReplicatedStorage:WaitForChild("Shared")
local UiAssets = require(Shared:WaitForChild("UiAssets"))

local UiUtil = require(script.Parent.UiUtil)

local player = Players.LocalPlayer
local C = UiUtil.Colors

local DataStatusController = {}

local SHOW_DELAY = 0.5 -- （仮）すぐ読めたときにちらつかないように
local LOADING_TEXT = "データを読み込み中…"
local WAITING_LOCK_TEXT = "前のサーバーのデータを待っています（自動で読み込みます）"
local NO_ZENII_TEXT = "このあいだのZENIIはもらえません" -- 2行目（小さく）。保留はしないので「あとで」とは書かない
local WAITING_LOCK_RICH = `{WAITING_LOCK_TEXT}\n<font size="16">{NO_ZENII_TEXT}</font>`
local FAILED_TITLE = "データを読み込めませんでした。少し待ってから入り直してください" -- プロデューサー決定の文言。変えない
local LOST_TITLE = "データを保存できなくなりました。少し待ってから入り直してください"

local pillGui: ScreenGui
local pill: Frame
local pillText: TextLabel
local spinner: GuiObject
local studioGui: ScreenGui?
local fullShown = false
local fullOpen = false
local startedAt = os.clock()

local function status(): string?
	return player:GetAttribute("DataStatus") :: string?
end

local function buildPill()
	pillGui = UiUtil.screenGui("DataLoading", 6)
	pill = Instance.new("Frame")
	pill.Name = "Loading"
	pill.AnchorPoint = Vector2.new(0.5, 0)
	pill.Position = UDim2.new(0.5, 0, 0, 90) -- HUD のタイマーの下（dataNotice と同じ位置）
	pill.Size = UDim2.fromOffset(320, 56)
	pill.AutomaticSize = Enum.AutomaticSize.XY
	pill.BackgroundColor3 = C.PanelLight
	pill.BorderSizePixel = 0
	pill.Visible = false
	pill.Parent = pillGui
	UiUtil.corner(pill, 28)
	UiUtil.stroke(pill, C.Outline, 2, 0.4)
	UiUtil.padding(pill, 10)
	local sizeLimit = Instance.new("UISizeConstraint")
	sizeLimit.MaxSize = Vector2.new(640, math.huge)
	sizeLimit.Parent = pill
	local list = Instance.new("UIListLayout")
	list.FillDirection = Enum.FillDirection.Horizontal
	list.VerticalAlignment = Enum.VerticalAlignment.Center
	list.Padding = UDim.new(0, 10)
	list.SortOrder = Enum.SortOrder.LayoutOrder
	list.Parent = pill
	spinner = UiUtil.icon("icon_coin", pill, UDim2.fromOffset(32, 32))
	spinner.LayoutOrder = 1
	pillText = UiUtil.inkLabel("Text", pill, LOADING_TEXT, 21, UDim2.fromOffset(240, 0))
	pillText.AutomaticSize = Enum.AutomaticSize.XY
	pillText.TextWrapped = true
	pillText.RichText = true
	pillText.TextXAlignment = Enum.TextXAlignment.Left
	pillText.LayoutOrder = 2
	local maxText = Instance.new("UISizeConstraint")
	maxText.MaxSize = Vector2.new(560, math.huge)
	maxText.Parent = pillText
end

local function fadeOutPill()
	if not pill.Visible then
		return
	end
	local t = TweenService:Create(pill, TweenInfo.new(0.3), { BackgroundTransparency = 1 })
	TweenService:Create(pillText, TweenInfo.new(0.3), { TextTransparency = 1 }):Play()
	t:Play()
	t.Completed:Wait()
	if not (status() == nil or status() == "Loading" or status() == "WaitingLock") then
		pill.Visible = false
	end
	pill.BackgroundTransparency = 0
	pillText.TextTransparency = 0
end

-- 全画面の案内（Failed / Lost）。1セッション1回
local function showFullScreen(title: string)
	if fullShown then
		return
	end
	fullShown = true
	fullOpen = true
	local bg = UiUtil.screenGui("DataStatusBg", 50, true)
	local dim = Instance.new("TextButton") -- 後ろの入力を吸う
	dim.Name = "Dim"
	dim.Text = ""
	dim.AutoButtonColor = false
	dim.Size = UDim2.fromScale(1, 1)
	dim.BackgroundColor3 = Color3.new(0, 0, 0)
	dim.BackgroundTransparency = 0.35
	dim.BorderSizePixel = 0
	dim.Selectable = false
	dim.Parent = bg

	local gui = UiUtil.screenGui("DataStatus", 51)
	local panel = Instance.new("Frame")
	UiUtil.scaledRoot(gui, function(layout)
		panel.Size = UDim2.fromScale(if layout == "Compact" then 0.9 else 0.6, 0)
	end)
	panel.Name = "Panel"
	panel.AnchorPoint = Vector2.new(0.5, 0.5)
	panel.Position = UDim2.fromScale(0.5, 0.5)
	panel.BackgroundColor3 = C.PanelLight
	panel.BorderSizePixel = 0
	panel.AutomaticSize = Enum.AutomaticSize.Y
	panel.Parent = gui:FindFirstChild("Root")
	UiUtil.corner(panel, 16)
	UiUtil.padding(panel, 20)
	local maxSize = Instance.new("UISizeConstraint")
	maxSize.MaxSize = Vector2.new(720, math.huge)
	maxSize.Parent = panel
	local list = Instance.new("UIListLayout")
	list.SortOrder = Enum.SortOrder.LayoutOrder
	list.Padding = UDim.new(0, 10)
	list.HorizontalAlignment = Enum.HorizontalAlignment.Center
	list.Parent = panel

	local function line(name: string, text: string, size: number, order: number, color: Color3?): TextLabel
		local l = UiUtil.inkLabel(name, panel, text, size, UDim2.new(1, 0, 0, 0))
		l.AutomaticSize = Enum.AutomaticSize.Y
		l.TextWrapped = true
		l.TextXAlignment = Enum.TextXAlignment.Left
		l.LayoutOrder = order
		if color then
			l.TextColor3 = color
		end
		return l
	end
	line("Title", title, 28, 0)
	line("NoZenii", NO_ZENII_TEXT, 18, 1, C.InkSub)
	line("Detail", "前のサーバーの終了処理が終わるまで、5分ほどかかることがあります。", 21, 2, C.InkSub)
	line("ListTitle", "このままでも遊べますが、次のものは使えません", 21, 3)
	for i, text in { "ZENII の獲得（この間のラウンドの ZENII はもらえません）", "ショップでの購入と装備", "Robux 商品の購入" } do
		local row = Instance.new("Frame")
		row.Name = `Item{i}`
		row.BackgroundTransparency = 1
		row.Size = UDim2.new(1, 0, 0, 0)
		row.AutomaticSize = Enum.AutomaticSize.Y
		row.LayoutOrder = 3 + i
		row.Parent = panel
		local rowList = Instance.new("UIListLayout")
		rowList.FillDirection = Enum.FillDirection.Horizontal
		rowList.VerticalAlignment = Enum.VerticalAlignment.Center
		rowList.Padding = UDim.new(0, 8)
		rowList.SortOrder = Enum.SortOrder.LayoutOrder
		rowList.Parent = row
		-- 鍵のアイコン（仮の間は「・」）
		local lockName = if UiAssets.isPlaceholder(UiAssets.get("icon_lock")) then nil else "icon_lock"
		if lockName then
			UiUtil.icon(lockName, row, UDim2.fromOffset(24, 24)).LayoutOrder = 1
		end
		local l = UiUtil.inkLabel("Text", row, (if lockName then "" else "・") .. text, 21, UDim2.new(1, -32, 0, 0))
		l.AutomaticSize = Enum.AutomaticSize.Y
		l.TextWrapped = true
		l.TextXAlignment = Enum.TextXAlignment.Left
		l.LayoutOrder = 2
	end
	local ok = UiUtil.button("Continue", panel, "このまま遊ぶ", C.Equip, UDim2.fromOffset(260, 64))
	ok.LayoutOrder = 10

	local ACTION = "DataStatusClose"
	local function close()
		ContextActionService:UnbindAction(ACTION)
		if GuiService.SelectedObject == ok then
			GuiService.SelectedObject = nil
		end
		gui:Destroy()
		bg:Destroy()
		fullOpen = false
	end
	ok.Activated:Connect(close)
	ContextActionService:BindActionAtPriority(ACTION, function(_, state)
		if state == Enum.UserInputState.Begin then
			close()
		end
		return Enum.ContextActionResult.Sink
	end, false, Enum.ContextActionPriority.High.Value, Enum.KeyCode.ButtonB)
	GuiService.SelectedObject = ok -- ゲームパッドは「このまま遊ぶ」を選んだ状態
end

local function showStudioNote()
	if studioGui or not RunService:IsStudio() then
		return
	end
	local g = UiUtil.screenGui("StudioNote", 6)
	local l = UiUtil.label("Text", g, "Studio: 保存しません", 18, UDim2.fromOffset(220, 24), UDim2.new(0, 10, 1, -10))
	l.AnchorPoint = Vector2.new(0, 1)
	l.TextXAlignment = Enum.TextXAlignment.Left
	l.TextColor3 = C.SubText
	studioGui = g
end

local function update()
	local s = status()
	if s == nil or s == "Loading" then
		pillText.Text = LOADING_TEXT
		if os.clock() - startedAt >= SHOW_DELAY then
			pill.Visible = true
		end
	elseif s == "WaitingLock" then
		pillText.Text = WAITING_LOCK_RICH
		pill.Visible = true
	else
		task.spawn(fadeOutPill)
		if s == "Failed" then
			showFullScreen(FAILED_TITLE)
		elseif s == "Lost" then
			showFullScreen(LOST_TITLE)
		elseif s == "MemoryOnly" then
			showStudioNote()
		end
	end
end

-- 全画面の案内（Failed / Lost）の状態: "none" = まだ出していない / "open" = 出ている / "closed" = 「このまま遊ぶ」で閉じた。
-- 遊び方の自動表示を止める・閉じたあとにトーストを出すのに使う（docs/tutorial-spec.md §2.4・§3.1）
function DataStatusController.fullScreenState(): string
	if fullOpen then
		return "open"
	end
	return if fullShown then "closed" else "none"
end

function DataStatusController.start()
	startedAt = os.clock()
	buildPill()
	player:GetAttributeChangedSignal("DataStatus"):Connect(update)
	update()
	task.delay(SHOW_DELAY, update)
	-- スピナー: icon_coin を 1 秒で1回転。仮の間は「…」の点が増える文字アニメ
	local placeholder = UiAssets.isPlaceholder(UiAssets.get("icon_coin"))
	RunService.RenderStepped:Connect(function()
		if not pill.Visible then
			return
		end
		local t = os.clock()
		if placeholder then
			if status() ~= "WaitingLock" then
				pillText.Text = "データを読み込み中" .. string.rep(".", 1 + math.floor(t * 2) % 3)
			end
		else
			spinner.Rotation = (t % 1) * 360
		end
	end)
end

return DataStatusController
