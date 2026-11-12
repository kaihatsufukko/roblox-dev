--!strict
-- 監査 ce8ddbe の【低】: 購入で捨てたあとのすぐ保存は、人ごとの「保存待ち」の印で順番に重ならない

local H = require("./harness")
local MonetizationLogic = require("../src/shared/MonetizationLogic")

return function()
	local check, eq = H.check, H.eq

	H.section("ce8ddbe 低1: SaveGate")
	do
		local g = MonetizationLogic.newSaveGate()
		check("first request starts", MonetizationLogic.gateRequest(g) == true)
		check("request while saving does not start", MonetizationLogic.gateRequest(g) == false)
		check("more requests still do not start", MonetizationLogic.gateRequest(g) == false)
		check("finish -> exactly one more save", MonetizationLogic.gateFinish(g) == true)
		check("still saving during the extra save", MonetizationLogic.gateRequest(g) == false)
		check("finish -> one more again", MonetizationLogic.gateFinish(g) == true)
		check("finish without new request -> done", MonetizationLogic.gateFinish(g) == false)
		check("idle again -> next request starts", MonetizationLogic.gateRequest(g) == true)
		check("finish with no change -> done", MonetizationLogic.gateFinish(g) == false)

		-- 人ごとに別
		local a, b = MonetizationLogic.newSaveGate(), MonetizationLogic.newSaveGate()
		MonetizationLogic.gateRequest(a)
		check("other player's gate independent", MonetizationLogic.gateRequest(b) == true)

		-- 保存の回数: 保存中に4回頼んでも、保存は 1 + 1 回
		local c = MonetizationLogic.newSaveGate()
		local saves = 0
		if MonetizationLogic.gateRequest(c) then
			repeat
				saves += 1
				if saves == 1 then
					for _ = 1, 4 do
						MonetizationLogic.gateRequest(c)
					end
				end
			until not MonetizationLogic.gateFinish(c)
		end
		eq("4 requests during a save -> 2 saves total", saves, 2)
	end
end
