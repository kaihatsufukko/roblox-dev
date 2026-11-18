--!strict
-- UI の画像 ID（docs/ui-spec.md §1.5）。キーは assets/ui/ のファイル名（拡張子なし）。純Luau。
-- 35枚とも Roblox にアップロード済みの本物の ID（2026-11-17）。審査中の画像はしばらく表示されないことがある。
-- ID が仮（rbxassetid://0 や空）のときは ImageLabel を出さず、文字の代用表示を出す（UiAssets.isPlaceholder）。
-- assets/ui/ に画像を足したら、ここにも同じ名前で足す（tests/shop_spec.luau が両方そろっているか確かめる）。
-- 画面につないだら Usage に、つなぐ場所が無いなら Unused に理由と一緒に書く（tests/ui_assets_spec.luau が確かめる）。

local PLACEHOLDER = "rbxassetid://0"

local UiAssets = {
	Ids = {
		badge_new = "rbxassetid://113977525528808",
		bar_charge = "rbxassetid://84942090679487",
		btn_emote = "rbxassetid://108285661256045",
		btn_shop = "rbxassetid://138654420231363",
		btn_throw = "rbxassetid://113686525800056",
		frame_card_9slice = "rbxassetid://103921164194256",
		frame_panel_9slice = "rbxassetid://102935185702529",
		icon_combo_burst = "rbxassetid://94976374632209",
		icon_reticle = "rbxassetid://87869458064384",
		item_ball = "rbxassetid://137065376738675",
		item_barrel = "rbxassetid://99140101858047",
		item_beachball = "rbxassetid://70509174273060",
		item_bouncer = "rbxassetid://92646516316532",
		item_crate = "rbxassetid://70997180581837",
		ring_charge_half = "rbxassetid://84201937692418",
		icon_check = "rbxassetid://124309913886072",
		icon_close = "rbxassetid://98265353557383",
		icon_coin = "rbxassetid://138085727482658",
		icon_crown_bronze = "rbxassetid://85707664158031",
		icon_crown_gold = "rbxassetid://130951636693663",
		icon_crown_silver = "rbxassetid://125439709456191",
		icon_gimmick_pad = "rbxassetid://75221740861738",
		icon_gimmick_target = "rbxassetid://101572438056556",
		icon_lock = "rbxassetid://138952634283363",
		icon_ringout = "rbxassetid://125745479422526",
		icon_timer = "rbxassetid://122862653421496",
		tab_emote = "rbxassetid://72109449419185",
		tab_featured = "rbxassetid://81012769238197",
		tab_landing = "rbxassetid://119709766376570",
		tab_other = "rbxassetid://98054921628375",
		tab_skin = "rbxassetid://72448730394025",
		btn_help = "rbxassetid://116705550504404",
		icon_hint = "rbxassetid://92086312721310",
		icon_mouse_left = "rbxassetid://78175353970774",
		icon_touch_hold = "rbxassetid://113412518382722",
	} :: { [string]: string },

	-- ID が仮のときの代用表示（ui-spec.md §1.5 の表）。nil = 代用なし（文字がいつも横に出ている）。
	-- icon_lock は「不足」以外（使えない・失敗）でも使うので鍵の記号にし、「不足」の文字はカード側でいつも出す
	Fallback = {
		icon_coin = "Z",
		btn_shop = "🛒", -- HUD のショップボタン。画像の ID を入れると画像に切り替わる
		icon_lock = "🔒",
		icon_check = "✔",
		icon_close = "×",
		btn_help = "？", -- 遊び方ボタン（docs/tutorial-spec.md §9.3）
		icon_hint = "！", -- Playing 中のヒントの先頭
		-- icon_mouse_left / icon_touch_hold は代用なし（操作の行の文字・投げるボタンの小さい絵がいつも出る）
	} :: { [string]: string },
}

UiAssets.Placeholder = PLACEHOLDER

-- 9スライスの枠（frame_card_9slice / frame_panel_9slice。96×96 の画像の真ん中 32〜64 を伸ばす。ui-spec.md §1.5）
UiAssets.SliceCenter = { x0 = 32, y0 = 32, x1 = 64, y1 = 64 }

-- どの画像をどの画面で使っているか（キー -> src/client/ か src/shared/ のファイル名と場所）。
-- 画像が仮（rbxassetid://0 や空）の間は、どの場所も今までの文字・図形のまま（UiUtil.hasImage で分ける）
UiAssets.Usage = {
	icon_coin = { file = "UiUtil", place = "ZENII の表示すべて（coinAmount）" },
	icon_lock = { file = "ShopController", place = "不足・使えないカード、HUD の ZENII（保存できないとき）" },
	icon_check = { file = "ShopController", place = "装備中・購入済みのカード、トースト" },
	icon_close = { file = "ShopController", place = "ショップ・遊び方の閉じる" },
	icon_crown_gold = { file = "ResultController", place = "結果画面の 1位" },
	icon_crown_silver = { file = "ResultController", place = "結果画面の 2位" },
	icon_crown_bronze = { file = "ResultController", place = "結果画面の 3位" },
	btn_shop = { file = "ShopController", place = "HUD のショップボタン" },
	btn_help = { file = "TutorialController", place = "HUD の「あそびかた」ボタン" },
	icon_hint = { file = "TutorialHintController", place = "プレイ中のヒントの先頭" },
	icon_mouse_left = { file = "TutorialText", place = "遊び方カードの操作の行（PC）" },
	icon_touch_hold = { file = "TutorialText", place = "遊び方カードの操作の行（スマホ）" },
	tab_skin = { file = "ShopController", place = "ショップの「スキン」タブ" },
	tab_landing = { file = "ShopController", place = "ショップの「着地エフェクト」タブ" },
	tab_emote = { file = "ShopController", place = "ショップの「エモート」タブ" },
	tab_other = { file = "ShopController", place = "ショップの「称号」タブ" },
	item_ball = { file = "ShopController", place = "スキンタブの小見出し・カードの絵、遊び方カード1・4" },
	item_bouncer = { file = "ShopController", place = "スキンタブの小見出し・カードの絵、遊び方カード4" },
	item_beachball = { file = "ShopController", place = "スキンタブの小見出し・カードの絵、遊び方カード4" },
	item_barrel = { file = "ShopController", place = "スキンタブの小見出し・カードの絵、遊び方カード4" },
	item_crate = { file = "ShopController", place = "スキンタブの小見出し・カードの絵、遊び方カード1・4" },
	icon_timer = { file = "ShopController", place = "30分ブーストの「残り」（カードと詳細）" },
	frame_card_9slice = { file = "ShopController", place = "ショップの商品カードの枠" },
	frame_panel_9slice = { file = "ShopController", place = "ショップ・結果画面のパネルの枠" },
	icon_reticle = { file = "HudController", place = "照準（スマホ・ゲームパッド）" },
	bar_charge = { file = "HudController", place = "PC のチャージゲージ" },
	icon_combo_burst = { file = "HudController", place = "コンボ表示の背景" },
	icon_ringout = { file = "HudController", place = "通知フィードの「場外!」、遊び方カード3" },
	icon_gimmick_pad = { file = "HudController", place = "通知フィードの「ボヨン!」、遊び方カード3" },
	icon_gimmick_target = { file = "HudController", place = "通知フィードの「まと!」" },
	btn_throw = { file = "MobileControls", place = "スマホの投げるボタン、遊び方カードの投げるボタンの絵" },
	ring_charge_half = { file = "MobileControls", place = "スマホの投げるボタンのチャージリング（2枚使い）" },
} :: { [string]: { file: string, place: string } }

-- つなぐ場所がまだ無い画像（キー -> 理由）。場所ができたら Usage に移す
UiAssets.Unused = {
	tab_featured = "「おすすめ」タブが無い（ui-spec.md §2.2 のタブは スキン・着地エフェクト・エモート・称号・Robux商品 の5つ。Robux商品タブは画像を使わず Robux 記号）",
	badge_new = "どの商品が新着かを持つデータ（カタログの印や、最後に見た版の保存）がまだ無い",
	btn_emote = "エモートの機能（ボタン・ホイール・PlayEmote）がまだ無い（release-checklist.md I4）",
} :: { [string]: string }

-- 投げる物の id（ThrowConfig.Items のキー "BeachBall" など）-> 画像の名前（"item_beachball"）
function UiAssets.itemIcon(itemId: string): string
	return "item_" .. string.lower(itemId)
end

function UiAssets.isPlaceholder(id: string?): boolean
	return id == nil or id == PLACEHOLDER or id == ""
end

-- 名前から ID（無い名前は仮 ID）
function UiAssets.get(name: string): string
	return UiAssets.Ids[name] or PLACEHOLDER
end

return UiAssets
