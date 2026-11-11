--!strict
-- SaveQueueLogic（まとめ保存）と、保存データの項目の書き忘れ検出

local DataLogic = require("../src/shared/DataLogic")
local GameConfig = require("../src/shared/GameConfig")
local H = require("./harness")
local ProfileLogic = require("../src/shared/ProfileLogic")
local SaveQueueLogic = require("../src/shared/SaveQueueLogic")

-- テスト側の既定値（ProfileLogic.new と同じであること）。項目を足したらここにも足す
local EXPECTED_DEFAULTS: { [string]: any } = {
	version = ProfileLogic.Version,
	zenii = 0,
	lastFirstWinDay = -1,
	recentRewards = {},
	roundsPlayed = 0,
	boostExpiresAt = 0,
	purchaseIds = {},
	owned = {},
	equippedSkins = {},
	equippedLanding = ProfileLogic.DefaultLanding,
	equippedTitle = ProfileLogic.DefaultTitle,
	pendingPassBonus = 0,
	tutorialDone = 0,
}

-- どの項目も既定値と違う値（移行・コピーで落ちたら気づけるように）。項目を足したらここにも足す
local SAMPLE: { [string]: any } = {
	version = ProfileLogic.Version,
	zenii = 1234,
	lastFirstWinDay = 20000,
	recentRewards = { 5, 7 },
	roundsPlayed = 42,
	boostExpiresAt = 1_800_000_000,
	purchaseIds = { "p-1", "p-2" },
	owned = { "skin_ball_melon", "land_confetti" },
	equippedSkins = { Ball = "skin_ball_melon" },
	equippedLanding = "land_confetti",
	equippedTitle = "title_slugger",
	pendingPassBonus = 30,
	tutorialDone = 1, -- roundsPlayed が多くても 1 のまま残ること（T4）
}

local function deepEqual(a: any, b: any): boolean
	if type(a) ~= "table" or type(b) ~= "table" then
		return a == b
	end
	for k, v in a do
		if not deepEqual(v, b[k]) then
			return false
		end
	end
	for k in b do
		if a[k] == nil then
			return false
		end
	end
	return true
end

local function sortedKeys(t: { [string]: any }): string
	local keys = {}
	for k in t do
		table.insert(keys, k)
	end
	table.sort(keys)
	return table.concat(keys, ",")
end

return function()
	local check, eq = H.check, H.eq

	H.section("保存データの項目の書き忘れ（既定値・移行・保存時のコピー・検証・テストの既定値）")
	do
		local fresh = ProfileLogic.new() :: any
		local keys = sortedKeys(fresh)
		eq("テストの既定値の項目 = ProfileLogic.new", sortedKeys(EXPECTED_DEFAULTS), keys)
		check("テストの既定値の値 = ProfileLogic.new", deepEqual(EXPECTED_DEFAULTS, fresh))
		eq("SAMPLE の項目 = ProfileLogic.new", sortedKeys(SAMPLE), keys)
		for k, v in fresh do
			if k ~= "version" then
				check(`SAMPLE.{k} は既定値と違う`, not deepEqual(SAMPLE[k], v))
			end
		end
		-- 既定値: 空のデータを読むと ProfileLogic.new と同じになる
		check("mergeDefaults({}) = new", deepEqual(DataLogic.mergeDefaults({}), fresh))
		-- 移行: 読み込みで全項目が残る
		check("SAMPLE は検証を通る", (DataLogic.validateProfile(SAMPLE)))
		local merged = DataLogic.mergeDefaults(SAMPLE) :: any
		for k in fresh do
			check(`mergeDefaults が {k} を残す`, deepEqual(merged[k], SAMPLE[k]))
		end
		-- 保存時のシリアライズ: コピーで全項目が残り、JSON を往復しても同じ
		local copy = DataLogic.copyProfile(SAMPLE :: any) :: any
		for k in fresh do
			check(`copyProfile が {k} を写す`, deepEqual(copy[k], SAMPLE[k]))
		end
		local serde = require("@lune/serde")
		local back = serde.decode("json", serde.encode("json", copy))
		check("copyProfile は JSON 往復で同じ", deepEqual(back, SAMPLE))
		local record = DataLogic.decideSave({ session = { jobId = "J" }, saveCount = 3 }, "J", 3, SAMPLE :: any, 0, false)
		check("decideSave のレコードに全項目", record.ok and deepEqual((record.record :: any).profile, SAMPLE))
		-- 検証: どの項目も、おかしな型なら読み込み失敗になる（検証の書き忘れ）
		for k in fresh do
			local raw = table.clone(SAMPLE)
			raw[k] = true
			local ok, why = DataLogic.validateProfile(raw)
			check(`validateProfile が {k} の型を見る`, not ok and why ~= nil, `got ok={ok} why={why}`)
		end
	end

	H.section("SaveQueueLogic まとめ保存の間隔")
	do
		eq("FlushInterval 8", GameConfig.Data.FlushInterval, 8)
		check("SaveWorkers > 0", GameConfig.Data.SaveWorkers >= 1)
		local s = SaveQueueLogic.new(8)
		-- 1分間、0.25秒ごとに購入・装備（約240回）→ 1秒ごとの tick で実際に保存へ回るのは 8秒に1回まで
		local flushes = 0
		local lastAt: number? = nil
		local minGap = math.huge
		for i = 0, 240 - 1 do
			local t = i * 0.25
			SaveQueueLogic.markDirty(s, "A")
			if t == math.floor(t) then
				local queued = SaveQueueLogic.tick(s, t)
				if #queued > 0 then
					flushes += 1
					if lastAt then
						minGap = math.min(minGap, t - lastAt)
					end
					lastAt = t
					SaveQueueLogic.pop(s) -- 保存した
				end
			end
		end
		check("1分の保存は 8 回以下", flushes <= 8 and flushes >= 7, `flushes={flushes}`)
		check("間隔は 8 秒以上", minGap >= 8, `minGap={minGap}`)

		local s2 = SaveQueueLogic.new(8)
		SaveQueueLogic.markDirty(s2, "A")
		SaveQueueLogic.markDirty(s2, "B")
		SaveQueueLogic.markDirty(s2, "A")
		local q = SaveQueueLogic.tick(s2, 100)
		eq("印の付いた2人をまとめて", #q, 2)
		check("印は消える", not SaveQueueLogic.isDirty(s2, "A") and not SaveQueueLogic.isDirty(s2, "B"))
		SaveQueueLogic.markDirty(s2, "C")
		eq("8秒たつまで次は出ない", #SaveQueueLogic.tick(s2, 107.9), 0)
		check("待っている間も印は残る", SaveQueueLogic.isDirty(s2, "C"))
		eq("8秒たったら出る", #SaveQueueLogic.tick(s2, 108), 1)
		-- すでに順番待ちの相手は二重に入れない
		SaveQueueLogic.markDirty(s2, "A")
		SaveQueueLogic.tick(s2, 116)
		eq("同じ相手は1つだけ", #s2.jobs, 3)
	end

	H.section("SaveQueueLogic 変わっていなければ保存しない")
	do
		local s = SaveQueueLogic.new(8)
		eq("印なし -> 何も出ない", #SaveQueueLogic.tick(s, 0), 0)
		eq("時間がたっても印なしなら出ない", #SaveQueueLogic.tick(s, 1000), 0)
		check("順番待ちは空", SaveQueueLogic.pop(s) == nil)
		-- 何も変わらない間は時計を進めない: 久しぶりの変更はすぐ書く
		SaveQueueLogic.markDirty(s, "A")
		eq("久しぶりの変更はすぐ", #SaveQueueLogic.tick(s, 1001), 1)
		SaveQueueLogic.pop(s)
		-- 書く直前に印を消すと、そのあとのまとめでは出ない
		SaveQueueLogic.markDirty(s, "B")
		SaveQueueLogic.clearDirty(s, "B")
		eq("ほかの保存（ProcessReceipt など）で書いた後は出ない", #SaveQueueLogic.tick(s, 2000), 0)
		-- 退出後は印も待ちも消える
		SaveQueueLogic.markDirty(s, "C")
		SaveQueueLogic.pushFlush(s, "C")
		SaveQueueLogic.forget(s, "C")
		check("forget で消える", not SaveQueueLogic.isDirty(s, "C") and SaveQueueLogic.pop(s) == nil)
	end

	H.section("SaveQueueLogic 退出時の保存が先頭に来る")
	do
		local s = SaveQueueLogic.new(8)
		for _, k in { "A", "B", "C", "D" } do
			SaveQueueLogic.markDirty(s, k)
		end
		SaveQueueLogic.tick(s, 0)
		eq("まとめ保存が4つ待ち", #s.jobs, 4)
		SaveQueueLogic.markDirty(s, "E")
		SaveQueueLogic.pushRelease(s, "E")
		local first = SaveQueueLogic.pop(s) :: SaveQueueLogic.Job
		check("退出保存が先頭", first.key == "E" and first.kind == "release")
		check("release で印は消える", not SaveQueueLogic.isDirty(s, "E"))
		-- 待っている flush の相手が退出: flush を消して release を先頭へ
		SaveQueueLogic.pushRelease(s, "C")
		SaveQueueLogic.pushRelease(s, "A")
		SaveQueueLogic.pushRelease(s, "C") -- 二重には入らない
		local order = {}
		local job = SaveQueueLogic.pop(s)
		while job do
			table.insert(order, `{job.key}:{job.kind}`)
			job = SaveQueueLogic.pop(s)
		end
		eq("順番: release（来た順）→ flush", table.concat(order, " "), "C:release A:release B:flush D:flush")
		-- release の後に flush を入れようとしても入らない（release が最新を書く）
		SaveQueueLogic.pushRelease(s, "Z")
		check("release 待ちの相手に flush は足さない", not SaveQueueLogic.pushFlush(s, "Z") and #s.jobs == 1)
	end

	H.section("SaveQueueLogic サーバー終了時: まだ始まっていない保存を全部取り出す（監査 中3）")
	do
		local s = SaveQueueLogic.new(8)
		for _, k in { "A", "B", "C" } do
			SaveQueueLogic.markDirty(s, k)
		end
		SaveQueueLogic.tick(s, 0) -- A B C が flush 待ち
		SaveQueueLogic.markDirty(s, "D") -- 印だけ
		SaveQueueLogic.pushRelease(s, "E") -- 退出の release 待ち
		SaveQueueLogic.pushRelease(s, "F")
		local started = SaveQueueLogic.pop(s) :: SaveQueueLogic.Job -- E はワーカーがもう始めた
		eq("E は始まっている", started.key, "E")
		local taken = SaveQueueLogic.takeAll(s)
		local keys = {}
		for _, job in taken do
			table.insert(keys, `{job.key}:{job.kind}`)
		end
		eq("取り出した（release も flush も、始まっていない物だけ）", table.concat(keys, " "), "F:release A:flush B:flush C:flush")
		check("取り出した後は空（ワーカーには渡らない）", SaveQueueLogic.pop(s) == nil and #s.jobs == 0)
		check("印も消える（終了時の保存が書く）", not SaveQueueLogic.isDirty(s, "D") and #s.dirty == 0)
		eq("空から取り出しても空", #SaveQueueLogic.takeAll(s), 0)
	end
end
