--!strict
-- ScoreLogic（§6、§10.6）

local ComboLogic = require("../src/shared/ComboLogic")
local H = require("./harness")
local ScoreLogic = require("../src/shared/ScoreLogic")

return function()
	local check, eq = H.check, H.eq

	H.section("ScoreLogic.distanceTier (§6.2)")
	for _, case in
		{
			{ 0, 0 },
			{ 9.99, 0 },
			{ 10, 10 },
			{ 19.99, 10 },
			{ 20, 20 },
			{ 34.99, 20 },
			{ 35, 35 },
			{ 49.99, 35 },
			{ 50, 50 },
			{ 500, 50 },
		}
	do
		local points = ScoreLogic.distanceTier(case[1])
		eq(`distance {case[1]} -> {case[2]}`, points, case[2])
	end
	do
		local _, label = ScoreLogic.distanceTier(50)
		eq("label ホームラン", label, "ホームラン!")
		local _, none = ScoreLogic.distanceTier(5)
		eq("no label under 10", none, nil)
		eq("NaN distance -> 0", (ScoreLogic.distanceTier(0 / 0)), 0)
	end

	H.section("ScoreLogic 命中の式 (§6.4)")
	do
		-- spec の例: コンボ3（×1.4）で初めての相手を 38 studs → floor((10+35)×1.0×1.4) = 63
		local hit, first = ScoreLogic.newHit(1.0, 1.4, true)
		eq("example: hit part floor(10×1.4)=14", first, 14)
		local add, tier, label = ScoreLogic.resolveDistance(hit, 38)
		eq("example: tier 35", tier, 35)
		eq("example: label グレート", label, "グレート!")
		eq("example: total 63", first + add, 63)
		eq("example: awarded 63", hit.awarded, 63)
		eq("distance resolves only once", (ScoreLogic.resolveDistance(hit, 60)), 0)
	end
	do
		-- 合計は常に floor((10+距離点)×減衰×倍率) と一致する
		local allOk = true
		local detail = ""
		for _, f in { 1.0, 0.5, 0.25 } do
			for _, m in { 1.0, 1.2, 1.4, 1.7, 2.0 } do
				for _, d in { 0, 12, 25, 40, 70 } do
					local hit, p0 = ScoreLogic.newHit(f, m, true)
					local p1, tier = ScoreLogic.resolveDistance(hit, d)
					local expected = math.floor((10 + tier) * f * m + 1e-6)
					if p0 + p1 ~= expected then
						allOk = false
						detail = `f={f} m={m} d={d}: {p0 + p1} vs {expected}`
					end
				end
			end
		end
		check("hit+distance total matches formula", allOk, detail)
	end

	H.section("ScoreLogic 場外と距離の排他 (§6.2)")
	do
		-- 場外が先: 場外ボーナスだけ（距離点なし）
		local hit, p0 = ScoreLogic.newHit(1.0, 1.0, true)
		local p1 = ScoreLogic.resolveRingOut(hit)
		eq("ring-out first: total 85", p0 + p1, 85)
		eq("then distance gives nothing", (ScoreLogic.resolveDistance(hit, 60)), 0)
		eq("ring-out twice gives nothing", ScoreLogic.resolveRingOut(hit), 0)
	end
	do
		-- 距離が先に確定（20点）→ 6秒以内に場外: 差額 floor((75−20)×1.0×1.4) = 77
		local hit, p0 = ScoreLogic.newHit(1.0, 1.4, true)
		local p1 = ScoreLogic.resolveDistance(hit, 25)
		eq("distance first: floor(30×1.4)=42", p0 + p1, 42)
		local p2 = ScoreLogic.resolveRingOut(hit)
		eq("top-up floor(55×1.4)=77", p2, 77)
	end
	do
		-- 減衰と倍率は元の命中で固定: (75−35)×0.5×1.2 = 24
		local hit = ScoreLogic.newHit(0.5, 1.2, false)
		ScoreLogic.resolveDistance(hit, 40)
		eq("top-up uses original factor/multiplier", ScoreLogic.resolveRingOut(hit), 24)
	end
	do
		-- 50 点（ホームラン）確定後の場外: 差額 25
		local hit = ScoreLogic.newHit(1.0, 1.0, true)
		ScoreLogic.resolveDistance(hit, 80)
		eq("top-up after homerun = 25", ScoreLogic.resolveRingOut(hit), 25)
	end

	H.section("ScoreLogic 自爆 (§5.4)")
	do
		local s, d = ScoreLogic.applySelfFall(100)
		check("100 -> 80", s == 80 and d == -20)
		local s2, d2 = ScoreLogic.applySelfFall(5)
		check("5 -> 0 (not negative)", s2 == 0 and d2 == -5)
		local s3, d3 = ScoreLogic.applySelfFall(0)
		check("0 -> 0", s3 == 0 and d3 == 0)
	end

	H.section("ScoreLogic 同じ相手減衰 (§6.5)")
	do
		eq("factor 1st", ScoreLogic.sameTargetFactor(1), 1.0)
		eq("factor 2nd", ScoreLogic.sameTargetFactor(2), 0.5)
		eq("factor 3rd", ScoreLogic.sameTargetFactor(3), 0.25)
		eq("factor 9th", ScoreLogic.sameTargetFactor(9), 0.25)
		local tracker = {}
		eq("t=0 -> 1.0", (ScoreLogic.registerSameTarget(tracker, "B", 0)), 1.0)
		eq("t=5 -> 0.5", (ScoreLogic.registerSameTarget(tracker, "B", 5)), 0.5)
		eq("t=14.5 -> 0.25 (window from last hit)", (ScoreLogic.registerSameTarget(tracker, "B", 14.5)), 0.25)
		eq("other target -> 1.0", (ScoreLogic.registerSameTarget(tracker, "C", 15)), 1.0)
		eq("exactly 10s after last -> reset 1.0", (ScoreLogic.registerSameTarget(tracker, "B", 24.5)), 1.0)
		eq("9.75s after -> 0.5", (ScoreLogic.registerSameTarget(tracker, "B", 34.25)), 0.5)
	end

	H.section("ScoreLogic ボヨンパッド (§6.5, §8.1)")
	do
		local hit = ScoreLogic.newHit(1.0, 1.0, true)
		eq("pad first: 20×1.0×1.2", ScoreLogic.padPoints(hit, 1.2), 24)
		eq("pad second on same hit: 0", ScoreLogic.padPoints(hit, 1.2), 0)
		local damped = ScoreLogic.newHit(0.5, 1.0, false)
		eq("pad with damping: floor(20×0.5×1.0)", ScoreLogic.padPoints(damped, 1.0), 10)
		eq("target 30×1.4", ScoreLogic.targetPoints(1.4), 42)
	end

	H.section("ScoreLogic プレイヤー集計")
	do
		local a = ScoreLogic.newPlayerStats()
		local hit1, r1 = ScoreLogic.onHit(a, "B", 0, false)
		check("first hit: 10, combo 1", r1.points == 10 and r1.combo == 1 and a.hits == 1)
		local _, r2 = ScoreLogic.onHit(a, "C", 1, false)
		check("other target within 3s: combo 2 ×1.2 -> 12", r2.combo == 2 and r2.points == 12)
		local hit3, r3 = ScoreLogic.onHit(a, "B", 2, false)
		check("same target 2nd: ×0.5, combo stays 2", r3.combo == 2 and r3.multiplier == 1.2 and r3.points == 6)
		check("damped hit not combo-counted", not hit3.comboCounts and a.combo.count == 2)
		eq("score so far", a.score, 28)
		local pd = ScoreLogic.onDistance(a, hit1, 22)
		eq("hit1 distance 20 pts at ×1.0", pd, 20)
		eq("longest distance", a.longestDistance, 22)
		local pad = ScoreLogic.onPad(a, hit3, 3) :: ScoreLogic.EventResult
		check("pad from damped hit: no combo increase", pad.combo == 2 and a.combo.count == 2)
		eq("pad points floor(20×0.5×1.2)", pad.points, 12)
		check("pad again -> nil", ScoreLogic.onPad(a, hit3, 3.5) == nil)
		eq("gimmickScores 1", a.gimmickScores, 1)
		local ring = ScoreLogic.onRingOut(a, hit1)
		eq("hit1 ring-out top-up (75−20)", ring, 55)
		eq("ringOuts 1", a.ringOuts, 1)
		ScoreLogic.onRingOut(a, hit1)
		eq("ringOuts not double counted", a.ringOuts, 1)
		local t = ScoreLogic.onTarget(a, 4)
		check("target counts for combo (3)", t.combo == 3 and t.points == 42)
		eq("gimmickScores 2", a.gimmickScores, 2)

		-- 放置中の相手: 点0、命中数に数えない、コンボも変えない
		local b = ScoreLogic.newPlayerStats()
		local idleHit, ri = ScoreLogic.onHit(b, "Z", 0, true)
		check("idle victim: 0 pts, no hit counted", ri.points == 0 and b.hits == 0 and b.combo.count == 0)
		eq("idle ring-out gives 0", ScoreLogic.onRingOut(b, idleHit), 0)
		eq("idle ring-out not counted", b.ringOuts, 0)
		check("idle pad -> nil", ScoreLogic.onPad(b, idleHit, 1) == nil)
		check("idle detection 20s", ScoreLogic.isIdle(0, 20) and not ScoreLogic.isIdle(0, 19.9))

		local c = ScoreLogic.newPlayerStats()
		c.score = 15
		eq("onSelfFall returns delta", ScoreLogic.onSelfFall(c), -15)
		eq("score floored at 0", c.score, 0)
		check("combo untouched by self fall", c.combo.count == 0 and ComboLogic.current(c.combo, 0) == 0)
	end

	H.section("ScoreLogic 2人戦（§6.3 / §6.5 確定）")
	do
		eq("2p factor 1st 1.0", ScoreLogic.sameTargetFactor(1, true), 1.0)
		eq("2p factor 2nd 0.75", ScoreLogic.sameTargetFactor(2, true), 0.75)
		eq("2p factor 3rd stays 0.75", ScoreLogic.sameTargetFactor(3, true), 0.75)
		eq("2p factor 10th stays 0.75", ScoreLogic.sameTargetFactor(10, true), 0.75)
		eq("3+ factor 3rd 0.25", ScoreLogic.sameTargetFactor(3, false), 0.25)
		eq("2p window 5s", ScoreLogic.sameTargetWindow(true), 5)
		eq("3+ window 10s", ScoreLogic.sameTargetWindow(false), 10)

		local t: ScoreLogic.SameTargetTracker = {}
		ScoreLogic.registerSameTarget(t, "B", 0, true)
		local f2 = ScoreLogic.registerSameTarget(t, "B", 4.9, true)
		eq("2p within 5s -> 0.75", f2, 0.75)
		local f3, n3 = ScoreLogic.registerSameTarget(t, "B", 9.9, true)
		check("2p 5s from last hit -> reset 1.0", f3 == 1.0 and n3 == 1)

		-- 減衰したヒットもコンボに数える（2人戦）
		local s = ScoreLogic.newPlayerStats()
		local _, r1 = ScoreLogic.onHit(s, "B", 0, false, true)
		local h2, r2 = ScoreLogic.onHit(s, "B", 1, false, true)
		check("2p 2nd hit on same target: combo 2 ×1.2", r2.combo == 2 and r2.multiplier == 1.2)
		check("2p 2nd hit counts for combo", h2.comboCounts and h2.factor == 0.75)
		eq("2p 2nd hit points floor(10×0.75×1.2)=9", r2.points, 9)
		eq("2p 1st hit 10", r1.points, 10)
		local _, r3 = ScoreLogic.onHit(s, "B", 2, false, true)
		local _, r4 = ScoreLogic.onHit(s, "B", 3, false, true)
		local _, r5 = ScoreLogic.onHit(s, "B", 4, false, true)
		check("2p combo 3 ×1.4", r3.combo == 3 and r3.multiplier == 1.4)
		check("2p combo 4 capped ×1.5", r4.combo == 4 and r4.multiplier == 1.5)
		check("2p combo 5 capped ×1.5", r5.combo == 5 and r5.multiplier == 1.5)
		eq("2p combo 5 points floor(10×0.75×1.5)=11", r5.points, 11)
		-- 減衰した命中からのパッドもコンボに数える
		local pr = ScoreLogic.onPad(s, h2, 5, true) :: ScoreLogic.EventResult
		check("2p pad from damped hit counts combo", pr.combo == 6 and pr.multiplier == 1.5)

		-- 3人以上は従来どおり（減衰した命中はコンボを増やさない）
		local o = ScoreLogic.newPlayerStats()
		ScoreLogic.onHit(o, "B", 0, false, false)
		local oh2, or2 = ScoreLogic.onHit(o, "B", 1, false, false)
		check("3+ 2nd hit: ×0.5, combo stays 1", oh2.factor == 0.5 and not oh2.comboCounts and or2.combo == 1)
		eq("3+ 2nd hit points floor(10×0.5×1.0)=5", or2.points, 5)
		local _, or3 = ScoreLogic.onHit(o, "B", 9.9, false, false)
		eq("3+ 3rd within 10s -> ×0.25 -> 2", or3.points, 2)
	end
end
