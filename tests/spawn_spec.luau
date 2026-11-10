--!strict
-- SpawnLogic（§4.4、§10.6）

local GameConfig = require("../src/shared/GameConfig")
local H = require("./harness")
local SpawnLogic = require("../src/shared/SpawnLogic")

return function()
	local check, eq = H.check, H.eq

	H.section("SpawnLogic.pickWeighted / pickItem")
	do
		local w = { { id = "A", weight = 0 }, { id = "B", weight = 1 }, { id = "C", weight = 3 } }
		eq("r=0 -> first positive", SpawnLogic.pickWeighted(w, 0), "B")
		eq("r=0.249 -> B", SpawnLogic.pickWeighted(w, 0.249), "B")
		eq("r=0.25 -> C", SpawnLogic.pickWeighted(w, 0.25), "C")
		eq("r=1 -> last", SpawnLogic.pickWeighted(w, 1), "C")
		eq("all zero -> nil", SpawnLogic.pickWeighted({ { id = "A", weight = 0 } }, 0.5), nil)

		local counts: { [string]: number } = {}
		local n = 1000
		for i = 0, n - 1 do
			local id = SpawnLogic.pickItem((i + 0.5) / n) :: string
			counts[id] = (counts[id] or 0) + 1
		end
		eq("Ball (weight 0) never spawns", counts.Ball, nil)
		check("weights 30/30/20/20", counts.Bouncer == 300 and counts.BeachBall == 300 and counts.Barrel == 200 and counts.Crate == 200)

		local a = SpawnLogic.pickItem(0.4242)
		local b = SpawnLogic.pickItem(0.4242)
		check("same r -> same result (reproducible)", a == b and a ~= nil)
	end

	H.section("SpawnLogic.choosePoint")
	do
		eq("free point chosen", SpawnLogic.choosePoint(3, { [1] = true, [3] = true }, nil, 0.9), 2)
		eq("avoids last used", SpawnLogic.choosePoint(3, {}, 2, 0.5), 3)
		check("avoids last used (r=0)", SpawnLogic.choosePoint(3, {}, 2, 0) == 1)
		eq("only last used free -> use it", SpawnLogic.choosePoint(2, { [1] = true }, 2, 0.5), 2)
		eq("all occupied -> nil", SpawnLogic.choosePoint(2, { [1] = true, [2] = true }, nil, 0.5), nil)
		eq("r=0.9999 in range", SpawnLogic.choosePoint(8, {}, nil, 0.9999), 8)
	end

	H.section("SpawnLogic.canSpawn / interval")
	check("max on field 5", SpawnLogic.canSpawn(4) and not SpawnLogic.canSpawn(GameConfig.ItemSpawn.MaxOnField))
	eq("2 players 8s", SpawnLogic.interval(2, false), 8)
	eq("2 players last spurt 4s", SpawnLogic.interval(2, true), 4)
	eq("4 players 6s", SpawnLogic.interval(4, false), 6)
	eq("4 players last spurt 3s", SpawnLogic.interval(4, true), 3)
	eq("8 players 4s", SpawnLogic.interval(8, false), 4)
	eq("8 players last spurt 2s", SpawnLogic.interval(8, true), 2)
	eq("3 players 7s (interpolated)", SpawnLogic.interval(3, false), 7)
	eq("5 players 5.5s", SpawnLogic.interval(5, false), 5.5)
	eq("6 players 5s", SpawnLogic.interval(6, false), 5)
	eq("7 players 4.5s", SpawnLogic.interval(7, false), 4.5)
	eq("1 player -> 8s (clamped)", SpawnLogic.interval(1, false), 8)
	eq("12 players -> 4s (clamped)", SpawnLogic.interval(12, false), 4)
end
