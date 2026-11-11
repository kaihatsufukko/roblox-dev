--!strict
-- HUD（economy-and-shop.md §5.1 / §5.2）。表示だけで、判定や点数はすべてサーバー。
--   左上: 点数・順位 / 上中央: 残り時間・フェーズ / 右上: ランキング（スマホは折りたたみ）
--   中央: 照準（スマホ・ゲームパッド）、コンボ、チャージゲージ、フェーズの大きい表示
--   左下: 通知フィード / 右下: 持ち物と残り回数・クールダウン

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")
local UserInputService = game:GetService("UserInputService")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local GameConfig = require(Shared:WaitForChild("GameConfig"))
local RankLogic = require(Shared:WaitForChild("RankLogic"))
local ThrowConfig = require(Shared:WaitForChild("ThrowConfig"))

local ThrowController = require(script.Parent.ThrowController)
local UiUtil = require(script.Parent.UiUtil)

local player = Players.LocalPlayer
local C = UiUtil.Colors

local HudController = {}

local PHASE_CAPTION: { [string]: string } = {
	Waiting = "人数待ち（フリープレイ）",
	Intermission = "次のラウンドまで",
	Countdown = "まもなく開始",
	Playing = "残り時間",
	Results = "結果発表",
}

local gui: ScreenGui
local reticleGui: ScreenGui
local scoreLabel: TextLabel
local scoreScale: UIScale
local rankLabel: TextLabel
local timerLabel: TextLabel
local captionLabel: TextLabel
local boardFrame: Frame
local boardRows: { TextLabel } = {}
local boardToggle: TextButton?
local comboFrame: Frame
local comboLabel: TextLabel
local comboFill: Frame
local chargeBg: Frame
local chargeFill: Frame
local bigLabel: TextLabel
local dataNotice: TextLabel
local feedFrame: Frame
local itemPanel: Frame
local itemLabel: TextLabel
local itemUsesLabel: TextLabel
local cooldownFill: Frame
local reticle: Frame
local chargeGradient: UIGradient? = nil -- bar_charge の画像があるときだけ

-- 画像を左から alpha だけ見せる（右側は透明）
local function revealLeft(gradient: UIGradient, alpha: number)
	local a = math.clamp(alpha, 0, 1)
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

local comboCount = 0
local comboMultiplier = 1
local comboExpiresAt = 0
local lastPhase: string? = nil
local lastBigNumber: number? = nil
local boardOpen = true

local function serverNow(): number
	return Workspace:GetServerTimeNow()
end

local function phase(): string
	return (Shared:GetAttribute("RoundPhase") :: string?) or "Waiting"
end

local function showBig(text: string, color: Color3?, duration: number?)
	bigLabel.Text = text
	bigLabel.TextColor3 = color or C.Text
	bigLabel.Visible = true
	local scale = bigLabel:FindFirstChildOfClass("UIScale") :: UIScale
	scale.Scale = 1.4
	TweenService:Create(scale, TweenInfo.new(0.25, Enum.EasingStyle.Back), { Scale = 1 }):Play()
	local token = text
	task.delay(duration or 1, function()
		if bigLabel.Text == token then
			bigLabel.Visible = false
		end
	end)
end

-- 通知フィード（最大3行、2秒で消える）。icon = 先頭に出す画像（画像があるときだけ。無ければ文字だけ）
function HudController.pushFeed(text: string, color: Color3?, icon: string?)
	local line = UiUtil.label("Line", feedFrame, text, 22, UDim2.new(1, 0, 0, 28))
	line.TextXAlignment = Enum.TextXAlignment.Left
	line.TextColor3 = color or C.Text
	line.LayoutOrder = -math.floor(os.clock() * 1000)
	if icon then
		local img = UiUtil.leadingIcon(line, icon, 26)
		if img then
			-- 消えるときに文字と一緒に薄くする
			line:GetPropertyChangedSignal("TextTransparency"):Connect(function()
				img.ImageTransparency = line.TextTransparency
			end)
		end
	end
	local lines = {}
	for _, c in feedFrame:GetChildren() do
		if c:IsA("TextLabel") then
			table.insert(lines, c)
		end
	end
	table.sort(lines, function(a, b)
		return a.LayoutOrder < b.LayoutOrder
	end)
	for i = 4, #lines do
		lines[i]:Destroy()
	end
	task.delay(2, function()
		if line.Parent then
			TweenService:Create(line, TweenInfo.new(0.3), { TextTransparency = 1, TextStrokeTransparency = 1 }):Play()
			task.wait(0.3)
			line:Destroy()
		end
	end)
end

local function bounceScore()
	scoreScale.Scale = 1.25
	TweenService:Create(scoreScale, TweenInfo.new(0.3, Enum.EasingStyle.Back), { Scale = 1 }):Play()
end

local function onScoreEvent(payload: any)
	if type(payload) ~= "table" then
		return
	end
	local kind = payload.kind
	local points = tonumber(payload.points) or 0
	local sign = if points >= 0 then "+" else ""
	local text: string? = nil
	local color = C.Text
	local icon: string? = nil
	if kind == "Hit" then
		text = `{sign}{points} 命中! {payload.victim or ""}`
		if payload.damped then
			text ..= "（連続）"
			color = C.SubText
		end
	elseif kind == "Distance" then
		if points > 0 or payload.label then
			text = `{sign}{points} {payload.label or ""} {payload.distance or 0} studs`
			color = C.Accent
		end
	elseif kind == "RingOut" then
		text = `{sign}{points} 場外!`
		color = C.Good
		icon = "icon_ringout"
	elseif kind == "Pad" then
		text = `{sign}{points} ボヨン!`
		color = Color3.fromRGB(255, 120, 200)
		icon = "icon_gimmick_pad"
	elseif kind == "Target" then
		text = `{sign}{points} まと!`
		color = C.Good
		icon = "icon_gimmick_target"
	elseif kind == "SelfFall" then
		text = `{points} 自分で落ちた…`
		color = C.Danger
	end
	if text then
		HudController.pushFeed(text, color, icon)
	end
	local combo = tonumber(payload.combo) or 0
	if combo >= 1 then
		comboCount = combo
		comboMultiplier = tonumber(payload.multiplier) or 1
		comboExpiresAt = os.clock() + (tonumber(payload.comboRemaining) or 0)
	end
	local total = tonumber(payload.total)
	if total then
		scoreLabel.Text = `{total}点`
	end
	if points ~= 0 then
		bounceScore()
	end
end

local function onFx(payload: any)
	if type(payload) == "table" and payload.kind == "Pickup" then
		local item = ThrowConfig.getItem(payload.itemId)
		if item then
			HudController.pushFeed(`{item.displayName} を拾った!`, C.Accent)
		end
	elseif type(payload) == "table" and payload.kind == "ThrowBlocked" then
		-- サーバーが投げを止めた（1秒に1回まで届く）
		if payload.reason == "out_of_arena" then
			HudController.pushFeed("エリアの外では投げられません", C.Text)
		elseif payload.reason == "spawn_blocked" then
			HudController.pushFeed("壁が近すぎて投げられません", C.Text)
		elseif payload.reason == "moved_too_far" then
			HudController.pushFeed("通信が不安定なため、少しのあいだ投げられません", C.Text)
		end
	end
end

---------------------------------------------------------------------------
-- ランキング
---------------------------------------------------------------------------

local function rankEntries(): ({ RankLogic.RankedEntry }, { [string]: Player })
	local inputs: { RankLogic.RankInput } = {}
	local byKey: { [string]: Player } = {}
	for _, p in Players:GetPlayers() do
		if p:GetAttribute("RoundParticipant") then
			local key = tostring(p.UserId)
			byKey[key] = p
			table.insert(inputs, {
				key = key,
				score = (p:GetAttribute("RoundScore") :: number?) or 0,
				ringOuts = (p:GetAttribute("RoundRingOuts") :: number?) or 0,
				hits = (p:GetAttribute("RoundHits") :: number?) or 0,
			})
		end
	end
	return RankLogic.rank(inputs), byKey
end

local function refreshBoard()
	local ranked, byKey = rankEntries()
	local myKey = tostring(player.UserId)
	local myRank = RankLogic.rankOf(ranked, myKey)
	local myScore = (player:GetAttribute("RoundScore") :: number?) or 0
	scoreLabel.Text = `{myScore}点`
	rankLabel.Text = if myRank then `{myRank}位 / {#ranked}人` else ""

	-- 上位3人＋自分（4位以下なら4行目）
	local rows: { RankLogic.RankedEntry } = {}
	local meShown = false
	for i = 1, math.min(3, #ranked) do
		table.insert(rows, ranked[i])
		if ranked[i].key == myKey then
			meShown = true
		end
	end
	if not meShown and myRank then
		for _, e in ranked do
			if e.key == myKey then
				table.insert(rows, e)
			end
		end
	end
	for i, label in boardRows do
		local e = rows[i]
		if e and boardOpen then
			local p = byKey[e.key]
			local name = if e.key == myKey then "あなた" elseif p then p.DisplayName else "?"
			label.Text = `{e.rank}  {name}  {e.score}`
			label.TextColor3 = if e.key == myKey then C.Accent else C.Text
			label.Visible = true
		else
			label.Visible = false
		end
	end
	boardFrame.Visible = #ranked > 0 and (boardOpen or boardToggle ~= nil)
end

---------------------------------------------------------------------------
-- 毎フレーム
---------------------------------------------------------------------------

local function updateItem()
	local itemId = player:GetAttribute("HeldItemId") :: string?
	local uses = (player:GetAttribute("HeldUses") :: number?) or -1
	local item = ThrowConfig.getItem(itemId or ThrowConfig.DefaultItemId)
	itemLabel.Text = if item then item.displayName else ""
	itemUsesLabel.Text = if uses < 0 then "∞" else `残り{uses}`
	local endsAt = (player:GetAttribute("CooldownEndsAt") :: number?) or 0
	local duration = (player:GetAttribute("CooldownDuration") :: number?) or 0
	local remaining = endsAt - serverNow()
	if duration > 0 and remaining > 0 then
		cooldownFill.Size = UDim2.fromScale(1 - remaining / duration, 1)
		cooldownFill.BackgroundColor3 = C.SubText
	else
		cooldownFill.Size = UDim2.fromScale(1, 1)
		cooldownFill.BackgroundColor3 = C.Good
	end
end

local function updatePhase()
	local p = phase()
	local endsAt = (Shared:GetAttribute("PhaseEndsAt") :: number?) or 0
	local remaining = if endsAt > 0 then endsAt - serverNow() else 0
	local lastSpurt = Shared:GetAttribute("LastSpurt") == true

	captionLabel.Text = if p == "Playing" and lastSpurt then "ラストスパート!" else PHASE_CAPTION[p] or ""
	if p == "Waiting" then
		local need = math.max(0, GameConfig.Round.MinPlayers - #Players:GetPlayers())
		timerLabel.Text = if need > 0 then `あと{need}人` else "--:--"
	else
		timerLabel.Text = UiUtil.formatTime(remaining)
	end
	timerLabel.TextColor3 = if p == "Playing" and lastSpurt then C.Danger else C.Text
	timerLabel.TextSize = if p == "Playing" and lastSpurt then 40 else 32

	if p ~= lastPhase then
		if p == "Playing" then
			showBig("GO!", C.Good, 1)
		elseif p == "Results" and lastPhase == "Playing" then
			showBig("そこまで!", C.Accent, 1.5)
		end
		lastPhase = p
		lastBigNumber = nil
	end
	if p == "Countdown" then
		local n = math.max(1, math.ceil(remaining))
		if n ~= lastBigNumber then
			lastBigNumber = n
			showBig(tostring(n), C.Text, 0.9)
		end
	end
	-- コンボ・照準・ゲージはプレイ中に使う物なので、結果発表中は出さない
	local inPlay = p ~= "Results"
	local now = os.clock()
	local comboRemaining = comboExpiresAt - now
	comboFrame.Visible = inPlay and comboCount >= 2 and comboRemaining > 0
	if comboFrame.Visible then
		comboLabel.Text = `COMBO {comboCount}  ×{string.format("%.1f", comboMultiplier)}`
		comboFill.Size = UDim2.fromScale(math.clamp(comboRemaining / GameConfig.Combo.Window, 0, 1), 1)
	end
	local alpha = ThrowController.getChargeAlpha()
	chargeBg.Visible = inPlay and ThrowController.isCharging()
	chargeFill.Size = UDim2.fromScale(alpha, 1)
	chargeFill.BackgroundColor3 = if alpha >= 1 then C.Accent else C.Good
	if chargeGradient then
		revealLeft(chargeGradient, alpha)
	end
	-- PC はカーソルで狙うので照準はスマホ・ゲームパッドだけ
	reticle.Visible = inPlay and (UiUtil.isTouch() or UserInputService.GamepadEnabled)
	itemPanel.Visible = p ~= "Results"
end

---------------------------------------------------------------------------
-- 組み立て
---------------------------------------------------------------------------

local function build()
	local touch = UiUtil.isTouch()
	gui = UiUtil.screenGui("Hud", 5)

	-- 左上: 点数・順位
	local scorePanel = UiUtil.panel("Score", gui, UDim2.fromOffset(170, 70), UDim2.fromOffset(10, 10))
	scoreLabel = UiUtil.label("Points", scorePanel, "0点", 30, UDim2.new(1, -16, 0, 38), UDim2.fromOffset(8, 2))
	scoreLabel.TextXAlignment = Enum.TextXAlignment.Left
	scoreScale = Instance.new("UIScale")
	scoreScale.Parent = scoreLabel
	rankLabel = UiUtil.label("Rank", scorePanel, "", 18, UDim2.new(1, -16, 0, 24), UDim2.fromOffset(8, 40))
	rankLabel.TextXAlignment = Enum.TextXAlignment.Left
	rankLabel.TextColor3 = C.SubText

	-- 上中央: 残り時間
	local timerPanel = UiUtil.panel("Timer", gui, UDim2.fromOffset(200, 74), UDim2.new(0.5, 0, 0, 6), Vector2.new(0.5, 0))
	timerLabel = UiUtil.label("Time", timerPanel, "--:--", 32, UDim2.new(1, 0, 0, 44))
	captionLabel = UiUtil.label("Caption", timerPanel, "", 18, UDim2.new(1, 0, 0, 24), UDim2.fromOffset(0, 46))
	captionLabel.TextColor3 = C.SubText

	-- 右上: ランキング（スマホは折りたたみ、初期は閉じる）
	boardOpen = not touch
	boardFrame = UiUtil.panel("Board", gui, UDim2.fromOffset(220, 0), UDim2.new(1, -10, 0, 10), Vector2.new(1, 0))
	boardFrame.AutomaticSize = Enum.AutomaticSize.Y
	UiUtil.padding(boardFrame, 6)
	local list = Instance.new("UIListLayout")
	list.SortOrder = Enum.SortOrder.LayoutOrder
	list.Parent = boardFrame
	if touch then
		local toggle = Instance.new("TextButton")
		toggle.Name = "Toggle"
		toggle.Size = UDim2.new(1, 0, 0, 48) -- タップ領域 48px 以上
		toggle.BackgroundTransparency = 1
		toggle.Font = UiUtil.Font
		toggle.TextSize = 20
		toggle.TextColor3 = C.Text
		toggle.Text = "ランキング ▼"
		toggle.LayoutOrder = 0
		toggle.Parent = boardFrame
		toggle.Activated:Connect(function()
			boardOpen = not boardOpen
			toggle.Text = if boardOpen then "ランキング ▲" else "ランキング ▼"
			refreshBoard()
		end)
		boardToggle = toggle
	else
		local title = UiUtil.label("Title", boardFrame, "ランキング", 18, UDim2.new(1, 0, 0, 26))
		title.TextColor3 = C.SubText
		title.LayoutOrder = 0
	end
	for i = 1, 4 do
		local row = UiUtil.label(`Row{i}`, boardFrame, "", 20, UDim2.new(1, 0, 0, 28))
		row.TextXAlignment = Enum.TextXAlignment.Left
		row.LayoutOrder = i
		row.Visible = false
		boardRows[i] = row
	end

	-- 中央: コンボ（照準の上）
	comboFrame = UiUtil.panel("Combo", gui, UDim2.fromOffset(240, 56), UDim2.new(0.5, 0, 0.5, -120), Vector2.new(0.5, 0.5))
	comboLabel = UiUtil.label("Text", comboFrame, "", 26, UDim2.new(1, 0, 0, 34))
	comboLabel.TextColor3 = C.Accent
	local _, cf = UiUtil.bar("Window", comboFrame, UDim2.new(1, -20, 0, 8), UDim2.new(0.5, 0, 1, -12), C.Accent, Vector2.new(0.5, 0))
	comboFill = cf
	comboFrame.Visible = false

	-- 中央: チャージゲージ（照準の下）
	local bg, fill = UiUtil.bar("Charge", gui, UDim2.fromOffset(200, 16), UDim2.new(0.5, 0, 0.5, 60), C.Good, Vector2.new(0.5, 0.5))
	chargeBg, chargeFill = bg, fill
	chargeBg.Visible = false
	if UiUtil.hasImage("bar_charge") then
		-- ゲージの画像（256×32）を左から alpha だけ見せる。画像が無い間は緑の Fill のまま
		chargeBg.Size = UDim2.fromOffset(200, 25)
		chargeFill.Visible = false
		local img = UiUtil.icon("bar_charge", chargeBg, UDim2.fromScale(1, 1)) :: ImageLabel
		img.ScaleType = Enum.ScaleType.Stretch
		local gradient = Instance.new("UIGradient")
		gradient.Parent = img
		chargeGradient = gradient
	end

	-- コンボの背景の画像（画像があるときだけ。文字の後ろ）
	if UiUtil.hasImage("icon_combo_burst") then
		local burst = UiUtil.icon("icon_combo_burst", comboFrame, UDim2.fromOffset(112, 112), UDim2.fromScale(0.5, 0.5))
		burst.AnchorPoint = Vector2.new(0.5, 0.5)
		burst.ZIndex = 0
	end

	-- 中央: フェーズの大きい表示
	bigLabel = UiUtil.label("Big", gui, "", 72, UDim2.fromOffset(500, 100), UDim2.new(0.5, 0, 0.35, 0))
	bigLabel.AnchorPoint = Vector2.new(0.5, 0.5)
	bigLabel.TextStrokeTransparency = 0.2
	local bigScale = Instance.new("UIScale")
	bigScale.Parent = bigLabel
	bigLabel.Visible = false

	-- 上中央（タイマーの下）: 保存データの注意。読み込み失敗・保存不可の間ずっと出す（折り返しあり）
	dataNotice = UiUtil.label("DataNotice", gui, "", 24, UDim2.new(0.6, 0, 0, 0), UDim2.new(0.5, 0, 0, 90))
	dataNotice.AnchorPoint = Vector2.new(0.5, 0)
	dataNotice.AutomaticSize = Enum.AutomaticSize.Y
	dataNotice.TextWrapped = true
	dataNotice.TextColor3 = C.Accent
	dataNotice.TextStrokeTransparency = 0.2
	dataNotice.Visible = false

	-- 左下: 通知フィード
	feedFrame = Instance.new("Frame")
	feedFrame.Name = "Feed"
	feedFrame.BackgroundTransparency = 1
	feedFrame.Size = UDim2.fromOffset(360, 100)
	feedFrame.AnchorPoint = Vector2.new(0, 1)
	feedFrame.Position = if touch then UDim2.new(0, 10, 0.62, 0) else UDim2.new(0, 10, 1, -110)
	feedFrame.Parent = gui
	local feedList = Instance.new("UIListLayout")
	feedList.SortOrder = Enum.SortOrder.LayoutOrder
	feedList.VerticalAlignment = Enum.VerticalAlignment.Bottom
	feedList.Parent = feedFrame

	-- 右下: 持ち物（スマホは MobileControls が投げるボタンの上に動かす）
	itemPanel = UiUtil.panel("Item", gui, UDim2.fromOffset(170, 70), UDim2.new(1, -10, 1, -10), Vector2.new(1, 1))
	itemLabel = UiUtil.label("Name", itemPanel, "", 22, UDim2.new(0.6, 0, 0, 34), UDim2.fromOffset(8, 4))
	itemLabel.TextXAlignment = Enum.TextXAlignment.Left
	itemUsesLabel = UiUtil.label("Uses", itemPanel, "∞", 22, UDim2.new(0.4, -8, 0, 34), UDim2.new(0.6, 0, 0, 4))
	itemUsesLabel.TextXAlignment = Enum.TextXAlignment.Right
	local _, cdFill = UiUtil.bar("Cooldown", itemPanel, UDim2.new(1, -16, 0, 10), UDim2.new(0, 8, 1, -18), C.Good)
	cooldownFill = cdFill

	-- 照準（画面中央より少し上。ThrowController の Raycast と一致させるため IgnoreGuiInset・同じ割合）
	reticleGui = UiUtil.screenGui("Reticle", 4, true)
	reticle = Instance.new("Frame")
	reticle.Name = "Reticle"
	reticle.Size = UDim2.fromOffset(16, 16)
	reticle.AnchorPoint = Vector2.new(0.5, 0.5)
	reticle.Position = UDim2.fromScale(0.5, ThrowController.AimScreenY)
	reticle.BackgroundTransparency = 1
	reticle.Parent = reticleGui
	if UiUtil.hasImage("icon_reticle") then
		-- 照準の画像（64×64）。中心は同じ位置（AnchorPoint 0.5）なので Raycast とずれない
		reticle.Size = UDim2.fromOffset(32, 32)
		UiUtil.icon("icon_reticle", reticle, UDim2.fromScale(1, 1))
		return
	end
	for _, size in { UDim2.fromOffset(16, 2), UDim2.fromOffset(2, 16) } do
		local line = Instance.new("Frame")
		line.Size = size
		line.AnchorPoint = Vector2.new(0.5, 0.5)
		line.Position = UDim2.fromScale(0.5, 0.5)
		line.BackgroundColor3 = C.Text
		line.BorderSizePixel = 0
		line.Parent = reticle
	end
end

function HudController.getItemPanel(): Frame
	return itemPanel
end

function HudController.start()
	build()
	local scoreEvent = Shared:WaitForChild("ScoreEvent") :: RemoteEvent
	scoreEvent.OnClientEvent:Connect(onScoreEvent)
	local fx = Shared:WaitForChild("GameFx") :: RemoteEvent
	fx.OnClientEvent:Connect(onFx)

	-- 保存データを読み込めなかった／途中で保存できなくなったら再接続を促す（§10.3）。
	-- 読み込み中・ロック待ち（WaitingLock）の文は DataStatusController の上部パネルが同じ位置に出す（ui-spec.md §4.2）
	local function checkData()
		local status = player:GetAttribute("DataStatus")
		if status == "Failed" then
			-- ほかのサーバーのセッションロックが外れるのを待ちきれなかった場合も含む
			dataNotice.Text = "データを読み込めませんでした。少し待ってから入り直してください\nこのあいだのZENIIはもらえません"
			dataNotice.Visible = true
		elseif status == "Lost" then
			dataNotice.Text = "データを保存できなくなりました。少し待ってから入り直してください"
			dataNotice.Visible = true
		else
			dataNotice.Visible = false
		end
	end
	player:GetAttributeChangedSignal("DataStatus"):Connect(checkData)
	checkData()

	RunService.RenderStepped:Connect(function()
		updatePhase()
		updateItem()
	end)
	-- ランキングは 0.5 秒ごとに作り直す
	task.spawn(function()
		while true do
			refreshBoard()
			task.wait(0.5)
		end
	end)
end

return HudController
