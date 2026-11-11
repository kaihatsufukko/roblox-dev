--!strict
-- 移動距離のチェック（テレポート対策。docs/game-spec.md §11）。純Luau（Roblox API不使用）。
-- サーバーがプレイヤーごとに前回の位置と時刻を覚え、その間に歩ける水平距離
--   WalkSpeed × 経過時間 × SpeedFactor + Slack
-- を超えて動いていたら「怪しい」として FlagSeconds の間、投げと拾いを無視する。
-- ラグドール中・落下中・サーバーのテレポート直後・ボヨンパッドで跳ねた直後・リスポーン直後は除外する（exempt）。
--
-- 通信の遅れで位置が止まって見え、あとでまとめて動くことがあるので、経過時間は「最後に位置が変わった時刻」から数える
-- （ただし MaxElapsed で頭打ち。止まって待ってから瞬間移動しても、稼げるのは MaxElapsed 秒ぶんだけ）。
-- 高さ（ジャンプ・落下）は見ない。

local GameConfig = require("./GameConfig")

export type Vec3 = { x: number, y: number, z: number }

export type Tracker = {
	lastPos: Vec3?, -- 基準の位置（nil = 次の観測を基準にする）
	lastMovedAt: number, -- 最後に位置が変わった時刻
	exemptUntil: number, -- この時刻までは調べない
	flaggedUntil: number, -- この時刻までは投げ・拾いを無視
}

local MovementLogic = {}

local function isFinite(v: any): boolean
	return type(v) == "number" and v == v and v ~= math.huge and v ~= -math.huge
end

local function validPos(p: any): boolean
	return type(p) == "table" and isFinite(p.x) and isFinite(p.y) and isFinite(p.z)
end

function MovementLogic.newTracker(): Tracker
	return { lastPos = nil, lastMovedAt = 0, exemptUntil = 0, flaggedUntil = 0 }
end

-- 経過 elapsed 秒で歩ける水平距離（elapsed は 0..MaxElapsed に丸める。WalkSpeed は下限 MinWalkSpeed）
function MovementLogic.allowedDistance(walkSpeed: number, elapsed: number): number
	local cfg = GameConfig.Movement
	local speed = if isFinite(walkSpeed) then math.max(walkSpeed, cfg.MinWalkSpeed) else cfg.MinWalkSpeed
	local t = if isFinite(elapsed) then math.clamp(elapsed, 0, cfg.MaxElapsed) else cfg.MaxElapsed
	return speed * t * cfg.SpeedFactor + cfg.Slack
end

-- 水平距離
function MovementLogic.horizontalDistance(a: Vec3, b: Vec3): number
	local dx, dz = a.x - b.x, a.z - b.z
	return math.sqrt(dx * dx + dz * dz)
end

-- seconds 秒のあいだ調べない（テレポート・ノックバック・パッド・リスポーン）。基準の位置も捨てる
function MovementLogic.exempt(tracker: Tracker, now: number, seconds: number)
	tracker.exemptUntil = math.max(tracker.exemptUntil, now + seconds)
	tracker.lastPos = nil
end

-- 位置を観測する。exempt = true（ラグドール中・落下中など）なら調べずに基準だけ更新する。
-- 歩ける距離を超えていたら true を返し、FlagSeconds の間 isTrusted が false になる。
function MovementLogic.observe(tracker: Tracker, pos: Vec3, now: number, walkSpeed: number, exempt: boolean): boolean
	if not validPos(pos) then
		tracker.flaggedUntil = now + GameConfig.Movement.FlagSeconds
		return true
	end
	local last = tracker.lastPos
	local p = { x = pos.x, y = pos.y, z = pos.z }
	if exempt or now < tracker.exemptUntil or last == nil then
		tracker.lastPos = p
		tracker.lastMovedAt = now
		return false
	end
	local dist = MovementLogic.horizontalDistance(last, p)
	if dist < GameConfig.Movement.StillThreshold then
		-- 止まっている（または遅れて届いていない）: 基準も時刻も動かさない
		return false
	end
	local allowed = MovementLogic.allowedDistance(walkSpeed, now - tracker.lastMovedAt)
	tracker.lastPos = p
	tracker.lastMovedAt = now
	if dist > allowed then
		tracker.flaggedUntil = now + GameConfig.Movement.FlagSeconds
		return true
	end
	return false
end

-- 投げ・拾いを受け付けてよいか
function MovementLogic.isTrusted(tracker: Tracker, now: number): boolean
	return now >= tracker.flaggedUntil
end

-- 今の移動を本人の操作（放置判定の「入力あり」）として数えてよいか。
-- サーバーのテレポート・リスポーン・パッド・ラグドール明けの直後（exempt 中）と、怪しい移動の直後は数えない
function MovementLogic.isPlayerDriven(tracker: Tracker, now: number): boolean
	return now >= tracker.exemptUntil and now >= tracker.flaggedUntil
end

return MovementLogic
