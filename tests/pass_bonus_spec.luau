--!strict
-- 2倍パスの所持が「わからない」まま渡したラウンドの差額（Profile.pendingPassBonus）
-- RewardLogic.doublePassShortfall / ProfileLogic.addPendingPassBonus / MonetizationLogic.settlePendingPassBonus / DataLogic

local GameConfig = require("../src/shared/GameConfig")
local DataLogic = require("../src/shared/DataLogic")
local H = require("./harness")
local MonetizationLogic = require("../src/shared/MonetizationLogic")
local ProfileLogic = require("../src/shared/ProfileLogic")
local RewardLogic = require("../src/shared/RewardLogic")

local function roundTrip(v: any): any
	local serde = require("@lune/serde")
	return serde.decode("json", serde.encode("json", v))
end

-- 3人ラウンドの1位・初勝利あり: 参加10 + 順位12 + スコア15 + 初勝利30 = 67
local function compute(opts: { pass: boolean?, boost: boolean?, private: boolean?, score: number? }): RewardLogic.RewardBreakdown
	return RewardLogic.compute({
		participatedSeconds = 75,
		roundSeconds = 75,
		wasIdle = false,
		voided = false,
		rank = 1,
		startPlayers = 3,
		score = opts.score or 300,
		validHits = 5,
		gimmickScores = 0,
		firstWinAvailable = true,
		hasDoublePass = opts.pass,
		boostActive = opts.boost,
		privateServer = opts.private,
	})
end

return function()
	local check, eq = H.check, H.eq
	local cap = GameConfig.Reward.PendingPassBonusMax

	H.section("RewardLogic.doublePassShortfall")
	do
		local plain = compute({})
		eq("base 67 (first win included)", plain.base, 67)
		eq("plain: shortfall = x2 - x1 = 67", RewardLogic.doublePassShortfall(plain), 67)
		local boosted = compute({ boost = true })
		eq("boost: 134 - floor(67*1.5)=100 -> 34", RewardLogic.doublePassShortfall(boosted), 34)
		eq("boost + shortfall = pass total", boosted.total + RewardLogic.doublePassShortfall(boosted), compute({ pass = true }).total)
		local priv = compute({ private = true })
		eq("private: no first win, base 37", priv.base, 37)
		eq("private: floor(37*0.5*2)=37 - floor(18.5)=18 -> 19", RewardLogic.doublePassShortfall(priv), 19)
		local privBoost = compute({ private = true, boost = true })
		eq("private+boost: 37 - floor(27.75)=27 -> 10", RewardLogic.doublePassShortfall(privBoost), 10)
		eq("already x2: 0", RewardLogic.doublePassShortfall(compute({ pass = true })), 0)
		eq("pass + boost: 0", RewardLogic.doublePassShortfall(compute({ pass = true, boost = true })), 0)
		local zero = RewardLogic.compute({
			participatedSeconds = 0,
			roundSeconds = 75,
			wasIdle = true,
			voided = true,
			startPlayers = 3,
			score = 0,
			validHits = 0,
			gimmickScores = 0,
			firstWinAvailable = false,
		})
		eq("nothing earned: 0", RewardLogic.doublePassShortfall(zero), 0)
		-- 全組み合わせで「渡した額 + 差額 = 2倍パスありの額」
		local okAll = true
		for _, b in { false, true } do
			for _, pv in { false, true } do
				for _, sc in { 0, 37, 199, 999 } do
					local got = compute({ boost = b, private = pv, score = sc })
					local want = compute({ pass = true, boost = b, private = pv, score = sc })
					if got.total + RewardLogic.doublePassShortfall(got) ~= want.total then
						okAll = false
					end
				end
			end
		end
		check("given + shortfall == pass total (all combos)", okAll)
	end

	H.section("ProfileLogic.addPendingPassBonus")
	do
		local p = ProfileLogic.new()
		eq("new profile: 0", p.pendingPassBonus, 0)
		eq("add 67", ProfileLogic.addPendingPassBonus(p, 67), 67)
		eq("add 34 -> 101", ProfileLogic.addPendingPassBonus(p, 34), 101)
		eq("0 ignored", ProfileLogic.addPendingPassBonus(p, 0), 101)
		eq("negative ignored", ProfileLogic.addPendingPassBonus(p, -50), 101)
		eq("NaN ignored", ProfileLogic.addPendingPassBonus(p, 0 / 0), 101)
		eq("fraction floored", ProfileLogic.addPendingPassBonus(p, 2.9), 103)
		eq("capped", ProfileLogic.addPendingPassBonus(p, cap * 10), cap)
		eq("stays at cap", ProfileLogic.addPendingPassBonus(p, 5), cap)
		eq("zenii untouched", p.zenii, 0)
	end

	H.section("MonetizationLogic.settlePendingPassBonus")
	do
		local p = ProfileLogic.new()
		p.zenii = 100
		ProfileLogic.addPendingPassBonus(p, 67)
		local g, changed = MonetizationLogic.settlePendingPassBonus(p, "Unknown")
		check("Unknown: nothing", g == 0 and not changed and p.pendingPassBonus == 67 and p.zenii == 100)
		g, changed = MonetizationLogic.settlePendingPassBonus(p, "Owned")
		check("Owned: added", g == 67 and changed and p.zenii == 167 and p.pendingPassBonus == 0)
		g, changed = MonetizationLogic.settlePendingPassBonus(p, "Owned")
		check("Owned again: no double grant", g == 0 and not changed and p.zenii == 167)

		local q = ProfileLogic.new()
		q.zenii = 100
		ProfileLogic.addPendingPassBonus(q, 40)
		g, changed = MonetizationLogic.settlePendingPassBonus(q, "NotOwned")
		check("NotOwned: discarded", g == 0 and changed and q.zenii == 100 and q.pendingPassBonus == 0)
		g, changed = MonetizationLogic.settlePendingPassBonus(q, "Owned")
		check("Owned after discard: nothing", g == 0 and not changed and q.zenii == 100)

		local r = ProfileLogic.new()
		g, changed = MonetizationLogic.settlePendingPassBonus(r, "NotOwned")
		check("nothing pending: no change (no save)", g == 0 and not changed)
	end

	H.section("保存の失敗と二重付与")
	do
		-- DataStore にある最後の保存 = stored。セッション中のプロフィールで精算したあと保存に失敗したら、
		-- stored は精算前（差額あり・ZENII 増えていない）のまま -> 次のセッションで1回だけ精算される
		local session = ProfileLogic.new()
		session.zenii = 500
		ProfileLogic.addPendingPassBonus(session, 67)
		local stored = roundTrip(DataLogic.copyProfile(session)) -- 報酬と差額は保存済み
		MonetizationLogic.settlePendingPassBonus(session, "Owned") -- 精算（この保存は失敗した）
		eq("session balance", session.zenii, 567)
		local nextSession = DataLogic.mergeDefaults(stored)
		eq("stored still has pending", nextSession.pendingPassBonus, 67)
		eq("stored zenii not increased", nextSession.zenii, 500)
		MonetizationLogic.settlePendingPassBonus(nextSession, "Owned")
		eq("settled once next session", nextSession.zenii, 567)

		-- 保存に成功していれば、差額 0 と増えた ZENII が一緒に書かれる -> 次のセッションでは何も足さない
		local saved = DataLogic.mergeDefaults(roundTrip(DataLogic.copyProfile(session)))
		local g = MonetizationLogic.settlePendingPassBonus(saved, "Owned")
		check("after successful save: nothing more", g == 0 and saved.zenii == 567 and saved.pendingPassBonus == 0)
	end

	H.section("DataLogic と pendingPassBonus（版は上げない）")
	do
		eq("version stays 4", ProfileLogic.Version, 4)
		local function reason(raw: any): string?
			local _, why = DataLogic.validateProfile(raw)
			return why
		end
		check("valid 0", (DataLogic.validateProfile({ pendingPassBonus = 0 })))
		check("valid 120", (DataLogic.validateProfile({ version = 4, pendingPassBonus = 120 })))
		eq("negative", reason({ pendingPassBonus = -1 }), "pendingPassBonus")
		eq("fraction", reason({ pendingPassBonus = 1.5 }), "pendingPassBonus")
		eq("string", reason({ pendingPassBonus = "5" }), "pendingPassBonus")
		eq("NaN", reason({ pendingPassBonus = 0 / 0 }), "pendingPassBonus")

		local old = DataLogic.mergeDefaults({ version = 4, zenii = 10, owned = {} })
		eq("v4 without field -> 0", old.pendingPassBonus, 0)
		local v1 = DataLogic.mergeDefaults({ version = 1, zenii = 10 })
		eq("v1 -> 0", v1.pendingPassBonus, 0)
		eq("kept", DataLogic.mergeDefaults({ pendingPassBonus = 88 }).pendingPassBonus, 88)
		eq("clamped to cap on load", DataLogic.mergeDefaults({ pendingPassBonus = cap + 999 }).pendingPassBonus, cap)

		local p = ProfileLogic.new()
		ProfileLogic.addPendingPassBonus(p, 42)
		local copy = DataLogic.copyProfile(p)
		eq("copyProfile carries", copy.pendingPassBonus, 42)
		eq("survives JSON", roundTrip(copy).pendingPassBonus, 42)
		local loaded = DataLogic.decideLoad({ profile = roundTrip(copy), saveCount = 3 }, "job-A", 1_800_000_000)
		check("load keeps pending", loaded.ok and loaded.record ~= nil and (loaded.record :: any).profile.pendingPassBonus == 42)
	end
end
