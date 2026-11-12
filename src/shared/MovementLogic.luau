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
-- ためる「動ける距離」は2つ（同じ速さでたまり、動いた分を両方から引く）:
--   ・budget（上限 速さ × BankSeconds + Slack。約0.6秒分）: 足りなければ OverBankUntrustSeconds の間 投げと拾いを無視するだけ
--     （通信が少し止まってまとめて届いた正直な人を引き戻さないため。基準は新しい位置に進める）
--   ・rollbackBudget（上限 上乗せなしの速さ × RollbackBankSeconds + Slack。約1.5秒分）: 足りなければ怪しい移動として
--     FlagSeconds の間 投げと拾いを無視し、最後に信頼できた位置（trustedPos）へ戻す（呼び出し側 MovementService が PivotTo）
-- 1回の観測でたまる量の上限は max(上限, dt × 速さ + Slack)。サーバーが止まった（Heartbeat の間隔が開いた）分はまるごと認める
--   （サーバーのカクつきで歩いていた全員が弾かれないため。dt はサーバーの時計なのでクライアントは伸ばせない）。
-- 弾かなくても、1回で BigStepDistance を超えて動いたら BigStepUntrustSeconds の間 投げと拾いを無視する。
--
-- 遅れて届いた古い位置を無視する時間（ignore 窓）:
--   ・サーバーのテレポート（teleport）: 基準をすぐテレポート先に置き換え、TeleportGrace 秒のあいだ
--     「テレポート先よりテレポート前の位置（from）に近い位置」をテレポート前の古い位置の遅延として無視する。
--   ・引き戻し（observe が true を返したとき）: RollbackGrace 秒のあいだ「戻す先より弾いた位置に近い位置」を無視する
--     （引き戻しがクライアントに届くまでの古い位置で、もう一度弾かない）。
--   ・どちらも、古い位置から「経過時間 × 速さ + 上限（capacity）」の円の中だけ。それより遠ければふつうに調べる。
--   無視した観測では基準を更新せず、弾きもしない（ただしその間は isTrusted が false）。
--   窓が終わっても離れたままなら、ふつうに調べて弾く。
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
	budget: number, -- 今動ける水平距離（studs）。超えたら投げ・拾いを無視するだけ
	rollbackBudget: number, -- 今動ける水平距離（studs）。超えたら引き戻す
	exemptUntil: number, -- この時刻までは調べない（リスポーン）
	boostUntil: number, -- この時刻までは速さを上乗せする（パッド・起き上がり）
	boostSpeed: number, -- 上乗せする水平の速さ（studs/s）
	flaggedUntil: number, -- この時刻までは投げ・拾いを無視（怪しい移動）
	untrustedUntil: number, -- この時刻までは投げ・拾いを無視（1回の大きな移動・budget 超え）
	teleportUntil: number, -- この時刻まではサーバーのテレポート直後（放置判定で数えない）
	ignoreDest: Vec3?, -- 古い位置を無視する窓: 今の正しい位置（テレポート先・戻す先）
	ignoreFrom: Vec3?, -- 古い位置を無視する窓: 古い位置（テレポート前の位置・弾いた位置）。nil なら距離で判定
	ignoreAt: number, -- 窓を開いた時刻
	ignoreUntil: number, -- この時刻まで窓を開く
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
		rollbackBudget = 0,
		exemptUntil = 0,
		boostUntil = 0,
		boostSpeed = 0,
		flaggedUntil = 0,
		untrustedUntil = 0,
		teleportUntil = 0,
		ignoreDest = nil,
		ignoreFrom = nil,
		ignoreAt = 0,
		ignoreUntil = 0,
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

-- たまる上限（studs）。超えたら投げ・拾いを無視する
function MovementLogic.capacity(walkSpeed: number, boostSpeed: number?): number
	local cfg = GameConfig.Movement
	return MovementLogic.rate(walkSpeed, boostSpeed) * cfg.BankSeconds + cfg.Slack
end

-- 引き戻しの上限（studs）。超えたら引き戻す。
-- パッド・起き上がりの上乗せ（boost）は入れない（上乗せ最大 60 stud/s × 1.5 秒ぶんを一度に使えないように。監査 B）。
-- 上乗せの間も「たまる速さ」には上乗せが入るので、惰性で動き続けるぶんは観測ごとに足りる
function MovementLogic.rollbackCapacity(walkSpeed: number, _boostSpeed: number?): number
	local cfg = GameConfig.Movement
	return MovementLogic.rate(walkSpeed, 0) * cfg.RollbackBankSeconds + cfg.Slack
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
	tracker.rollbackBudget = MovementLogic.rollbackCapacity(walkSpeed, 0)
end

-- 古い位置を無視する窓を開く（dest = 今の正しい位置、from = 古い位置。from が無効なら距離で判定）
local function openIgnore(tracker: Tracker, now: number, seconds: number, dest: Vec3, from: Vec3?)
	tracker.ignoreDest = copy(dest)
	tracker.ignoreFrom = if from and validPos(from) then copy(from) else nil
	tracker.ignoreAt = now
	tracker.ignoreUntil = now + seconds
end

-- サーバーが from から dest へテレポートした。基準をすぐ dest にし、TeleportGrace 秒のあいだ
-- dest より from に近い位置は古い位置の遅延として無視する（from がなければ dest から動ける距離で判定）。
-- 位置がわかっているので、リスポーンの「調べない」時間（exempt）はここで打ち切る（どこへでも動ける時間を作らない）
function MovementLogic.teleport(tracker: Tracker, now: number, dest: Vec3, walkSpeed: number, from: Vec3?)
	if not validPos(dest) then
		MovementLogic.exempt(tracker, now, GameConfig.Movement.SpawnExempt)
		return
	end
	resetBase(tracker, copy(dest), now, walkSpeed)
	tracker.exemptUntil = 0
	tracker.teleportUntil = now + GameConfig.Movement.TeleportGrace
	openIgnore(tracker, now, GameConfig.Movement.TeleportGrace, dest, from)
	tracker.stale = false
end

-- 窓の間に、p が遅れて届いた古い位置か。
-- from があれば「dest より from に近い」。なければ「dest からここまでに動ける距離（上乗せ込み）を超える」
local function isStale(tracker: Tracker, p: Vec3, now: number, walkSpeed: number): boolean
	local dest = tracker.ignoreDest
	if dest == nil or now >= tracker.ignoreUntil then
		return false
	end
	local boostSpeed = if now < tracker.boostUntil then tracker.boostSpeed else 0
	local elapsed = math.max(now - tracker.ignoreAt, 0)
	local reach = MovementLogic.capacity(walkSpeed, boostSpeed) + MovementLogic.rate(walkSpeed, boostSpeed) * elapsed
	local from = tracker.ignoreFrom
	if from then
		-- 古い位置の側でも、古い位置から「経過時間 × 速さ + 上限」の円の外は無視しない（監査 A）
		local dFrom = MovementLogic.horizontalDistance(from, p)
		return dFrom < MovementLogic.horizontalDistance(dest, p) and dFrom <= reach
	end
	return MovementLogic.horizontalDistance(dest, p) > reach
end

-- 経過時間ぶん「動ける距離」をためる。allowHitch = true なら1回でたまる量の上限を max(上限, dt × 速さ + Slack) にする
-- （サーバーが止まった分はまるごと認める）
local function accrue(tracker: Tracker, now: number, walkSpeed: number, allowHitch: boolean)
	local boostSpeed = if now < tracker.boostUntil then tracker.boostSpeed else 0
	local dt = if isFinite(now - tracker.lastAt) then math.max(now - tracker.lastAt, 0) else 0
	tracker.lastAt = now
	local add = dt * MovementLogic.rate(walkSpeed, boostSpeed)
	local hitch = if allowHitch then add + GameConfig.Movement.Slack else 0
	tracker.budget = math.min(tracker.budget + add, math.max(MovementLogic.capacity(walkSpeed, boostSpeed), hitch))
	tracker.rollbackBudget =
		math.min(tracker.rollbackBudget + add, math.max(MovementLogic.rollbackCapacity(walkSpeed, boostSpeed), hitch))
end

-- 引き戻す。rejected = 弾いた位置（RollbackGrace 秒は、戻す先よりそれに近い位置を古い位置として無視する）
local function flag(tracker: Tracker, now: number, rejected: Vec3?)
	tracker.flaggedUntil = now + GameConfig.Movement.FlagSeconds
	-- 呼び出し側が trustedPos へ戻すので、基準もそこへ戻す
	local t = tracker.trustedPos
	tracker.lastPos = if t then copy(t) else nil
	if t and rejected then
		openIgnore(tracker, now, GameConfig.Movement.RollbackGrace, t, rejected)
	end
end

-- 位置を観測する。exempt = true（ラグドール中・落下中など）なら調べずに基準だけ更新する。
-- rollbackBudget を超えていたら true を返す（引き戻す。FlagSeconds の間 isTrusted が false。戻す先は rollbackTarget）。
-- budget だけ超えていたら false（引き戻さない）。OverBankUntrustSeconds の間 isTrusted が false。
function MovementLogic.observe(tracker: Tracker, pos: Vec3, now: number, walkSpeed: number, exempt: boolean): boolean
	local cfg = GameConfig.Movement
	if not validPos(pos) then
		flag(tracker, now, nil)
		return true
	end
	local p = copy(pos)
	-- テレポート・引き戻しの直後に届いた古い位置: 基準を変えず、弾きもしない（ラグドール中でも同じ。古い位置を基準にしない）。
	-- 時間は進める（ここでたまる分には、サーバーが止まったときの例外を使わせない）
	if isStale(tracker, p, now, walkSpeed) then
		tracker.stale = true
		accrue(tracker, now, walkSpeed, false)
		return false
	end
	tracker.stale = false
	local last = tracker.lastPos
	if exempt or now < tracker.exemptUntil or last == nil then
		resetBase(tracker, p, now, walkSpeed)
		return false
	end

	accrue(tracker, now, walkSpeed, true)
	local dist = MovementLogic.horizontalDistance(last, p)
	if dist > tracker.rollbackBudget then
		flag(tracker, now, p)
		return true
	end
	if dist > tracker.budget then
		-- 約0.6秒分を超えたが引き戻すほどではない（通信が止まってまとめて届いたなど）: 投げ・拾いを無視するだけ
		tracker.untrustedUntil = math.max(tracker.untrustedUntil, now + cfg.OverBankUntrustSeconds)
		tracker.budget = 0
	else
		tracker.budget -= dist
	end
	tracker.rollbackBudget -= dist
	tracker.lastPos = p
	tracker.trustedPos = copy(p)
	if dist > cfg.BigStepDistance then
		-- 1回で大きく動いた（ためた距離を一気に使った）: 少しのあいだ投げ・拾いを受け付けない
		tracker.untrustedUntil = math.max(tracker.untrustedUntil, now + cfg.BigStepUntrustSeconds)
	end
	return false
end

-- 怪しい移動のあと、キャラを戻す先（最後に信頼できた位置）
function MovementLogic.rollbackTarget(tracker: Tracker): Vec3?
	local t = tracker.trustedPos
	return if t then copy(t) else nil
end

-- 投げ・拾いを受け付けてよいか
-- （引き戻しの直後・1回の大きな移動や budget 超えの直後・テレポートや引き戻しの直後に古い位置が届いている間は false）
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
