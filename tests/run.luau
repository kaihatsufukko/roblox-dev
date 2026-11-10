--!strict
-- Minimal Lune test runner for pure shared modules.
-- Usage: lune run tests/run

local process = require("@lune/process")
local MathUtil = require("../src/shared/MathUtil")
local ThrowConfig = require("../src/shared/ThrowConfig")
local ThrowLogic = require("../src/shared/ThrowLogic")

local passed = 0
local failed = 0

local function check(name: string, condition: boolean, detail: string?)
	if condition then
		passed += 1
		print(`  ✓ {name}`)
	else
		failed += 1
		local extra = if detail then ` — {detail}` else ""
		print(`  ✗ {name}{extra}`)
	end
end

print("MathUtil")
check("clamp mid", MathUtil.clamp(5, 0, 10) == 5)
check("clamp low", MathUtil.clamp(-3, 0, 10) == 0)
check("clamp high", MathUtil.clamp(99, 0, 10) == 10)
check("lerp mid", MathUtil.lerp(0, 10, 0.5) == 5)
check("lerp start", MathUtil.lerp(2, 8, 0) == 2)
check("lerp end", MathUtil.lerp(2, 8, 1) == 8)
check("round positive", MathUtil.round(1.5) == 2)
check("round negative", MathUtil.round(-1.5) == -2)

local function near(a: number, b: number): boolean
	return math.abs(a - b) < 1e-9
end

local NAN = 0 / 0
local INF = math.huge

print("ThrowConfig")
check("MinPower is 0.2", ThrowConfig.MinPower == 0.2)
check("MaxPower is 1", ThrowConfig.MaxPower == 1)
check("Ball exists", ThrowConfig.getItem("Ball") ~= nil)
check("DefaultItemId exists", ThrowConfig.getItem(ThrowConfig.DefaultItemId) ~= nil)
check("getItem unknown", ThrowConfig.getItem("Nope") == nil)
check("getItem non-string", ThrowConfig.getItem(123) == nil)
do
	local allOk = true
	local detail = ""
	for _, id in ThrowConfig.ItemOrder do
		local item = ThrowConfig.getItem(id)
		if
			not item
			or item.id ~= id
			or item.size <= 0
			or item.density <= 0
			or item.baseSpeed <= 0
			or item.maxSpeed < item.baseSpeed
			or item.cooldown < 0
		then
			allOk = false
			detail = id
		end
	end
	local orderCount = #ThrowConfig.ItemOrder
	local itemCount = 0
	for _ in ThrowConfig.Items do
		itemCount += 1
	end
	check("all items well-formed", allOk, detail)
	check("ItemOrder covers Items", orderCount == itemCount, `{orderCount} vs {itemCount}`)
end
check("limits positive", ThrowConfig.MaxProjectilesPerPlayer > 0 and ThrowConfig.ProjectileLifetime > 0)

print("ThrowLogic.powerFromCharge")
check("charge 0 -> min", ThrowLogic.powerFromCharge(0) == ThrowConfig.MinPower)
check("charge negative -> min", ThrowLogic.powerFromCharge(-5) == ThrowConfig.MinPower)
check("charge max -> max", ThrowLogic.powerFromCharge(ThrowConfig.MaxChargeTime) == ThrowConfig.MaxPower)
check("charge over -> max", ThrowLogic.powerFromCharge(ThrowConfig.MaxChargeTime * 10) == ThrowConfig.MaxPower)
check("charge half -> mid", near(ThrowLogic.powerFromCharge(ThrowConfig.MaxChargeTime / 2), 0.6))
check("charge NaN -> min", ThrowLogic.powerFromCharge(NAN) == ThrowConfig.MinPower)
check("charge inf -> max", ThrowLogic.powerFromCharge(INF) == ThrowConfig.MaxPower)
check("charge -inf -> min", ThrowLogic.powerFromCharge(-INF) == ThrowConfig.MinPower)

print("ThrowLogic.computeSpeed")
local ball = ThrowConfig.getItem("Ball") :: ThrowConfig.ItemDef
check("min power -> baseSpeed", ThrowLogic.computeSpeed("Ball", ThrowConfig.MinPower) == ball.baseSpeed)
check("max power -> maxSpeed", ThrowLogic.computeSpeed("Ball", ThrowConfig.MaxPower) == ball.maxSpeed)
check("mid power -> mid speed", near(ThrowLogic.computeSpeed("Ball", 0.6), (ball.baseSpeed + ball.maxSpeed) / 2))
check("over power clamped", ThrowLogic.computeSpeed("Ball", 99) == ball.maxSpeed)
check("NaN power -> baseSpeed", ThrowLogic.computeSpeed("Ball", NAN) == ball.baseSpeed)
check("unknown item -> 0", ThrowLogic.computeSpeed("Nope", 1) == 0)

print("ThrowLogic.normalizeDirection")
do
	local n = ThrowLogic.normalizeDirection({ x = 3, y = 0, z = 4 })
	check("normalize 3,0,4", near(n.x, 0.6) and n.y == 0 and near(n.z, 0.8))
	local u = ThrowLogic.normalizeDirection({ x = 0, y = -10, z = 0 })
	check("normalize axis", u.x == 0 and u.y == -1 and u.z == 0)
	local z = ThrowLogic.normalizeDirection({ x = 0, y = 0, z = 0 })
	check("normalize zero -> zero", z.x == 0 and z.y == 0 and z.z == 0)
	local big = ThrowLogic.normalizeDirection({ x = 1e200, y = 1e200, z = 0 })
	check("normalize overflow -> zero", big.x == 0 and big.y == 0 and big.z == 0)
end

print("ThrowLogic.validateRequest")
local DIR = { x = 0, y = 0.2, z = -1 }
local function req(itemId: any, power: any, direction: any): ThrowLogic.ThrowRequest
	return { itemId = itemId, power = power, direction = direction }
end
local function reasonOf(r: ThrowLogic.ThrowRequest, state: ThrowLogic.ThrowState?, now: number?): string?
	local ok, reason = ThrowLogic.validateRequest(r, state or ThrowLogic.newState(), now or 100)
	return if ok then "ok" else reason
end

check("valid request", reasonOf(req("Ball", 0.5, DIR)) == "ok")
check("valid min power", reasonOf(req("Ball", ThrowConfig.MinPower, DIR)) == "ok")
check("valid max power", reasonOf(req("Ball", ThrowConfig.MaxPower, DIR)) == "ok")
check("non-table request", reasonOf(("x" :: any) :: ThrowLogic.ThrowRequest) == "bad_request")

check("unknown itemId", reasonOf(req("Nope", 0.5, DIR)) == "unknown_item")
check("nil itemId", reasonOf(req(nil, 0.5, DIR)) == "unknown_item")
check("numeric itemId", reasonOf(req(1, 0.5, DIR)) == "unknown_item")
check("table itemId", reasonOf(req({}, 0.5, DIR)) == "unknown_item")

check("power NaN", reasonOf(req("Ball", NAN, DIR)) == "bad_power")
check("power inf", reasonOf(req("Ball", INF, DIR)) == "bad_power")
check("power -inf", reasonOf(req("Ball", -INF, DIR)) == "bad_power")
check("power string", reasonOf(req("Ball", "1", DIR)) == "bad_power")
check("power nil", reasonOf(req("Ball", nil, DIR)) == "bad_power")
check("power too low", reasonOf(req("Ball", 0.1, DIR)) == "power_out_of_range")
check("power zero", reasonOf(req("Ball", 0, DIR)) == "power_out_of_range")
check("power too high", reasonOf(req("Ball", 1.01, DIR)) == "power_out_of_range")

check("dir zero vector", reasonOf(req("Ball", 0.5, { x = 0, y = 0, z = 0 })) == "bad_direction")
check("dir tiny vector", reasonOf(req("Ball", 0.5, { x = 1e-9, y = 0, z = 0 })) == "bad_direction")
check("dir NaN", reasonOf(req("Ball", 0.5, { x = NAN, y = 0, z = 1 })) == "bad_direction")
check("dir inf", reasonOf(req("Ball", 0.5, { x = INF, y = 0, z = 1 })) == "bad_direction")
check("dir overflow magnitude", reasonOf(req("Ball", 0.5, { x = 1e200, y = 1e200, z = 0 })) == "bad_direction")
check("dir string component", reasonOf(req("Ball", 0.5, { x = "1", y = 0, z = 0 })) == "bad_direction")
check("dir missing component", reasonOf(req("Ball", 0.5, { x = 1, y = 0 })) == "bad_direction")
check("dir string", reasonOf(req("Ball", 0.5, "forward")) == "bad_direction")
check("dir nil", reasonOf(req("Ball", 0.5, nil)) == "bad_direction")
check("dir array form", reasonOf(req("Ball", 0.5, { 1, 0, 0 })) == "bad_direction")

do
	local state = ThrowLogic.newState()
	local t0 = 100
	check("first throw ok", reasonOf(req("Ball", 0.5, DIR), state, t0) == "ok")
	ThrowLogic.recordThrow(state, "Ball", t0)
	check("activeCount incremented", state.activeCount == 1)
	check("during cooldown", reasonOf(req("Ball", 0.5, DIR), state, t0 + ball.cooldown / 2) == "cooldown")
	check("cooldown ends", reasonOf(req("Ball", 0.5, DIR), state, t0 + ball.cooldown) == "ok")
end

do
	local state = ThrowLogic.newState()
	local t = 0
	for _ = 1, ThrowConfig.MaxProjectilesPerPlayer do
		t += ball.cooldown + 1
		ThrowLogic.recordThrow(state, "Ball", t)
	end
	local later = t + ball.cooldown + 1
	check("at limit rejected", reasonOf(req("Ball", 0.5, DIR), state, later) == "too_many_projectiles")
	state.activeCount += 1
	check("over limit rejected", reasonOf(req("Ball", 0.5, DIR), state, later) == "too_many_projectiles")
	state.activeCount -= 1
	ThrowLogic.releaseProjectile(state)
	check("after release ok", reasonOf(req("Ball", 0.5, DIR), state, later) == "ok")
	local empty = ThrowLogic.newState()
	ThrowLogic.releaseProjectile(empty)
	check("release never negative", empty.activeCount == 0)
end

print("ThrowLogic.spawnOffset")
check("spawn within max distance", ThrowLogic.spawnOffset("Ball") <= ThrowConfig.MaxThrowDistanceFromCharacter)
check("spawn clears ball radius", ThrowLogic.spawnOffset("Ball") > ball.size / 2)

print("")
print(`Results: {passed} passed, {failed} failed`)

if failed > 0 then
	process.exit(1)
end
