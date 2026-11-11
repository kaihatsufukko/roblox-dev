--!strict
-- 遊び方表示の文言（docs/tutorial-spec.md §4・§5.2・§7.2）。純Luau（Lune で数字と言葉を確かめる）。
-- 数字は文言に直接書かず Config から作る（値を変えたらカードも変わる）。
-- 「強くなる」「有利」「勝てる」「保留」「あとで受け取れます」は使わない（tests/tutorial_spec の T25・T27）。

local GameConfig = require("./GameConfig")
local ThrowConfig = require("./ThrowConfig")

local TutorialText = {}

-- 操作の行の先頭の絵:
--   "icon_mouse_left" / "icon_touch_hold" = UiAssets の画像 / "touch_button" = 投げるボタンの小さい絵（UI で描く）/
--   "key:ButtonR2" など = UserInputService:GetImageForKeyCode（空なら keyText の文字）
export type ControlLine = { icon: string?, keyText: string?, text: string }
export type Card = {
	index: number,
	title: string,
	body: { string }, -- 2行まで
	tiers: string?, -- カード3: 段階の言葉（小さく）
	small: string?, -- 小さい1行
	control: ControlLine?, -- 端末で変わる操作の行
	controlSub: string?, -- 操作の行の2行目（小さく）
	rows: { ItemRow }?, -- カード4の表
	footer: string?,
	pictures: { string }, -- 絵（UiAssets の名前 / "item:<id>" / "gauge" / "ring"）
}
export type ItemRow = { itemId: string, name: string, line: string, uses: string }

TutorialText.PartTitle = { A = "あそびかた", B = "もっと知ろう" } :: { [string]: string }

TutorialText.Buttons = {
	Next = "つぎへ ▶",
	Back = "もどる",
	Ok = "OK",
	Skip = "スキップ",
	Shop = "ショップを見る",
	HelpCaption = "あそびかた",
	MenuTitle = "あそびかた",
	MenuPartA = "▶ あそびかた（1〜3）",
	MenuPartB = "▶ もっと知ろう（4〜5）",
	MenuHints = "ヒントを出す",
	On = "オン",
	Off = "オフ",
	Close = "とじる",
}

TutorialText.Toasts = {
	DoneA = "じゅんびOK！ ラウンドが 始まるまで 投げて れんしゅうしよう",
	DoneAWaiting = "ひとりでも 投げて れんしゅうできるよ",
	Skip = "遊び方は ？ボタンで いつでも 見られるよ",
	DataFailed = "はじめての人は ？ボタンで 遊び方を 見られます",
}

-- 物ごとのひとこと（人数は maxVictims から足す）
TutorialText.ItemLines = {
	Ball = "速くて 遠くまで とぶ",
	Bouncer = "よく はねて",
	BeachBall = "大きくて 当てやすい",
	Barrel = "ころがって",
	Crate = "いちばん ふっとぶ",
} :: { [string]: string }

-- 1.5 -> "1.5"、2 -> "2"
local function num(n: number): string
	if n == math.floor(n) then
		return tostring(math.floor(n))
	end
	return string.format("%g", n)
end

local function signed(n: number): string
	return if n >= 0 then "+" .. num(n) else num(n)
end

-- 物のひとこと（「よく はねて 2人に 当たる」）
function TutorialText.itemLine(itemId: string): string
	local base = TutorialText.ItemLines[itemId] or ""
	local rule = GameConfig.ItemRules[itemId]
	if rule and rule.maxVictims >= 2 then
		return `{base} {rule.maxVictims}人に 当たる`
	end
	return base
end

-- 拾ったときの回数（nil = いつでも）
function TutorialText.usesText(itemId: string): string
	local rule = GameConfig.ItemRules[itemId]
	local uses = rule and rule.usesPerPickup
	if uses == nil then
		return "いつでも"
	end
	return `{uses}回`
end

function TutorialText.itemName(itemId: string): string
	local def = ThrowConfig.Items[itemId]
	return if def then def.displayName else itemId
end

-- 距離の段階の言葉（小さい順）: 「ナイス! → グッド! → グレート! → ホームラン!」
function TutorialText.tierLine(): string
	local tiers = table.clone(GameConfig.Score.DistanceTiers)
	table.sort(tiers, function(a, b)
		return a.min < b.min
	end)
	local labels = {}
	for _, t in tiers do
		table.insert(labels, t.label)
	end
	return table.concat(labels, " → ")
end

-- 操作の行（§5.2）
local CONTROLS = {
	[1] = {
		Pc = { icon = "icon_mouse_left", text = "左クリックで 投げる" },
		Touch = { icon = "touch_button", text = "右下の「投げる」を タップ" },
		Gamepad = { icon = "key:ButtonR2", keyText = "R2", text = "R2 で 投げる" },
	},
	[2] = {
		Pc = { icon = "icon_mouse_left", text = "左クリックを 長押し → はなす" },
		Touch = { icon = "icon_touch_hold", text = "「投げる」を 長押し → はなす" },
		Gamepad = { icon = "key:ButtonR2", keyText = "R2", text = "R2 を 長押し → はなす" },
	},
} :: { [number]: { [string]: ControlLine } }

local CONTROL_SUB = {
	[1] = {
		Pc = "WASD で 動く・Space で ジャンプ",
		Touch = "左下の スティックで 動く",
		Gamepad = "左スティックで 動く・A で ジャンプ",
	},
	[2] = {
		Pc = "マウスの 先に とぶよ",
		Touch = "画面の ＋ に とぶよ（右半分を ドラッグで むきを かえる）",
		Gamepad = "画面の ＋ に とぶよ（右スティックで むきを かえる）",
	},
} :: { [number]: { [string]: string } }

TutorialText.CardCount = 5

-- カード n（1〜5）の中身。inputKind = "Pc" / "Touch" / "Gamepad"
function TutorialText.card(n: number, inputKind: string): Card
	local kind = if inputKind == "Touch" or inputKind == "Gamepad" then inputKind else "Pc"
	local score = GameConfig.Score
	if n == 1 then
		return {
			index = 1,
			title = "ひろって なげよう",
			body = { "ボールは いつでも 投げられるよ。", "光る円の 上の物に 近づくと 拾えるよ。" },
			control = CONTROLS[1][kind],
			controlSub = CONTROL_SUB[1][kind],
			pictures = { "item:Ball", "item:Crate", "ring" },
		}
	elseif n == 2 then
		return {
			index = 2,
			title = "ながおしで パワーをためる",
			body = {
				"長く おすほど 遠くまで 強く とぶよ。",
				`{num(ThrowConfig.MaxChargeTime)}秒で まんタン。すぐ はなすと 弱いよ。`,
			},
			control = CONTROLS[2][kind],
			controlSub = CONTROL_SUB[2][kind],
			pictures = { "gauge" },
		}
	elseif n == 3 then
		return {
			index = 3,
			title = "ふっとばして 場外へ",
			body = {
				"当てると 相手が ふっとぶ。遠いほど 点が 高いよ。",
				`場外に 落とすと {signed(score.RingOut)}点！ 自分で 落ちると {signed(score.SelfFall)}点。`,
			},
			tiers = TutorialText.tierLine(),
			small = "ボヨンパッドで はねさせても 点が入るよ",
			pictures = { "icon_ringout", "icon_gimmick_pad" },
		}
	elseif n == 4 then
		local rows: { ItemRow } = {}
		for _, id in ThrowConfig.ItemOrder do
			table.insert(rows, {
				itemId = id,
				name = TutorialText.itemName(id),
				line = TutorialText.itemLine(id),
				uses = TutorialText.usesText(id),
			})
		end
		return {
			index = 4,
			title = "物に よって ちがう",
			body = { "拾った物は 何回か 投げられるよ（物で ちがう）" },
			rows = rows,
			footer = "べつの物を 拾うと 入れかわるよ",
			pictures = {},
		}
	end
	return {
		index = 5,
		title = "ZENII で 見た目を かえよう",
		body = { "ラウンドが 終わると ZENII が もらえるよ。", "ショップで スキンや エフェクトが 買えるよ。" },
		small = "見た目だけ かわるよ。強さは おなじだよ。",
		pictures = { "icon_coin", "btn_shop" },
	}
end

-- ヒントの文言（§7.2）。arg は H5 の物の id
function TutorialText.hint(id: string, inputKind: string, arg: any?): string
	if id == "H1" then
		if inputKind == "Touch" then
			return "右下の 投げるを タップ！"
		elseif inputKind == "Gamepad" then
			return "R2 で 投げよう！"
		end
		return "左クリックで 投げよう！"
	elseif id == "H2" then
		return "長く おすと 遠くまで 強く とぶよ"
	elseif id == "H3" then
		return `場外！ ふちから はなれよう。{num(GameConfig.Hit.RespawnDelay)}秒で もどるよ`
	elseif id == "H4" then
		return `自分で 落ちると {signed(GameConfig.Score.SelfFall)}点。ふちに 気をつけて`
	elseif id == "H5" then
		local itemId = if type(arg) == "string" then arg else ""
		return `{TutorialText.itemName(itemId)}: {TutorialText.itemLine(itemId)}（{TutorialText.usesText(itemId)}）`
	elseif id == "H6" then
		return "光る 円の 上の物に 近づくと 拾えるよ"
	elseif id == "H7" then
		return `ナイス場外！ {signed(GameConfig.Score.RingOut)}点`
	end
	return ""
end

TutorialText.HintIds = { "H1", "H2", "H3", "H4", "H5", "H6", "H7" } :: { string }

return TutorialText
