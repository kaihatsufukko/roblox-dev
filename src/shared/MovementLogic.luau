--!strict
-- 移動距離のチェック（テレポート対策。docs/game-spec.md §11）。純Luau（Roblox API不使用）。
--
-- 「動ける距離」を時間に応じて少しずつためる方式（上限あり）:
--   ・観測ごとに 経過時間 × 速さ（WalkSpeed × SpeedFactor + 一時的な上乗せ）だけ「動ける距離」がたまる
--   ・たまる上限は 速さ × BankSeconds + Slack。止まって待っても上限より多くは稼げない
--   ・水平に動いた分だけ「動ける距離」から引く。足りなければ怪しい移動
-- 位置更新の回数は関係ないので、細かく刻んで速く動いても、1回で大きく動いても同じように弾ける。
-- 通信の遅れで位置が止まって見え、あとでまとめて動いたときは、止まって見えた間にたまった分で吸収する。
--
-- 怪しい移動のときは:
--   ・FlagSeconds の間、投げと拾いを無視する（isTrusted が false）
--   ・最後に信頼できた位置（trustedPos）を基準に戻す。呼び出し側（MovementService）はキャラをそこへ戻す
--
-- 調べない（基準を捨てる）のは、サーバーが動かすとき（テレポート・リスポーン）とラグドール中・落下中だけ。
-- パッドで跳ねた直後・起き上がった直後は調べ続け、その間だけ速さを上乗せする（boost）。
-- 高さ（ジャンプ・落下）は見ない。

local GameConfig = require("./GameConfig")

export type Vec3 = { x: number, y: number, z: number }

export type Tracker = {
	lastPos: Vec3?, -- 基準の位置（nil = 次の観測を基準にする）
	trustedPos: Vec3?, -- 最後に信頼できた位置（怪しい移動のとき戻す先）
	lastAt: number, -- 最後に観測した時刻
	budget: number, -- 今動ける水平距離（studs）
	exemptUntil: number, -- この時刻までは調べない（サーバーのテレポート・リスポーン）
	boostUntil: number, -- この時刻までは速さを上乗せする（パッド・起き上がり）
	boostSpeed: number, -- 上乗せする水平の速さ（studs/s）
	flaggedUntil: number, -- この時刻までは投げ・拾いを無視
}

local MovementLogic = {}

local function isFinite(v: any): boolean
	return type(v) == "number" and v == v and v ~= math.huge and v ~= -math.huge
end

local function validPos(p: any): boolean
	return type(p) == "table" and isFinite(p.x) and isFinite(p.y) and isFinite(p.z)
end

local function copy(p: Vec3): Vec3
	return { x = p.x, y = p.y, z = p.z }
end

function MovementLogic.newTracker(): Tracker
	return {
		lastPos = nil,
		trustedPos = nil,
		lastAt = 0,
		budget = 0,
		exemptUntil = 0,
		boostUntil = 0,
		boostSpeed = 0,
		flaggedUntil = 0,
	}
end

-- 1秒あたりにたまる距離（WalkSpeed は下限 MinWalkSpeed。boostSpeed は上乗せ）
function MovementLogic.rate(walkSpeed: number, boostSpeed: number?): number
	local cfg = GameConfig.Movement
	local speed = if isFinite(walkSpeed) then math.max(walkSpeed, cfg.MinWalkSpeed) else cfg.MinWalkSpeed
	local boost = if boostSpeed and isFinite(boostSpeed) then math.max(boostSpeed, 0) else 0
	return speed * cfg.SpeedFactor + boost
end

-- たまる上限（studs）
function MovementLogic.capacity(walkSpeed: number, boostSpeed: number?): number
	local cfg = GameConfig.Movement
	return MovementLogic.rate(walkSpeed, boostSpeed) * cfg.BankSeconds + cfg.Slack
end

-- 水平距離
function MovementLogic.horizontalDistance(a: Vec3, b: Vec3): number
	local dx, dz = a.x - b.x, a.z - b.z
	return math.sqrt(dx * dx + dz * dz)
end

-- seconds 秒のあいだ調べない（サーバーのテレポート・リスポーン）。基準の位置も捨てる
function MovementLogic.exempt(tracker: Tracker, now: number, seconds: number)
	tracker.exemptUntil = math.max(tracker.exemptUntil, now + seconds)
	tracker.lastPos = nil
end

-- seconds 秒のあいだ、水平の速さを extraSpeed だけ上乗せする（パッド・起き上がり）。調べるのは止めない
function MovementLogic.boost(tracker: Tracker, now: number, seconds: number, extraSpeed: number)
	local extra = if isFinite(extraSpeed) then math.max(extraSpeed, 0) else 0
	if now < tracker.boostUntil then
		tracker.boostSpeed = math.max(tracker.boostSpeed, extra)
	else
		tracker.boostSpeed = extra
	end
	tracker.boostUntil = math.max(tracker.boostUntil, now + seconds)
end

local function resetBase(tracker: Tracker, p: Vec3, now: number, walkSpeed: number)
	tracker.lastPos = p
	tracker.trustedPos = copy(p)
	tracker.lastAt = now
	tracker.budget = MovementLogic.capacity(walkSpeed, 0)
end

local function flag(tracker: Tracker, now: number)
	tracker.flaggedUntil = now + GameConfig.Movement.FlagSeconds
	-- 呼び出し側が trustedPos へ戻すので、基準もそこへ戻す
	local t = tracker.trustedPos
	tracker.lastPos = if t then copy(t) else nil
end

-- 位置を観測する。exempt = true（ラグドール中・落下中など）なら調べずに基準だけ更新する。
-- 動ける距離を超えていたら true を返す（FlagSeconds の間 isTrusted が false。戻す先は rollbackTarget）。
function MovementLogic.observe(tracker: Tracker, pos: Vec3, now: number, walkSpeed: number, exempt: boolean): boolean
	if not validPos(pos) then
		flag(tracker, now)
		return true
	end
	local p = copy(pos)
	local last = tracker.lastPos
	if exempt or now < tracker.exemptUntil or last == nil then
		resetBase(tracker, p, now, walkSpeed)
		return false
	end

	local boostSpeed = if now < tracker.boostUntil then tracker.boostSpeed else 0
	local dt = if isFinite(now - tracker.lastAt) then math.max(now - tracker.lastAt, 0) else 0
	tracker.lastAt = now
	local cap = MovementLogic.capacity(walkSpeed, boostSpeed)
	tracker.budget = math.min(tracker.budget + dt * MovementLogic.rate(walkSpeed, boostSpeed), cap)

	local dist = MovementLogic.horizontalDistance(last, p)
	if dist > tracker.budget then
		flag(tracker, now)
		return true
	end
	tracker.budget -= dist
	tracker.lastPos = p
	tracker.trustedPos = copy(p)
	return false
end

-- 怪しい移動のあと、キャラを戻す先（最後に信頼できた位置）
function MovementLogic.rollbackTarget(tracker: Tracker): Vec3?
	local t = tracker.trustedPos
	return if t then copy(t) else nil
end

-- 投げ・拾いを受け付けてよいか
function MovementLogic.isTrusted(tracker: Tracker, now: number): boolean
	return now >= tracker.flaggedUntil
end

-- 今の移動を本人の操作（放置判定の「入力あり」）として数えてよいか。
-- サーバーのテレポート・リスポーンの直後、パッド・起き上がりの直後（boost 中）、怪しい移動の直後は数えない
function MovementLogic.isPlayerDriven(tracker: Tracker, now: number): boolean
	return now >= tracker.exemptUntil and now >= tracker.boostUntil and now >= tracker.flaggedUntil
end

return MovementLogic
