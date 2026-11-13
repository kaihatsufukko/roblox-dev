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

-- GameConfig.Shop.EffectReady（効果がまだ無いカテゴリを隠す印。release-checklist.md I5）を一時的に書き換えて fn を呼ぶ。
-- 戻すのはエラーで止まったときも同じ。ready = nil なら全部 true（隠す前からあるショップの判定のテスト用）
function Harness.withEffectReady(ready: { [string]: boolean }?, fn: () -> ())
	local GameConfig = require("../src/shared/GameConfig")
	local flags = GameConfig.Shop.EffectReady
	local saved = table.clone(flags)
	for k in saved do
		flags[k] = if ready then ready[k] == true else true
	end
	local ok, err = pcall(fn)
	table.clear(flags)
	for k, v in saved do
		flags[k] = v
	end
	if not ok then
		error(err, 0)
	end
end

-- Robux 商品（keys）を granted = true にして fn を呼び、必ず元に戻す（売り始めたあとの動きを試す。監査 4852d50【低】）
function Harness.withGranted(keys: { string }, fn: () -> ())
	local ShopCatalog = require("../src/shared/ShopCatalog")
	local saved = {}
	for _, key in keys do
		local product = ShopCatalog.getRobux(key) :: any
		assert(product ~= nil, `unknown robux product {key}`)
		saved[product] = product.granted
		product.granted = true
	end
	local ok, err = pcall(fn)
	for product, v in saved do
		product.granted = v
	end
	if not ok then
		error(err, 0)
	end
end

return Harness
