--!strict
-- Minimal Lune test runner for pure shared modules.
-- Usage: lune run tests/run

local process = require("@lune/process")
local MathUtil = require("../src/shared/MathUtil")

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

print("")
print(`Results: {passed} passed, {failed} failed`)

if failed > 0 then
	process.exit(1)
end
