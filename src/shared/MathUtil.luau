--!strict
-- Pure Luau helpers (no Roblox APIs). Safe to require from Lune tests.

local MathUtil = {}

function MathUtil.clamp(n: number, lo: number, hi: number): number
	assert(lo <= hi, "MathUtil.clamp: lo must be <= hi")
	return math.clamp(n, lo, hi)
end

-- math.lerp は t == 1 のとき b を厳密に返す
function MathUtil.lerp(a: number, b: number, t: number): number
	return math.lerp(a, b, t)
end

function MathUtil.round(n: number): number
	return math.round(n)
end

return MathUtil
