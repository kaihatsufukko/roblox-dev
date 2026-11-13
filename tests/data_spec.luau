--!strict
-- DataLogic / MonetizationLogic（§10.3、economy-and-shop.md §3.4）

local GameConfig = require("../src/shared/GameConfig")
local DataLogic = require("../src/shared/DataLogic")
local H = require("./harness")
local MonetizationLogic = require("../src/shared/MonetizationLogic")
local ProfileLogic = require("../src/shared/ProfileLogic")
local RankLogic = require("../src/shared/RankLogic")
local RewardLogic = require("../src/shared/RewardLogic")
local TutorialLogic = require("../src/shared/TutorialLogic")

local JOB = "job-A"
local OTHER = "job-B"
local NOW = 1_800_000_000
local TIMEOUT = GameConfig.Data.SessionLockTimeout

-- DataStore に保存されるのは JSON。往復させて「保存できる形」かを確かめる
local function roundTrip(v: any): any
	local serde = require("@lune/serde")
	return serde.decode("json", serde.encode("json", v))
end

return function()
	local check, eq = H.check, H.eq

	H.section("DataLogic.validateProfile")
	do
		check("new profile valid", (DataLogic.validateProfile(ProfileLogic.new())))
		check("empty table valid (all defaults)", (DataLogic.validateProfile({})))
		check("v1 profile (no boost) valid", (DataLogic.validateProfile({ version = 1, zenii = 50 })))
		local function reason(raw: any): string?
			local _, why = DataLogic.validateProfile(raw)
			return why
		end
		eq("not table", reason("x"), "not_table")
		eq("nil", reason(nil), "not_table")
		eq("too new", reason({ version = ProfileLogic.Version + 1 }), "too_new")
		eq("version 0", reason({ version = 0 }), "version")
		eq("zenii string", reason({ zenii = "100" }), "zenii")
		eq("zenii negative", reason({ zenii = -1 }), "zenii")
		eq("zenii NaN", reason({ zenii = 0 / 0 }), "zenii")
		eq("zenii inf", reason({ zenii = math.huge }), "zenii")
		eq("zenii fraction", reason({ zenii = 1.5 }), "zenii")
		eq("roundsPlayed bad", reason({ roundsPlayed = -3 }), "roundsPlayed")
		eq("boost bad", reason({ boostExpiresAt = "soon" }), "boostExpiresAt")
		eq("firstWinDay -2", reason({ lastFirstWinDay = -2 }), "lastFirstWinDay")
		check("firstWinDay -1 ok", reason({ lastFirstWinDay = -1 }) == nil)
		eq("recent not array", reason({ recentRewards = 5 }), "recentRewards")
		eq("recent negative", reason({ recentRewards = { 1, -2 } }), "recentRewards")
		eq("recent map", reason({ recentRewards = { a = 1 } }), "recentRewards")
	end

	H.section("DataLogic.mergeDefaults（移行・既定値）")
	do
		local raw = { version = 1, zenii = 120, roundsPlayed = 7, lastFirstWinDay = 3, recentRewards = { 10, 20 }, junk = true }
		local p = DataLogic.mergeDefaults(raw)
		check("keeps values", p.zenii == 120 and p.roundsPlayed == 7 and p.lastFirstWinDay == 3)
		check("v1 -> boost default 0", p.boostExpiresAt == 0)
		eq("version upgraded", p.version, ProfileLogic.Version)
		check("recent copied", #p.recentRewards == 2 and p.recentRewards[2] == 20)
		check("recent not shared", p.recentRewards ~= raw.recentRewards)
		check("unknown key dropped", (p :: any).junk == nil)
		local long = {}
		for i = 1, ProfileLogic.RecentRewardsMax + 5 do
			long[i] = i
		end
		local q = DataLogic.mergeDefaults({ recentRewards = long })
		check("recent truncated to newest", #q.recentRewards == ProfileLogic.RecentRewardsMax and q.recentRewards[1] == 6)
		local e = DataLogic.mergeDefaults({})
		local n = ProfileLogic.new()
		check("empty -> new profile", e.zenii == n.zenii and e.lastFirstWinDay == n.lastFirstWinDay and e.boostExpiresAt == 0)
		local copy = DataLogic.copyProfile(p)
		copy.zenii = 0
		table.insert(copy.recentRewards, 99)
		check("copyProfile is deep for recent", p.zenii == 120 and #p.recentRewards == 2)
	end

	H.section("DataLogic.decideLoad")
	do
		local fresh = DataLogic.decideLoad(nil, JOB, NOW)
		local rec = fresh.record :: DataLogic.Record
		check("new player ok", fresh.ok and fresh.isNew == true)
		check("new player locked by me", rec.session ~= nil and (rec.session :: any).jobId == JOB and (rec.session :: any).lockedAt == NOW)
		eq("new player saveCount", rec.saveCount, 1)
		check("record JSON-safe", roundTrip(rec).profile.zenii == 0)

		local stored = { profile = { version = 1, zenii = 300 }, saveCount = 4 }
		local r = DataLogic.decideLoad(stored, JOB, NOW)
		check("existing ok", r.ok and r.isNew == false)
		local rr = r.record :: DataLogic.Record
		check("existing migrated", rr.profile.zenii == 300 and rr.profile.boostExpiresAt == 0 and rr.profile.version == ProfileLogic.Version)
		eq("saveCount +1", rr.saveCount, 5)
		eq("missing saveCount -> 1", (DataLogic.decideLoad({ profile = {} }, JOB, NOW).record :: any).saveCount, 1)

		local locked = { profile = {}, saveCount = 2, session = { jobId = OTHER, lockedAt = NOW - 10 } }
		local l = DataLogic.decideLoad(locked, JOB, NOW)
		check("locked by other", not l.ok and l.reason == "locked" and l.record == nil)
		local stale = { profile = {}, saveCount = 2, session = { jobId = OTHER, lockedAt = NOW - TIMEOUT } }
		check("stale lock taken over", DataLogic.decideLoad(stale, JOB, NOW).ok)
		local mine = { profile = {}, saveCount = 2, session = { jobId = JOB, lockedAt = NOW - 1 } }
		check("own lock ok (same server rejoin)", DataLogic.decideLoad(mine, JOB, NOW).ok)
		local brokenLock = { profile = {}, saveCount = 2, session = { jobId = OTHER, lockedAt = "x" } }
		check("broken lock ignored", DataLogic.decideLoad(brokenLock, JOB, NOW).ok)

		eq("corrupt record", DataLogic.decideLoad("garbage", JOB, NOW).reason, "corrupt")
		eq("corrupt profile", DataLogic.decideLoad({ profile = { zenii = "lots" } }, JOB, NOW).reason, "corrupt")
		eq("missing profile", DataLogic.decideLoad({ saveCount = 1 }, JOB, NOW).reason, "corrupt")
		eq("bad saveCount", DataLogic.decideLoad({ profile = {}, saveCount = -1 }, JOB, NOW).reason, "corrupt")
		eq("too new", DataLogic.decideLoad({ profile = { version = 99 } }, JOB, NOW).reason, "too_new")
		check("load does not mutate input", stored.profile.version == 1 and stored.saveCount == 4)
	end

	H.section("DataLogic.decideSave（セッションロック・バージョン）")
	do
		local prof = ProfileLogic.new()
		prof.zenii = 77
		local current = { profile = ProfileLogic.new(), session = { jobId = JOB, lockedAt = NOW - 100 }, saveCount = 5 }
		local s = DataLogic.decideSave(current, JOB, 5, prof, NOW, false)
		local rec = s.record :: DataLogic.Record
		check("save ok", s.ok and rec.profile.zenii == 77)
		eq("save saveCount +1", rec.saveCount, 6)
		check("save keeps lock, refreshes time", rec.session ~= nil and (rec.session :: any).lockedAt == NOW)
		check("save copies profile", rec.profile ~= prof)
		local rel = DataLogic.decideSave(current, JOB, 5, prof, NOW, true)
		check("release clears lock", rel.ok and (rel.record :: any).session == nil)
		check("saved record JSON-safe", roundTrip(rec).profile.zenii == 77)

		eq("lock stolen", DataLogic.decideSave({ profile = {}, session = { jobId = OTHER, lockedAt = NOW }, saveCount = 6 }, JOB, 5, prof, NOW, false).reason, "lock_lost")
		eq("lock released by someone", DataLogic.decideSave({ profile = {}, saveCount = 6 }, JOB, 5, prof, NOW, false).reason, "lock_lost")
		eq("stale (someone wrote)", DataLogic.decideSave(current, JOB, 4, prof, NOW, false).reason, "stale")
		eq("missing record", DataLogic.decideSave(nil, JOB, 5, prof, NOW, false).reason, "missing")

		-- 同じサーバーで退出→すぐ再参加: 新しい読み込みが saveCount を進めるので、古い退出保存は書かない
		local afterRejoin = DataLogic.decideLoad(current, JOB, NOW).record :: DataLogic.Record
		eq("old leave-save after rejoin is stale", DataLogic.decideSave(afterRejoin, JOB, 5, prof, NOW, true).reason, "stale")
	end

	H.section("DataLogic retry / canSave")
	do
		eq("delay 1", DataLogic.retryDelay(1, 1, 8), 1)
		eq("delay 2", DataLogic.retryDelay(2, 1, 8), 2)
		eq("delay 3", DataLogic.retryDelay(3, 1, 8), 4)
		eq("delay 4", DataLogic.retryDelay(4, 1, 8), 8)
		eq("delay capped", DataLogic.retryDelay(10, 1, 8), 8)
		eq("delay bad attempt", DataLogic.retryDelay(0 / 0, 1, 8), 1)
		check("delays non-decreasing (config)", DataLogic.retryDelay(2) >= DataLogic.retryDelay(1))
		check("MaxAttempts 3..5", GameConfig.Data.MaxAttempts >= 3 and GameConfig.Data.MaxAttempts <= 5)
		check("autosave 120s", GameConfig.Data.AutoSaveInterval == 120)
		check("lock timeout > autosave", GameConfig.Data.SessionLockTimeout > GameConfig.Data.AutoSaveInterval)

		check("retry error", DataLogic.shouldRetry("error", 1, 5))
		check("retry locked", DataLogic.shouldRetry("locked", 4, 5))
		check("no retry at limit", not DataLogic.shouldRetry("error", 5, 5))
		check("no retry corrupt", not DataLogic.shouldRetry("corrupt", 1, 5))
		check("no retry too_new", not DataLogic.shouldRetry("too_new", 1, 5))
		check("no retry lock_lost", not DataLogic.shouldRetry("lock_lost", 1, 5))
		check("no retry stale", not DataLogic.shouldRetry("stale", 1, 5))

		check("save only when Loaded", DataLogic.canSave("Loaded"))
		for _, st in { "Loading", "WaitingLock", "MemoryOnly", "Failed", "Lost", "Released" } do
			check(`no save when {st}`, not DataLogic.canSave(st :: DataLogic.Status))
		end
		check("use profile Loaded", DataLogic.canUseProfile("Loaded"))
		check("use profile MemoryOnly (Studio)", DataLogic.canUseProfile("MemoryOnly"))
		check("no rewards when Failed", not DataLogic.canUseProfile("Failed"))
		check("no rewards when Loading", not DataLogic.canUseProfile("Loading"))
		check("no rewards when WaitingLock", not DataLogic.canUseProfile("WaitingLock"))
		check("no rewards when Lost", not DataLogic.canUseProfile("Lost"))
	end

	H.section("DataLogic ロック待ち（前のサーバーが落ちた直後。監査 2-6）")
	do
		local locked = { profile = {}, saveCount = 2, session = { jobId = OTHER, lockedAt = NOW - 100 } }
		eq("lockRemaining", DataLogic.decideLoad(locked, JOB, NOW).lockRemaining, TIMEOUT - 100)

		check("wait when locked", DataLogic.shouldWaitForLock("locked", true))
		check("wait when error after locked", DataLogic.shouldWaitForLock("error", true))
		check("no wait when only errors", not DataLogic.shouldWaitForLock("error", false))
		check("no wait when corrupt", not DataLogic.shouldWaitForLock("corrupt", true))
		check("no wait when too_new", not DataLogic.shouldWaitForLock("too_new", true))

		eq("poll every interval", DataLogic.lockWaitDelay(0, 200, 15, 330), 15)
		eq("retry right after lock expires", DataLogic.lockWaitDelay(0, 3, 15, 330), 4)
		eq("unknown remaining -> interval", DataLogic.lockWaitDelay(30, nil, 15, 330), 15)
		eq("clamped to remaining wait", DataLogic.lockWaitDelay(325, 200, 15, 330), 5)
		eq("at least 1s", DataLogic.lockWaitDelay(0, 0, 15, 330), 1)
		check("give up at limit", DataLogic.lockWaitDelay(330, 10, 15, 330) == nil)
		check("give up on bad waited", DataLogic.lockWaitDelay(0 / 0, 10, 15, 330) == nil)

		-- ロック待ちの上限は、落ちたサーバーのロックが古くなる（SessionLockTimeout）までを含む
		local cfg = GameConfig.Data
		check("LockWaitMax covers lock timeout", cfg.LockWaitMax >= cfg.SessionLockTimeout)
		check("LockWaitInterval sane", cfg.LockWaitInterval >= 5 and cfg.LockWaitInterval <= 60)
		-- 最悪でも上限までに何回読み込むか（DataStore の予算を食いすぎない）
		local waited, calls = 0, 0
		while true do
			local d = DataLogic.lockWaitDelay(waited, TIMEOUT)
			if d == nil then
				break
			end
			waited += d
			calls += 1
		end
		check("bounded polls", calls <= math.ceil(cfg.LockWaitMax / cfg.LockWaitInterval) + 1)
	end

	H.section("MonetizationLogic")
	do
		check("placeholder 0 not real", not MonetizationLogic.isRealId(0))
		check("nil not real", not MonetizationLogic.isRealId(nil))
		check("negative not real", not MonetizationLogic.isRealId(-5))
		check("fraction not real", not MonetizationLogic.isRealId(1.5))
		check("real id", MonetizationLogic.isRealId(123456))
		check("config double pass id is real", MonetizationLogic.isRealId(GameConfig.Monetization.DoublePassId))
		eq("config double pass id", GameConfig.Monetization.DoublePassId, 2088548380)
		eq("config boost id", GameConfig.Monetization.BoostProductId, 3730814861)
		eq("boost 30 min", GameConfig.Monetization.BoostDurationSeconds, 1800)

		check("boost not for sale with placeholder id", not MonetizationLogic.canBuyBoost(false, 0))
		check("boost for sale with config id", MonetizationLogic.canBuyBoost(false))
		check("boost for sale with real id", MonetizationLogic.canBuyBoost(false, 999))
		check("boost refused for double pass owner", not MonetizationLogic.canBuyBoost(true, 999))

		local p = ProfileLogic.new()
		check("no boost initially", not MonetizationLogic.isBoostActive(p, NOW))
		eq("extend from now", MonetizationLogic.extendBoost(p, NOW), NOW + 1800)
		check("active", MonetizationLogic.isBoostActive(p, NOW + 1799))
		check("expired at deadline", not MonetizationLogic.isBoostActive(p, NOW + 1800))
		eq("remaining", MonetizationLogic.boostRemaining(p, NOW + 600), 1200)
		eq("stack extends", MonetizationLogic.extendBoost(p, NOW + 600), NOW + 3600)
		eq("after expiry restarts from now", MonetizationLogic.extendBoost(p, NOW + 10000), NOW + 10000 + 1800)
		eq("remaining never negative", MonetizationLogic.boostRemaining(p, NOW + 99999), 0)
		check("boost survives save round trip", roundTrip(DataLogic.copyProfile(p)).boostExpiresAt == p.boostExpiresAt)

		local f = MonetizationLogic.multiplierFlags(false, p, NOW + 10000)
		check("flags boost active", f.boostActive and not f.hasDoublePass)
		local g = MonetizationLogic.multiplierFlags(true, nil, NOW)
		check("pass owner: no boost", g.hasDoublePass and not g.boostActive)
		check("no profile -> no boost", not MonetizationLogic.multiplierFlags(false, nil, NOW).boostActive)
	end

	H.section("MonetizationLogic 2倍パスの3状態（監査 c4596c9 中2・低5）")
	do
		eq("placeholder pass -> NotOwned", MonetizationLogic.passState(nil, 0), "NotOwned")
		eq("placeholder ignores cache", MonetizationLogic.passState(true, 0), "NotOwned")
		eq("config pass, no answer yet -> Unknown", MonetizationLogic.passState(nil), "Unknown")
		eq("config pass, owned -> Owned", MonetizationLogic.passState(true), "Owned")
		eq("unknown", MonetizationLogic.passState(nil, 999), "Unknown")
		eq("owned", MonetizationLogic.passState(true, 999), "Owned")
		eq("not owned", MonetizationLogic.passState(false, 999), "NotOwned")

		check("prompt when NotOwned", MonetizationLogic.canPromptBoost("NotOwned", true, 777))
		check("no prompt when Unknown", not MonetizationLogic.canPromptBoost("Unknown", true, 777))
		check("no prompt when Owned", not MonetizationLogic.canPromptBoost("Owned", true, 777))
		check("no prompt when data not ready", not MonetizationLogic.canPromptBoost("NotOwned", false, 777))
		check("no prompt with placeholder product", not MonetizationLogic.canPromptBoost("NotOwned", true, 0))
		check("prompt with config product", MonetizationLogic.canPromptBoost("NotOwned", true))

		check("reward: Owned -> pass", MonetizationLogic.passForReward("Owned"))
		check("reward: Unknown -> no pass", not MonetizationLogic.passForReward("Unknown"))
		check("reward: NotOwned -> no pass", not MonetizationLogic.passForReward("NotOwned"))

		check("merge: late false keeps true", MonetizationLogic.mergePassCheck(true, false))
		check("merge: unknown -> false", not MonetizationLogic.mergePassCheck(nil, false))
		check("merge: unknown -> true", MonetizationLogic.mergePassCheck(nil, true))
		check("merge: false -> true", MonetizationLogic.mergePassCheck(false, true))
	end

	H.section("MonetizationLogic ProcessReceipt（監査 c4596c9 中4）")
	do
		local BOOST = 777
		local p = ProfileLogic.new()
		local function act(productId: any, purchaseId: any, profile: any, canSave: boolean): (string, string?)
			return MonetizationLogic.receiptAction(productId, purchaseId, profile, canSave, BOOST)
		end
		eq("apply new purchase", (act(BOOST, "P1", p, true)), "Apply")
		local a, why = act(BOOST, "P1", nil, true)
		check("not loaded -> retry", a == "Retry" and why == "not_loaded")
		local b, why2 = act(BOOST, "P1", p, false)
		check("cannot save -> retry", b == "Retry" and why2 == "not_loaded")
		local c, why3 = act(12345, "P1", p, true)
		check("unknown product -> retry", c == "Retry" and why3 == "unknown_product")
		local d, why4 = MonetizationLogic.receiptAction(0, "P1", p, true)
		check("placeholder product -> retry", d == "Retry" and why4 == "unknown_product")
		eq("empty purchase id -> retry", (act(BOOST, "", p, true)), "Retry")
		eq("non-string purchase id -> retry", (act(BOOST, 5, p, true)), "Retry")

		-- 付与と記録は同時。同じ購入は二重付与しない
		local expires, undo = MonetizationLogic.applyBoostPurchase(p, "P1", NOW)
		eq("granted 30 min", expires, NOW + 1800)
		check("purchase recorded", MonetizationLogic.hasPurchase(p, "P1"))
		eq("same purchase -> already granted", (act(BOOST, "P1", p, true)), "AlreadyGranted")
		eq("recorded but cannot save now -> retry", (act(BOOST, "P1", p, false)), "Retry")
		eq("other purchase -> apply", (act(BOOST, "P2", p, true)), "Apply")

		-- 保存に失敗したら取り消す（期限・記録とも元どおり）
		MonetizationLogic.undoBoostPurchase(p, undo)
		eq("undo restores expiry", p.boostExpiresAt, 0)
		check("undo removes purchase id", not MonetizationLogic.hasPurchase(p, "P1") and #p.purchaseIds == 0)
		eq("after undo -> apply again", (act(BOOST, "P1", p, true)), "Apply")

		-- 有効中のブーストへの延長を取り消しても、前の期限に戻る
		local q = ProfileLogic.new()
		MonetizationLogic.applyBoostPurchase(q, "A", NOW)
		local _, undoB = MonetizationLogic.applyBoostPurchase(q, "B", NOW + 600)
		eq("stacked", q.boostExpiresAt, NOW + 3600)
		MonetizationLogic.undoBoostPurchase(q, undoB)
		check("undo stacked -> previous", q.boostExpiresAt == NOW + 1800 and #q.purchaseIds == 1 and q.purchaseIds[1] == "A")

		-- 上限件数を超えたら古いものから捨てる。取り消すと捨てたものも戻る
		local r = ProfileLogic.new()
		for i = 1, ProfileLogic.PurchaseIdsMax do
			MonetizationLogic.applyBoostPurchase(r, `id{i}`, NOW)
		end
		eq("full list", #r.purchaseIds, ProfileLogic.PurchaseIdsMax)
		local _, undoC = MonetizationLogic.applyBoostPurchase(r, "newest", NOW)
		check("oldest dropped", #r.purchaseIds == ProfileLogic.PurchaseIdsMax and r.purchaseIds[1] == "id2" and not MonetizationLogic.hasPurchase(r, "id1"))
		check("newest kept", r.purchaseIds[#r.purchaseIds] == "newest")
		MonetizationLogic.undoBoostPurchase(r, undoC)
		check("undo puts dropped back", r.purchaseIds[1] == "id1" and #r.purchaseIds == ProfileLogic.PurchaseIdsMax and not MonetizationLogic.hasPurchase(r, "newest"))

		-- 保存の往復・読み込みで記録が残る
		local saved = roundTrip(DataLogic.copyProfile(r))
		check("purchase ids survive JSON", #saved.purchaseIds == ProfileLogic.PurchaseIdsMax and saved.purchaseIds[1] == "id1")
		local loaded = DataLogic.decideLoad({ profile = saved, saveCount = 3 }, JOB, NOW)
		check("purchase ids survive load", loaded.ok and MonetizationLogic.hasPurchase((loaded.record :: any).profile, "id1"))
		local copy = DataLogic.copyProfile(r)
		table.insert(copy.purchaseIds, "x")
		check("copyProfile is deep for purchaseIds", not MonetizationLogic.hasPurchase(r, "x"))
	end

	H.section("DataLogic purchaseIds の検証・移行（v3 で追加）")
	do
		check("v2 profile (no purchaseIds) valid", (DataLogic.validateProfile({ version = 2, zenii = 5, boostExpiresAt = 10 })))
		local m = DataLogic.mergeDefaults({ version = 2, zenii = 5, boostExpiresAt = 10 })
		check("v2 -> empty purchaseIds", #m.purchaseIds == 0 and m.boostExpiresAt == 10 and m.version == ProfileLogic.Version)
		local function reason(raw: any): string?
			local _, why = DataLogic.validateProfile(raw)
			return why
		end
		check("purchaseIds strings ok", reason({ purchaseIds = { "a", "b" } }) == nil)
		eq("purchaseIds not table", reason({ purchaseIds = "a" }), "purchaseIds")
		eq("purchaseIds number", reason({ purchaseIds = { 1 } }), "purchaseIds")
		eq("purchaseIds empty string", reason({ purchaseIds = { "" } }), "purchaseIds")
		eq("purchaseIds map", reason({ purchaseIds = { x = "a" } }), "purchaseIds")
		eq("purchaseIds too long", reason({ purchaseIds = { string.rep("a", ProfileLogic.PurchaseIdMaxLength + 1) } }), "purchaseIds")
		local long = {}
		for i = 1, ProfileLogic.PurchaseIdsMax + 5 do
			long[i] = `p{i}`
		end
		check("purchaseIds over max is not rejected (no count check)", reason({ purchaseIds = long }) == nil)
		local huge = {}
		for i = 1, 1000 do
			huge[i] = `h{i}`
		end
		check("purchaseIds 1000 still loads", reason({ purchaseIds = huge }) == nil)
		local t = DataLogic.mergeDefaults({ purchaseIds = long })
		check("purchaseIds truncated to newest", #t.purchaseIds == ProfileLogic.PurchaseIdsMax and t.purchaseIds[1] == "p6")
		check("purchaseIds not shared", t.purchaseIds ~= long)
	end

	H.section("DataLogic 所持品・装備の検証・移行（Version 4）")
	do
		eq("version 4", ProfileLogic.Version, 4)
		local n = ProfileLogic.new()
		check("new: no owned, default equips", #n.owned == 0 and next(n.equippedSkins) == nil)
		check("new: default landing/title", n.equippedLanding == "land_dust" and n.equippedTitle == "title_rookie")

		-- v2 -> v3 -> v4: 各版の項目は残り、足りない項目は既定値
		local v2 = { version = 2, zenii = 40, roundsPlayed = 3, boostExpiresAt = NOW, recentRewards = { 5, 6 } }
		local v3 = { version = 3, zenii = 41, boostExpiresAt = NOW, purchaseIds = { "P9" } }
		local v1 = { version = 1, zenii = 7 }
		for label, raw in { v1 = v1, v2 = v2, v3 = v3 } :: { [string]: any } do
			check(`{label} valid`, (DataLogic.validateProfile(raw)))
			local p = DataLogic.mergeDefaults(raw)
			check(`{label} -> v4`, p.version == 4 and p.zenii == raw.zenii)
			check(`{label} -> empty owned`, #p.owned == 0 and next(p.equippedSkins) == nil)
			check(`{label} -> default equips`, p.equippedLanding == "land_dust" and p.equippedTitle == "title_rookie")
		end
		local m2 = DataLogic.mergeDefaults(v2)
		check("v2 keeps boost/recent, gets purchaseIds", m2.boostExpiresAt == NOW and #m2.recentRewards == 2 and #m2.purchaseIds == 0)
		local m3 = DataLogic.mergeDefaults(v3)
		check("v3 keeps purchaseIds", m3.purchaseIds[1] == "P9" and m3.boostExpiresAt == NOW)

		-- 読み込み（decideLoad）経由でも v4 になり、保存・JSON 往復で残る
		local loaded = DataLogic.decideLoad({ profile = v2, saveCount = 8 }, JOB, NOW)
		local lp = (loaded.record :: any).profile :: ProfileLogic.Profile
		check("load v2 -> v4", loaded.ok and lp.version == 4 and lp.equippedTitle == "title_rookie")
		lp.owned = { "skin_ball_melon" }
		lp.equippedSkins = { Ball = "skin_ball_melon" }
		lp.equippedLanding = "land_confetti"
		local saved = DataLogic.decideSave({ profile = v2, session = { jobId = JOB, lockedAt = NOW }, saveCount = 9 }, JOB, 9, lp, NOW, false)
		local json = roundTrip((saved.record :: any).profile)
		check("v4 survives JSON", json.version == 4 and json.owned[1] == "skin_ball_melon" and json.equippedSkins.Ball == "skin_ball_melon")
		local reloaded = DataLogic.decideLoad({ profile = json, saveCount = 10 }, JOB, NOW)
		local rp = (reloaded.record :: any).profile
		check("v4 reload keeps equips", reloaded.ok and rp.equippedLanding == "land_confetti" and rp.owned[1] == "skin_ball_melon")
		-- 空の equippedSkins は JSON で [] になるが、読み込める
		local emptySkins = roundTrip(DataLogic.copyProfile(ProfileLogic.new()))
		check("empty equippedSkins JSON reload", DataLogic.decideLoad({ profile = emptySkins }, JOB, NOW).ok)

		-- v4 のサーバーが書いたデータを v3 のサーバーは読まない（too_new）。v5 も同様
		eq("v5 too new", (select(2, DataLogic.validateProfile({ version = 5 }))), "too_new")

		local function reason(raw: any): string?
			local _, why = DataLogic.validateProfile(raw)
			return why
		end
		check("owned ok", reason({ owned = { "skin_ball_melon", "unknown_future_item" } }) == nil)
		eq("owned not table", reason({ owned = "x" }), "owned")
		eq("owned number", reason({ owned = { 5 } }), "owned")
		eq("owned empty string", reason({ owned = { "" } }), "owned")
		eq("owned map", reason({ owned = { a = "skin_ball_melon" } }), "owned")
		eq("owned id too long", reason({ owned = { string.rep("a", ProfileLogic.ItemIdMaxLength + 1) } }), "owned")
		local many = {}
		for i = 1, ProfileLogic.OwnedMax + 1 do
			many[i] = `i{i}`
		end
		eq("owned too many", reason({ owned = many }), "owned")
		check("equippedSkins ok", reason({ equippedSkins = { Ball = "skin_ball_melon" } }) == nil)
		eq("equippedSkins not table", reason({ equippedSkins = true }), "equippedSkins")
		eq("equippedSkins number key", reason({ equippedSkins = { "skin_ball_melon" } }), "equippedSkins")
		eq("equippedSkins number value", reason({ equippedSkins = { Ball = 3 } }), "equippedSkins")
		eq("equippedLanding number", reason({ equippedLanding = 1 }), "equippedLanding")
		eq("equippedLanding empty", reason({ equippedLanding = "" }), "equippedLanding")
		eq("equippedTitle table", reason({ equippedTitle = {} }), "equippedTitle")
		eq("corrupt v4 field -> load corrupt", DataLogic.decideLoad({ profile = { version = 4, owned = 1 } }, JOB, NOW).reason, "corrupt")

		local d = DataLogic.mergeDefaults({ owned = { "a", "b", "a" } })
		check("owned duplicates merged", #d.owned == 2)
		local src = { owned = { "a" }, equippedSkins = { Ball = "a" } }
		local c = DataLogic.mergeDefaults(src)
		check("owned/equips not shared with raw", c.owned ~= src.owned and c.equippedSkins ~= src.equippedSkins)
		local cp = DataLogic.copyProfile(c)
		table.insert(cp.owned, "z")
		cp.equippedSkins.Crate = "z"
		check("copyProfile deep for owned/equips", #c.owned == 1 and c.equippedSkins.Crate == nil)
	end

	H.section("DataLogic.storeName（Studio は別の DataStore。監査 c4596c9 低6）")
	do
		eq("live name", DataLogic.storeName("PlayerData_v1", false), "PlayerData_v1")
		eq("studio name", DataLogic.storeName("PlayerData_v1", true), "PlayerData_v1_studio")
		check("studio differs from live", DataLogic.storeName(GameConfig.Data.StoreName, true) ~= GameConfig.Data.StoreName)
	end

	H.section("倍率は点数・順位にかけない")
	do
		local players = {
			{ key = "A", score = 300, ringOuts = 1, hits = 5 },
			{ key = "B", score = 200, ringOuts = 2, hits = 9 },
			{ key = "C", score = 100, ringOuts = 0, hits = 4 },
		}
		local ranked = RankLogic.rank(players)
		eq("rank unaffected (A first)", ranked[1].key, "A")
		-- 同じ順位・点数で、倍率なし / ブースト / 2倍パス
		local function total(pass: boolean, boost: boolean): RewardLogic.RewardBreakdown
			return RewardLogic.compute({
				participatedSeconds = 75,
				roundSeconds = 75,
				wasIdle = false,
				voided = false,
				rank = 1,
				startPlayers = 3,
				score = 300,
				validHits = 5,
				gimmickScores = 0,
				firstWinAvailable = true,
				hasDoublePass = pass,
				boostActive = boost,
			})
		end
		local plain, boosted, doubled = total(false, false), total(false, true), total(true, false)
		check("score reward same", plain.score == boosted.score and plain.score == doubled.score)
		check("rank reward same", plain.rank == boosted.rank and plain.rank == doubled.rank)
		check("base same", plain.base == boosted.base and plain.base == doubled.base)
		eq("boost x1.5 total", boosted.total, math.floor(plain.base * 1.5))
		eq("pass x2 total", doubled.total, plain.base * 2)
		eq("both max x2", total(true, true).total, plain.base * 2)
	end

	-- 遊び方の進み具合 tutorialDone（docs/tutorial-spec.md §2.2・§13.1）
	H.section("tutorialDone（保存データ・版は 4 のまま）")
	do
		local parts = GameConfig.Tutorial.Parts
		local veteran = GameConfig.Tutorial.VeteranRounds
		-- T1
		eq("T1 new().tutorialDone = 0", ProfileLogic.new().tutorialDone, 0)
		eq("T1 Version は 4 のまま", ProfileLogic.Version, 4)
		-- T2: tutorialDone が無い v4 データ
		local function migrated(raw: any): number
			check(`validate ok {raw.version}/{raw.roundsPlayed}`, (DataLogic.validateProfile(raw)))
			return DataLogic.mergeDefaults(raw).tutorialDone
		end
		eq("T2 v4 roundsPlayed 0 -> 0", migrated({ version = 4, roundsPlayed = 0 }), 0)
		eq("T2 v4 roundsPlayed 2 -> 0", migrated({ version = 4, roundsPlayed = 2 }), 0)
		eq("T2 v4 roundsPlayed 3 -> Parts", migrated({ version = 4, roundsPlayed = 3 }), parts)
		eq("T2 VeteranRounds は 3", veteran, 3)
		eq("T2 v4 roundsPlayed なし -> 0", migrated({ version = 4 }), 0)
		-- T3: v1〜v3 も同じ（版の移行と一緒に動く）
		for v = 1, 3 do
			eq(`T3 v{v} roundsPlayed 2 -> 0`, migrated({ version = v, zenii = 10, roundsPlayed = 2 }), 0)
			local m = DataLogic.mergeDefaults({ version = v, zenii = 10, roundsPlayed = 3 })
			check(`T3 v{v} roundsPlayed 3 -> Parts（版は 4 に）`, m.tutorialDone == parts and m.version == 4 and m.zenii == 10)
		end
		-- T4: 既にある値は roundsPlayed が多くても上書きしない
		eq("T4 tutorialDone 1 stays 1", DataLogic.mergeDefaults({ roundsPlayed = 50, tutorialDone = 1 }).tutorialDone, 1)
		eq("T4 tutorialDone 0 stays 0", DataLogic.mergeDefaults({ roundsPlayed = 50, tutorialDone = 0 }).tutorialDone, 0)
		-- T5: 将来の値は壊れたデータにせず、保存データには丸めずに残す（使うところで丸める。監査 2026-11-12）
		check("T5 tutorialDone 7 は検証を通る", (DataLogic.validateProfile({ tutorialDone = 7 })))
		eq("T5 tutorialDone 7 は 7 のまま", DataLogic.mergeDefaults({ tutorialDone = 7 }).tutorialDone, 7)
		local load = DataLogic.decideLoad({ profile = { version = 4, tutorialDone = 7 }, saveCount = 1 }, JOB, NOW)
		check("T5 decideLoad ok（corrupt にしない・7 のまま）", load.ok and (load.record :: any).profile.tutorialDone == 7)
		-- 版の行き来: 将来のサーバーが 3 を書いた -> 今のサーバーで読んで保存 -> 3 のまま
		local future = DataLogic.mergeDefaults({ version = 4, roundsPlayed = 9, tutorialDone = parts + 1 })
		local saved = roundTrip(DataLogic.copyProfile(future))
		eq("Parts+1 は保存しても Parts+1", saved.tutorialDone, parts + 1)
		eq("Parts+1 を読み直しても Parts+1", DataLogic.mergeDefaults(saved).tutorialDone, parts + 1)
		-- 今のサーバーの「見た」で減らさない（applyDone は今より大きいときだけ）
		eq("Parts+1 に stage Parts を送っても変えない", TutorialLogic.applyDone(future.tutorialDone, parts), nil)
		-- 使うときは丸める: 自動表示では「全部見た」扱い
		eq("Parts+1 の autoPart -> nil", TutorialLogic.autoPart("Loaded", math.min(future.tutorialDone, parts)), nil)
		eq("丸めなくても autoPart -> nil", TutorialLogic.autoPart("Loaded", future.tutorialDone), nil)
		-- T6: おかしな型・値は読み込み失敗
		local function reason(raw: any): string?
			local _, why = DataLogic.validateProfile(raw)
			return why
		end
		eq("T6 -1", reason({ tutorialDone = -1 }), "tutorialDone")
		eq("T6 1.5", reason({ tutorialDone = 1.5 }), "tutorialDone")
		eq("T6 \"2\"", reason({ tutorialDone = "2" }), "tutorialDone")
		eq("T6 NaN", reason({ tutorialDone = 0 / 0 }), "tutorialDone")
		eq("T6 inf", reason({ tutorialDone = math.huge }), "tutorialDone")
		-- T7: copyProfile で写る。元を変えてもコピーは変わらない
		local p = ProfileLogic.new()
		p.tutorialDone = 1
		local copy = DataLogic.copyProfile(p)
		eq("T7 copy has tutorialDone", copy.tutorialDone, 1)
		p.tutorialDone = 2
		eq("T7 copy unchanged", copy.tutorialDone, 1)
		eq("T7 survives JSON", roundTrip(copy).tutorialDone, 1)
		-- T8: 版 5 は今までどおり too_new
		eq("T8 version 5 -> too_new", reason({ version = 5, tutorialDone = 1 }), "too_new")
		local newer = DataLogic.decideLoad({ profile = { version = 5 }, saveCount = 1 }, JOB, NOW)
		check("T8 decideLoad too_new", not newer.ok and newer.reason == "too_new")
		-- T30: 移行の順番。roundsPlayed を写したあとに決めていれば Parts、前に決めると 0 になってしまう
		eq("T30 roundsPlayed 5, tutorialDone なし -> Parts", DataLogic.mergeDefaults({ version = 4, roundsPlayed = 5 }).tutorialDone, parts)
		local loaded = DataLogic.decideLoad({ profile = { version = 3, roundsPlayed = 5, zenii = 1 }, saveCount = 2 }, JOB, NOW)
		check("T30 decideLoad 経由でも Parts", loaded.ok and (loaded.record :: any).profile.tutorialDone == parts)
		-- 古いサーバーが項目を捨てて保存したあとも、次に読むと同じ式で戻る
		local stripped = DataLogic.copyProfile(DataLogic.mergeDefaults({ roundsPlayed = 4, tutorialDone = 1 })) :: any
		stripped.tutorialDone = nil
		eq("古いサーバーが捨てた -> roundsPlayed 4 なので Parts", DataLogic.mergeDefaults(stripped).tutorialDone, parts)
	end
end
