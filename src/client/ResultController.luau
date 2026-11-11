--!strict
-- 結果画面（economy-and-shop.md §5.3）。RoundResults を受けて Results フェーズの間だけ表示する。
-- スマホでは順位表を上位4人＋自分に絞る。

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage:WaitForChild("Shared")

local UiUtil = require(script.Parent.UiUtil)

local player = Players.LocalPlayer
local C = UiUtil.Colors

local ResultController = {}

local gui: ScreenGui
local panel: Frame
local listFrame: Frame
local highlightLabel: TextLabel
local rewardLabel: TextLabel
local totalLabel: TextLabel
local footerLabel: TextLabel

local RANK_COLORS = { C.Gold, C.Silver, C.Bronze }
local shownAt = 0

local function clearRows()
	for _, c in listFrame:GetChildren() do
		if c:IsA("Frame") then
			c:Destroy()
		end
	end
end

local function addRow(order: number, e: any, isMe: boolean)
	local row = Instance.new("Frame")
	row.Name = `Row{order}`
	row.Size = UDim2.new(1, 0, 0, 34)
	row.BackgroundColor3 = if isMe then C.Me else C.Panel
	row.BackgroundTransparency = if isMe then 0.2 else 0.6
	row.BorderSizePixel = 0
	row.LayoutOrder = order
	row.Parent = listFrame
	UiUtil.corner(row, 6)
	local rank = tonumber(e.rank) or 0
	local rankLabel = UiUtil.label("Rank", row, `{rank}位`, 22, UDim2.new(0.14, 0, 1, 0))
	rankLabel.TextColor3 = RANK_COLORS[rank] or C.Text
	local name = UiUtil.label("Name", row, if isMe then `{e.name}（あなた）` else tostring(e.name), 20, UDim2.new(0.42, 0, 1, 0), UDim2.fromScale(0.14, 0))
	name.TextXAlignment = Enum.TextXAlignment.Left
	name.TextTruncate = Enum.TextTruncate.AtEnd
	UiUtil.label("Score", row, `{e.score}点`, 20, UDim2.new(0.16, 0, 1, 0), UDim2.fromScale(0.56, 0))
	local detail = UiUtil.label("Detail", row, `場外{e.ringOuts} 命中{e.hits}`, 18, UDim2.new(0.28, 0, 1, 0), UDim2.fromScale(0.72, 0))
	detail.TextColor3 = C.SubText
end

-- 数字のカウントアップ
local function countUp(label: TextLabel, prefix: string, target: number, suffix: string)
	task.spawn(function()
		local steps = 20
		for i = 1, steps do
			if not gui.Enabled then
				break
			end
			label.Text = `{prefix}{math.floor(target * i / steps)}{suffix}`
			task.wait(0.04)
		end
		label.Text = `{prefix}{target}{suffix}`
	end)
end

local function show(payload: any)
	if type(payload) ~= "table" or type(payload.entries) ~= "table" then
		return
	end
	clearRows()
	local touch = UiUtil.isTouch()
	local maxRows = if touch then 4 else 8
	local myId = player.UserId
	local shownMe = false
	for i, e in payload.entries do
		local isMe = e.userId == myId
		if i <= maxRows then
			addRow(i, e, isMe)
			shownMe = shownMe or isMe
		elseif isMe and not shownMe then
			addRow(i, e, true)
			shownMe = true
		end
	end

	local lines = {}
	if payload.voided then
		table.insert(lines, "人数が足りなくなったのでラウンド不成立（参加報酬のみ）")
	end
	if payload.longest then
		table.insert(lines, `最長ふっとばし: {payload.longest.name} {payload.longest.distance} studs`)
	end
	if payload.maxCombo then
		table.insert(lines, `最大コンボ: {payload.maxCombo.name} {payload.maxCombo.count}`)
	end
	highlightLabel.Text = table.concat(lines, "\n")

	local r = payload.reward
	if type(r) == "table" and r.unavailable == true then
		if r.dataStatus == "Loading" or r.dataStatus == "WaitingLock" then
			rewardLabel.Text = "データを読み込み中のため、今回の報酬はありません（自動で読み込みます）"
		else
			rewardLabel.Text = "データを読み込めませんでした。少し待ってから入り直してください"
		end
		totalLabel.Text = ""
	elseif type(r) == "table" then
		local parts = { `参加 +{r.participation}`, `順位 +{r.rank}`, `スコア +{r.score}` }
		if (tonumber(r.firstWin) or 0) > 0 then
			table.insert(parts, `初勝利 +{r.firstWin}`)
		end
		if r.privateServer == true then
			table.insert(parts, "プライベート ×0.5")
		end
		local mult = tonumber(r.multiplier) or 1
		if mult > 1 then
			table.insert(parts, `ZENII ×{mult}`)
		end
		if r.passUnknown == true and mult <= 1 then
			table.insert(parts, "（2倍パスを確認できなかったため今回は倍率なし）")
		end
		rewardLabel.Text = table.concat(parts, "   ")
		countUp(totalLabel, "合計 +", tonumber(r.total) or 0, ` ZENII    所持 {r.balance}`)
	else
		rewardLabel.Text = "次のラウンドから参加できます"
		totalLabel.Text = ""
	end
	shownAt = os.clock()
	gui.Enabled = true
end

local function build()
	local touch = UiUtil.isTouch()
	gui = UiUtil.screenGui("Results", 10)
	gui.Enabled = false
	local width = if touch then 0.94 else 0.6
	panel = UiUtil.panel("Panel", gui, UDim2.new(width, 0, 0.86, 0), UDim2.fromScale(0.5, 0.5), Vector2.new(0.5, 0.5))
	panel.BackgroundTransparency = 0.1
	UiUtil.padding(panel, 12)
	local layout = Instance.new("UIListLayout")
	layout.SortOrder = Enum.SortOrder.LayoutOrder
	layout.Padding = UDim.new(0, 6)
	layout.Parent = panel

	local title = UiUtil.label("Title", panel, "ラウンド結果", 30, UDim2.new(1, 0, 0, 40))
	title.LayoutOrder = 1

	listFrame = Instance.new("Frame")
	listFrame.Name = "List"
	listFrame.BackgroundTransparency = 1
	listFrame.Size = UDim2.new(1, 0, 0, 0)
	listFrame.AutomaticSize = Enum.AutomaticSize.Y
	listFrame.LayoutOrder = 2
	listFrame.Parent = panel
	local rowsLayout = Instance.new("UIListLayout")
	rowsLayout.SortOrder = Enum.SortOrder.LayoutOrder
	rowsLayout.Padding = UDim.new(0, 4)
	rowsLayout.Parent = listFrame

	highlightLabel = UiUtil.label("Highlights", panel, "", 20, UDim2.new(1, 0, 0, 0))
	highlightLabel.AutomaticSize = Enum.AutomaticSize.Y
	highlightLabel.TextWrapped = true
	highlightLabel.TextColor3 = C.SubText
	highlightLabel.LayoutOrder = 3

	rewardLabel = UiUtil.label("Reward", panel, "", 20, UDim2.new(1, 0, 0, 28))
	rewardLabel.TextWrapped = true
	rewardLabel.LayoutOrder = 4
	totalLabel = UiUtil.label("Total", panel, "", 26, UDim2.new(1, 0, 0, 34))
	totalLabel.TextColor3 = C.Accent
	totalLabel.TextWrapped = true
	totalLabel.LayoutOrder = 5
	footerLabel = UiUtil.label("Footer", panel, "", 18, UDim2.new(1, 0, 0, 26))
	footerLabel.TextColor3 = C.SubText
	footerLabel.LayoutOrder = 6
end

function ResultController.start()
	build()
	local remote = Shared:WaitForChild("RoundResults") :: RemoteEvent
	remote.OnClientEvent:Connect(show)
	RunService.RenderStepped:Connect(function()
		if not gui.Enabled then
			return
		end
		-- 結果の Remote がフェーズ属性より先に届くことがあるので、表示直後は閉じない
		if Shared:GetAttribute("RoundPhase") ~= "Results" and os.clock() - shownAt > 1 then
			gui.Enabled = false
			return
		end
		local endsAt = (Shared:GetAttribute("PhaseEndsAt") :: number?) or 0
		footerLabel.Text = `次のラウンドまで {math.max(0, math.ceil(endsAt - Workspace:GetServerTimeNow()))}`
	end)
end

return ResultController
