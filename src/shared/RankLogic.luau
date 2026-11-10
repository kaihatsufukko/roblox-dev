--!strict
-- 順位付け（docs/game-spec.md §3.5）。純Luau（Roblox API不使用）。
-- 点数 → 場外させた回数 → 命中回数 の順で比べ、すべて同じなら同順位（1位,1位,3位 のように次を飛ばす）。

export type RankInput = {
	key: string, -- プレイヤーを区別する値（UserId の文字列など）
	score: number,
	ringOuts: number,
	hits: number,
}

export type RankedEntry = {
	key: string,
	score: number,
	ringOuts: number,
	hits: number,
	rank: number,
}

local RankLogic = {}

-- a が b より上なら負、下なら正、同じなら 0
local function compare(a: RankInput, b: RankInput): number
	if a.score ~= b.score then
		return if a.score > b.score then -1 else 1
	end
	if a.ringOuts ~= b.ringOuts then
		return if a.ringOuts > b.ringOuts then -1 else 1
	end
	if a.hits ~= b.hits then
		return if a.hits > b.hits then -1 else 1
	end
	return 0
end

function RankLogic.rank(entries: { RankInput }): { RankedEntry }
	local sorted = table.clone(entries)
	table.sort(sorted, function(a, b)
		local c = compare(a, b)
		if c ~= 0 then
			return c < 0
		end
		return a.key < b.key -- 同順位内の並びを安定させる（順位には影響しない）
	end)
	local result: { RankedEntry } = {}
	for i, e in sorted do
		local rank = i
		if i > 1 and compare(sorted[i - 1], e) == 0 then
			rank = result[i - 1].rank
		end
		table.insert(result, {
			key = e.key,
			score = e.score,
			ringOuts = e.ringOuts,
			hits = e.hits,
			rank = rank,
		})
	end
	return result
end

-- key の順位（いなければ nil）
function RankLogic.rankOf(ranked: { RankedEntry }, key: string): number?
	for _, e in ranked do
		if e.key == key then
			return e.rank
		end
	end
	return nil
end

return RankLogic
