--!strict
-- UI の文字の組み立て（docs/ui-spec.md §1.4・§2.6.2・§2.9・§3.4）。純Luau（Lune でテストする）。

local ShopCatalog = require("./ShopCatalog")

local UiFormat = {}

-- 3桁ごとのカンマ区切り。1175 -> "1,175"、-1200 -> "-1,200"（小数は切り捨て）
function UiFormat.number(n: number): string
	if n ~= n or n == math.huge or n == -math.huge then
		return "0"
	end
	local s = tostring(math.floor(math.abs(n)))
	local parts = {}
	while #s > 3 do
		table.insert(parts, 1, string.sub(s, -3))
		s = string.sub(s, 1, -4)
	end
	table.insert(parts, 1, s)
	return (if n <= -1 then "-" else "") .. table.concat(parts, ",")
end

-- 残り時間。1時間未満は M:SS、1時間以上は H:MM:SS（切り上げ）
function UiFormat.duration(seconds: number): string
	local s = if seconds == seconds then math.max(0, math.ceil(seconds)) else 0
	if s >= 3600 then
		return string.format("%d:%02d:%02d", s // 3600, (s % 3600) // 60, s % 60)
	end
	return string.format("%d:%02d", s // 60, s % 60)
end

-- Robux の値段（フォントの Robux 記号 U+E002）
function UiFormat.robux(price: number): string
	return utf8.char(0xE002) .. " " .. UiFormat.number(price)
end

-- サーバーの返り値の code -> トーストの文言（ui-spec.md §2.9）。ok は呼ぶ側で作る
local CODE_TEXT: { [string]: string } = {
	already_owned = "もう持っています",
	not_owned = "まだ持っていません",
	not_equippable = "これは装備するものではありません",
	not_found = "この商品は今は買えません",
	not_for_sale = "準備中です",
	has_double_pass = "2倍パスで適用中なので、ブーストは必要ありません",
	checking = "2倍パスの所持を確認中です。少し待ってからもう一度ためしてください",
	phase = "ラウンド中はショップを使えません",
	data_loading = "データを読み込み中です。少し待ってからもう一度ためしてください",
	data_failed = "データを読み込めなかったため、ショップは使えません",
	busy = "前の処理が終わるまで待ってください",
	rate_limited = "少し待ってからもう一度ためしてください",
	bad_request = "この商品は今は買えません",
}
UiFormat.NetworkError = "通信に失敗しました。もう一度ためしてください"
UiFormat.RobuxSlow = "購入の反映に時間がかかっています。しばらくしても反映されないときは、入り直してください"
-- Game Pass（ネオンスキンセットなど）の反映が来ない（purchase-grant-spec.md §7）
UiFormat.RobuxSlowPass = "購入の確認に時間がかかっています。しばらく待つか、入り直してください"
-- Game Pass の物を装備しようとして "checking"（purchase-grant-spec.md §7）
UiFormat.EquipChecking = "購入済みか確認中です。少し待ってからもう一度ためしてください"

-- RobuxGranted（{ kind, key, zenii?, boostExpiresAt? }）のトーストの文言（purchase-grant-spec.md §7）。
-- now = サーバー時刻（ブーストの残り）。知らないものは nil（出さない）
function UiFormat.robuxGrantedText(info: { [string]: any }, now: number): string?
	local kind = info.kind
	if kind == "pack" then
		local product = ShopCatalog.getRobux(info.key)
		local name = if product then product.displayName else "ZENIIパック"
		return `{name} を受け取りました！ +{UiFormat.number(tonumber(info.zenii) or 0)} ZENII`
	elseif kind == "boost" then
		local remaining = (tonumber(info.boostExpiresAt) or now) - now
		return `30分ZENIIブーストを受け取りました！（残り {UiFormat.duration(remaining)}）`
	elseif kind == "pass" then
		if info.key == "neon_set" then
			return "ネオンスキンセットを購入しました！スキンタブで装備できます"
		end
		local product = ShopCatalog.getRobux(info.key)
		if product then
			return `{product.displayName} を購入しました！`
		end
	end
	return nil
end

-- insufficient のときだけ shortfall（不足分）を使う
function UiFormat.codeText(code: any, shortfall: number?): string
	if code == "insufficient" then
		return `ZENII が足りません（あと {UiFormat.number(shortfall or 0)} ZENII）`
	end
	return CODE_TEXT[code] or UiFormat.NetworkError
end

-- 結果画面の倍率の札（ui-spec.md §3.4。倍率の値から名前を決める）
function UiFormat.multiplierLabel(multiplier: number): string?
	if multiplier >= 2 then
		return "2倍パス ×2"
	elseif multiplier > 1 then
		return `30分ブースト ×{multiplier}`
	end
	return nil
end

-- 2倍パスを確認できなかったラウンドのお知らせ（結果画面）。ブースト中（倍率 > 1）でも出す（監査・低）。
-- ブーストの倍率はかかっているので「倍率なし」とは書かない
function UiFormat.passUnknownText(multiplier: number): string
	if multiplier > 1 then
		return "（2倍パスを確認できなかったため、今回はブーストの倍率で計算しました）"
	end
	return "（2倍パスを確認できなかったため今回は倍率なし）"
end

-- 倍率で端数が出たか（base × 係数 × 倍率 が整数でない）
function UiFormat.hasFraction(base: number, factor: number, multiplier: number): boolean
	local v = base * factor * multiplier
	return math.abs(v - math.floor(v)) > 1e-9
end

return UiFormat
