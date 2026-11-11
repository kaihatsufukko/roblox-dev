--!strict
-- 点数の集計（docs/game-spec.md §6）。計算は Shared/ScoreLogic・ComboLogic、ここは状態の保持と通知だけ。
-- 点数が入るのは Playing 中の参加者同士だけ（フリープレイは点数なし）。
-- HUD 用: Player の属性 RoundScore / RoundHits / RoundRingOuts / RoundParticipant と、ScoreEvent（本人あて）。

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local ComboLogic = require(Shared:WaitForChild("ComboLogic"))
local GameConfig = require(Shared:WaitForChild("GameConfig"))
local ScoreLogic = require(Shared:WaitForChild("ScoreLogic"))

local Remotes = require(script.Parent.Remotes)

local ScoreService = {}

export type Participant = {
	player: Player,
	joinedAt: number,
	stats: ScoreLogic.PlayerRoundStats,
	lastInputAt: number,
	wasIdle: boolean,
	-- 結果画面の「あなたのスコア」内訳（ui-spec.md §3.1 myScore）。ScoreEvent の点を種類ごとに足す
	scoreKinds: { hit: number, distance: number, ringOut: number, gimmick: number, selfFall: number },
}

local KIND_KEY: { [string]: string } = {
	Hit = "hit",
	Distance = "distance",
	RingOut = "ringOut",
	Pad = "gimmick",
	Target = "gimmick",
	SelfFall = "selfFall",
}

type HitEntry = {
	thrower: Player,
	victim: Player,
	at: number,
	record: ScoreLogic.HitRecord,
}

local roundActive = false
local participants: { [Player]: Participant } = {}
local hits: { [number]: HitEntry } = {}
local lastHitOnVictim: { [Player]: number } = {}
local nextHitId = 0
local scoreEvent: RemoteEvent

local function keyOf(player: Player): string
	return tostring(player.UserId)
end

local function publish(p: Participant)
	p.player:SetAttribute("RoundScore", p.stats.score)
	p.player:SetAttribute("RoundHits", p.stats.hits)
	p.player:SetAttribute("RoundRingOuts", p.stats.ringOuts)
end

local function send(p: Participant, payload: { [string]: any })
	local key = KIND_KEY[payload.kind]
	local points = tonumber(payload.points)
	if key and points then
		local kinds = p.scoreKinds :: any
		kinds[key] += points
	end
	local now = os.clock()
	payload.total = p.stats.score
	payload.comboRemaining = ComboLogic.remaining(p.stats.combo, now)
	scoreEvent:FireClient(p.player, payload)
end

local function activeParticipant(player: Player?): Participant?
	if not roundActive or player == nil then
		return nil
	end
	local p = participants[player]
	if p and player.Parent == Players then
		return p
	end
	return nil
end

function ScoreService.start()
	scoreEvent = Remotes.event("ScoreEvent")
end

-- 前ラウンドの表示用属性を消す
function ScoreService.resetAttributes()
	for _, player in Players:GetPlayers() do
		player:SetAttribute("RoundScore", nil)
		player:SetAttribute("RoundHits", nil)
		player:SetAttribute("RoundRingOuts", nil)
		player:SetAttribute("RoundParticipant", nil)
	end
end

function ScoreService.beginRound(players: { Player }, now: number)
	roundActive = true
	participants = {}
	hits = {}
	lastHitOnVictim = {}
	for _, player in players do
		ScoreService.addParticipant(player, now)
	end
end

-- 途中参戦（点数0から）
function ScoreService.addParticipant(player: Player, now: number)
	if not roundActive or participants[player] then
		return
	end
	local p: Participant = {
		player = player,
		joinedAt = now,
		stats = ScoreLogic.newPlayerStats(),
		lastInputAt = now,
		wasIdle = false,
		scoreKinds = { hit = 0, distance = 0, ringOut = 0, gimmick = 0, selfFall = 0 },
	}
	participants[player] = p
	player:SetAttribute("RoundParticipant", true)
	publish(p)
end

-- 退出: ランキングから消す（報酬なし）
function ScoreService.removePlayer(player: Player)
	participants[player] = nil
	lastHitOnVictim[player] = nil
end

-- ラウンド終了。参加者の集計を返す（以降の計測結果は無視される）
function ScoreService.endRound(): { [Player]: Participant }
	roundActive = false
	local result = participants
	participants = {}
	hits = {}
	lastHitOnVictim = {}
	return result
end

function ScoreService.isActive(): boolean
	return roundActive
end

function ScoreService.isParticipant(player: Player): boolean
	return roundActive and participants[player] ~= nil
end

function ScoreService.participantCount(): number
	local n = 0
	for player in participants do
		if player.Parent == Players then
			n += 1
		end
	end
	return n
end

function ScoreService.getParticipants(): { [Player]: Participant }
	return participants
end

-- サーバーで観測した入力（移動・ジャンプ・投げる）
function ScoreService.markInput(player: Player, now: number)
	local p = participants[player]
	if p then
		p.lastInputAt = now
	end
end

-- 放置判定を更新（RoundService が定期的に呼ぶ）
function ScoreService.updateIdle(now: number)
	for _, p in participants do
		if not p.wasIdle and ScoreLogic.isIdle(p.lastInputAt, now) then
			p.wasIdle = true
		end
	end
end

local function isIdleNow(p: Participant, now: number): boolean
	return ScoreLogic.isIdle(p.lastInputAt, now)
end

-- 今の参加者がちょうど2人なら 2人戦ルール（§6.3。3人以上は従来どおり）
local function twoPlayerNow(): boolean
	return ComboLogic.isTwoPlayer(ScoreService.participantCount())
end

-- 命中。点数の対象なら hitId を返す（ノックバックは呼び出し側で必ず行う）
function ScoreService.onHit(thrower: Player?, victim: Player, now: number): number?
	local t = activeParticipant(thrower)
	local v = activeParticipant(victim)
	if not t or not v or thrower == victim then
		return nil
	end
	local record, result = ScoreLogic.onHit(t.stats, keyOf(victim), now, isIdleNow(v, now), twoPlayerNow())
	nextHitId += 1
	local hitId = nextHitId
	hits[hitId] = { thrower = t.player, victim = victim, at = now, record = record }
	lastHitOnVictim[victim] = hitId
	publish(t)
	send(t, {
		kind = "Hit",
		points = result.points,
		combo = result.combo,
		multiplier = result.multiplier,
		damped = record.factor < 1,
		victim = victim.DisplayName,
	})
	return hitId
end

-- 距離計測の確定（RagdollService から）
function ScoreService.onDistance(hitId: number, distance: number)
	local entry = hits[hitId]
	if not entry then
		return
	end
	local t = activeParticipant(entry.thrower)
	if not t then
		return
	end
	local points, _, label = ScoreLogic.onDistance(t.stats, entry.record, distance)
	publish(t)
	if entry.record.factor > 0 then
		send(t, {
			kind = "Distance",
			points = points,
			label = label,
			distance = math.floor(distance * 10 + 0.5) / 10,
			combo = 0,
			multiplier = entry.record.multiplier,
		})
	end
end

-- 直近 RingOutCreditWindow 秒以内に当てられていれば、その命中を返す
local function creditedHit(victim: Player, now: number): (HitEntry?, number?)
	local hitId = lastHitOnVictim[victim]
	if not hitId then
		return nil, nil
	end
	local entry = hits[hitId]
	if entry and now - entry.at <= GameConfig.Hit.RingOutCreditWindow then
		return entry, hitId
	end
	return nil, nil
end

-- 場外（RagdollService から）。6秒以内に当てた人がいれば場外ボーナス、いなければ本人の自爆。
function ScoreService.onRingOut(victim: Player, now: number)
	local v = activeParticipant(victim)
	if not v then
		return
	end
	local entry = creditedHit(victim, now)
	if entry then
		lastHitOnVictim[victim] = nil
		local t = activeParticipant(entry.thrower)
		if t then
			local points = ScoreLogic.onRingOut(t.stats, entry.record)
			publish(t)
			if entry.record.factor > 0 then
				send(t, { kind = "RingOut", points = points, combo = 0, multiplier = entry.record.multiplier, victim = victim.DisplayName })
			end
		end
		return
	end
	local delta = ScoreLogic.onSelfFall(v.stats)
	publish(v)
	send(v, { kind = "SelfFall", points = delta, combo = 0, multiplier = 1 })
end

-- ラグドール中にボヨンパッドで跳ねた（GimmickService から）
function ScoreService.onPadBounce(victim: Player, now: number)
	local entry = creditedHit(victim, now)
	if not entry then
		return
	end
	local t = activeParticipant(entry.thrower)
	if not t then
		return
	end
	local result = ScoreLogic.onPad(t.stats, entry.record, now, twoPlayerNow())
	if result then
		publish(t)
		send(t, { kind = "Pad", points = result.points, combo = result.combo, multiplier = result.multiplier })
	end
end

-- 自分の投げた物がまとに当たった（GimmickService から）
function ScoreService.onTargetHit(thrower: Player?, now: number)
	local t = activeParticipant(thrower)
	if not t then
		return
	end
	local result = ScoreLogic.onTarget(t.stats, now, twoPlayerNow())
	publish(t)
	send(t, { kind = "Target", points = result.points, combo = result.combo, multiplier = result.multiplier })
end

return ScoreService
