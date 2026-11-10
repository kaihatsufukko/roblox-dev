--!strict
-- テスト用の小さな共通部品（run.luau と各 *_spec.luau で共有）

local Harness = {
	passed = 0,
	failed = 0,
}

function Harness.check(name: string, condition: boolean, detail: string?)
	if condition then
		Harness.passed += 1
		print(`  ✓ {name}`)
	else
		Harness.failed += 1
		local extra = if detail then ` — {detail}` else ""
		print(`  ✗ {name}{extra}`)
	end
end

-- 期待値つきの比較（失敗時に実際の値を表示）
function Harness.eq(name: string, actual: any, expected: any)
	Harness.check(name, actual == expected, `expected {tostring(expected)}, got {tostring(actual)}`)
end

function Harness.near(a: number, b: number, eps: number?): boolean
	return math.abs(a - b) < (eps or 1e-9)
end

function Harness.section(title: string)
	print(title)
end

return Harness
