--!strict
-- UI の画像 ID（docs/ui-spec.md §1.5）。キーは assets/ui/ のファイル名（拡張子なし）。純Luau。
-- 今は全部仮（rbxassetid://0）。Roblox にアップロードしたら本物の ID に差し替える。
-- 仮の間は ImageLabel を出さず、文字の代用表示を出す（UiAssets.isPlaceholder）。
-- assets/ui/ に画像を足したら、ここにも同じ名前で足す（tests/ui_spec.luau が両方そろっているか確かめる）。

local PLACEHOLDER = "rbxassetid://0"

local UiAssets = {
	Ids = {
		badge_new = PLACEHOLDER,
		bar_charge = PLACEHOLDER,
		btn_emote = PLACEHOLDER,
		btn_shop = PLACEHOLDER,
		btn_throw = PLACEHOLDER,
		frame_card_9slice = PLACEHOLDER,
		frame_panel_9slice = PLACEHOLDER,
		icon_combo_burst = PLACEHOLDER,
		icon_reticle = PLACEHOLDER,
		item_ball = PLACEHOLDER,
		item_barrel = PLACEHOLDER,
		item_beachball = PLACEHOLDER,
		item_bouncer = PLACEHOLDER,
		item_crate = PLACEHOLDER,
		ring_charge_half = PLACEHOLDER,
		icon_check = PLACEHOLDER,
		icon_close = PLACEHOLDER,
		icon_coin = PLACEHOLDER,
		icon_crown_bronze = PLACEHOLDER,
		icon_crown_gold = PLACEHOLDER,
		icon_crown_silver = PLACEHOLDER,
		icon_gimmick_pad = PLACEHOLDER,
		icon_gimmick_target = PLACEHOLDER,
		icon_lock = PLACEHOLDER,
		icon_ringout = PLACEHOLDER,
		icon_timer = PLACEHOLDER,
		tab_emote = PLACEHOLDER,
		tab_featured = PLACEHOLDER,
		tab_landing = PLACEHOLDER,
		tab_other = PLACEHOLDER,
		tab_skin = PLACEHOLDER,
		btn_help = PLACEHOLDER,
		icon_hint = PLACEHOLDER,
		icon_mouse_left = PLACEHOLDER,
		icon_touch_hold = PLACEHOLDER,
	} :: { [string]: string },

	-- 仮の間の代用表示（ui-spec.md §1.5 の表）。nil = 代用なし（文字がいつも横に出ている）。
	-- icon_lock は「不足」以外（使えない・失敗）でも使うので鍵の記号にし、「不足」の文字はカード側でいつも出す
	Fallback = {
		icon_coin = "Z",
		icon_lock = "🔒",
		icon_check = "✔",
		icon_close = "×",
		btn_help = "？", -- 遊び方ボタン（docs/tutorial-spec.md §9.3）
		icon_hint = "！", -- Playing 中のヒントの先頭
		-- icon_mouse_left / icon_touch_hold は代用なし（操作の行の文字・投げるボタンの小さい絵がいつも出る）
	} :: { [string]: string },
}

UiAssets.Placeholder = PLACEHOLDER

function UiAssets.isPlaceholder(id: string?): boolean
	return id == nil or id == PLACEHOLDER or id == ""
end

-- 名前から ID（無い名前は仮 ID）
function UiAssets.get(name: string): string
	return UiAssets.Ids[name] or PLACEHOLDER
end

return UiAssets
