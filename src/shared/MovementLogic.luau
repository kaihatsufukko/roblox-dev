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
-- 弾かなくても、1回で BigStepDistance を超えて動いたら BigStepUntrustSeconds の間 投げと拾いを無視する。
--
-- サーバーのテレポート（teleport）: 基準をすぐテレポート先に置き換える。TeleportGrace 秒のあいだ、
--   テレポート先から「そこから動ける距離」より離れた位置は、テレポート前の古い位置が遅れて届いたものとして無視する
--   （基準を更新しない・弾かない。ただしその間は isTrusted が false）。テレポート先の近くの位置だけ受け付ける。
--   猶予が終わっても離れたままなら、ふつうに弾いてテレポート先（最後に信頼できた位置）へ戻す。
--
-- 調べない（基準を捨てる）のは、リスポーン直後とラグドール中・落下中だけ。
-- パッドで跳ねた直後・起き上がった直後は調べ続け、その間だけ速さを上乗せする（boost）。
-- 高さ（ジャンプ・落下）は見ない。

local GameConfig = require("./GameConfig")

export type Vec3 = { x: number, y: number, z: number }

export type Tracker = {
	lastPos: Vec3?, -- 基準の位置（nil = 次の観測を基準にする）
	trustedPos: Vec3?, -- 最後に信頼できた位置（怪しい移動のとき戻す先）
	lastAt: number, -- 最後に観測した時刻
	budget: number, -- 今動ける水平距離（studs）
	exemptUntil: number, -- この時刻までは調べない（リスポーン）
	boostUntil: number, -- この時刻までは速さを上乗せする（パッド・起き上がり）
	boostSpeed: number, -- 上乗せする水平の速さ（studs/s）
	flaggedUntil: number, -- この時刻までは投げ・拾いを無視（怪しい移動）
	untrustedUntil: number, -- この時刻までは投げ・拾いを無視（1回の大きな移動）
	teleportPos: Vec3?, -- サーバーのテレポート先
	teleportAt: number, -- サーバーがテレポートした時刻
	teleportUntil: number, -- この時刻までは、テレポート先から離れた位置を古い位置の遅延として無視する
	stale: boolean, -- 最後の観測を古い位置として無視した（その間は投げ・拾いを受け付けない）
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
		untrustedUntil = 0,
		teleportPos = nil,
		teleportAt = 0,
		teleportUntil = 0,
		stale = false,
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

-- seconds 秒のあいだ調べない（リスポーン。出現位置をサーバーが前もって知らないとき）。基準の位置も捨てる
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

-- サーバーが dest へテレポートした。基準をすぐ dest にし、TeleportGrace 秒のあいだ dest から離れた位置は無視する。
-- 位置がわかっているので、リスポーンの「調べない」時間（exempt）はここで打ち切る（どこへでも動ける時間を作らない）
function MovementLogic.teleport(tracker: Tracker, now: number, dest: Vec3, walkSpeed: number)
	if not validPos(dest) then
		MovementLogic.exempt(tracker, now, GameConfig.Movement.SpawnExempt)
		return
	end
	resetBase(tracker, copy(dest), now, walkSpeed)
	tracker.exemptUntil = 0
	tracker.teleportPos = copy(dest)
	tracker.teleportAt = now
	tracker.teleportUntil = now + GameConfig.Movement.TeleportGrace
	tracker.stale = false
end

-- テレポート直後の猶予中に、p がテレポート先から離れすぎている（古い位置が遅れて届いた）か。
-- 「離れすぎ」= テレポートしてから今までに動ける距離（上乗せ込みの速さ × 経過時間 + たまる上限）を超える
local function isStaleAfterTeleport(tracker: Tracker, p: Vec3, now: number, walkSpeed: number): boolean
	local dest = tracker.teleportPos
	if dest == nil or now >= tracker.teleportUntil then
		return false
	end
	local boostSpeed = if now < tracker.boostUntil then tracker.boostSpeed else 0
	local elapsed = math.max(now - tracker.teleportAt, 0)
	local reach = MovementLogic.capacity(walkSpeed, boostSpeed) + MovementLogic.rate(walkSpeed, boostSpeed) * elapsed
	return MovementLogic.horizontalDistance(dest, p) > reach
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
	-- テレポート直後に届いた古い位置: 基準を変えず、弾きもしない（ラグドール中でも同じ。古い位置を基準にしない）
	if isStaleAfterTeleport(tracker, p, now, walkSpeed) then
		tracker.stale = true
		return false
	end
	tracker.stale = false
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
	if dist > GameConfig.Movement.BigStepDistance then
		-- 弾くほどではないが1回で大きく動いた（ためた距離を一気に使った）: 少しのあいだ投げ・拾いを受け付けない
		tracker.untrustedUntil = math.max(tracker.untrustedUntil, now + GameConfig.Movement.BigStepUntrustSeconds)
	end
	return false
end

-- 怪しい移動のあと、キャラを戻す先（最後に信頼できた位置）
function MovementLogic.rollbackTarget(tracker: Tracker): Vec3?
	local t = tracker.trustedPos
	return if t then copy(t) else nil
end

-- 投げ・拾いを受け付けてよいか
-- （怪しい移動の直後・1回の大きな移動の直後・テレポート直後に古い位置が届いている間は false）
function MovementLogic.isTrusted(tracker: Tracker, now: number): boolean
	return now >= tracker.flaggedUntil and now >= tracker.untrustedUntil and not tracker.stale
end

-- 今の移動を本人の操作（放置判定の「入力あり」）として数えてよいか。
-- サーバーのテレポート・リスポーンの直後、パッド・起き上がりの直後（boost 中）、怪しい移動の直後は数えない
function MovementLogic.isPlayerDriven(tracker: Tracker, now: number): boolean
	return now >= tracker.exemptUntil
		and now >= tracker.teleportUntil
		and now >= tracker.boostUntil
		and now >= tracker.flaggedUntil
end

return MovementLogic
