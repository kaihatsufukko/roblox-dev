--!strict
-- 保存のまとめ（純Luau、Roblox API不使用。Lune でテスト）。DataService が使う。
--
--   - データが変わったら markDirty で印を付けるだけ。tick を呼ぶと、前回のまとめ保存から interval 秒たっていれば
--     印の付いたものを（付いた順に）全部 "flush" の順番待ちに入れて印を消す（1人あたり interval 秒に1回まで）
--   - 退出時のロックを外す保存（"release"）は順番待ちの先頭に入れる（ほかの release より後ろ、flush より前）。
--     同じ相手の flush が待っていたら消す（release が最新のデータを書くので要らない）
--   - flush は同じ相手がすでに待っていたら入れない（実際に書くときのデータを使うので1回で足りる）
--   - 印は「実際に書く直前」にも消す（clearDirty）。書いている間に変わったら、また印が付いて次のまとめで書く

export type JobKind = "flush" | "release"
export type Job = { key: any, kind: JobKind }

export type Scheduler = {
	interval: number,
	nextFlushAt: number?, -- nil = 次の tick ですぐまとめる
	dirty: { any }, -- 印の付いた相手（付いた順）
	jobs: { Job },
}

local SaveQueueLogic = {}

function SaveQueueLogic.new(interval: number): Scheduler
	assert(interval == interval and interval > 0, "interval must be > 0")
	return { interval = interval, nextFlushAt = nil, dirty = {}, jobs = {} }
end

function SaveQueueLogic.markDirty(s: Scheduler, key: any)
	if not table.find(s.dirty, key) then
		table.insert(s.dirty, key)
	end
end

function SaveQueueLogic.clearDirty(s: Scheduler, key: any)
	local i = table.find(s.dirty, key)
	if i then
		table.remove(s.dirty, i)
	end
end

function SaveQueueLogic.isDirty(s: Scheduler, key: any): boolean
	return table.find(s.dirty, key) ~= nil
end

local function indexOf(s: Scheduler, key: any): number?
	for i, job in s.jobs do
		if job.key == key then
			return i
		end
	end
	return nil
end

function SaveQueueLogic.isQueued(s: Scheduler, key: any): boolean
	return indexOf(s, key) ~= nil
end

-- flush を後ろに入れる。同じ相手が待っていたら入れない。入れたら true
function SaveQueueLogic.pushFlush(s: Scheduler, key: any): boolean
	if indexOf(s, key) ~= nil then
		return false
	end
	table.insert(s.jobs, { key = key, kind = "flush" })
	return true
end

-- release を先頭（待っている release の後ろ）に入れる。同じ相手の flush は消し、印も消す
function SaveQueueLogic.pushRelease(s: Scheduler, key: any)
	local i = indexOf(s, key)
	while i ~= nil do
		if s.jobs[i].kind == "release" then
			return -- もう入っている
		end
		table.remove(s.jobs, i)
		i = indexOf(s, key)
	end
	SaveQueueLogic.clearDirty(s, key)
	local pos = 1
	while s.jobs[pos] and s.jobs[pos].kind == "release" do
		pos += 1
	end
	table.insert(s.jobs, pos, { key = key, kind = "release" })
end

function SaveQueueLogic.pop(s: Scheduler): Job?
	return table.remove(s.jobs, 1)
end

-- まだ始まっていない順番待ちを全部取り出す（サーバー終了時。DataService.onClose が全員を同時に保存する）。
-- 取り出した後の pop は nil。印も全部消す（終了時の保存が最新のデータを書く）
function SaveQueueLogic.takeAll(s: Scheduler): { Job }
	local jobs = s.jobs
	s.jobs = {}
	table.clear(s.dirty)
	return jobs
end

-- 相手の印と待ちを全部消す（退出後）
function SaveQueueLogic.forget(s: Scheduler, key: any)
	SaveQueueLogic.clearDirty(s, key)
	local i = indexOf(s, key)
	while i ~= nil do
		table.remove(s.jobs, i)
		i = indexOf(s, key)
	end
end

-- まとめ保存の時刻なら、印の付いたものを flush に入れて印を消す。入れた相手の一覧を返す（時刻前なら空）
function SaveQueueLogic.tick(s: Scheduler, now: number): { any }
	local queued = {}
	if s.nextFlushAt ~= nil and now < (s.nextFlushAt :: number) then
		return queued
	end
	if #s.dirty == 0 then
		return queued -- 何も変わっていない: 時計も進めない（次に変わったらすぐ書ける）
	end
	s.nextFlushAt = now + s.interval
	for _, key in s.dirty do
		if SaveQueueLogic.pushFlush(s, key) then
			table.insert(queued, key)
		end
	end
	table.clear(s.dirty)
	return queued
end

return SaveQueueLogic
