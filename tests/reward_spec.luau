--!strict
-- RewardLogic / ProfileLogic（§9、§10.6）

local GameConfig = require("../src/shared/GameConfig")
local H = require("./harness")
local ProfileLogic = require("../src/shared/ProfileLogic")
local RankLogic = require("../src/shared/RankLogic")
local RewardLogic = require("../src/shared/RewardLogic")

local ROUND = GameConfig.Round.RoundTime

local function input(overrides: { [string]: any }): RewardLogic.RewardInput
	local base: { [string]: any } = {
		participatedSeconds = ROUND,
		roundSeconds = ROUND,
		wasIdle = false,
		voided = false,
		rank = 1,
		startPlayers = 6,
		score = 0,
		validHits = 5,
		gimmickScores = 0,
		firstWinAvailable = false,
	}
	for k, v in overrides do
		base[k] = v
	end
	return (base :: any) :: RewardLogic.RewardInput
end

return function()
	local check, eq = H.check, H.eq

	H.section("RewardLogic §9.3 の例")
	do
		local r = RewardLogic.compute(input({ rank = 1, score = 320 }))
		check("6人戦1位 320点 フル参加 = 41", r.participation == 10 and r.rank == 15 and r.score == 16 and r.total == 41)
		local f = RewardLogic.compute(input({ rank = 1, score = 320, firstWinAvailable = true }))
		check("その日初なら +30 = 71", f.firstWin == 30 and f.total == 71)
		local r4 = RewardLogic.compute(input({ rank = 4, score = 180 }))
		check("6人戦4位 180点 = 19", r4.participation == 10 and r4.rank == 0 and r4.score == 9 and r4.total == 19)
		local r2 = RewardLogic.compute(input({ rank = 2, score = 450 }))
		check("6人戦2位 450点 = 40（スコア上限20）", r2.score == 20 and r2.total == 40)
		local late = RewardLogic.compute(input({ participatedSeconds = 40, rank = 3, score = 90 }))
		check("残り40秒で途中参加 3位 90点 = 14", late.participation == 5 and late.rank == 5 and late.score == 4 and late.total == 14)
		local idle = RewardLogic.compute(input({ wasIdle = true, rank = 6, score = 0, validHits = 0 }))
		eq("放置扱い 0点 = 0", idle.total, 0)
	end

	H.section("RewardLogic 参加報酬")
	eq("full -> 10", RewardLogic.participation(ROUND, ROUND, false), 10)
	eq("over round time capped 10", RewardLogic.participation(ROUND * 2, ROUND, false), 10)
	eq("14.99s -> 0", RewardLogic.participation(14.99, ROUND, false), 0)
	eq("15s -> min 3 (floor 2)", RewardLogic.participation(15, ROUND, false), 3)
	eq("30s -> 4", RewardLogic.participation(30, ROUND, false), 4)
	eq("idle -> 0", RewardLogic.participation(ROUND, ROUND, true), 0)
	eq("NaN -> 0", RewardLogic.participation(0 / 0, ROUND, false), 0)

	H.section("RewardLogic 順位報酬（人数別）")
	eq("2人 1位 8", RewardLogic.rankReward(1, 2), 8)
	eq("2人 2位 0", RewardLogic.rankReward(2, 2), 0)
	eq("3人 1位 12", RewardLogic.rankReward(1, 3), 12)
	eq("3人 2位 6", RewardLogic.rankReward(2, 3), 6)
	eq("3人 3位 0", RewardLogic.rankReward(3, 3), 0)
	eq("4人 1位 15", RewardLogic.rankReward(1, 4), 15)
	eq("4人 3位 5", RewardLogic.rankReward(3, 4), 5)
	eq("4人 4位 0", RewardLogic.rankReward(4, 4), 0)
	eq("8人 2位 10", RewardLogic.rankReward(2, 8), 10)
	eq("8人 8位 0", RewardLogic.rankReward(8, 8), 0)
	eq("1人ラウンド 0", RewardLogic.rankReward(1, 1), 0)

	H.section("RewardLogic スコア報酬")
	eq("0 -> 0", RewardLogic.scoreReward(0), 0)
	eq("19 -> 0", RewardLogic.scoreReward(19), 0)
	eq("20 -> 1", RewardLogic.scoreReward(20), 1)
	eq("399 -> 19", RewardLogic.scoreReward(399), 19)
	eq("400 -> 20", RewardLogic.scoreReward(400), 20)
	eq("9999 -> 20 (cap)", RewardLogic.scoreReward(9999), 20)

	H.section("RewardLogic 初勝利・活動条件・不成立")
	do
		local two = RewardLogic.compute(input({ startPlayers = 2, rank = 1, firstWinAvailable = true }))
		eq("2人戦では初勝利なし", two.firstWin, 0)
		local three = RewardLogic.compute(input({ startPlayers = 3, rank = 1, firstWinAvailable = true }))
		eq("3人戦1位で初勝利", three.firstWin, 30)
		local second = RewardLogic.compute(input({ startPlayers = 3, rank = 2, firstWinAvailable = true }))
		eq("2位は初勝利なし", second.firstWin, 0)
		local used = RewardLogic.compute(input({ startPlayers = 5, rank = 1, firstWinAvailable = false }))
		eq("受け取り済みなら初勝利なし", used.firstWin, 0)

		-- 活動条件: 有効命中3 または ギミック2
		local inactive = RewardLogic.compute(input({ rank = 1, validHits = 2, gimmickScores = 1, firstWinAvailable = true, score = 60 }))
		check("活動不足: 順位報酬・初勝利なし", inactive.rank == 0 and inactive.firstWin == 0)
		check("活動不足でも参加・スコアは付く", inactive.participation == 10 and inactive.score == 3)
		eq("命中3でOK", RewardLogic.compute(input({ rank = 1, validHits = 3 })).rank, 15)
		eq("ギミック2でOK", RewardLogic.compute(input({ rank = 1, validHits = 0, gimmickScores = 2 })).rank, 15)

		-- 0点の全員が同点1位でも、活動条件を満たさなければ順位報酬・初勝利なし
		local ranked = RankLogic.rank({
			{ key = "a", score = 0, ringOuts = 0, hits = 0 },
			{ key = "b", score = 0, ringOuts = 0, hits = 0 },
			{ key = "c", score = 0, ringOuts = 0, hits = 0 },
		})
		local allZero = true
		for _, e in ranked do
			local r = RewardLogic.compute(input({ startPlayers = 3, rank = e.rank, validHits = 0, gimmickScores = 0, firstWinAvailable = true }))
			if r.rank ~= 0 or r.firstWin ~= 0 or e.rank ~= 1 then
				allZero = false
			end
		end
		check("同点1位でも活動不足なら順位報酬・初勝利なし", allZero)

		-- 同順位は同じ順位報酬
		local tie = RankLogic.rank({
			{ key = "a", score = 100, ringOuts = 1, hits = 4 },
			{ key = "b", score = 100, ringOuts = 1, hits = 4 },
			{ key = "c", score = 50, ringOuts = 0, hits = 3 },
		})
		local ra = RewardLogic.compute(input({ startPlayers = 3, rank = tie[1].rank }))
		local rb = RewardLogic.compute(input({ startPlayers = 3, rank = tie[2].rank }))
		local rc = RewardLogic.compute(input({ startPlayers = 3, rank = tie[3].rank }))
		check("同点1位は両方 12", ra.rank == 12 and rb.rank == 12)
		check("次は3位（2位を飛ばす）→ 0", tie[3].rank == 3 and rc.rank == 0)

		local void = RewardLogic.compute(input({ voided = true, participatedSeconds = 30, rank = 1, score = 300, firstWinAvailable = true }))
		check("不成立: 参加報酬のみ", void.participation == 4 and void.rank == 0 and void.score == 0 and void.firstWin == 0 and void.total == 4)
	end

	H.section("RewardLogic ZENII 倍率（economy-and-shop.md §3.4）")
	do
		eq("no flags ×1", RewardLogic.zeniiMultiplier(false, false), 1)
		eq("double pass ×2", RewardLogic.zeniiMultiplier(true, false), 2)
		eq("boost ×1.5", RewardLogic.zeniiMultiplier(false, true), 1.5)
		eq("both -> max ×2 (not 3 / 3.5)", RewardLogic.zeniiMultiplier(true, true), 2)

		-- 6人戦1位 320点 = 41。2倍パスで 82
		local p = RewardLogic.compute(input({ rank = 1, score = 320, hasDoublePass = true }))
		check("double pass: 41 -> 82", p.base == 41 and p.multiplier == 2 and p.total == 82)
		local bst = RewardLogic.compute(input({ rank = 1, score = 320, boostActive = true }))
		eq("boost: floor(41×1.5)=61", bst.total, 61)
		local both = RewardLogic.compute(input({ rank = 1, score = 320, hasDoublePass = true, boostActive = true }))
		eq("both: 82 (cap ×2)", both.total, 82)

		-- 初勝利ボーナスにもかける（+30 -> +60）
		local fw = RewardLogic.compute(input({ rank = 1, score = 320, firstWinAvailable = true, hasDoublePass = true }))
		check("first win doubled: (41+30)×2 = 142", fw.firstWin == 30 and fw.total == 142)
		local fwb = RewardLogic.compute(input({ rank = 1, score = 320, firstWinAvailable = true, boostActive = true }))
		eq("first win boosted: floor(71×1.5)=106", fwb.total, 106)

		-- 点数・順位には倍率をかけない（入力の score / rank から決まる部分は同じ）
		check(
			"rank/score/participation parts unchanged by multiplier",
			p.participation == 10 and p.rank == 15 and p.score == 16
		)
		local ranked = RankLogic.rank({
			{ key = "A", score = 300, ringOuts = 0, hits = 5 },
			{ key = "B", score = 320, ringOuts = 0, hits = 5 },
		})
		check("ranking uses raw score only", ranked[1].key == "B" and ranked[1].score == 320)

		-- 不成立ラウンド: 参加報酬だけに倍率
		local v = RewardLogic.compute(input({ voided = true, hasDoublePass = true }))
		check("voided: participation only ×2 = 20", v.rank == 0 and v.score == 0 and v.total == 20)
		-- 0 は 0 のまま
		eq("zero stays zero", RewardLogic.compute(input({ wasIdle = true, validHits = 0, rank = 6, hasDoublePass = true })).total, 0)
	end

	H.section("RewardLogic プライベートサーバー（§12 #13）")
	do
		local ps = RewardLogic.compute(input({ rank = 1, score = 320, firstWinAvailable = true, privateServer = true }))
		check("private: no first win", ps.firstWin == 0)
		check("private: half (41×0.5 = 20)", ps.privateFactor == 0.5 and ps.total == 20)
		local psd = RewardLogic.compute(input({ rank = 1, score = 320, privateServer = true, hasDoublePass = true }))
		eq("private + double pass: floor(41×0.5×2)=41", psd.total, 41)
		local psb = RewardLogic.compute(input({ rank = 1, score = 320, privateServer = true, boostActive = true }))
		eq("private + boost: floor(41×0.5×1.5)=30", psb.total, 30)
		local psf = RewardLogic.compute(input({ rank = 1, score = 320, firstWinAvailable = true, privateServer = true, hasDoublePass = true }))
		check("private + pass: still no first win", psf.firstWin == 0 and psf.total == 41)
		-- プライベートサーバーでは初勝利を使わない（翌日に持ち越さないよう、使ったことにもしない）
		local prof = ProfileLogic.new()
		ProfileLogic.applyReward(prof, psf, 7)
		check("private round does not consume first win", ProfileLogic.isFirstWinAvailable(prof, 7))
	end

	H.section("ProfileLogic と倍率")
	do
		local prof = ProfileLogic.new()
		local fw = RewardLogic.compute(input({ rank = 1, score = 320, firstWinAvailable = true, hasDoublePass = true }))
		eq("balance 142", ProfileLogic.applyReward(prof, fw, 3), 142)
		eq("recent excludes (multiplied) first win: 82", prof.recentRewards[1], 82)
	end

	H.section("RewardLogic.dayKey / ProfileLogic")
	do
		eq("UTC day 0", RewardLogic.dayKey(86399), 0)
		eq("UTC day 1 at 0:00", RewardLogic.dayKey(86400), 1)
		local p = ProfileLogic.new()
		check("new profile", p.zenii == 0 and p.lastFirstWinDay == -1 and p.version == ProfileLogic.Version)
		check("first win available", ProfileLogic.isFirstWinAvailable(p, 5))
		local b = RewardLogic.compute(input({ rank = 1, score = 320, firstWinAvailable = true }))
		eq("apply -> balance 71", ProfileLogic.applyReward(p, b, 5), 71)
		check("first win used today", not ProfileLogic.isFirstWinAvailable(p, 5))
		check("available next day", ProfileLogic.isFirstWinAvailable(p, 6))
		eq("recent reward excludes first win", p.recentRewards[1], 41)
		for _ = 1, 15 do
			ProfileLogic.applyReward(p, RewardLogic.compute(input({ rank = 4, score = 180 })), 5)
		end
		eq("recent capped 10", #p.recentRewards, ProfileLogic.RecentRewardsMax)
		eq("balance accumulates", p.zenii, 71 + 19 * 15)
		eq("roundsPlayed", p.roundsPlayed, 16)
	end
end
