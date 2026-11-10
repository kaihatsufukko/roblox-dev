--!strict
-- Pure Luau helpers (no Roblox APIs). Safe to require from Lune tests.

local MathUtil = {}

function MathUtil.clamp(n: number, lo: number, hi: number): number
	if n < lo then
		return lo
	end
	if n > hi then
		return hi
	end
	return n
end

function MathUtil.lerp(a: number, b: number, t: number): number
	return a + (b - a) * t
end

function MathUtil.round(n: number): number
	return if n >= 0 then math.floor(n + 0.5) else math.ceil(n - 0.5)
end

return MathUtil
