--!strict
-- 結果画面（docs/ui-spec.md §3、economy-and-shop.md §5.3）。RoundResults を受けて Results フェーズの間だけ表示する。
-- reward の値をそのまま並べる（クライアントで計算し直さない）。
-- スマホ（Compact）は順位表を上位4人＋自分に絞り、場外・命中の列を省く。

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")
local UserInputService = game:GetService("UserInputService")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local GameConfig = require(Shared:WaitForChild("GameConfig"))
local ShopCatalog = require(Shared:WaitForChild("ShopCatalog"))
local ShopLogic = require(Shared:WaitForChild("ShopLogic"))
local UiFormat = require(Shared:WaitForChild("UiFormat"))

local ShopController = require(script.Parent.ShopController)
local ShopState = require(script.Parent.ShopState)
local UiUtil = require(script.Parent.UiUtil)

local player = Players.LocalPlayer
local C = UiUtil.Colors

local ResultController = {}

local CROWNS = { "icon_crown_gold", "icon_crown_silver", "icon_crown_bronze" }
local RANK_COLORS = { C.Gold, C.Silver, C.Bronze }

local gui: ScreenGui
local dim: TextButton
local panel: Frame
local body: Frame
local footerLabel: TextLabel
local progressFill: Frame
local layout: UiUtil.LayoutClass = "Regular"
local shownAt = 0
local showToken = 0
local skipRequested = false
local highlightTexts: { string } = {}
local highlightLabel: TextLabel?
local hiding = false
local shopOpenedFromResults = false

type Step = { at: number, run: () -> () }

local function textSize(regular: number, compact: number): number
	return if layout == "Compact" then compact else regular
end

local function clearBody()
	for _, c in body:GetChildren() do
		if c:IsA("GuiObject") then
			c:Destroy()
		end
	end
end

local function textLine(parent: Instance, name: string, text: string, size: number, order: number, color: Color3?): TextLabel
	local l = UiUtil.inkLabel(name, parent, text, size, UDim2.new(1, 0, 0, 0))
	l.AutomaticSize = Enum.AutomaticSize.Y
	l.TextWrapped = true
	l.TextXAlignment = Enum.TextXAlignment.Left
	l.LayoutOrder = order
	if color then
		l.TextColor3 = color
	end
	return l
end

local function box(name: string, parent: Instance, order: number, size: UDim2): Frame
	local f = Instance.new("Frame")
	f.Name = name
	f.BackgroundColor3 = C.CardBg
	f.Size = size
	f.AutomaticSize = Enum.AutomaticSize.Y
	f.LayoutOrder = order
	f.Parent = parent
	UiUtil.corner(f, 12)
	UiUtil.padding(f, 10)
	local list = Instance.new("UIListLayout")
	list.SortOrder = Enum.SortOrder.LayoutOrder
	list.Padding = UDim.new(0, 4)
	list.Parent = f
	return f
end

local function titleName(id: any): string?
	local entry = ShopCatalog.get(id)
	return if entry and entry.category == "Title" then entry.displayName else nil
end

local function addRow(parent: Instance, order: number, e: any, isMe: boolean): Frame
	local compact = layout == "Compact"
	local row = Instance.new("Frame")
	row.Name = `Row{order}`
	row.Size = UDim2.new(1, 0, 0, 44)
	row.BackgroundColor3 = if isMe then C.MeRow else C.CardBg
	row.LayoutOrder = order
	row.Parent = parent
	UiUtil.corner(row, 8)
	if isMe then
		UiUtil.stroke(row, C.Equip, 3)
	end
	local rank = tonumber(e.rank) or 0
	local x = 0
	local mark = UiUtil.inkLabel("Mark", row, if isMe then "▶" else "", 21, UDim2.fromOffset(24, 44))
	x += 24
	if CROWNS[rank] then
		local crown = UiUtil.icon(CROWNS[rank], row, UDim2.fromOffset(32, 32), UDim2.fromOffset(x, 6))
		if crown:IsA("TextLabel") then
			crown.Visible = false -- 「1位」の文字はいつも出すので、仮の間は代用なし
		end
		local s = Instance.new("UIScale")
		s.Name = "CrownScale"
		s.Parent = crown
	end
	x += 36
	local rankLabel = UiUtil.inkLabel("Rank", row, `{rank}位`, 22, UDim2.fromOffset(60, 44), UDim2.fromOffset(x, 0))
	if RANK_COLORS[rank] then
		rankLabel.TextStrokeTransparency = 0.5
		rankLabel.TextStrokeColor3 = RANK_COLORS[rank]
	end
	x += 62
	local nameText = if isMe then `{e.name}（あなた）` else tostring(e.name)
	local title = titleName(e.title)
	if title and not compact then
		nameText ..= `  {title}`
	end
	local nameW = if compact then 0.5 else 0.42
	local name = UiUtil.inkLabel("Name", row, nameText, 21, UDim2.new(nameW, -x, 1, 0), UDim2.fromOffset(x, 0))
	name.TextXAlignment = Enum.TextXAlignment.Left
	name.TextTruncate = Enum.TextTruncate.AtEnd
	local score = UiUtil.inkLabel("Score", row, `{e.score}点`, 22, UDim2.new(0.18, 0, 1, 0), UDim2.fromScale(nameW, 0))
	score.Font = UiUtil.Font
	if not compact then
		local detail = UiUtil.inkLabel("Detail", row, `場外{e.ringOuts} 命中{e.hits}`, 21, UDim2.new(1 - nameW - 0.18, 0, 1, 0), UDim2.fromScale(nameW + 0.18, 0))
		detail.TextColor3 = C.InkSub
	end
	mark.TextColor3 = C.Equip
	return row
end

-- 数字のカウントアップ（skip されたらすぐ最後の値）
local function countUp(label: TextLabel, prefix: string, from: number, target: number, duration: number, token: number)
	task.spawn(function()
		local steps = math.max(1, math.floor(duration / 0.04))
		for i = 1, steps do
			if token ~= showToken or skipRequested then
				break
			end
			label.Text = `{prefix}{UiFormat.number(from + (target - from) * i / steps)}`
			task.wait(0.04)
		end
		if token == showToken then
			label.Text = `{prefix}{UiFormat.number(target)}`
		end
	end)
end

local function reveal(obj: GuiObject, slide: boolean)
	obj.Visible = true
	if slide and not skipRequested then
		local s = obj:FindFirstChildOfClass("UIScale") or Instance.new("UIScale")
		s.Parent = obj
		s.Scale = 0.96
		TweenService:Create(s, TweenInfo.new(0.2, Enum.EasingStyle.Back), { Scale = 1 }):Play()
	end
end

local function nextRoundText(): string
	local r = GameConfig.Round
	local endsAt = (Shared:GetAttribute("PhaseEndsAt") :: number?) or 0
	local resultsLeft = math.max(0, endsAt - Workspace:GetServerTimeNow())
	local n = #Players:GetPlayers()
	if n >= r.MinPlayers then
		local inter = if n >= r.MaxPlayers then r.IntermissionFullTime else r.IntermissionTime
		return `次のラウンドまで {math.ceil(resultsLeft + inter)}`
	end
	return `人数待ち（あと{r.MinPlayers - n}人）`
end

local function show(payload: any)
	if type(payload) ~= "table" or type(payload.entries) ~= "table" then
		return
	end
	showToken += 1
	local token = showToken
	skipRequested = false
	clearBody()
	local compact = layout == "Compact"
	local steps: { Step } = {}
	local function at(t: number, fn: () -> ())
		table.insert(steps, { at = t, run = fn })
	end
	local function hidden(obj: any, t: number, slide: boolean?): any
		obj.Visible = false
		at(t, function()
			reveal(obj, slide == true)
		end)
		return obj
	end

	local r = payload.reward
	local privateServer = payload.privateServer == true or (type(r) == "table" and r.privateServer == true)

	-- タイトル・不成立・プライベートサーバー
	local title = UiUtil.inkLabel("Title", body, "ラウンド結果", textSize(34, 28), UDim2.new(1, 0, 0, 40))
	title.LayoutOrder = 1
	if payload.voided then
		hidden(textLine(body, "Voided", "人数が足りなくなったのでラウンド不成立（参加報酬のみ）", 21, 2, C.Short), 0.2)
	end
	if privateServer then
		local band = Instance.new("TextLabel")
		band.Name = "PrivateServer"
		band.Text = "プライベートサーバー: 報酬50%・初勝利ボーナスなし"
		band.Font = UiUtil.Font
		band.TextSize = 21
		band.TextColor3 = C.Text
		band.BackgroundColor3 = C.Limited
		band.Size = UDim2.new(1, 0, 0, 32)
		band.LayoutOrder = 3
		band.Parent = body
		UiUtil.corner(band, 8)
		hidden(band, 0.2)
	end

	-- 順位表（下位から上位へ順に出す）
	local board = Instance.new("Frame")
	board.Name = "Board"
	board.BackgroundTransparency = 1
	board.Size = UDim2.new(1, 0, 0, 0)
	board.AutomaticSize = Enum.AutomaticSize.Y
	board.LayoutOrder = 4
	board.Parent = body
	local boardList = Instance.new("UIListLayout")
	boardList.SortOrder = Enum.SortOrder.LayoutOrder
	boardList.Padding = UDim.new(0, 4)
	boardList.Parent = board
	local maxRows = if compact then 4 else GameConfig.Round.MaxPlayers
	local myId = player.UserId
	local shownMe = false
	local rows: { Frame } = {}
	local myRow: Frame? = nil
	local myEntry: any = nil
	for i, e in payload.entries do
		local isMe = e.userId == myId
		if isMe then
			myEntry = e
		end
		local row: Frame? = nil
		if i <= maxRows then
			row = addRow(board, i, e, isMe)
			shownMe = shownMe or isMe
		elseif isMe and not shownMe then
			row = addRow(board, i, e, true)
			shownMe = true
		end
		if row then
			table.insert(rows, row)
			if isMe then
				myRow = row
			end
		end
	end
	for k = #rows, 1, -1 do
		hidden(rows[k], 0.3 + (#rows - k) * 0.12, true)
	end
	at(1.5, function()
		local row = myRow
		if row and not skipRequested then
			local s = row:FindFirstChildOfClass("UIScale") or Instance.new("UIScale")
			s.Parent = row
			s.Scale = 1.05
			TweenService:Create(s, TweenInfo.new(0.6, Enum.EasingStyle.Back), { Scale = 1 }):Play()
		end
		for _, rw in rows do
			for _, d in rw:GetDescendants() do
				if d:IsA("UIScale") and d.Name == "CrownScale" and not skipRequested then
					d.Scale = 1.3
					TweenService:Create(d, TweenInfo.new(0.3), { Scale = 1 }):Play()
				end
			end
		end
	end)

	-- 下の2段（左: ハイライト＋自分のスコア、右: 獲得 ZENII）
	local lower = Instance.new("Frame")
	lower.Name = "Lower"
	lower.BackgroundTransparency = 1
	lower.Size = UDim2.new(1, 0, 0, 0)
	lower.AutomaticSize = Enum.AutomaticSize.Y
	lower.LayoutOrder = 5
	lower.Parent = body
	local lowerList = Instance.new("UIListLayout")
	lowerList.FillDirection = Enum.FillDirection.Horizontal
	lowerList.Padding = UDim.new(0, 10)
	lowerList.SortOrder = Enum.SortOrder.LayoutOrder
	lowerList.Parent = lower
	local left = box("Highlights", lower, 1, UDim2.new(0.48, -5, 0, 0))
	local right = box("Reward", lower, 2, UDim2.new(0.52, -5, 0, 0))

	-- ハイライト
	highlightTexts = {}
	if payload.longest then
		table.insert(highlightTexts, `最長ふっとばし: {payload.longest.name} {payload.longest.distance} studs`)
	end
	if payload.maxCombo then
		table.insert(highlightTexts, `最大コンボ: {payload.maxCombo.name} {payload.maxCombo.count}`)
	end
	highlightLabel = nil
	if #highlightTexts > 0 then
		if compact then
			highlightLabel = hidden(textLine(left, "Highlight", highlightTexts[1], 21, 1), 2.1)
		else
			for i, t in highlightTexts do
				hidden(textLine(left, `Highlight{i}`, t, 21, i), 2.1 + (i - 1) * 0.2)
			end
		end
	end

	-- 自分のスコア内訳（0 の項目は出さない）
	local ms = payload.myScore
	if type(ms) == "table" and myEntry then
		local parts = {
			{ "命中", ms.hit },
			{ "ふっとばし", ms.distance },
			{ "場外", ms.ringOut },
			{ "ギミック", ms.gimmick },
			{ "自分で落ちた", ms.selfFall },
		}
		hidden(textLine(left, "MyScoreTitle", "あなたのスコア", 21, 10, C.InkSub), 2.7)
		local n = 0
		local compactParts = {}
		for _, p in parts do
			local v = tonumber(p[2]) or 0
			if v ~= 0 then
				n += 1
				local text = if v > 0 then `{p[1]} +{v}` else `{p[1]} {v}`
				if compact then
					table.insert(compactParts, text)
				else
					hidden(textLine(left, `MyScore{n}`, text, 21, 10 + n), 2.7 + n * 0.1)
				end
			end
		end
		if compact and #compactParts > 0 then
			hidden(textLine(left, "MyScoreLine", table.concat(compactParts, "  "), 21, 11), 2.8)
		end
		hidden(textLine(left, "MyScoreTotal", `合計 {myEntry.score}点`, 21, 20), 3.2)
	end

	-- 獲得 ZENII
	textLine(right, "RewardTitle", "あなたの獲得 ZENII", 22, 1)
	local balanceAfter: number? = nil
	if type(r) == "table" and r.unavailable == true then
		textLine(right, "Unavailable", "データを読み込めませんでした。少し待ってから入り直してください", 21, 2, C.Short)
		local loading = r.dataStatus == "Loading" or r.dataStatus == "WaitingLock" or ShopState.dataStatus() == "Loading"
		textLine(
			right,
			"NoReward",
			if loading then "データを読み込み中のため、このラウンドの ZENII はもらえませんでした" else "このラウンドの ZENII はもらえませんでした",
			21,
			3
		)
	elseif type(r) == "table" then
		local t = 3.3
		local order = 2
		local function rewardLine(text: string, color: Color3?): TextLabel
			order += 1
			local l = hidden(textLine(right, `R{order}`, text, 21, order, color), t)
			t += 0.2
			return l
		end
		rewardLine(`参加  +{tonumber(r.participation) or 0}`)
		rewardLine(`順位（{tonumber(r.myRank) or "-"}位）  +{tonumber(r.rank) or 0}`)
		if (tonumber(r.rank) or 0) == 0 and r.activityMet == false then
			rewardLine("順位報酬は 命中3回以上 か ギミック2回以上 で もらえます", C.InkSub)
		end
		rewardLine(`スコア（{if myEntry then myEntry.score else 0}点）  +{tonumber(r.score) or 0}`)
		local firstWin = tonumber(r.firstWin) or 0
		if firstWin > 0 then
			rewardLine(`初勝利ボーナス  +{firstWin}`)
		end
		local mult = tonumber(r.multiplier) or 1
		local factor = if r.privateServer == true then GameConfig.Reward.PrivateServerFactor else 1
		if mult > 1 or factor < 1 then
			rewardLine(`小計  {tonumber(r.base) or 0}`)
		end
		if factor < 1 then
			rewardLine("プライベートサーバー ×0.5")
		end
		local multText = UiFormat.multiplierLabel(mult)
		if multText then
			local stamp = rewardLine(multText, C.Limited)
			at(t - 0.2, function()
				if not skipRequested then
					local s = Instance.new("UIScale")
					s.Scale = 1.4
					s.Parent = stamp
					TweenService:Create(s, TweenInfo.new(0.25), { Scale = 1 }):Play()
				end
			end)
		end
		-- ブースト中（倍率の行がある）でも、2倍パスを確認できなかったことは知らせる
		if r.passUnknown == true then
			rewardLine(UiFormat.passUnknownText(mult), C.InkSub)
		end
		-- 合計（4.5〜5.3 でカウントアップ）
		local totalRow = Instance.new("Frame")
		totalRow.Name = "Total"
		totalRow.BackgroundTransparency = 1
		totalRow.Size = UDim2.new(1, 0, 0, 34)
		totalRow.LayoutOrder = 50
		totalRow.Parent = right
		local totalList = Instance.new("UIListLayout")
		totalList.FillDirection = Enum.FillDirection.Horizontal
		totalList.VerticalAlignment = Enum.VerticalAlignment.Center
		totalList.Padding = UDim.new(0, 8)
		totalList.SortOrder = Enum.SortOrder.LayoutOrder
		totalList.Parent = totalRow
		local tl = UiUtil.inkLabel("Label", totalRow, "合計", 22, UDim2.fromOffset(60, 34))
		tl.LayoutOrder = 1
		local tf, tAmount = UiUtil.coinAmount("Amount", totalRow, 26)
		tf.LayoutOrder = 2
		tAmount.Text = "+0"
		local total = tonumber(r.total) or 0
		hidden(totalRow, 4.5)
		at(4.5, function()
			countUp(tAmount, "+", 0, total, 0.8, token)
		end)
		if UiFormat.hasFraction(tonumber(r.base) or 0, factor, mult) then
			hidden(textLine(right, "Fraction", "（端数は切り捨て）", 21, 51, C.InkSub), 5.3)
		end
		-- 所持
		local balanceRow = Instance.new("Frame")
		balanceRow.Name = "Balance"
		balanceRow.BackgroundTransparency = 1
		balanceRow.Size = UDim2.new(1, 0, 0, 30)
		balanceRow.LayoutOrder = 52
		balanceRow.Parent = right
		local bl = Instance.new("UIListLayout")
		bl.FillDirection = Enum.FillDirection.Horizontal
		bl.VerticalAlignment = Enum.VerticalAlignment.Center
		bl.Padding = UDim.new(0, 8)
		bl.SortOrder = Enum.SortOrder.LayoutOrder
		bl.Parent = balanceRow
		local bLabel = UiUtil.inkLabel("Label", balanceRow, "所持", 21, UDim2.fromOffset(50, 30))
		bLabel.LayoutOrder = 1
		local bf, bAmount = UiUtil.coinAmount("Amount", balanceRow, 24)
		bf.LayoutOrder = 2
		local balance = tonumber(r.balance) or 0
		balanceAfter = balance
		bAmount.Text = UiFormat.number(math.max(0, balance - total))
		hidden(balanceRow, 4.5)
		at(5.3, function()
			countUp(bAmount, "", math.max(0, balance - total), balance, 0.3, token)
		end)
	else
		textLine(right, "NotJoined", "次のラウンドから参加できます", 21, 2)
	end

	-- もうすぐ買える（データが使えて所持品が分かるときだけ）
	if ShopState.view and ShopState.dataUsable() then
		local zenii = balanceAfter or ShopState.zenii() or 0
		local target = ShopLogic.nextTarget(ShopState.owned(), zenii)
		if target then
			local text = if target.priceCoins <= zenii
				then `{target.displayName} が買えます！`
				else `もうすぐ買える: {target.displayName} {ShopLogic.roundsText(target.priceCoins - zenii, ShopState.rewardAverage())}`
			hidden(textLine(right, "NextTarget", text, 21, 60, C.Buy), 5.6)
		end
	end

	-- 遅れて届いた（Results の残りが 5 秒未満）なら全部一度に表示
	local endsAt = (Shared:GetAttribute("PhaseEndsAt") :: number?) or 0
	if Shared:GetAttribute("RoundPhase") == "Results" and endsAt - Workspace:GetServerTimeNow() < 5 then
		skipRequested = true
	end

	shownAt = os.clock()
	gui.Enabled = true
	dim.BackgroundTransparency = 1
	TweenService:Create(dim, TweenInfo.new(0.3), { BackgroundTransparency = 0.4 }):Play()
	panel.Position = UDim2.new(0.5, 0, 0.5, 40)
	TweenService:Create(panel, TweenInfo.new(0.3, Enum.EasingStyle.Back), { Position = UDim2.fromScale(0.5, 0.5) }):Play()

	table.sort(steps, function(a, b)
		return a.at < b.at
	end)
	task.spawn(function()
		for _, s in steps do
			while not skipRequested and token == showToken and os.clock() - shownAt < s.at do
				task.wait()
			end
			if token ~= showToken then
				return
			end
			s.run()
		end
	end)
	-- Compact のハイライトは 1 行ずつ 2 秒ごとに切り替え
	if compact and #highlightTexts > 1 then
		task.spawn(function()
			local i = 1
			while token == showToken and gui.Enabled do
				task.wait(2)
				i = i % #highlightTexts + 1
				local hl = highlightLabel
				if hl and token == showToken then
					hl.Text = highlightTexts[i]
				end
			end
		end)
	end
end

local function hide()
	if not gui.Enabled or hiding then
		return
	end
	hiding = true
	showToken += 1
	-- 結果画面から開いたショップも一緒に閉じる（ui-spec.md §8.4 #41）
	if shopOpenedFromResults then
		shopOpenedFromResults = false
		ShopController.close()
	end
	TweenService:Create(dim, TweenInfo.new(0.2), { BackgroundTransparency = 1 }):Play()
	task.delay(0.2, function()
		hiding = false
		if Shared:GetAttribute("RoundPhase") ~= "Results" then
			gui.Enabled = false
		end
	end)
end

local function build()
	gui = UiUtil.screenGui("Results", 10)
	gui.Enabled = false
	dim = Instance.new("TextButton") -- 押したら演出を飛ばす
	dim.Name = "Dim"
	dim.Text = ""
	dim.AutoButtonColor = false
	dim.Selectable = false
	dim.BackgroundColor3 = Color3.new(0, 0, 0)
	dim.BackgroundTransparency = 0.4
	dim.Size = UDim2.fromScale(1, 1)
	dim.Parent = gui
	dim.Activated:Connect(function()
		skipRequested = true
	end)
	panel = Instance.new("Frame")
	local root = UiUtil.scaledRoot(gui, function(l)
		layout = l
		panel.Size = if l == "Compact" then UDim2.fromScale(0.96, 0.94) else UDim2.fromScale(0.7, 0.9)
	end)
	panel.Name = "Panel"
	panel.AnchorPoint = Vector2.new(0.5, 0.5)
	panel.Position = UDim2.fromScale(0.5, 0.5)
	panel.BackgroundColor3 = C.PanelLight
	panel.Active = true
	panel.Parent = root
	UiUtil.corner(panel, 16)
	UiUtil.padding(panel, 14)
	UiUtil.nineSlice(panel, "frame_panel_9slice", 14) -- 枠の画像があるときだけ（無ければ今の角丸）
	local maxSize = Instance.new("UISizeConstraint")
	maxSize.MaxSize = Vector2.new(1100, math.huge)
	maxSize.Parent = panel
	-- パネルのどこを押しても演出を飛ばす
	panel.InputBegan:Connect(function(input)
		if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
			skipRequested = true
		end
	end)

	body = Instance.new("ScrollingFrame") :: any
	local sf = body :: any
	sf.Name = "Body"
	sf.BackgroundTransparency = 1
	sf.Size = UDim2.new(1, 0, 1, -84)
	sf.AutomaticCanvasSize = Enum.AutomaticSize.Y
	sf.CanvasSize = UDim2.new()
	sf.ScrollBarThickness = 6
	sf.Parent = panel
	local list = Instance.new("UIListLayout")
	list.SortOrder = Enum.SortOrder.LayoutOrder
	list.Padding = UDim.new(0, 8)
	list.Parent = body

	-- 下の段: 「ショップを見る」と「次のラウンドまで N」、残り時間のバー
	local shopButton = UiUtil.button("OpenShop", panel, "ショップを見る", C.Equip, UDim2.fromOffset(220, 60), UDim2.new(0, 0, 1, -72))
	shopButton.Activated:Connect(function()
		ShopController.open() -- 結果画面の上に重ねる（閉じたら結果画面に戻る）
		shopOpenedFromResults = ShopController.isOpen()
	end)
	footerLabel = UiUtil.inkLabel("Footer", panel, "", 22, UDim2.new(0.5, 0, 0, 60), UDim2.new(0.5, 0, 1, -72))
	footerLabel.TextXAlignment = Enum.TextXAlignment.Right
	local _, fill = UiUtil.bar("Progress", panel, UDim2.new(1, 0, 0, 6), UDim2.new(0, 0, 1, -6), C.Equip)
	progressFill = fill
end

function ResultController.start()
	build()
	local remote = Shared:WaitForChild("RoundResults") :: RemoteEvent
	remote.OnClientEvent:Connect(show)
	-- A ボタン・キーでも演出を飛ばす
	UserInputService.InputBegan:Connect(function(input)
		if gui.Enabled and (input.KeyCode == Enum.KeyCode.ButtonA or input.KeyCode == Enum.KeyCode.Space) then
			skipRequested = true
		end
	end)
	RunService.RenderStepped:Connect(function()
		if not gui.Enabled then
			return
		end
		-- 結果の Remote がフェーズ属性より先に届くことがあるので、表示直後は閉じない
		if Shared:GetAttribute("RoundPhase") ~= "Results" and os.clock() - shownAt > 1 then
			hide()
			return
		end
		footerLabel.Text = nextRoundText()
		local endsAt = (Shared:GetAttribute("PhaseEndsAt") :: number?) or 0
		local left = math.max(0, endsAt - Workspace:GetServerTimeNow())
		progressFill.Size = UDim2.fromScale(math.clamp(left / GameConfig.Round.ResultsTime, 0, 1), 1)
	end)
end

return ResultController
