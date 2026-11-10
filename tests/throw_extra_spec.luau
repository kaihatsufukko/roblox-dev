--!strict
-- ThrowLogic の追加分（§10.6: 上下角の制限、特殊アイテムの回数）

local GameConfig = require("../src/shared/GameConfig")
local H = require("./harness")
local ThrowConfig = require("../src/shared/ThrowConfig")
local ThrowLogic = require("../src/shared/ThrowLogic")

return function()
	local check, eq, near = H.check, H.eq, H.near

	H.section("ThrowLogic.clampPitch")
	do
		local flat = ThrowLogic.clampPitch({ x = 0, y = 0, z = -2 }) :: ThrowLogic.Vec3
		check("flat stays flat", flat ~= nil and flat.y == 0 and near(flat.z, -1))
		local up = ThrowLogic.clampPitch({ x = 1, y = 10, z = 0 }) :: ThrowLogic.Vec3
		check("steep up clamped to MaxPitch", near(up.y, GameConfig.Throw.MaxPitch) and up.x > 0)
		check("clamped is unit", near(up.x * up.x + up.y * up.y + up.z * up.z, 1, 1e-9))
		local down = ThrowLogic.clampPitch({ x = 0, y = -10, z = 1 }) :: ThrowLogic.Vec3
		check("steep down clamped to MinPitch", near(down.y, GameConfig.Throw.MinPitch) and down.z > 0)
		local inside = ThrowLogic.clampPitch({ x = 0, y = 0.5, z = math.sqrt(0.75) }) :: ThrowLogic.Vec3
		check("inside range unchanged", near(inside.y, 0.5) and near(inside.z, math.sqrt(0.75)))
		check("straight up rejected", ThrowLogic.clampPitch({ x = 0, y = 1, z = 0 }) == nil)
		check("straight down rejected", ThrowLogic.clampPitch({ x = 0, y = -1, z = 0 }) == nil)
		check("NaN rejected", ThrowLogic.clampPitch({ x = 0 / 0, y = 0, z = 1 }) == nil)
		check("non-table rejected", ThrowLogic.clampPitch("up") == nil)
		local NOW = 100
		local ok, reason = ThrowLogic.validateRelease(ThrowLogic.newState(), NOW - 0.5, { x = 0, y = 1, z = 0 }, NOW)
		check("validateRelease rejects vertical", not ok and reason == "bad_direction")
		local ok2 = ThrowLogic.validateRelease(ThrowLogic.newState(), NOW - 0.5, { x = 0, y = 5, z = 1 }, NOW)
		check("validateRelease accepts steep (clamped later)", ok2)
	end

	H.section("ThrowLogic held items")
	do
		local s = ThrowLogic.newState()
		eq("default current is Ball", ThrowLogic.currentItemId(s), "Ball")
		check("cannot pick up Ball (常備)", not ThrowLogic.pickUpItem(s, "Ball"))
		check("cannot pick up unknown", not ThrowLogic.pickUpItem(s, "Nope"))
		check("cannot pick up non-string", not ThrowLogic.pickUpItem(s, 5))
		check("pick up Crate", ThrowLogic.pickUpItem(s, "Crate"))
		eq("current is Crate", ThrowLogic.currentItemId(s), "Crate")
		eq("Crate uses 2", s.heldUses, 2)
		ThrowLogic.consumeHeldUse(s, "Crate")
		eq("Crate uses 1", s.heldUses, 1)
		eq("still Crate", ThrowLogic.currentItemId(s), "Crate")
		ThrowLogic.consumeHeldUse(s, "Crate")
		eq("uses 0 -> back to Ball", ThrowLogic.currentItemId(s), "Ball")
		check("held cleared", s.heldItemId == nil and s.heldUses == 0)
		ThrowLogic.consumeHeldUse(s, "Ball")
		eq("throwing Ball does not go negative", s.heldUses, 0)

		ThrowLogic.pickUpItem(s, "Bouncer")
		ThrowLogic.consumeHeldUse(s, "Bouncer")
		eq("Bouncer 3 -> 2", s.heldUses, 2)
		ThrowLogic.pickUpItem(s, "Barrel")
		check("swap discards remaining (Barrel 2)", s.heldItemId == "Barrel" and s.heldUses == 2)
		ThrowLogic.consumeHeldUse(s, "Bouncer")
		eq("consuming another id does nothing", s.heldUses, 2)
		ThrowLogic.pickUpItem(s, "BeachBall")
		eq("BeachBall uses 3", s.heldUses, 3)
		ThrowLogic.clearHeldItem(s)
		eq("clear -> Ball", ThrowLogic.currentItemId(s), "Ball")

		-- 検証とクールダウンは今投げる物で判定
		local c = ThrowLogic.newState()
		ThrowLogic.pickUpItem(c, "Crate")
		local crate = ThrowConfig.getItem("Crate") :: ThrowConfig.ItemDef
		ThrowLogic.recordThrow(c, ThrowLogic.currentItemId(c), 10)
		check("crate cooldown applied", c.cooldownUntil == 10 + crate.cooldown)
	end
end
