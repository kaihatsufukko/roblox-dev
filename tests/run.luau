--!strict
-- Minimal Lune test runner for pure shared modules.
-- Usage: lune run tests/run

local process = require("@lune/process")
local Harness = require("./harness")
local MathUtil = require("../src/shared/MathUtil")
local ThrowConfig = require("../src/shared/ThrowConfig")
local ThrowLogic = require("../src/shared/ThrowLogic")

local check = Harness.check

print("MathUtil")
check("clamp mid", MathUtil.clamp(5, 0, 10) == 5)
check("clamp low", MathUtil.clamp(-3, 0, 10) == 0)
check("clamp high", MathUtil.clamp(99, 0, 10) == 10)
check("lerp mid", MathUtil.lerp(0, 10, 0.5) == 5)
check("lerp start", MathUtil.lerp(2, 8, 0) == 2)
check("lerp end", MathUtil.lerp(2, 8, 1) == 8)
check("round positive", MathUtil.round(1.5) == 2)
check("round negative", MathUtil.round(-1.5) == -2)
check("clamp lo > hi errors", not pcall(MathUtil.clamp, 5, 10, 0))
check("round 0.49999999999999994 -> 0", MathUtil.round(0.49999999999999994) == 0)
check("round 2^52+1 exact", MathUtil.round(2 ^ 52 + 1) == 2 ^ 52 + 1)
check("lerp t=1 exact b", MathUtil.lerp(-8.7, 2.8, 1) == 2.8)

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

print("ThrowLogic.powerFromTimestamps")
do
	local T = ThrowConfig.MaxChargeTime
	check("same time -> min", ThrowLogic.powerFromTimestamps(100, 100) == ThrowConfig.MinPower)
	check("full charge -> max", ThrowLogic.powerFromTimestamps(100, 100 + T) == ThrowConfig.MaxPower)
	check("half charge -> mid", near(ThrowLogic.powerFromTimestamps(100, 100 + T / 2), 0.6))
	check("over charge -> max", ThrowLogic.powerFromTimestamps(100, 100 + T * 3) == ThrowConfig.MaxPower)
	check("release before start -> min", ThrowLogic.powerFromTimestamps(100, 90) == ThrowConfig.MinPower)
	check("NaN start -> min", ThrowLogic.powerFromTimestamps(NAN, 100) == ThrowConfig.MinPower)
	check("-inf start -> min (not max)", ThrowLogic.powerFromTimestamps(-INF, 100) == ThrowConfig.MinPower)
	check("inf release -> min (not max)", ThrowLogic.powerFromTimestamps(100, INF) == ThrowConfig.MinPower)
end

print("ThrowLogic state / equip / charge")
do
	local s = ThrowLogic.newState()
	check("new state default item", s.equippedItemId == ThrowConfig.DefaultItemId)
	check("new state no charge", s.chargeStartedAt == nil)
	check("equip known item", ThrowLogic.setEquippedItem(s, "Ball") and s.equippedItemId == "Ball")
	check("equip unknown rejected", not ThrowLogic.setEquippedItem(s, "Nope") and s.equippedItemId == "Ball")
	check("equip non-string rejected", not ThrowLogic.setEquippedItem(s, 42) and s.equippedItemId == "Ball")

	ThrowLogic.beginCharge(s, 10)
	check("beginCharge records time", s.chargeStartedAt == 10)
	ThrowLogic.beginCharge(s, 12)
	check("beginCharge overwrites", s.chargeStartedAt == 12)
	check("takeCharge returns time", ThrowLogic.takeCharge(s) == 12)
	check("takeCharge clears", s.chargeStartedAt == nil)
	check("takeCharge empty -> nil", ThrowLogic.takeCharge(s) == nil)
end

print("ThrowLogic.validateRelease")
local DIR = { x = 0, y = 0.2, z = -1 }
local NOW = 100
local START = NOW - 0.5
local function reasonOf(state: ThrowLogic.ThrowState?, start: number?, dir: any, now: number?): string?
	local ok, reason = ThrowLogic.validateRelease(state or ThrowLogic.newState(), start, dir, now or NOW)
	return if ok then "ok" else reason
end

check("valid release", reasonOf(nil, START, DIR) == "ok")
check("instant release ok", reasonOf(nil, NOW, DIR) == "ok")
check("release at MaxChargeTime ok", reasonOf(nil, NOW - ThrowConfig.MaxChargeTime, DIR) == "ok")

check("no start", reasonOf(nil, nil, DIR) == "no_charge")
check("start in future", reasonOf(nil, NOW + 1, DIR) == "no_charge")
check("start NaN", reasonOf(nil, NAN, DIR) == "no_charge")
check("start -inf", reasonOf(nil, -INF, DIR) == "no_charge")
-- MaxChargeTime を超えて押し続けても破棄せず、満タン扱いで投げる
check("held 5s past max still ok", reasonOf(nil, NOW - ThrowConfig.MaxChargeTime - 5, DIR) == "ok")
check("very long hold still ok", reasonOf(nil, 0, DIR, 1e6) == "ok")
check("long hold -> full power", ThrowLogic.powerFromTimestamps(0, 1e6) == ThrowConfig.MaxPower)
check("just past max -> full power", ThrowLogic.powerFromTimestamps(NOW - ThrowConfig.MaxChargeTime - 0.01, NOW) == ThrowConfig.MaxPower)

check("dir zero vector", reasonOf(nil, START, { x = 0, y = 0, z = 0 }) == "bad_direction")
check("dir tiny vector", reasonOf(nil, START, { x = 1e-9, y = 0, z = 0 }) == "bad_direction")
check("dir NaN", reasonOf(nil, START, { x = NAN, y = 0, z = 1 }) == "bad_direction")
check("dir inf", reasonOf(nil, START, { x = INF, y = 0, z = 1 }) == "bad_direction")
check("dir overflow magnitude", reasonOf(nil, START, { x = 1e200, y = 1e200, z = 0 }) == "bad_direction")
check("dir string component", reasonOf(nil, START, { x = "1", y = 0, z = 0 }) == "bad_direction")
check("dir missing component", reasonOf(nil, START, { x = 1, y = 0 }) == "bad_direction")
check("dir string", reasonOf(nil, START, "forward") == "bad_direction")
check("dir nil", reasonOf(nil, START, nil) == "bad_direction")
check("dir array form", reasonOf(nil, START, { 1, 0, 0 }) == "bad_direction")

do
	local s = ThrowLogic.newState()
	s.equippedItemId = "Nope" -- setEquippedItem を経由しない破損状態
	check("corrupt equipped item", reasonOf(s, START, DIR) == "unknown_item")
end

do
	local state = ThrowLogic.newState()
	local t0 = 100
	check("first throw ok", reasonOf(state, t0 - 0.5, DIR, t0) == "ok")
	ThrowLogic.recordThrow(state, state.equippedItemId, t0)
	check("activeCount incremented", state.activeCount == 1)
	local mid = t0 + ball.cooldown / 2
	check("during cooldown", reasonOf(state, mid - 0.1, DIR, mid) == "cooldown")
	local after = t0 + ball.cooldown
	check("cooldown ends", reasonOf(state, after - 0.1, DIR, after) == "ok")
end

do
	local state = ThrowLogic.newState()
	local t = 0
	for _ = 1, ThrowConfig.MaxProjectilesPerPlayer do
		t += ball.cooldown + 1
		ThrowLogic.recordThrow(state, "Ball", t)
	end
	local later = t + ball.cooldown + 1
	check("at limit rejected", reasonOf(state, later - 0.5, DIR, later) == "too_many_projectiles")
	state.activeCount += 1
	check("over limit rejected", reasonOf(state, later - 0.5, DIR, later) == "too_many_projectiles")
	state.activeCount -= 1
	ThrowLogic.releaseProjectile(state)
	check("after release ok", reasonOf(state, later - 0.5, DIR, later) == "ok")
	local empty = ThrowLogic.newState()
	ThrowLogic.releaseProjectile(empty)
	check("release never negative", empty.activeCount == 0)
end

print("Charge flow (server simulation)")
do
	-- Start -> Release でチャージが消費され、同じ Start で 2 回目は投げられない
	local s = ThrowLogic.newState()
	ThrowLogic.beginCharge(s, 50)
	local start1 = ThrowLogic.takeCharge(s)
	check("flow: first release ok", reasonOf(s, start1, DIR, 51) == "ok")
	check("flow: power from server time", near(ThrowLogic.powerFromTimestamps(start1 :: number, 51), ThrowLogic.powerFromCharge(1)))
	ThrowLogic.recordThrow(s, s.equippedItemId, 51)
	local start2 = ThrowLogic.takeCharge(s)
	check("flow: replayed release rejected", reasonOf(s, start2, DIR, 60) == "no_charge")
end

print("ThrowLogic.spawnOffset")
check("spawn within max distance", ThrowLogic.spawnOffset("Ball") <= ThrowConfig.MaxThrowDistanceFromCharacter)
check("spawn clears ball radius", ThrowLogic.spawnOffset("Ball") > ball.size / 2)

-- ゲームプレイの純粋モジュール（docs/game-spec.md §10.6）
require("./throw_extra_spec")()
require("./score_spec")()
require("./combo_spec")()
require("./reward_spec")()
require("./rank_spec")()
require("./round_spec")()
require("./spawn_spec")()
require("./knockback_spec")()
require("./config_spec")()
require("./arena_spec")()
require("./data_spec")()
require("./pass_bonus_spec")()
-- shop_spec / purchase_spec はショップの判定そのもののテスト。効果がまだ無いカテゴリを隠す印（I5）は全部 true にして通す
-- （隠したときの動きは shop_listing_spec で確かめる）
Harness.withEffectReady(nil, require("./shop_spec"))
Harness.withEffectReady(nil, require("./purchase_spec"))
require("./shop_listing_spec")()
require("./cosmetic_spec")()
require("./shop_layout_spec")()
require("./shop_ui_fix_spec")()
require("./ui_assets_spec")()
require("./movement_spec")()
require("./studio_zenii_spec")()
require("./save_queue_spec")()
require("./tutorial_spec")()
require("./audit_low_spec")()
require("./audit_ba18b77_spec")()
require("./audit_ui_low_spec")()
require("./audit_7a2d3ab_spec")()
require("./audit_1da0dff_spec")()
require("./audit_ce8ddbe_spec")()
require("./audit_4852d50_spec")()
require("./audit_074b98a_spec")()
require("./audit_f1a32d0_spec")()

print("")
print(`Results: {Harness.passed} passed, {Harness.failed} failed`)

if Harness.failed > 0 then
	process.exit(1)
end
