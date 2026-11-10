--!strict
-- KnockbackLogic / ArenaLogic（§5.2、§5.4）

local ArenaLogic = require("../src/shared/ArenaLogic")
local GameConfig = require("../src/shared/GameConfig")
local H = require("./harness")
local KnockbackLogic = require("../src/shared/KnockbackLogic")

return function()
	local check, eq, near = H.check, H.eq, H.near

	H.section("KnockbackLogic")
	do
		eq("k full speed = 1", KnockbackLogic.strengthFactor("Ball", 120), 1)
		eq("k over speed capped 1", KnockbackLogic.strengthFactor("Ball", 500), 1)
		eq("k half = 0.5", KnockbackLogic.strengthFactor("Ball", 60), 0.5)
		eq("k slow -> min 0.3", KnockbackLogic.strengthFactor("Ball", 5), 0.3)
		eq("k NaN -> 0.3", KnockbackLogic.strengthFactor("Ball", 0 / 0), 0.3)

		local kb = KnockbackLogic.compute("Crate", 80, { x = 3, y = -5, z = 4 }, { x = 1, y = 0, z = 0 }) :: KnockbackLogic.Knockback
		check("crate horizontal 90 along travel", near(kb.velocity.x, 0.6 * 90) and near(kb.velocity.z, 0.8 * 90))
		eq("crate upward 40", kb.velocity.y, 40)
		eq("crate ragdoll 1.8", kb.ragdollTime, 1.8)

		local slow = KnockbackLogic.compute("Ball", 36, { x = 0, y = 0, z = -1 }, { x = 1, y = 0, z = 0 }) :: KnockbackLogic.Knockback
		check("ball k=0.3: horizontal 16.5, up 9", near(slow.velocity.z, -55 * 0.3) and near(slow.velocity.y, 30 * 0.3))

		local vertical = KnockbackLogic.compute("BeachBall", 75, { x = 0, y = -1, z = 0 }, { x = 0, y = 0, z = 2 }) :: KnockbackLogic.Knockback
		check("vertical travel uses fallback dir", near(vertical.velocity.z, 30) and near(vertical.velocity.x, 0))
		local none = KnockbackLogic.compute("Ball", 120, { x = 0, y = 1, z = 0 }, { x = 0, y = 0, z = 0 }) :: KnockbackLogic.Knockback
		check("no direction at all -> +Z", near(none.velocity.z, 55))
		eq("unknown item -> nil", KnockbackLogic.compute("Nope", 1, { x = 1, y = 0, z = 0 }, { x = 1, y = 0, z = 0 }), nil)
	end

	H.section("ArenaLogic")
	do
		local b = ArenaLogic.newBounds({ x = 10, y = 5, z = -10 }, 100, 60)
		eq("killY = floor - 30", b.killY, 5 + GameConfig.Arena.KillYOffset)
		eq("radius = shorter half", ArenaLogic.radius(b), 30)
		local wx, wz = ArenaLogic.relativeToWorld(b, { x = 0.5, z = -1 })
		check("relative -> world", wx == 35 and wz == -40)
		check("center not ring-out", not ArenaLogic.isRingOut(b, { x = 10, y = 6, z = -10 }))
		check("below killY ring-out", ArenaLogic.isRingOut(b, { x = 10, y = b.killY - 0.01, z = -10 }))
		check("at killY not ring-out", not ArenaLogic.isRingOut(b, { x = 10, y = b.killY, z = -10 }))
		local margin = GameConfig.Arena.OutOfBoundsMargin
		check("outside by < margin ok", not ArenaLogic.isRingOut(b, { x = 10 + 50 + margin - 0.1, y = 6, z = -10 }))
		check("outside by margin ring-out", ArenaLogic.isRingOut(b, { x = 10 + 50 + margin, y = 6, z = -10 }))
		check("NaN position ring-out", ArenaLogic.isRingOut(b, { x = 0 / 0, y = 0, z = 0 }))
		eq("horizontal distance ignores y", ArenaLogic.horizontalDistance({ x = 0, y = 100, z = 0 }, { x = 3, y = 0, z = 4 }), 5)
	end
end
