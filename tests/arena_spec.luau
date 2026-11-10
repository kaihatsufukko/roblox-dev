--!strict
-- アリーナの確定値（§5.4 / §5.5）と、出現位置・パッドが範囲内か、投げる位置のチェック（§11）

local ArenaLogic = require("../src/shared/ArenaLogic")
local GameConfig = require("../src/shared/GameConfig")
local H = require("./harness")

return function()
	local check, eq = H.check, H.eq
	local cfg = GameConfig.Arena

	H.section("GameConfig.Arena 確定値（§5.5）")
	check("Center (-363, 9.2, 73)", cfg.Center.x == -363 and cfg.Center.y == 9.2 and cfg.Center.z == 73)
	eq("HalfSize 70", cfg.HalfSize, 70)
	eq("FloorY 9.2", cfg.FloorY, 9.2)
	eq("OutOfBoundsMargin 40", cfg.OutOfBoundsMargin, 40)
	local b = ArenaLogic.defaultBounds()
	check("KillY -20.8", H.near(b.killY, -20.8))
	check("bounds half 70×70", b.halfX == 70 and b.halfZ == 70)

	H.section("出現位置・パッド・まとが範囲内")
	local function inside(list: { { x: number, z: number } }): boolean
		for _, p in list do
			if math.abs(p.x) > 1 or math.abs(p.z) > 1 then
				return false
			end
			local x, z = ArenaLogic.relativeToWorld(b, p)
			if not ArenaLogic.canThrowFrom(b, { x = x, y = cfg.FloorY + cfg.SpawnHeight, z = z }) then
				return false
			end
		end
		return true
	end
	check("SpawnPoints inside", inside(cfg.SpawnPoints))
	check("ItemSpawnPoints inside", inside(cfg.ItemSpawnPoints))
	eq("8 player spawn points", #cfg.SpawnPoints, 8)
	local pad = GameConfig.Gimmick.BouncePad
	check(
		"BouncePads (center + radius) inside",
		ArenaLogic.radius(b) * pad.RadiusFraction + pad.Diameter / 2 <= ArenaLogic.radius(b)
	)
	local target = GameConfig.Gimmick.Target
	check(
		"Target area inside",
		ArenaLogic.radius(b) * target.AreaFraction + target.Diameter / 2 <= ArenaLogic.radius(b)
	)

	H.section("場外（端から水平 40）")
	local c = cfg.Center
	check("center not ring-out", not ArenaLogic.isRingOut(b, { x = c.x, y = 10, z = c.z }))
	check("edge +39.9 not ring-out", not ArenaLogic.isRingOut(b, { x = c.x + 70 + 39.9, y = 10, z = c.z }))
	check("edge +40 ring-out", ArenaLogic.isRingOut(b, { x = c.x + 70 + 40, y = 10, z = c.z }))
	check("below KillY ring-out", ArenaLogic.isRingOut(b, { x = c.x, y = -20.9, z = c.z }))
	check("at KillY not ring-out", not ArenaLogic.isRingOut(b, { x = c.x, y = -20.8, z = c.z }))

	H.section("ArenaLogic.canThrowFrom（§11）")
	check("center ok", ArenaLogic.canThrowFrom(b, { x = c.x, y = 12, z = c.z }))
	check("edge exactly ok", ArenaLogic.canThrowFrom(b, { x = c.x + 70, y = 12, z = c.z - 70 }))
	check("just outside x rejected", not ArenaLogic.canThrowFrom(b, { x = c.x + 70.01, y = 12, z = c.z }))
	check("just outside z rejected", not ArenaLogic.canThrowFrom(b, { x = c.x, y = 12, z = c.z - 70.01 }))
	check("too low rejected", not ArenaLogic.canThrowFrom(b, { x = c.x, y = cfg.FloorY - cfg.ThrowMinYBelowFloor - 0.01, z = c.z }))
	check("too high rejected", not ArenaLogic.canThrowFrom(b, { x = c.x, y = cfg.FloorY + cfg.ThrowMaxYAboveFloor + 0.01, z = c.z }))
	check("NaN rejected", not ArenaLogic.canThrowFrom(b, { x = 0 / 0, y = 12, z = c.z }))
	check("inf rejected", not ArenaLogic.canThrowFrom(b, { x = c.x, y = math.huge, z = c.z }))
end
