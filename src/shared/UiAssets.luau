--!strict
-- UI の画像 ID（docs/ui-spec.md §1.5）。キーは assets/ui/ のファイル名（拡張子なし）。純Luau。
-- 35枚とも Roblox にアップロード済みの本物の ID（2026-11-17）。審査中の画像はしばらく表示されないことがある。
-- ID が仮（rbxassetid://0 や空）のときは ImageLabel を出さず、文字の代用表示を出す（UiAssets.isPlaceholder）。
-- assets/ui/ に画像を足したら、ここにも同じ名前で足す（tests/shop_spec.luau が両方そろっているか確かめる）。
-- 画面につないだら Usage に、つなぐ場所が無いなら Unused に理由と一緒に書く（tests/ui_assets_spec.luau が確かめる）。

local PLACEHOLDER = "rbxassetid://0"

local UiAssets = {
	Ids = {
		badge_new = "rbxassetid://91344043959320",
		bar_charge = "rbxassetid://103113924478731",
		btn_emote = "rbxassetid://116006503601312",
		btn_shop = "rbxassetid://92127503714855",
		btn_throw = "rbxassetid://118868310294685",
		frame_card_9slice = "rbxassetid://83615127780977",
		frame_panel_9slice = "rbxassetid://125493054302308",
		icon_combo_burst = "rbxassetid://80591830841139",
		icon_reticle = "rbxassetid://87749668947041",
		item_ball = "rbxassetid://94881633248468",
		item_barrel = "rbxassetid://82298874889136",
		item_beachball = "rbxassetid://138124504837191",
		item_bouncer = "rbxassetid://92883937040771",
		item_crate = "rbxassetid://79640743609234",
		ring_charge_half = "rbxassetid://140437295670890",
		icon_check = "rbxassetid://104850394949699",
		icon_close = "rbxassetid://85932204388693",
		icon_coin = "rbxassetid://103411160308482",
		icon_crown_bronze = "rbxassetid://129498456799516",
		icon_crown_gold = "rbxassetid://121728908846976",
		icon_crown_silver = "rbxassetid://100455951829308",
		icon_gimmick_pad = "rbxassetid://126799117472979",
		icon_gimmick_target = "rbxassetid://117898845856490",
		icon_lock = "rbxassetid://139980863544113",
		icon_ringout = "rbxassetid://77843474922339",
		icon_timer = "rbxassetid://125039618331867",
		tab_emote = "rbxassetid://89734142143033",
		tab_featured = "rbxassetid://131484339903145",
		tab_landing = "rbxassetid://85292295495779",
		tab_other = "rbxassetid://120941763907324",
		tab_skin = "rbxassetid://76430931132569",
		btn_help = "rbxassetid://106136783457532",
		icon_hint = "rbxassetid://114488547469372",
		icon_mouse_left = "rbxassetid://85137606884519",
		icon_touch_hold = "rbxassetid://78896919900618",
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
