--!strict
-- DataLogic / MonetizationLogic（§10.3、economy-and-shop.md §3.4）

local GameConfig = require("../src/shared/GameConfig")
local DataLogic = require("../src/shared/DataLogic")
local H = require("./harness")
local MonetizationLogic = require("../src/shared/MonetizationLogic")
local ProfileLogic = require("../src/shared/ProfileLogic")
local RankLogic = require("../src/shared/RankLogic")
local RewardLogic = require("../src/shared/RewardLogic")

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
		check("config ids are placeholders", not MonetizationLogic.isRealId(GameConfig.Monetization.DoublePassId))
		eq("boost 30 min", GameConfig.Monetization.BoostDurationSeconds, 1800)

		check("boost not for sale with placeholder id", not MonetizationLogic.canBuyBoost(false))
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
end
