--!strict
-- ComboLogic（§6.3、§10.6）

local ComboLogic = require("../src/shared/ComboLogic")
local H = require("./harness")

return function()
	local check, eq = H.check, H.eq

	H.section("ComboLogic")
	eq("mult 1", ComboLogic.multiplierFor(1), 1.0)
	eq("mult 2", ComboLogic.multiplierFor(2), 1.2)
	eq("mult 3", ComboLogic.multiplierFor(3), 1.4)
	eq("mult 4", ComboLogic.multiplierFor(4), 1.7)
	eq("mult 5", ComboLogic.multiplierFor(5), 2.0)
	eq("mult 12 capped ×2.0", ComboLogic.multiplierFor(12), 2.0)
	eq("mult 0 -> 1.0", ComboLogic.multiplierFor(0), 1.0)

	do
		local s = ComboLogic.newState()
		local c1, m1 = ComboLogic.register(s, 10, true)
		check("first event combo 1 ×1.0", c1 == 1 and m1 == 1.0)
		local c2 = ComboLogic.register(s, 13, true)
		eq("exactly 3.0s later continues", c2, 2)
		local c3 = ComboLogic.register(s, 16.0001, true)
		eq("just over 3.0s resets to 1", c3, 1)
	end

	do
		local s = ComboLogic.newState()
		local t = 0
		local last = 0
		for _ = 1, 8 do
			local _, m = ComboLogic.register(s, t, true)
			last = m
			t += 1
		end
		eq("8 chained -> count 8", s.count, 8)
		eq("multiplier capped 2.0", last, 2.0)
		eq("maxCount tracked", s.maxCount, 8)
	end

	do
		-- 減衰した命中は増やさず、消さず、窓も延ばさない
		local s = ComboLogic.newState()
		ComboLogic.register(s, 0, true)
		ComboLogic.register(s, 1, true)
		local c, m = ComboLogic.register(s, 2, false)
		check("damped returns current (2, ×1.2)", c == 2 and m == 1.2)
		eq("damped does not increase", s.count, 2)
		eq("damped does not extend window", s.lastAt, 1)
		local c2 = ComboLogic.register(s, 4, true)
		eq("next counted event within window of last counted -> 3", c2, 3)
		local cx, mx = ComboLogic.register(s, 100, false)
		check("damped after window: shows 0 ×1.0", cx == 0 and mx == 1.0)
		eq("damped after window: does not reset state", s.count, 3)
		eq("next counted after window -> 1", (ComboLogic.register(s, 101, true)), 1)
	end

	H.section("ComboLogic 2人戦（§6.3 確定）")
	check("isTwoPlayer(2)", ComboLogic.isTwoPlayer(2))
	check("not isTwoPlayer(1/3/8)", not ComboLogic.isTwoPlayer(1) and not ComboLogic.isTwoPlayer(3) and not ComboLogic.isTwoPlayer(8))
	eq("2p mult 1", ComboLogic.multiplierFor(1, true), 1.0)
	eq("2p mult 2", ComboLogic.multiplierFor(2, true), 1.2)
	eq("2p mult 3", ComboLogic.multiplierFor(3, true), 1.4)
	eq("2p mult 4 capped ×1.5", ComboLogic.multiplierFor(4, true), 1.5)
	eq("2p mult 9 capped ×1.5", ComboLogic.multiplierFor(9, true), 1.5)
	eq("3+ players mult 4 unchanged", ComboLogic.multiplierFor(4, false), 1.7)
	do
		local s = ComboLogic.newState()
		local last = 0
		for i = 0, 5 do
			local _, m = ComboLogic.register(s, i, true, true)
			last = m
		end
		eq("2p chained 6 -> ×1.5", last, 1.5)
		eq("2p window still 3.0s", (ComboLogic.register(s, 5 + 3.0001, true, true)), 1)
	end

	do
		local s = ComboLogic.newState()
		eq("remaining empty 0", ComboLogic.remaining(s, 0), 0)
		ComboLogic.register(s, 10, true)
		check("remaining 2.0 after 1s", H.near(ComboLogic.remaining(s, 11), 2.0))
		eq("remaining 0 after expiry", ComboLogic.remaining(s, 14), 0)
	end
end
