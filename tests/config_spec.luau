--!strict
-- Config の値が spec（§7.1, §7.2）の表どおりか

local GameConfig = require("../src/shared/GameConfig")
local H = require("./harness")
local ThrowConfig = require("../src/shared/ThrowConfig")

return function()
	local check, eq = H.check, H.eq

	H.section("ThrowConfig.Items = spec §7.1")
	-- id, shape, size, density, elasticity, friction, color, baseSpeed, maxSpeed, cooldown
	local expected = {
		{ "Ball", "Ball", 2, 0.7, 0.5, 0.3, "Bright red", 40, 120, 0.5 },
		{ "Bouncer", "Ball", 1.5, 0.3, 0.95, 0.1, "Lime green", 50, 130, 0.7 },
		{ "BeachBall", "Ball", 4, 0.05, 0.7, 0.5, "Bright yellow", 35, 75, 0.8 },
		{ "Barrel", "Cylinder", 2.5, 0.6, 0.2, 0.4, "Bright orange", 35, 90, 1.1 },
		{ "Crate", "Block", 3, 1.0, 0.1, 0.8, "Reddish brown", 30, 80, 1.4 },
	}
	for i, row in expected do
		local item = ThrowConfig.getItem(row[1])
		local ok = item ~= nil
			and item.shape == row[2]
			and item.size == row[3]
			and item.density == row[4]
			and item.elasticity == row[5]
			and item.friction == row[6]
			and item.color == row[7]
			and item.baseSpeed == row[8]
			and item.maxSpeed == row[9]
			and item.cooldown == row[10]
		check(`{row[1]} matches spec`, ok)
		eq(`ItemOrder[{i}]`, ThrowConfig.ItemOrder[i], row[1])
	end

	H.section("GameConfig.ItemRules = spec §7.2")
	-- id, knockback, upward, ragdoll, maxVictims, uses, weight
	local rules = {
		{ "Ball", 55, 30, 1.2, 1, nil, 0 },
		{ "Bouncer", 35, 25, 0.8, 2, 3, 30 },
		{ "BeachBall", 30, 45, 1.0, 1, 3, 30 },
		{ "Barrel", 60, 20, 1.4, 3, 2, 20 },
		{ "Crate", 90, 40, 1.8, 1, 2, 20 },
	}
	for _, row in rules do
		local r = GameConfig.getItemRule(row[1])
		local ok = r ~= nil
			and r.knockback == row[2]
			and r.upward == row[3]
			and r.ragdollTime == row[4]
			and r.maxVictims == row[5]
			and r.usesPerPickup == row[6]
			and r.spawnWeight == row[7]
		check(`{row[1]} rule matches spec`, ok)
	end
	check("every item has a rule", (function()
		for _, id in ThrowConfig.ItemOrder do
			if GameConfig.getItemRule(id) == nil then
				return false
			end
		end
		return true
	end)())
	check("cast shape: Barrel/Crate block, balls sphere", GameConfig.ItemRules.Barrel.castShape == "Block"
		and GameConfig.ItemRules.Crate.castShape == "Block"
		and GameConfig.ItemRules.Ball.castShape == "Sphere"
		and GameConfig.ItemRules.Bouncer.castShape == "Sphere"
		and GameConfig.ItemRules.BeachBall.castShape == "Sphere")
	eq("MaxChargeTime 1.5s", ThrowConfig.MaxChargeTime, 1.5)
	eq("item spawn points 8", #GameConfig.Arena.ItemSpawnPoints, GameConfig.ItemSpawn.PointCount)
	eq("1 cycle 98s", GameConfig.Round.IntermissionTime + GameConfig.Round.CountdownTime + GameConfig.Round.RoundTime + GameConfig.Round.ResultsTime, 98)

	-- T28: GameConfig.Tutorial の値の形（docs/tutorial-spec.md §11.3）
	H.section("GameConfig.Tutorial（T28）")
	do
		local t = GameConfig.Tutorial
		for _, key in {
			"Parts",
			"VeteranRounds",
			"ShowDelay",
			"MinOpenSeconds",
			"MaxAutoTries",
			"HintRounds",
			"HintSeconds",
			"HintGap",
			"HintMaxPerRound",
			"IdleHintSeconds",
			"IdleHintStopThrows",
			"PickupHintSeconds",
			"WeakChargeAlpha",
			"WeakChargeCount",
			"GoodChargeAlpha",
			"GoQuietSeconds",
		} do
			local v = (t :: any)[key]
			check(`T28 {key} は正の数`, type(v) == "number" and v == v and v > 0 and v < math.huge)
		end
		eq("T28 Parts 2", t.Parts, 2)
		check("T28 Parts は整数", math.floor(t.Parts) == t.Parts)
		check("T28 MinOpenSeconds < IntermissionTime", t.MinOpenSeconds < GameConfig.Round.IntermissionTime)
		check("T28 HintMaxPerRound >= 1", t.HintMaxPerRound >= 1)
		check("T28 WeakChargeAlpha < GoodChargeAlpha <= 1", t.WeakChargeAlpha < t.GoodChargeAlpha and t.GoodChargeAlpha <= 1)
		check("T28 HintSeconds < HintGap", t.HintSeconds < t.HintGap)
		check("T28 StudioAutoShow is boolean", type(t.StudioAutoShow) == "boolean")
		check(
			"ResendSeconds はレート制限の間隔より長い",
			type(t.ResendSeconds) == "number" and t.ResendSeconds > 1 / GameConfig.RateLimits.TutorialDone + 0.1
		)
		check("T28 RateLimits.TutorialDone > 0", type(GameConfig.RateLimits.TutorialDone) == "number" and GameConfig.RateLimits.TutorialDone > 0)
	end
end
