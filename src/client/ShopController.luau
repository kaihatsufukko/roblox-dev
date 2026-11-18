--!strict
-- ショップ（docs/ui-spec.md §2）と HUD のショップボタン・ZENII 表示（§2.1）。
-- 表示だけ。購入・装備・Robux の購入画面はサーバー（ShopService）が確かめて決める。
-- 送るのは商品 id（Robux は productKey）だけ。価格・残高・所持は送らない。
-- 画面の最終的な状態は Player 属性（Zenii など）と ProfileUpdated（ShopState）で決め、
-- Remote の返り値はトーストを出すためだけに使う。

local ContextActionService = game:GetService("ContextActionService")
local GuiService = game:GetService("GuiService")
local MarketplaceService = game:GetService("MarketplaceService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local TweenService = game:GetService("TweenService")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local GameConfig = require(Shared:WaitForChild("GameConfig"))
local ShopCatalog = require(Shared:WaitForChild("ShopCatalog"))
local ShopLayout = require(Shared:WaitForChild("ShopLayout"))
local ShopLogic = require(Shared:WaitForChild("ShopLogic"))
local ThrowConfig = require(Shared:WaitForChild("ThrowConfig"))
local UiAssets = require(Shared:WaitForChild("UiAssets"))
local UiFormat = require(Shared:WaitForChild("UiFormat"))

local ShopState = require(script.Parent.ShopState)
local UiUtil = require(script.Parent.UiUtil)

local player = Players.LocalPlayer
local C = UiUtil.Colors

local ShopController = {}

type Selection = { kind: "item", entry: ShopCatalog.ShopEntry } | { kind: "robux", product: ShopCatalog.RobuxProduct }

local gui: ScreenGui
local dialogGui: ScreenGui
local root: Frame
local panel: Frame
local tabBar: ScrollingFrame
local listFrame: ScrollingFrame
local detailFrame: Frame
local headerZenii: TextLabel
local hudFrame: Frame
local hudZenii: TextLabel
local hudZeniiPanel: Frame
local hudTag: TextLabel
local hudLock: GuiObject?
local shopButton: TextButton
local shopButtonBadge: TextLabel

local layout: UiUtil.LayoutClass = "Regular"
-- 画面の大きさから決めた一覧の大きさ（スマホ横向き short・カードの中身の幅。ShopLayout.geometry）
local geo: ShopLayout.Geometry = ShopLayout.geometry(1280, 720)
local titleLabel: TextLabel
local scrollHint: TextLabel
local currentTab = "Skin"
local selected: Selection? = nil
local processing = false -- 購入・装備・Robux の返事待ち（全カードのボタンを押せなくする）
local processingId: string? = nil
local robuxWaiting: { key: string, token: number }? = nil
local requestToken = 0
local timerLabels: { TextLabel } = {} -- ブーストの残り時間（1秒ごとに更新）
-- 一覧のグリッドごとの枚数・一番高いカード（カードを足すたびにセルとグリッドの高さを計算し直す。ShopLayout）
type GridInfo = { layout: UIGridLayout, cols: number, count: number, cellHeight: number }
local gridInfo: { [Instance]: GridInfo } = {}
local lastZenii: number? = nil
local dialogConfirm: TextButton? = nil
local dialogEntry: ShopCatalog.ShopEntry? = nil

local ACTION_BACK = "ShopBack"

local function phase(): string?
	return Shared:GetAttribute("RoundPhase") :: string?
end

local function passState(): string?
	return player:GetAttribute("DoublePassState") :: string?
end

local function boostRemaining(): number
	local expires = (player:GetAttribute("BoostExpiresAt") :: number?) or 0
	return math.max(0, expires - Workspace:GetServerTimeNow())
end

local function textSize(regular: number, compact: number): number
	return if layout == "Compact" then compact else regular
end

-- カードの商品名（… で切らずに 2 行まで折り返す。入らなければ文字を少し小さく。ShopLayout.nameBox）。
-- inkLabel は設計値 21 未満にしないので、TextSize はあとから入れる（実際の画面で 18 px 以上は nameBox が守る）
local function cardName(card: Instance, text: string, order: number): TextLabel
	local base = textSize(22, 21)
	local broken = ShopLayout.breakName(text, geo.cardInnerWidth, base)
	local box = ShopLayout.nameBox(text, geo.cardInnerWidth, base, geo.scale)
	if broken ~= text then
		-- 「ZENIIパック」/「小」のように名前の切れ目で改行する（2 行）。両方の行が入る大きさまで小さくする（実際の画面で 18 px まで）
		local size = ShopLayout.brokenNameSize(text, geo.cardInnerWidth, base, ShopLayout.minNameTextSize(geo.scale, base)) or base
		box = { textSize = size, lines = 2, height = 2 * ShopLayout.lineHeight(size), fits = true }
	end
	local name = UiUtil.inkLabel("Name", card, broken, base, UDim2.new(1, 0, 0, box.height))
	name.TextSize = box.textSize
	name.TextWrapped = true
	name.TextTruncate = Enum.TextTruncate.AtEnd -- 見積もりより長かったときだけ
	name.TextXAlignment = Enum.TextXAlignment.Left
	name.TextYAlignment = Enum.TextYAlignment.Top
	name.LayoutOrder = order
	return name
end

---------------------------------------------------------------------------
-- 表示の状態
---------------------------------------------------------------------------

-- Game Pass の所持の属性（MonetizationService が書く）
local PASS_ATTR: { [string]: string } = { double_pass = "DoublePassState", neon_set = "NeonSetState" }
-- 単品限定スキン（Game Pass のキー = スキンの id）は PassState_<id>（docs/cosmetic-spec.md §4.3）
local function passStateOf(key: string?): string?
	if key == nil then
		return nil
	end
	local attr = PASS_ATTR[key] or (if GameConfig.Monetization.LimitedSkinPassIds[key] ~= nil then `PassState_{key}` else nil)
	return if attr then player:GetAttribute(attr) :: string? else nil
end

-- ショップに出す限定スキンの Robux 商品（ネオンスキンセット・単品限定スキン。ID が入るまで出さない物は isRobuxListed が外す）
local function listedLimitedProducts(): { ShopCatalog.RobuxProduct }
	local out = {}
	for _, p in ShopCatalog.RobuxProducts do
		if p.group == "Limited" and ShopCatalog.isRobuxListed(p) then
			table.insert(out, p)
		end
	end
	return out
end

local function itemState(entry: ShopCatalog.ShopEntry): ShopLogic.ItemCardState
	local view = ShopState.view
	return ShopLogic.itemCardState(
		entry,
		ShopState.owned(),
		if view then view.equipped else nil,
		ShopState.zenii(),
		ShopState.dataUsable() and view ~= nil,
		processing and processingId == entry.id,
		passStateOf(entry.pass)
	)
end

-- Robux 商品の状態の札と、メインボタン（nil = ボタンなし）
type RobuxUi = { tag: string?, button: string?, enabled: boolean, color: Color3, timer: boolean }
local function robuxUi(product: ShopCatalog.RobuxProduct): RobuxUi
	local price = UiFormat.robux(product.priceRobux)
	-- Game Pass は passCardState が「購入済み」を「準備中」より先に見る（持っている人には購入済みと出す）
	if product.kind ~= "GamePass" and not ShopLogic.isRobuxForSale(product) then
		return { tag = "準備中", button = "準備中", enabled = false, color = C.Disabled, timer = false }
	end
	if processing and processingId == product.key then
		return { tag = if robuxWaiting then "反映中…" else nil, button = "…", enabled = false, color = C.Disabled, timer = false }
	end
	if product.kind == "GamePass" then
		local s = ShopLogic.passCardState(product.key, passStateOf(product.key), ShopState.dataStatus())
		if s == "Purchased" then
			return { tag = "購入済み（ずっと有効）", button = nil, enabled = false, color = C.Disabled, timer = false }
		elseif s == "Preparing" then
			return { tag = "準備中", button = "準備中", enabled = false, color = C.Disabled, timer = false }
		elseif s == "Unavailable" then
			return { tag = nil, button = "使えません", enabled = false, color = C.Disabled, timer = false }
		elseif s == "Checking" then
			return { tag = nil, button = "確認中…", enabled = false, color = C.Disabled, timer = false }
		end
		return { tag = if product.group == "Limited" then "限定" else nil, button = `{price} で買う`, enabled = not processing, color = C.Limited, timer = false }
	elseif product.key == "boost_30m" then
		local s = ShopLogic.boostCardState(passState(), player:GetAttribute("CanBuyBoost"), ShopState.dataStatus(), boostRemaining())
		if s == "Unavailable" then
			return { tag = nil, button = "使えません", enabled = false, color = C.Disabled, timer = false }
		elseif s == "Checking" then
			-- 2倍パスの所持を確認中: 押せない（2倍パス所持者にブーストを売らないため）
			return { tag = nil, button = "確認中…", enabled = false, color = C.Disabled, timer = false }
		elseif s == "Extend" then
			return { tag = nil, button = `{price} で30分のばす`, enabled = not processing, color = C.Limited, timer = true }
		end
		return { tag = nil, button = `{price} で買う`, enabled = not processing, color = C.Limited, timer = false }
	end
	if not ShopState.dataUsable() then
		return { tag = nil, button = "使えません", enabled = false, color = C.Disabled, timer = false }
	end
	-- ZENIIパックはいつでも買える Developer Product なので「限定」は付けない（限定は Game Pass の限定スキンだけ）
	return { tag = nil, button = `{price} で買う`, enabled = not processing, color = C.Limited, timer = false }
end

---------------------------------------------------------------------------
-- 送信
---------------------------------------------------------------------------

local render: () -> ()

local function setProcessing(on: boolean, id: string?)
	processing = on
	processingId = if on then id else nil
	if not on then
		robuxWaiting = nil
	end
	render()
end

-- RemoteFunction を呼ぶ。ReplyTimeout 秒で返事がなければ nil（通信失敗）。遅れて届いた返事は捨てる
local function invoke(name: string, ...: any): any
	local remote = Shared:FindFirstChild(name) :: RemoteFunction?
	if not remote then
		return nil
	end
	local args = table.pack(...)
	local done = false
	local result: any = nil
	task.spawn(function()
		local ok, r = pcall(function()
			return remote:InvokeServer(table.unpack(args, 1, args.n))
		end)
		result = if ok then r else nil
		done = true
	end)
	local deadline = os.clock() + GameConfig.Shop.ReplyTimeout
	while not done and os.clock() < deadline do
		task.wait(0.05)
	end
	return if done then result else nil
end

local function floatDelta(amount: number)
	local f = Instance.new("TextLabel")
	f.Name = "Delta"
	f.Text = UiFormat.number(-amount)
	f.Font = UiUtil.NumberFont
	f.TextSize = 26
	f.TextColor3 = C.Short
	f.BackgroundTransparency = 1
	f.Size = UDim2.fromOffset(120, 30)
	f.AnchorPoint = Vector2.new(0, 1)
	f.Position = UDim2.new(1, 8, 0, 0)
	f.Parent = hudZeniiPanel
	TweenService:Create(f, TweenInfo.new(0.8), { Position = UDim2.new(1, 8, 0, -30), TextTransparency = 1 }):Play()
	task.delay(0.8, function()
		f:Destroy()
	end)
end

local function sendPurchase(entry: ShopCatalog.ShopEntry)
	if processing then
		return
	end
	requestToken += 1
	local token = requestToken
	setProcessing(true, entry.id)
	task.spawn(function()
		local reply = invoke("ShopPurchase", entry.id) -- 送るのは itemId だけ
		if token ~= requestToken then
			return
		end
		if type(reply) ~= "table" then
			UiUtil.toast(UiFormat.NetworkError, "info")
		elseif reply.ok then
			UiUtil.toast(`{entry.displayName} を買いました！`, "ok")
		else
			local balance = tonumber(reply.balance) or ShopState.zenii() or 0
			local kind: UiUtil.ToastKind = if reply.code == "insufficient" or reply.code == "data_failed" then "error" else "info"
			UiUtil.toast(UiFormat.codeText(reply.code, entry.priceCoins - balance), kind)
		end
		setProcessing(false)
	end)
end

local function sendEquip(entry: ShopCatalog.ShopEntry, equip: boolean)
	if processing then
		return
	end
	requestToken += 1
	local token = requestToken
	setProcessing(true, entry.id)
	task.spawn(function()
		local reply = invoke("ShopEquip", entry.id, equip)
		if token ~= requestToken then
			return
		end
		if type(reply) ~= "table" then
			UiUtil.toast(UiFormat.NetworkError, "info")
		elseif reply.ok then
			UiUtil.toast(if equip then `{entry.displayName} を装備しました` else `{entry.displayName} をはずしました`, "equip")
		elseif reply.code == "checking" then
			UiUtil.toast(UiFormat.EquipChecking, "info")
		else
			UiUtil.toast(UiFormat.codeText(reply.code), if reply.code == "data_failed" then "error" else "info")
		end
		setProcessing(false)
	end)
end

-- RobuxGranted（サーバーが「何を渡したか」を送る。purchase-grant-spec.md §7・§8.1）のトースト。
-- Countdown / Playing 中に届いたものは、ラウンドの外（Results など）になるまで出さずに待つ
local grantQueue: { string } = {}
local lastGrantedKey: string? = nil
local lastGrantedAt = -math.huge

local function inRound(): boolean
	local ph = phase()
	return ph == "Countdown" or ph == "Playing"
end

local function flushGrantToasts()
	if inRound() then
		return
	end
	local text = table.remove(grantQueue, 1)
	if text then
		UiUtil.toast(text, "robux")
		if #grantQueue > 0 then
			task.delay(2.6, flushGrantToasts) -- 同時に1つ
		end
	end
end

local function onRobuxGranted(info: any)
	if type(info) ~= "table" or type(info.key) ~= "string" then
		return
	end
	local text = UiFormat.robuxGrantedText(info, Workspace:GetServerTimeNow())
	lastGrantedKey = info.key
	lastGrantedAt = os.clock()
	if text then
		table.insert(grantQueue, text)
		if #grantQueue == 1 then
			flushGrantToasts()
		end
	end
end

-- Robux 商品の反映を待つ（購入画面で「買う」を押した後）。届いたらトーストは onRobuxGranted が出す
local function waitRobuxApplied(key: string)
	local token = requestToken
	local startedAt = os.clock()
	robuxWaiting = { key = key, token = token }
	render()
	local function applied(): boolean
		return lastGrantedKey == key and lastGrantedAt >= startedAt
	end
	local deadline = os.clock() + GameConfig.Shop.ReplyTimeout
	while not applied() and os.clock() < deadline and token == requestToken do
		task.wait(0.1)
	end
	if token ~= requestToken then
		return
	end
	if not applied() then
		local product = ShopCatalog.getRobux(key)
		UiUtil.toast(if product and product.kind == "GamePass" then UiFormat.RobuxSlowPass else UiFormat.RobuxSlow, "info")
	end
	setProcessing(false)
end

local function onPromptFinished(purchased: boolean)
	local w = robuxWaiting
	if not processing or processingId == nil or w ~= nil then
		return
	end
	if not purchased then
		setProcessing(false) -- 買わなかった: 何も出さない
		return
	end
	task.spawn(waitRobuxApplied, processingId)
end

local function sendRobux(product: ShopCatalog.RobuxProduct)
	if processing then
		return
	end
	requestToken += 1
	local token = requestToken
	setProcessing(true, product.key)
	task.spawn(function()
		local reply = invoke("ShopPromptRobux", product.key)
		if token ~= requestToken then
			return
		end
		if type(reply) ~= "table" then
			UiUtil.toast(UiFormat.NetworkError, "info")
			setProcessing(false)
		elseif not reply.ok then
			UiUtil.toast(UiFormat.codeText(reply.code), if reply.code == "data_failed" then "error" else "info")
			setProcessing(false)
		else
			-- 購入画面が閉じるまで処理中のまま（PromptProductPurchaseFinished / PromptGamePassPurchaseFinished）。
			-- 閉じた知らせが来ないときの保険
			task.delay(300, function()
				if token == requestToken and processing and robuxWaiting == nil then
					setProcessing(false)
				end
			end)
		end
	end)
end

---------------------------------------------------------------------------
-- 確認ダイアログ（1,000 ZENII 以上。ui-spec.md §2.5）
---------------------------------------------------------------------------

local function closeDialog()
	dialogGui.Enabled = false
	dialogGui:ClearAllChildren()
	dialogConfirm = nil
	dialogEntry = nil
end

local function refreshDialog()
	local b, entry = dialogConfirm, dialogEntry
	if not b or not entry then
		return
	end
	local enough = (ShopState.zenii() or 0) >= entry.priceCoins
	b.Text = if enough then "買う" else "ZENII が足りません"
	UiUtil.setEnabled(b, enough and ShopState.dataUsable(), C.Buy)
end

local function openDialog(entry: ShopCatalog.ShopEntry)
	closeDialog()
	dialogGui.Enabled = true
	local dim = Instance.new("TextButton") -- 後ろを押せなくする（押したら閉じる）
	dim.Name = "Dim"
	dim.Text = ""
	dim.AutoButtonColor = false
	dim.Selectable = false
	dim.BackgroundColor3 = Color3.new(0, 0, 0)
	dim.BackgroundTransparency = 0.5
	dim.Size = UDim2.fromScale(1, 1)
	dim.Parent = dialogGui
	dim.Activated:Connect(closeDialog)
	local box = Instance.new("Frame")
	local droot = UiUtil.scaledRoot(dialogGui, function(l)
		box.Size = UDim2.fromScale(if l == "Compact" then 0.8 else 0.5, 0)
	end)
	box.Name = "Dialog"
	box.AnchorPoint = Vector2.new(0.5, 0.5)
	box.Position = UDim2.fromScale(0.5, 0.5)
	box.AutomaticSize = Enum.AutomaticSize.Y
	box.BackgroundColor3 = C.PanelLight
	box.Parent = droot
	UiUtil.corner(box, 16)
	UiUtil.padding(box, 20)
	local maxSize = Instance.new("UISizeConstraint")
	maxSize.MaxSize = Vector2.new(560, math.huge)
	maxSize.Parent = box
	local list = Instance.new("UIListLayout")
	list.SortOrder = Enum.SortOrder.LayoutOrder
	list.Padding = UDim.new(0, 10)
	list.Parent = box
	local rarity = if entry.rarity then `（{ShopCatalog.RarityLabel[entry.rarity]}）` else ""
	local function line(text: string, order: number, color: Color3?)
		local l = UiUtil.inkLabel(`L{order}`, box, text, 21, UDim2.new(1, 0, 0, 0))
		l.AutomaticSize = Enum.AutomaticSize.Y
		l.TextWrapped = true
		l.TextXAlignment = Enum.TextXAlignment.Left
		l.LayoutOrder = order
		if color then
			l.TextColor3 = color
		end
	end
	line("これを買いますか？", 1)
	line(`{entry.displayName}{rarity}`, 2)
	line(if entry.category == "Skin" then ShopCatalog.SkinNote else ShopCatalog.OtherNote, 3, C.InkSub)
	local zenii = ShopState.zenii() or 0
	line(`ねだん  {UiFormat.number(entry.priceCoins)} ZENII`, 4)
	line(`いまの ZENII  {UiFormat.number(zenii)}  →  買ったあと  {UiFormat.number(zenii - entry.priceCoins)}`, 5)
	local row = Instance.new("Frame")
	row.Name = "Buttons"
	row.BackgroundTransparency = 1
	row.Size = UDim2.new(1, 0, 0, 64)
	row.LayoutOrder = 6
	row.Parent = box
	local cancel = UiUtil.button("Cancel", row, "やめる", C.CardBg, UDim2.fromOffset(200, 64))
	cancel.TextColor3 = C.Ink
	UiUtil.stroke(cancel, C.Outline, 2)
	local ok = UiUtil.button("Buy", row, "買う", C.Buy, UDim2.fromOffset(200, 64), UDim2.new(1, -200, 0, 0))
	cancel.Activated:Connect(closeDialog)
	ok.Activated:Connect(function()
		if not ok.Active then
			return
		end
		closeDialog()
		sendPurchase(entry)
	end)
	dialogConfirm = ok
	dialogEntry = entry
	refreshDialog()
	GuiService.SelectedObject = cancel -- 押し間違い防止で「やめる」を選んだ状態
end

---------------------------------------------------------------------------
-- 一覧と詳細
---------------------------------------------------------------------------

local function select(sel: Selection)
	selected = sel
	render()
end

-- maxWidth を渡すと、札の幅をそこまでに抑え、入らない文字は折り返す／小さくする（ShopLayout.tagBox）
local function tag(parent: Instance, text: string, bg: Color3, fg: Color3, order: number, maxWidth: number?): TextLabel
	local l = Instance.new("TextLabel")
	l.Name = "Tag"
	l.Text = text
	l.Font = UiUtil.Font
	l.TextSize = 21
	l.TextColor3 = fg
	l.BackgroundColor3 = bg
	l.AutomaticSize = Enum.AutomaticSize.X
	l.Size = UDim2.fromOffset(0, ShopLayout.TagBaseHeight)
	l.LayoutOrder = order
	l.Parent = parent
	UiUtil.corner(l, 8)
	local pad = Instance.new("UIPadding")
	pad.PaddingLeft = UDim.new(0, ShopLayout.TagPadding)
	pad.PaddingRight = UDim.new(0, ShopLayout.TagPadding)
	pad.Parent = l
	if maxWidth then
		local box = ShopLayout.tagBox(text, maxWidth, 21, geo.scale)
		l.TextSize = box.textSize
		l.Size = UDim2.fromOffset(0, box.height)
		l.TextWrapped = true
		l.TextTruncate = Enum.TextTruncate.AtEnd -- 3行でも入らないときだけ … を出す
		local limit = Instance.new("UISizeConstraint")
		limit.MaxSize = Vector2.new(maxWidth, math.huge)
		limit.Parent = l
	end
	return l
end

-- 状態の札の文字とアイコンの有無（カードの高さを先に決めるため、札を作る前に出す）
local function stateTagInfo(entry: ShopCatalog.ShopEntry, state: string): (string?, boolean)
	if state == "Equipped" then
		return "装備中", true
	elseif state == "Owned" then
		return (if entry.category == "Emote" then "所持（エモートで使えます）" else "所持"), false
	elseif state == "Short" then
		local shortfall = entry.priceCoins - (ShopState.zenii() or 0)
		return `不足 {ShopLogic.roundsText(shortfall, ShopState.rewardAverage())}`, true
	elseif state == "Processing" then
		return "…", false
	elseif state == "Unavailable" then
		return "使えません", true
	elseif state == "Limited" then
		return "限定", false
	elseif state == "Checking" then
		return "確認中…", false
	elseif state == "Preparing" then
		return "準備中", false
	end
	return nil, false
end

-- 商品の見た目の代わり（ViewportFrame で見せる 3D モデルはまだ無い。カテゴリと物の名前を出す）。
-- スキンは物の画像（item_*）があれば、名前の文字の代わりに物の絵を出す
local function preview(parent: Instance, text: string, size: UDim2, order: number, itemId: string?): Frame
	local f = Instance.new("Frame")
	f.Name = "Preview"
	f.BackgroundColor3 = Color3.fromRGB(232, 236, 248)
	f.Size = size
	f.LayoutOrder = order
	f.Parent = parent
	UiUtil.corner(f, 10)
	local icon = if itemId then UiAssets.itemIcon(itemId) else nil
	if icon and UiUtil.hasImage(icon) then
		local img = UiUtil.icon(icon, f, UDim2.fromScale(0.9, 0.9), UDim2.fromScale(0.5, 0.5))
		img.AnchorPoint = Vector2.new(0.5, 0.5)
		return f
	end
	local l = UiUtil.inkLabel("Text", f, text, 21, UDim2.fromScale(1, 1))
	l.TextColor3 = C.InkSub
	l.TextWrapped = true
	return f
end

-- カードを1枚足したグリッドのセルの高さ（そのグリッドで一番高いカード）とグリッドの高さを決め直す。
-- parts = カードの中に縦に並べた物の高さ
local function fitGrid(grid: Instance, parts: { number })
	local info = gridInfo[grid]
	if info == nil then
		return
	end
	info.count += 1
	info.cellHeight = math.max(info.cellHeight, ShopLayout.cardHeight(parts))
	info.layout.CellSize = UDim2.new(1 / info.cols, -ShopLayout.CellGap, 0, info.cellHeight)
	local g = grid :: GuiObject
	g.Size = UDim2.new(1, 0, 0, ShopLayout.gridHeight(info.count, info.cols, info.cellHeight))
end

-- カード（枠の画像 frame_card_9slice があれば ImageButton の 9スライス、無ければ白い角丸）
local function cardBase(parent: Instance, name: string, order: number, isSelected: boolean): GuiButton
	local card: GuiButton
	if UiUtil.hasImage("frame_card_9slice") then
		local sc = UiAssets.SliceCenter
		local ib = Instance.new("ImageButton")
		ib.Image = UiAssets.get("frame_card_9slice")
		ib.ScaleType = Enum.ScaleType.Slice
		ib.SliceCenter = Rect.new(sc.x0, sc.y0, sc.x1, sc.y1)
		ib.BackgroundTransparency = 1
		card = ib
	else
		local tb = Instance.new("TextButton")
		tb.Text = ""
		tb.BackgroundColor3 = C.CardBg
		card = tb
	end
	card.Name = name
	card.AutoButtonColor = true
	card.LayoutOrder = order
	card.Selectable = true
	card.Parent = parent
	UiUtil.corner(card, 12)
	UiUtil.padding(card, ShopLayout.CardPadding)
	local list = Instance.new("UIListLayout")
	list.SortOrder = Enum.SortOrder.LayoutOrder
	list.Padding = UDim.new(0, ShopLayout.CardGap)
	list.Parent = card
	if isSelected then
		UiUtil.stroke(card, C.Accent, 3)
	end
	return card
end

local function priceRow(parent: Instance, entry: ShopCatalog.ShopEntry, short: boolean, order: number): Frame
	local f, amount = UiUtil.coinAmount("Price", parent, textSize(26, 24), if short then C.Short else C.Ink)
	f.LayoutOrder = order
	if entry.pass ~= nil then
		-- Game Pass の物は ZENII の値段がない（priceCoins = 0 でも「無料」ではない）
		local product = ShopCatalog.getRobux(entry.pass)
		amount.Text = if product then product.displayName else "限定"
		amount.Font = UiUtil.Font
		return f
	end
	amount.Text = if entry.priceCoins > 0 then UiFormat.number(entry.priceCoins) else "無料"
	amount.Font = if entry.priceCoins > 0 then UiUtil.NumberFont else UiUtil.Font
	return f
end

local function itemCard(parent: Instance, entry: ShopCatalog.ShopEntry, order: number)
	local isSel = selected ~= nil and selected.kind == "item" and (selected :: any).entry == entry
	local card = cardBase(parent, entry.id, order, isSel)
	local state = itemState(entry)
	-- 状態ごとの縁取り（色だけで区別しない: 所持は点線の代わりに薄い縁＋札、装備中は太い縁＋✔＋文字）
	if not isSel then
		if state == "Equipped" then
			UiUtil.stroke(card, C.Equip, 4)
		elseif state == "Owned" then
			UiUtil.stroke(card, C.Outline, 2, 0.5)
		else
			UiUtil.stroke(card, C.Outline, 2, 0.2)
		end
	end
	-- 中身の高さ（カードの高さの計算用。ShopLayout.cardHeight）
	local parts: { number } = {}
	if entry.rarity then
		table.insert(parts, tag(card, ShopCatalog.RarityLabel[entry.rarity], Color3.fromRGB(240, 240, 248), C.Ink, 1).Size.Y.Offset)
	end
	local itemName = if entry.targetItemId then (ThrowConfig.getItem(entry.targetItemId) :: any).displayName else ""
	local previewH = ShopLayout.previewHeight(layout, geo.short)
	preview(card, itemName, UDim2.new(1, 0, 0, previewH), 2, entry.targetItemId)
	table.insert(parts, previewH)
	local name = cardName(card, entry.displayName, 3)
	table.insert(parts, name.Size.Y.Offset)
	table.insert(parts, priceRow(card, entry, state == "Short", 4).Size.Y.Offset)
	local stateRow = Instance.new("Frame")
	stateRow.Name = "State"
	stateRow.BackgroundTransparency = 1
	local stText, stIcon = stateTagInfo(entry, state)
	if stText and stIcon and not ShopLayout.stateIconFits(stText, geo.cardInnerWidth, 21, geo.scale) then
		stIcon = false -- 鍵などのアイコンを付けると札が折り返すときは、アイコンを出さずに札を広く使う
	end
	local stMax = ShopLayout.tagMaxWidth(geo.cardInnerWidth, stIcon)
	local stH = if stText then ShopLayout.tagBox(stText, stMax, 21, geo.scale).height else ShopLayout.TagBaseHeight
	stateRow.Size = UDim2.new(1, 0, 0, stH)
	table.insert(parts, stateRow.Size.Y.Offset)
	fitGrid(parent, parts)
	stateRow.LayoutOrder = 5
	stateRow.Parent = card
	local sl = Instance.new("UIListLayout")
	sl.FillDirection = Enum.FillDirection.Horizontal
	sl.Padding = UDim.new(0, 4)
	sl.SortOrder = Enum.SortOrder.LayoutOrder
	sl.Parent = stateRow
	if state == "Equipped" then
		if stIcon then
			UiUtil.icon("icon_check", stateRow, UDim2.fromOffset(24, 24), nil, C.Equip).LayoutOrder = 1
		end
		tag(stateRow, "装備中", C.Equip, C.Text, 2, stMax)
	elseif state == "Owned" then
		tag(stateRow, stText :: string, C.CardBg, C.Ink, 1, stMax)
	elseif state == "Short" then
		if stIcon then
			UiUtil.icon("icon_lock", stateRow, UDim2.fromOffset(24, 24), nil, C.Short).LayoutOrder = 1
		end
		tag(stateRow, stText :: string, C.CardBg, C.Short, 2, stMax)
	elseif state == "Processing" then
		tag(stateRow, "…", C.Disabled, C.Ink, 1, stMax)
	elseif state == "Unavailable" then
		if stIcon then
			UiUtil.icon("icon_lock", stateRow, UDim2.fromOffset(24, 24), nil, C.Ink).LayoutOrder = 1
		end
		tag(stateRow, "使えません", C.Disabled, C.Ink, 2, stMax)
	elseif state == "Limited" then
		tag(stateRow, "限定", C.Limited, C.Text, 1, stMax)
	elseif state == "Checking" then
		tag(stateRow, "確認中…", C.Disabled, C.Ink, 1, stMax)
	elseif state == "Preparing" then
		tag(stateRow, "準備中", C.Disabled, C.Ink, 1, stMax)
	end
	card.Activated:Connect(function()
		select({ kind = "item", entry = entry })
	end)
end

local function robuxCard(parent: Instance, product: ShopCatalog.RobuxProduct, order: number)
	local isSel = selected ~= nil and selected.kind == "robux" and (selected :: any).product == product
	local card = cardBase(parent, product.key, order, isSel)
	if not isSel then
		UiUtil.stroke(card, C.Outline, 2, 0.2)
	end
	local ui = robuxUi(product)
	local parts: { number } = {} -- 中身の高さ（ShopLayout.cardHeight）
	local name = cardName(card, if layout == "Compact" and product.shortDisplayName then product.shortDisplayName else product.displayName, 1)
	table.insert(parts, name.Size.Y.Offset)
	if product.zenii then
		local f, amount = UiUtil.coinAmount("Amount", card, textSize(26, 24))
		f.LayoutOrder = 2
		amount.Text = UiFormat.number(product.zenii)
		table.insert(parts, f.Size.Y.Offset)
	end
	local price = UiUtil.inkLabel("Price", card, UiFormat.robux(product.priceRobux), textSize(26, 24), UDim2.new(1, 0, 0, 30))
	price.TextXAlignment = Enum.TextXAlignment.Left
	price.LayoutOrder = 3
	table.insert(parts, price.Size.Y.Offset)
	if ui.timer then
		local t = UiUtil.inkLabel("Timer", card, `残り {UiFormat.duration(boostRemaining())}`, 21, UDim2.new(1, 0, 0, 26))
		t.TextXAlignment = Enum.TextXAlignment.Left
		t.LayoutOrder = 4
		UiUtil.leadingIcon(t, "icon_timer", 22)
		table.insert(timerLabels, t)
		table.insert(parts, t.Size.Y.Offset)
	end
	local text = ui.tag or (if ui.button and not ui.enabled then ui.button else nil)
	if text then
		local isLimited = text == "限定"
		local tg = tag(card, text, if isLimited then C.Limited elseif text == "準備中" then C.Disabled else C.CardBg, if isLimited then C.Text else C.Ink, 5)
		table.insert(parts, tg.Size.Y.Offset)
		if text == "購入済み（ずっと有効）" then
			tg.Text = "購入済み"
			UiUtil.icon("icon_check", card, UDim2.fromOffset(24, 24), nil, C.Equip).LayoutOrder = 6
			table.insert(parts, 24)
		end
	end
	fitGrid(parent, parts)
	card.Activated:Connect(function()
		select({ kind = "robux", product = product })
	end)
end

local function section(order: number, title: string, cols: number, iconName: string?): Frame
	local header = UiUtil.inkLabel(`H{order}`, listFrame, title, textSize(24, 22), UDim2.new(1, 0, 0, 32))
	header.TextXAlignment = Enum.TextXAlignment.Left
	header.LayoutOrder = order * 2
	if iconName then
		UiUtil.leadingIcon(header, iconName, 30) -- スキンタブの小見出しの物の絵（画像があるときだけ）
	end
	-- セルの高さとグリッドの高さは、カードを足すたびに中身から計算する（fitGrid / ShopLayout）。
	-- 幅から高さを決める UIAspectRatioConstraint と AutomaticSize は使わない（狭い画面で中身が下の行に重なっていた）
	local grid = Instance.new("Frame")
	grid.Name = `Grid{order}`
	grid.BackgroundTransparency = 1
	grid.Size = UDim2.new(1, 0, 0, 0)
	grid.LayoutOrder = order * 2 + 1
	grid.Parent = listFrame
	local g = Instance.new("UIGridLayout")
	g.CellSize = UDim2.new(1 / cols, -ShopLayout.CellGap, 0, 0)
	g.CellPadding = UDim2.fromOffset(ShopLayout.CellGap, ShopLayout.CellGap)
	g.SortOrder = Enum.SortOrder.LayoutOrder
	g.Parent = grid
	gridInfo[grid] = { layout = g, cols = cols, count = 0, cellHeight = 0 }
	return grid
end

local function note(order: number, text: string, color: Color3?)
	local l = UiUtil.inkLabel(`N{order}`, listFrame, text, 21, UDim2.new(1, 0, 0, 0))
	l.AutomaticSize = Enum.AutomaticSize.Y
	l.TextWrapped = true
	l.TextXAlignment = Enum.TextXAlignment.Left
	l.TextColor3 = color or C.InkSub
	l.LayoutOrder = order * 2
end

local function renderList()
	for _, c in listFrame:GetChildren() do
		if c:IsA("GuiObject") then
			c:Destroy()
		end
	end
	table.clear(timerLabels)
	table.clear(gridInfo)
	local cols = if layout == "Compact" then 3 else 4
	local limitedProducts = listedLimitedProducts()
	if currentTab == "Skin" then
		for i, itemId in ThrowConfig.ItemOrder do
			local item = ThrowConfig.getItem(itemId) :: any
			local grid = section(i, item.displayName, cols, UiAssets.itemIcon(itemId))
			for j, entry in ShopCatalog.list("Skin", itemId) do
				itemCard(grid, entry, j)
			end
			-- 単品限定スキン（Robux）は、本物の ID が入るとこの一覧（ShopCatalog.list）と下の「限定スキン」に出る（cosmetic-spec.md §4.3）
		end
		if #limitedProducts > 0 then
			local limited = section(#ThrowConfig.ItemOrder + 1, "限定スキン", cols)
			for i, product in limitedProducts do
				robuxCard(limited, product, i)
			end
		end
	elseif currentTab == "Robux" then
		note(1, "ZENII は見た目アイテムにだけ使えます。強さや点数は変わりません", C.Ink)
		local boost = section(2, "ZENII をふやす", cols)
		robuxCard(boost, ShopCatalog.getRobux("double_pass") :: any, 1)
		local boostProduct = ShopCatalog.getRobux("boost_30m") :: ShopCatalog.RobuxProduct
		-- 2倍パス所持者にはブーストを出さない
		if ShopLogic.boostCardState(passState(), player:GetAttribute("CanBuyBoost"), ShopState.dataStatus(), boostRemaining()) ~= "Hidden" then
			robuxCard(boost, boostProduct, 2)
		end
		local packs = section(3, "ZENII パック", cols)
		for i, key in { "pack_s", "pack_m", "pack_l" } do
			robuxCard(packs, ShopCatalog.getRobux(key) :: any, i)
		end
		-- 限定スキンはスキンの効果ができるまで出さない（release-checklist.md I5）
		if #limitedProducts > 0 then
			local limited = section(4, "限定スキン", cols)
			for i, product in limitedProducts do
				robuxCard(limited, product, i)
			end
		end
		note(5, "プライベートサーバー（無料）: 報酬50%・初勝利ボーナスなし")
	else
		local tabLabel = ""
		for _, t in ShopCatalog.Tabs do
			if t.key == currentTab then
				tabLabel = t.label
			end
		end
		local grid = section(1, tabLabel, cols)
		for j, entry in ShopCatalog.list(currentTab :: any) do
			itemCard(grid, entry, j)
		end
	end
end

local function detailLine(text: string, size: number, order: number, color: Color3?): TextLabel
	local l = UiUtil.inkLabel(`D{order}`, detailFrame, text, size, UDim2.new(1, 0, 0, 0))
	l.AutomaticSize = Enum.AutomaticSize.Y
	l.TextWrapped = true
	l.TextXAlignment = Enum.TextXAlignment.Left
	l.LayoutOrder = order
	if color then
		l.TextColor3 = color
	end
	return l
end

local function mainButton(text: string, color: Color3, enabled: boolean, order: number, onClick: () -> ()): TextButton
	local b = UiUtil.button("Main", detailFrame, text, color, UDim2.new(1, 0, 0, 64))
	b.LayoutOrder = order
	UiUtil.setEnabled(b, enabled, color)
	b.Activated:Connect(function()
		if b.Active then
			onClick()
		end
	end)
	return b
end

local function renderDetail()
	for _, c in detailFrame:GetChildren() do
		if c:IsA("GuiObject") then
			c:Destroy()
		end
	end
	local sel = selected
	if sel == nil then
		detailLine("商品をえらんでください", 21, 1, C.InkSub)
		return
	end
	if sel.kind == "item" then
		local entry = sel.entry
		local itemName = if entry.targetItemId then (ThrowConfig.getItem(entry.targetItemId) :: any).displayName else ""
		preview(detailFrame, itemName, UDim2.new(1, 0, 0, 120), 1, entry.targetItemId)
		local rarity = if entry.rarity then `  [{ShopCatalog.RarityLabel[entry.rarity]}]` else ""
		detailLine(`{entry.displayName}{rarity}`, textSize(26, 22), 2)
		detailLine(if entry.category == "Skin" then ShopCatalog.SkinNote else ShopCatalog.OtherNote, 21, 3, C.InkSub)
		local state = itemState(entry)
		priceRow(detailFrame, entry, state == "Short", 4)
		if state == "Unavailable" then
			mainButton("使えません", C.Disabled, false, 6, function() end)
			detailLine(if ShopLogic.dataCode(ShopState.dataStatus()) == "data_loading" then "データを読み込み中です" else "データを読み込めなかったため、ショップは使えません", 21, 7, C.InkSub)
		elseif state == "Processing" then
			mainButton("…", C.Disabled, false, 6, function() end)
		elseif state == "Equipped" then
			mainButton("装備中", C.Disabled, false, 6, function() end)
			if entry.category == "Skin" then
				local off = UiUtil.button("Unequip", detailFrame, "はずす", C.CardBg, UDim2.new(1, 0, 0, 56))
				off.TextColor3 = C.Ink
				off.LayoutOrder = 7
				UiUtil.setEnabled(off, not processing, C.CardBg)
				off.TextColor3 = C.Ink
				off.Activated:Connect(function()
					if off.Active then
						sendEquip(entry, false)
					end
				end)
			end
		elseif state == "Owned" then
			if entry.category == "Emote" then
				detailLine("所持（エモートで使えます）", 21, 6)
			else
				mainButton("装備する", C.Equip, not processing, 6, function()
					sendEquip(entry, true)
				end)
			end
		elseif state == "Buy" then
			mainButton("買う", C.Buy, not processing, 6, function()
				if entry.priceCoins >= GameConfig.Shop.ConfirmThreshold then
					openDialog(entry)
				else
					sendPurchase(entry)
				end
			end)
		elseif state == "Limited" then
			-- ネオンスキン（未所持）: セットに入っている、と案内してセットのカードへ
			local product = ShopCatalog.getRobux(entry.pass or "")
			detailLine(`{if product then product.displayName else "セット"}に入っています`, 21, 5)
			mainButton("セットを見る", C.Limited, product ~= nil, 6, function()
				if product then
					currentTab = "Robux"
					listFrame.CanvasPosition = Vector2.zero
					select({ kind = "robux", product = product })
				end
			end)
		elseif state == "Checking" then
			mainButton("確認中…", C.Disabled, false, 6, function() end)
		elseif state == "Preparing" then
			mainButton("準備中", C.Disabled, false, 6, function() end)
		else -- Short
			mainButton("ZENII が足りません", C.Disabled, false, 6, function() end)
			local shortfall = entry.priceCoins - (ShopState.zenii() or 0)
			local n = ShopLogic.roundsToAfford(shortfall, ShopState.rewardAverage())
			local cap = GameConfig.Shop.RoundsToAffordCap
			detailLine(`あと {UiFormat.number(shortfall)} ZENII（約{if n > cap then `{cap}以上` else tostring(n)}ラウンド）`, 21, 7, C.Short)
		end
	else
		local product = sel.product
		detailLine(product.displayName, textSize(26, 22), 1)
		detailLine(product.description, 21, 2, C.InkSub)
		if product.key == "boost_30m" then
			local ui = robuxUi(product)
			if ui.timer then
				local t = detailLine(`残り {UiFormat.duration(boostRemaining())}`, 21, 3)
				UiUtil.leadingIcon(t, "icon_timer", 22)
				table.insert(timerLabels, t)
			end
		end
		detailLine(UiFormat.robux(product.priceRobux), textSize(26, 24), 4)
		local ui = robuxUi(product)
		if ui.tag and ui.tag ~= "限定" then
			detailLine(ui.tag, 21, 5)
		end
		if ui.button then
			mainButton(ui.button, ui.color, ui.enabled, 6, function()
				sendRobux(product)
			end)
		end
	end
end

-- タブの画像（Robux商品タブは画像を使わず Robux 記号。ui-spec.md §1.5）
local TAB_ICON: { [string]: string } = {
	Skin = "tab_skin",
	Landing = "tab_landing",
	Emote = "tab_emote",
	Title = "tab_other",
}

-- 今のタブがショップに出ていなければ（効果がまだ無いカテゴリ。release-checklist.md I5）先頭の出ているタブにする
local function ensureListedTab()
	local tabs = ShopCatalog.listedTabs()
	for _, t in tabs do
		if t.key == currentTab then
			return
		end
	end
	currentTab = if tabs[1] then tabs[1].key else "Robux"
	selected = nil
end

local function renderTabs()
	for _, c in tabBar:GetChildren() do
		if c:IsA("GuiObject") then
			c:Destroy()
		end
	end
	for i, t in ShopCatalog.listedTabs() do
		local active = t.key == currentTab
		local label = if t.key == "Robux" then `{utf8.char(0xE002)} {t.label}` else t.label
		local b = Instance.new("TextButton")
		b.Name = t.key
		b.Text = label
		b.Font = UiUtil.Font
		b.TextSize = textSize(24, 22)
		b.TextColor3 = C.Ink
		b.BackgroundColor3 = if active then C.CardBg else Color3.fromRGB(240, 232, 214)
		b.AutomaticSize = Enum.AutomaticSize.X
		b.Size = UDim2.fromOffset(140, 56)
		b.LayoutOrder = i
		b.Selectable = true
		UiUtil.insetSelection(b) -- 既定の青い選択枠（外にはみ出す）の代わりに、タブの内側に収まる枠
		b.Parent = tabBar
		UiUtil.corner(b, 12)
		local pad = Instance.new("UIPadding")
		pad.PaddingLeft = UDim.new(0, 14)
		pad.PaddingRight = UDim.new(0, 14)
		pad.Parent = b
		local icon = TAB_ICON[t.key]
		if icon then
			UiUtil.leadingIcon(b, icon, 32) -- タブ名の文字はいつも出す
		end
		if active then
			-- 色だけでなく下線 4px で分かるように
			local underline = Instance.new("Frame")
			underline.Name = "Underline"
			underline.BackgroundColor3 = C.Equip
			underline.BorderSizePixel = 0
			underline.AnchorPoint = Vector2.new(0, 1)
			underline.Position = UDim2.fromScale(0, 1)
			underline.Size = UDim2.new(1, 0, 0, 4)
			underline.Parent = b
		end
		b.Activated:Connect(function()
			if currentTab ~= t.key then
				currentTab = t.key
				selected = nil
				listFrame.CanvasPosition = Vector2.zero -- タブを切り替えたら先頭に戻す
				render()
			end
		end)
	end
end

local function renderHeader()
	local z = ShopState.zenii()
	headerZenii.Text = if z then UiFormat.number(z) else "—"
end

function render()
	if not gui or not gui.Enabled then
		return
	end
	local canvas = listFrame.CanvasPosition
	ensureListedTab()
	renderHeader()
	renderTabs()
	renderList()
	renderDetail()
	listFrame.CanvasPosition = canvas
	refreshDialog()
end

---------------------------------------------------------------------------
-- 開く・閉じる
---------------------------------------------------------------------------

-- HUD 左中央の ShopHud（ショップボタンの下に「あそびかた」ボタンを置く場所。docs/tutorial-spec.md §6.2）。
-- start() の後に呼ぶこと。表示・非表示はショップボタンと同じ（ShopLogic.isShopPhase）
function ShopController.getHudFrame(): Frame
	return hudFrame
end

-- ショップの ScreenGui（開いた・閉じたを見る用）
function ShopController.getGui(): ScreenGui
	return gui
end

function ShopController.isOpen(): boolean
	return gui ~= nil and gui.Enabled
end

function ShopController.close()
	if not gui then
		return
	end
	closeDialog()
	gui.Enabled = false
	ContextActionService:UnbindAction(ACTION_BACK)
	local sel = GuiService.SelectedObject
	if sel and sel:IsDescendantOf(gui) then
		GuiService.SelectedObject = nil
	end
end

function ShopController.open()
	if not ShopLogic.isShopPhase(phase()) then
		return
	end
	if not ShopState.dataUsable() then
		local code = ShopLogic.dataCode(ShopState.dataStatus())
		UiUtil.toast(UiFormat.codeText(code), if code == "data_failed" then "error" else "info")
		return
	end
	if ShopState.view == nil then
		ShopState.refresh()
	end
	gui.Enabled = true
	render()
	ContextActionService:BindActionAtPriority(ACTION_BACK, function(_, state)
		if state ~= Enum.UserInputState.Begin then
			return Enum.ContextActionResult.Pass
		end
		-- B ボタン: ダイアログ -> ショップ の順に閉じる
		if dialogGui.Enabled then
			closeDialog()
		else
			ShopController.close()
		end
		return Enum.ContextActionResult.Sink
	end, false, Enum.ContextActionPriority.High.Value, Enum.KeyCode.ButtonB)
	-- ゲームパッド: 今のタブの先頭カード
	local first = listFrame:FindFirstChildWhichIsA("Frame")
	local firstCard = if first then first:FindFirstChildWhichIsA("GuiButton") else nil
	if firstCard then
		GuiService.SelectedObject = firstCard
	end
end

---------------------------------------------------------------------------
-- HUD（ショップボタン・ZENII）
---------------------------------------------------------------------------

local zeniiAnimToken = 0
local function updateHudZenii()
	local z = ShopState.zenii()
	local status = ShopState.dataStatus()
	local lost = status == "Lost"
	if hudLock then
		hudLock:Destroy()
		hudLock = nil
	end
	if z == nil or status == "Failed" then
		hudZenii.Text = "—"
		hudZenii.TextColor3 = C.Text
		lastZenii = nil
	elseif lost then
		-- 最後の値は保存されていない可能性があるので灰色＋鍵
		hudZenii.Text = UiFormat.number(z)
		hudZenii.TextColor3 = C.SubText
		hudLock = UiUtil.icon("icon_lock", hudZeniiPanel, UDim2.fromOffset(22, 22), UDim2.new(1, -26, 0.5, -11), C.SubText)
	else
		hudZenii.TextColor3 = C.Text
		local before = lastZenii
		lastZenii = z
		zeniiAnimToken += 1
		local token = zeniiAnimToken
		if before ~= nil and z > before then
			-- 増えたら 0.6 秒でカウントアップ
			task.spawn(function()
				for i = 1, 15 do
					if token ~= zeniiAnimToken then
						return
					end
					hudZenii.Text = UiFormat.number(before + (z - before) * i / 15)
					task.wait(0.04)
				end
			end)
		else
			hudZenii.Text = UiFormat.number(z)
			if before ~= nil and z < before then
				floatDelta(before - z) -- 減ったら（購入）すぐ新しい値にして「-1,200」を浮かせる
			end
		end
	end
	if gui.Enabled then
		renderHeader()
	end
end

local function updateHudTag()
	if player:GetAttribute("HasDoublePass") == true then
		hudTag.Text = "×2"
		hudTag.Visible = true
	else
		local r = boostRemaining()
		hudTag.Visible = r > 0
		hudTag.Text = `×{GameConfig.Reward.BoostMultiplier} {UiFormat.duration(r)}`
	end
end

local function updateHudVisibility()
	local show = ShopLogic.isShopPhase(phase())
	hudFrame.Visible = show
	local status = ShopState.dataStatus()
	if status == nil or status == "Loading" or status == "WaitingLock" then
		shopButtonBadge.Text = "…"
		shopButtonBadge.Visible = true
	elseif not ShopState.dataUsable() then
		shopButtonBadge.Text = "🔒"
		shopButtonBadge.Visible = true
	else
		shopButtonBadge.Visible = false
	end
end

local function buildHud()
	local hud = UiUtil.playerGui():WaitForChild("Hud") :: ScreenGui
	hudFrame = Instance.new("Frame")
	hudFrame.Name = "ShopHud"
	hudFrame.BackgroundTransparency = 1
	hudFrame.AnchorPoint = Vector2.new(0, 0.5)
	hudFrame.Position = UDim2.new(0, 12, 0.5, 0)
	-- 高さ 212: ZENII 44 + ショップボタン 72 + 間 10 + 「あそびかた」ボタン 72（TutorialController が getHudFrame に置く）
	hudFrame.Size = UDim2.fromOffset(200, 212)
	hudFrame.Parent = hud
	-- ZENII（ショップボタンの上）
	hudZeniiPanel = UiUtil.panel("Zenii", hudFrame, UDim2.fromOffset(160, 44), UDim2.fromOffset(0, 0))
	hudZeniiPanel.AutomaticSize = Enum.AutomaticSize.X
	local zc = hudZeniiPanel:FindFirstChildOfClass("UICorner")
	if zc then
		zc.CornerRadius = UDim.new(0, 22)
	end
	UiUtil.padding(hudZeniiPanel, 6)
	local f, amount = UiUtil.coinAmount("Amount", hudZeniiPanel, 24, C.Text)
	f.Position = UDim2.fromOffset(4, 0)
	hudZenii = amount
	hudTag = UiUtil.label("Mult", hudZeniiPanel, "", 18, UDim2.fromOffset(0, 32), UDim2.new(1, 6, 0, 0))
	hudTag.AutomaticSize = Enum.AutomaticSize.X
	hudTag.TextColor3 = C.Accent
	hudTag.Visible = false
	-- ショップボタン 72×72
	shopButton = Instance.new("TextButton")
	shopButton.Name = "ShopButton"
	shopButton.Size = UDim2.fromOffset(72, 72)
	shopButton.Position = UDim2.fromOffset(0, 54)
	shopButton.BackgroundColor3 = C.PanelLight
	shopButton.Text = ""
	shopButton.Parent = hudFrame
	UiUtil.corner(shopButton, 16)
	UiUtil.stroke(shopButton, C.Outline, 2, 0.3)
	UiUtil.icon("btn_shop", shopButton, UDim2.fromOffset(40, 40), UDim2.new(0.5, -20, 0, 4))
	local cap = UiUtil.label("Caption", shopButton, "ショップ", 18, UDim2.new(1, 0, 0, 22), UDim2.new(0, 0, 1, -24))
	cap.TextColor3 = C.Ink
	cap.TextStrokeTransparency = 1
	shopButtonBadge = UiUtil.label("Badge", shopButton, "", 18, UDim2.fromOffset(24, 24), UDim2.new(1, -12, 0, -10))
	shopButtonBadge.TextColor3 = C.Ink
	shopButtonBadge.BackgroundColor3 = C.Accent
	shopButtonBadge.BackgroundTransparency = 0
	shopButtonBadge.TextStrokeTransparency = 1
	UiUtil.corner(shopButtonBadge, 12)
	shopButtonBadge.Visible = false
	shopButton.Activated:Connect(function()
		if ShopController.isOpen() then
			ShopController.close()
		else
			ShopController.open()
		end
	end)
end

---------------------------------------------------------------------------
-- 組み立て
---------------------------------------------------------------------------

local function applyLayout(l: UiUtil.LayoutClass)
	layout = l
	local camera = Workspace.CurrentCamera
	local v = if camera then camera.ViewportSize else Vector2.new(1280, 720)
	geo = ShopLayout.geometry(v.X, v.Y)
	if not listFrame then
		return
	end
	local portrait = geo.portrait
	local short = geo.short
	local listTop = ShopLayout.listTop(short)
	panel.Size = UDim2.fromScale(ShopLayout.PanelWidthScale, ShopLayout.panelHeightScale(short))
	-- スマホ横向き: タブをタイトルの行に入れる（「ショップ」の文字は出さない）。一覧が 64 px 上から始まる
	titleLabel.Visible = not short
	if short then
		tabBar.Position = UDim2.fromOffset(0, 0)
		tabBar.Size = UDim2.new(1, -ShopLayout.ShortTabsRightInset, 0, 64)
	else
		tabBar.Position = UDim2.fromOffset(0, 64)
		tabBar.Size = UDim2.new(1, 0, 0, 64)
	end
	listFrame.ScrollBarThickness = ShopLayout.scrollBarThickness(short)
	if portrait then
		-- 縦長: 上に詳細 35%、下に一覧（economy-and-shop.md §5.4）
		detailFrame.AnchorPoint = Vector2.zero
		detailFrame.Position = UDim2.new(0, 0, 0, 132)
		detailFrame.Size = UDim2.new(1, 0, 0.35, -60)
		listFrame.Position = UDim2.new(0, 0, 0.35, 84)
		listFrame.Size = UDim2.new(1, 0, 0.65, -84)
	else
		local listW = ShopLayout.listWidthScale(l)
		listFrame.Position = UDim2.fromOffset(0, listTop)
		listFrame.Size = UDim2.new(listW, 0, 1, -listTop)
		detailFrame.AnchorPoint = Vector2.new(1, 0)
		detailFrame.Position = UDim2.new(1, 0, 0, listTop)
		detailFrame.Size = UDim2.new(if l == "Compact" then 0.38 else 0.36, 0, 1, -listTop)
	end
	-- 「▼ 下にもあります」は一覧の下の端に重ねる
	scrollHint.Position = UDim2.new(listFrame.Position.X.Scale, listFrame.Position.X.Offset, listFrame.Position.Y.Scale + listFrame.Size.Y.Scale, listFrame.Position.Y.Offset + listFrame.Size.Y.Offset - 4)
	scrollHint.Size = UDim2.new(listFrame.Size.X.Scale, listFrame.Size.X.Offset - ShopLayout.ListPadRight, 0, 30)
	render()
end

-- 一覧の下にまだ中身があるときだけ「▼ 下にもあります」を出す（スクロールできると分かるように）
local function updateScrollHint()
	if not scrollHint or not listFrame then
		return
	end
	local canvasH = listFrame.AbsoluteCanvasSize.Y
	local windowH = listFrame.AbsoluteWindowSize.Y
	scrollHint.Visible = ShopLayout.showScrollHint(canvasH, windowH, listFrame.CanvasPosition.Y)
end

local function build()
	gui = UiUtil.screenGui("Shop", 20)
	gui.Enabled = false
	dialogGui = UiUtil.screenGui("ShopDialog", 30)
	dialogGui.Enabled = false
	panel = Instance.new("Frame")
	root = UiUtil.scaledRoot(gui, applyLayout)
	panel.Name = "Panel"
	panel.AnchorPoint = Vector2.new(0.5, 0.5)
	panel.Position = UDim2.fromScale(0.5, 0.5)
	panel.Size = UDim2.fromScale(0.9, 0.86)
	panel.BackgroundColor3 = C.PanelLight
	panel.Parent = root
	UiUtil.corner(panel, 16)
	UiUtil.padding(panel, 12)
	UiUtil.nineSlice(panel, "frame_panel_9slice", 12) -- 枠の画像があるときだけ（無ければ今の角丸）

	local title = UiUtil.inkLabel("Title", panel, "ショップ", 34, UDim2.fromOffset(240, 56))
	title.TextXAlignment = Enum.TextXAlignment.Left
	titleLabel = title
	local zf, za = UiUtil.coinAmount("Zenii", panel, 26)
	zf.AnchorPoint = Vector2.new(1, 0)
	zf.Position = UDim2.new(1, -80, 0, 12)
	headerZenii = za
	local close = Instance.new("TextButton") -- 当たり枠 56×56
	close.Name = "Close"
	close.Text = ""
	close.BackgroundTransparency = 1
	close.Size = UDim2.fromOffset(56, 56)
	close.AnchorPoint = Vector2.new(1, 0)
	close.Position = UDim2.new(1, 0, 0, 0)
	close.Parent = panel
	UiUtil.icon("icon_close", close, UDim2.fromOffset(32, 32), UDim2.fromOffset(12, 12))
	close.Activated:Connect(ShopController.close)

	tabBar = Instance.new("ScrollingFrame")
	tabBar.Name = "Tabs"
	tabBar.BackgroundTransparency = 1
	tabBar.Position = UDim2.fromOffset(0, 64)
	tabBar.Size = UDim2.new(1, 0, 0, 64)
	tabBar.ScrollingDirection = Enum.ScrollingDirection.X
	tabBar.AutomaticCanvasSize = Enum.AutomaticSize.X
	tabBar.CanvasSize = UDim2.new()
	tabBar.ScrollBarThickness = 4
	tabBar.Parent = panel
	local tabList = Instance.new("UIListLayout")
	tabList.FillDirection = Enum.FillDirection.Horizontal
	tabList.Padding = UDim.new(0, 10)
	tabList.SortOrder = Enum.SortOrder.LayoutOrder
	tabList.Parent = tabBar

	listFrame = Instance.new("ScrollingFrame")
	listFrame.Name = "List"
	listFrame.BackgroundTransparency = 1
	listFrame.AutomaticCanvasSize = Enum.AutomaticSize.Y
	listFrame.CanvasSize = UDim2.new()
	listFrame.ScrollingDirection = Enum.ScrollingDirection.Y
	listFrame.ScrollBarThickness = 8
	listFrame.Parent = panel
	local listLayout = Instance.new("UIListLayout")
	listLayout.SortOrder = Enum.SortOrder.LayoutOrder
	listLayout.Padding = UDim.new(0, 8)
	listLayout.Parent = listFrame
	local listPad = Instance.new("UIPadding")
	listPad.PaddingRight = UDim.new(0, ShopLayout.ListPadRight)
	listPad.Parent = listFrame
	listFrame.ScrollBarImageColor3 = C.Ink -- 背景にまぎれないように（スクロールできると分かるように）
	listFrame.ScrollBarImageTransparency = 0.3

	scrollHint = UiUtil.inkLabel("ScrollHint", panel, "▼ 下にもあります", 21, UDim2.new(0.6, 0, 0, 30))
	scrollHint.AnchorPoint = Vector2.new(0, 1)
	scrollHint.BackgroundColor3 = C.PanelLight
	scrollHint.BackgroundTransparency = 0.15
	scrollHint.TextColor3 = C.InkSub
	scrollHint.ZIndex = 5
	scrollHint.Active = false -- 下のカードのタップをじゃましない
	scrollHint.Visible = false
	UiUtil.corner(scrollHint, 8)
	for _, prop in { "CanvasPosition", "AbsoluteCanvasSize", "AbsoluteWindowSize" } do
		listFrame:GetPropertyChangedSignal(prop):Connect(updateScrollHint)
	end
	-- 縦⇔横の向きが変わったとき（Compact のまま。UiUtil の onLayout は Compact/Regular が変わったときしか呼ばない）
	local camera = Workspace.CurrentCamera
	if camera then
		-- 窓をドラッグしている間は作り直さず、0.2秒止まってから1回だけ作り直す
		local relayoutToken = 0
		camera:GetPropertyChangedSignal("ViewportSize"):Connect(function()
			relayoutToken += 1
			local token = relayoutToken
			task.delay(0.2, function()
				if token ~= relayoutToken then
					return
				end
				local v = camera.ViewportSize
				if ShopLayout.needsRelayout(geo, ShopLayout.geometry(v.X, v.Y)) then
					applyLayout(layout)
				end
			end)
		end)
	end

	detailFrame = Instance.new("Frame")
	detailFrame.Name = "Detail"
	detailFrame.AnchorPoint = Vector2.new(1, 0)
	detailFrame.BackgroundColor3 = C.CardBg
	detailFrame.Parent = panel
	UiUtil.corner(detailFrame, 12)
	UiUtil.padding(detailFrame, 12)
	local detailList = Instance.new("UIListLayout")
	detailList.SortOrder = Enum.SortOrder.LayoutOrder
	detailList.Padding = UDim.new(0, 8)
	detailList.Parent = detailFrame

	applyLayout(layout)
end

function ShopController.start()
	build()
	buildHud()
	ShopState.start()
	ShopState.onChanged(function()
		render()
	end)
	task.spawn(function()
		local granted = Shared:WaitForChild("RobuxGranted") :: RemoteEvent
		granted.OnClientEvent:Connect(onRobuxGranted)
	end)
	for _, attr in { "Zenii", "DataStatus", "DoublePassState", "HasDoublePass", "CanBuyBoost", "BoostExpiresAt", "NeonSetState" } do
		player:GetAttributeChangedSignal(attr):Connect(function()
			if attr == "Zenii" or attr == "DataStatus" then
				updateHudZenii()
			end
			updateHudVisibility()
			updateHudTag()
			render()
		end)
	end
	for skinId in GameConfig.Monetization.LimitedSkinPassIds do
		player:GetAttributeChangedSignal(`PassState_{skinId}`):Connect(render)
	end
	Shared:GetAttributeChangedSignal("RoundPhase"):Connect(function()
		updateHudVisibility()
		flushGrantToasts() -- ラウンド中に届いた購入のトースト
		if not ShopLogic.isShopPhase(phase()) then
			ShopController.close() -- Countdown / Playing: 確認ダイアログも閉じる（購入は送らない）
		end
	end)
	MarketplaceService.PromptProductPurchaseFinished:Connect(function(userId, _, purchased)
		if userId == player.UserId then
			onPromptFinished(purchased)
		end
	end)
	MarketplaceService.PromptGamePassPurchaseFinished:Connect(function(who, _, purchased)
		if who == player then
			onPromptFinished(purchased)
		end
	end)
	updateHudZenii()
	updateHudVisibility()
	updateHudTag()
	-- ブーストの残り時間（1秒ごと。ショップを開いている間だけカードを更新）
	task.spawn(function()
		while true do
			task.wait(1)
			updateHudTag()
			if gui.Enabled and #timerLabels > 0 then
				local r = boostRemaining()
				if r <= 0 then
					render() -- 0 になったら「ブーストなし」に戻す
				else
					for _, l in timerLabels do
						l.Text = `残り {UiFormat.duration(r)}`
					end
				end
			end
		end
	end)
end

return ShopController
