--!strict
-- RankLogic（§3.5、§10.6）

local H = require("./harness")
local RankLogic = require("../src/shared/RankLogic")

return function()
	local check, eq = H.check, H.eq

	H.section("RankLogic")
	do
		local r = RankLogic.rank({
			{ key = "low", score = 10, ringOuts = 5, hits = 9 },
			{ key = "top", score = 300, ringOuts = 0, hits = 0 },
			{ key = "mid", score = 200, ringOuts = 0, hits = 0 },
		})
		check("score order", r[1].key == "top" and r[2].key == "mid" and r[3].key == "low")
		check("ranks 1,2,3", r[1].rank == 1 and r[2].rank == 2 and r[3].rank == 3)
	end
	do
		local r = RankLogic.rank({
			{ key = "a", score = 100, ringOuts = 1, hits = 9 },
			{ key = "b", score = 100, ringOuts = 2, hits = 1 },
		})
		check("tie -> more ring-outs wins", r[1].key == "b" and r[1].rank == 1 and r[2].rank == 2)
	end
	do
		local r = RankLogic.rank({
			{ key = "a", score = 100, ringOuts = 1, hits = 3 },
			{ key = "b", score = 100, ringOuts = 1, hits = 7 },
		})
		check("tie -> more hits wins", r[1].key == "b" and r[2].rank == 2)
	end
	do
		local r = RankLogic.rank({
			{ key = "d", score = 50, ringOuts = 0, hits = 1 },
			{ key = "a", score = 100, ringOuts = 1, hits = 3 },
			{ key = "b", score = 100, ringOuts = 1, hits = 3 },
			{ key = "c", score = 80, ringOuts = 0, hits = 0 },
		})
		check("full tie -> same rank 1,1", r[1].rank == 1 and r[2].rank == 1)
		eq("next rank skipped -> 3", r[3].rank, 3)
		eq("then 4", r[4].rank, 4)
		eq("rankOf b", RankLogic.rankOf(r, "b"), 1)
		eq("rankOf d", RankLogic.rankOf(r, "d"), 4)
		eq("rankOf missing", RankLogic.rankOf(r, "zz"), nil)
	end
	do
		local r = RankLogic.rank({
			{ key = "a", score = 0, ringOuts = 0, hits = 0 },
			{ key = "b", score = 0, ringOuts = 0, hits = 0 },
			{ key = "c", score = 0, ringOuts = 0, hits = 0 },
		})
		check("all tied -> all rank 1", r[1].rank == 1 and r[2].rank == 1 and r[3].rank == 1)
		eq("empty -> empty", #RankLogic.rank({}), 0)
	end
	do
		local input = { { key = "x", score = 1, ringOuts = 0, hits = 0 } }
		RankLogic.rank(input)
		eq("input not mutated", input[1].key, "x")
	end
end
