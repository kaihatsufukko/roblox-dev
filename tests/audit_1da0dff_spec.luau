--!strict
-- 監査 1da0dff の【低】:
--   (1) 購入のために差額を捨てたら、まとめ保存を待たずに裏ですぐ保存する（前のセッションの差額が次のセッションで払われる道）
--   (2) 札（tagBox）の高さは 3 行（FallbackNameLines）まで

local fs = require("@lune/fs")
local H = require("./harness")
local MonetizationLogic = require("../src/shared/MonetizationLogic")
local ProfileLogic = require("../src/shared/ProfileLogic")
local ShopLayout = require("../src/shared/ShopLayout")

return function()
	local check, eq = H.check, H.eq

	H.section("1da0dff 低1: saveNowAfterSettle")
	do
		local f = MonetizationLogic.saveNowAfterSettle
		check("purchase discard, changed -> save now", f(true, "NotOwned", true) == true)
		check("purchase discard, nothing to discard -> no", f(true, "NotOwned", false) == false)
		check("plain NotOwned discard -> batch (unchanged)", f(false, "NotOwned", true) == false)
		check("Owned pay -> batch (unchanged)", f(false, "Owned", true) == false)
		check("Owned pay after marked discard -> no", f(true, "Owned", true) == false)
		check("Unknown -> no", f(true, "Unknown", false) == false)
	end

	H.section("1da0dff 低1: settlePassBonus の流れで、捨てたときだけすぐ保存")
	do
		-- MonetizationService.settlePassBonus と同じ流れ（saves = すぐ保存を始めた回数）
		local function settle(profile: ProfileLogic.Profile?, state: any, confirming: boolean, marked: boolean)
			local steps, keep = MonetizationLogic.passBonusSteps(profile ~= nil, state, confirming, marked)
			local paid, saveNow = 0, false
			for _, step in steps do
				local g, c = MonetizationLogic.settlePendingPassBonus(profile :: ProfileLogic.Profile, step)
				paid += g
				saveNow = saveNow or MonetizationLogic.saveNowAfterSettle(marked or confirming, step, c)
			end
			return paid, saveNow, keep
		end

		-- 買う前の差額 50 を、確認の開始で捨てる → すぐ保存
		local p = ProfileLogic.new()
		p.pendingPassBonus = 50
		local paid, saveNow = settle(p, "Unknown", true, true)
		check("discard at confirm start -> save now", saveNow and paid == 0 and p.pendingPassBonus == 0)

		-- 捨てる物がなければ保存しない
		paid, saveNow = settle(p, "Unknown", true, true)
		check("nothing pending -> no save", not saveNow)

		-- 確認中に Owned（refresh）になって捨てた分もすぐ保存
		p.pendingPassBonus = 20
		paid, saveNow = settle(p, "Owned", true, false)
		check("confirming Owned discard -> save now", saveNow and paid == 0)

		-- 読み込み中の印: 読み込めたときに捨てて、すぐ保存（そのあとの Owned の支払いも同じ保存に入る）
		local loading: ProfileLogic.Profile? = nil
		local _, s1, keep = settle(loading, "Owned", false, true)
		check("loading -> no save, mark kept", not s1 and keep)
		p.pendingPassBonus = 30
		paid, saveNow = settle(p, "Owned", false, true)
		check("mark consumed on load -> save now, not paid", saveNow and paid == 0 and p.pendingPassBonus == 0)

		-- ふつうの精算は今まで通りまとめ保存
		p.pendingPassBonus = 10
		paid, saveNow = settle(p, "Owned", false, false)
		check("plain Owned pay -> batch", not saveNow and paid == 10)
		p.pendingPassBonus = 10
		paid, saveNow = settle(p, "NotOwned", false, false)
		check("plain NotOwned discard -> batch", not saveNow and p.pendingPassBonus == 0)

		-- MonetizationService が使っている
		local src = fs.readFile("src/server/MonetizationService.luau")
		check(
			"service uses saveNowAfterSettle",
			string.find(src, "MonetizationLogic.saveNowAfterSettle(discardMarked or confirming, step, c)", 1, true) ~= nil
		)
		-- 監査 ce8ddbe 低1: 直接 spawn せず、人ごとの保存待ちの印（requestSaveNow）経由で裏で保存する
		check("service saves in background via gate", string.find(src, "requestSaveNow(player)", 1, true) ~= nil)
		check("saveNow runs in spawned task", string.find(src, "pcall(DataService.saveNow, player)", 1, true) ~= nil)
		check("batch save kept", string.find(src, "DataService.markDirty(player)", 1, true) ~= nil)
	end

	H.section("1da0dff 低2: 札は 3 行まで")
	do
		local maxLines = ShopLayout.FallbackNameLines
		local text = "不足 あと約18ラウンド"
		-- 狭い札: nameBox は 3 行に抑えるが、1文字ずつの見積もりは 4 行以上になる
		local avail = 40 - ShopLayout.TagPadding * 2
		local box = ShopLayout.nameBox(text, avail, 21, 1)
		local wrapLines = ShopLayout.wrapTail(text, avail, box.textSize)
		check("case: nameBox capped at 3", box.lines == maxLines)
		check("case: wrapTail estimates more than 3", wrapLines > maxLines)
		local tag = ShopLayout.tagBox(text, 40, 21, 1)
		eq("tag height capped at 3 lines", tag.height, math.max(ShopLayout.TagBaseHeight, maxLines * ShopLayout.lineHeight(tag.textSize)))
		check("still wrapped", tag.wrapped)

		-- どの幅・倍率でも 3 行を超えない
		local worst = 0
		for _, t in { text, "あいうえおかきくけこさしすせそたちつてと", "ネオンスキンセットを持っています" } do
			for w = 20, 200 do
				for _, sc in { 0.86, 1, 1.25 } do
					local r = ShopLayout.tagBox(t, w, 21, sc)
					local over = r.height - math.max(ShopLayout.TagBaseHeight, maxLines * ShopLayout.lineHeight(r.textSize))
					worst = math.max(worst, over)
				end
			end
		end
		eq("never taller than 3 lines", worst, 0)
	end
end
