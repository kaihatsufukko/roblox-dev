--!strict
-- ラウンド進行（docs/game-spec.md §3）。フェーズの遷移は Shared/RoundLogic（純関数）、ここは実行だけ。
-- フェーズと残り時間は Remote ではなく ReplicatedStorage.Shared の属性で配る:
--   RoundPhase   : "Waiting" | "Intermission" | "Countdown" | "Playing" | "Results"
--   PhaseEndsAt  : そのフェーズが終わる時刻（workspace:GetServerTimeNow() 基準。Waiting は 0）
--   LastSpurt    : Playing の残り10秒以内か
-- Player の属性: RoundSpectator（観戦中）

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local GameConfig = require(Shared:WaitForChild("GameConfig"))
local RoundLogic = require(Shared:WaitForChild("RoundLogic"))

local GimmickService = require(script.Parent.GimmickService)
local ItemSpawnService = require(script.Parent.ItemSpawnService)
local MovementService = require(script.Parent.MovementService)
local RagdollService = require(script.Parent.RagdollService)
local RewardService = require(script.Parent.RewardService)
local ScoreService = require(script.Parent.ScoreService)
local ThrowService = require(script.Parent.ThrowService)
local ArenaService = require(script.Parent.ArenaService)

local RoundService = {}

local TICK = 0.1 -- 進行チェックの間隔（秒）

local state: RoundLogic.RoundState
local pendingJoin: { [Player]: boolean } = {} -- Countdown 中に入った人（Playing 開始時に参加）
local spectators: { [Player]: boolean } = {}
local roundPlayers: { [Player]: boolean } = {} -- Countdown で出現位置に送った人
local startPlayers = 0
local lockedHumanoids: { [Humanoid]: { walk: number, jumpPower: number, jumpHeight: number } } = {}
local lastRootPos: { [Player]: Vector3 } = {}

local function phase(): RoundLogic.Phase
	return state.phase
end

local publishedPhase: string? = nil
local publishedEndsAt: number? = nil
local publishedLastSpurt: boolean? = nil

-- 変わったときだけ属性を書く（毎 tick 書くと無駄に複製されるため）
local function publishPhase(now: number)
	if publishedPhase ~= state.phase or publishedEndsAt ~= state.endsAt then
		publishedPhase = state.phase
		publishedEndsAt = state.endsAt
		local endsAt = if state.endsAt == math.huge then 0 else Workspace:GetServerTimeNow() + (state.endsAt - now)
		Shared:SetAttribute("RoundPhase", state.phase)
		Shared:SetAttribute("PhaseEndsAt", endsAt)
	end
	local lastSpurt = RoundLogic.isLastSpurt(state, now)
	if publishedLastSpurt ~= lastSpurt then
		publishedLastSpurt = lastSpurt
		Shared:SetAttribute("LastSpurt", lastSpurt)
	end
end

local function getRoot(player: Player): BasePart?
	local character = player.Character
	local humanoid = character and character:FindFirstChildOfClass("Humanoid")
	local root = character and character:FindFirstChild("HumanoidRootPart")
	if humanoid and humanoid.Health > 0 and root and root:IsA("BasePart") then
		return root
	end
	return nil
end

---------------------------------------------------------------------------
-- 移動ロック（Countdown）
---------------------------------------------------------------------------

local function lockPlayer(player: Player)
	local character = player.Character
	local humanoid = character and character:FindFirstChildOfClass("Humanoid")
	if not humanoid or lockedHumanoids[humanoid] then
		return
	end
	lockedHumanoids[humanoid] = { walk = humanoid.WalkSpeed, jumpPower = humanoid.JumpPower, jumpHeight = humanoid.JumpHeight }
	humanoid.WalkSpeed = 0
	humanoid.JumpPower = 0
	humanoid.JumpHeight = 0
end

local function unlockAll()
	for humanoid, saved in lockedHumanoids do
		if humanoid.Parent then
			humanoid.WalkSpeed = saved.walk
			humanoid.JumpPower = saved.jumpPower
			humanoid.JumpHeight = saved.jumpHeight
		end
	end
	lockedHumanoids = {}
end

---------------------------------------------------------------------------
-- 観戦
---------------------------------------------------------------------------

local function setSpectator(player: Player, on: boolean)
	spectators[player] = if on then true else nil
	RagdollService.setSpectator(player, on)
	player:SetAttribute("RoundSpectator", if on then true else nil)
end

local function clearSpectators()
	for player in spectators do
		setSpectator(player, false)
	end
	spectators = {}
end

---------------------------------------------------------------------------
-- 出現位置へのテレポート
---------------------------------------------------------------------------

local function teleportAll(players: { Player })
	local spawns = ArenaService.spawnCFrames()
	-- 出現位置をシャッフル
	local rng = Random.new()
	for i = #spawns, 2, -1 do
		local j = rng:NextInteger(1, i)
		spawns[i], spawns[j] = spawns[j], spawns[i]
	end
	for i, player in players do
		RagdollService.teleport(player, spawns[((i - 1) % #spawns) + 1])
	end
end

---------------------------------------------------------------------------
-- フェーズ遷移
---------------------------------------------------------------------------

local function enterCountdown()
	ThrowService.clearProjectiles()
	ThrowService.clearAllHeld()
	RagdollService.recoverAll()
	ScoreService.resetAttributes()
	clearSpectators()
	pendingJoin = {}
	roundPlayers = {}
	local list = Players:GetPlayers()
	for _, p in list do
		roundPlayers[p] = true
	end
	teleportAll(list)
	for _, p in list do
		lockPlayer(p)
	end
end

local function enterPlaying(now: number)
	unlockAll()
	-- Countdown 中に押し始めたチャージは無効（§3.1 投げる操作のロック。監査 2-6）
	ThrowService.clearCharges()
	-- Countdown 中に入った人も参加者にして出現位置へ（§3.3）
	local late: { Player } = {}
	for p in pendingJoin do
		if p.Parent == Players and not roundPlayers[p] then
			roundPlayers[p] = true
			table.insert(late, p)
		end
	end
	pendingJoin = {}
	teleportAll(late)
	local list: { Player } = {}
	for p in roundPlayers do
		if p.Parent == Players then
			table.insert(list, p)
		end
	end
	startPlayers = #list
	ScoreService.beginRound(list, now)
	ItemSpawnService.startRound(now, startPlayers)
	GimmickService.startRound(now)
end

local function enterResults(now: number, voided: boolean)
	local participants = ScoreService.endRound()
	ItemSpawnService.stopRound()
	GimmickService.stopRound()
	ThrowService.clearAllHeld()
	RewardService.grant({
		voided = voided,
		startPlayers = startPlayers,
		endedAt = now,
		participants = participants,
	})
	roundPlayers = {}
end

local function onTransition(t: RoundLogic.Transition, now: number)
	if t.to == "Countdown" then
		enterCountdown()
	elseif t.to == "Playing" then
		enterPlaying(now)
	elseif t.to == "Results" then
		if t.from == "Playing" then
			enterResults(now, t.voided)
		end
	elseif t.to == "Waiting" or t.to == "Intermission" then
		unlockAll()
		clearSpectators()
		pendingJoin = {}
		if t.from == "Countdown" then
			roundPlayers = {}
		end
	end
	if t.voided then
		print("[RoundService] 参加者が足りなくなったのでラウンド不成立")
	end
end

---------------------------------------------------------------------------
-- 途中参加・退出
---------------------------------------------------------------------------

local function onPlayerAdded(player: Player)
	local now = os.clock()
	local kind = RoundLogic.lateJoin(phase(), RoundLogic.remaining(state, now))
	if kind == "NextPlaying" then
		pendingJoin[player] = true
	elseif kind == "Spectate" then
		setSpectator(player, true)
	elseif kind == "Join" and phase() == "Playing" then
		-- 即参戦（点数0から）。キャラが出たら出現位置へ送り、出現保護（2秒）
		roundPlayers[player] = true
		ScoreService.addParticipant(player, now)
	end
end

local function onCharacterAdded(player: Player)
	local p = phase()
	if (p == "Countdown" and roundPlayers[player]) or (p == "Playing" and ScoreService.isParticipant(player)) then
		task.defer(function()
			RagdollService.teleport(player, RagdollService.randomSpawnCFrame())
			RagdollService.giveSpawnProtection(player)
			if phase() == "Countdown" then
				lockPlayer(player)
			end
		end)
	end
end

local function onPlayerRemoving(player: Player)
	pendingJoin[player] = nil
	spectators[player] = nil
	roundPlayers[player] = nil
	lastRootPos[player] = nil
	-- 点数はランキングから消す（報酬なし）。参加者が減ったら次の step で不成立判定
	ScoreService.removePlayer(player)
end

---------------------------------------------------------------------------
-- 定期処理
---------------------------------------------------------------------------

-- 放置判定用: サーバーで観測できる本人の行動（移動・ジャンプ。投げは ThrowService.onInput）。
-- Remote（ThrowChargeStart など）だけでは「入力あり」にしない（監査 2-5）。
-- サーバーが動かした分（テレポート・リスポーン・パッド・ラグドール明け）と、テレポートが疑われる移動は数えない
local function observeInputs(now: number)
	for player in ScoreService.getParticipants() do
		local root = getRoot(player)
		if root and not RagdollService.isIncapacitated(player) then
			local pos = root.Position
			local last = lastRootPos[player]
			if
				last
				and (pos - last).Magnitude >= GameConfig.Score.IdleMoveThreshold
				and MovementService.isPlayerDriven(player)
			then
				ScoreService.markInput(player, now)
			end
			lastRootPos[player] = pos
		else
			lastRootPos[player] = nil
		end
	end
	ScoreService.updateIdle(now)
end

local function tick()
	local now = os.clock()
	local count = if state.phase == "Playing" then ScoreService.participantCount() else #Players:GetPlayers()
	local t = RoundLogic.step(state, now, count)
	if t then
		onTransition(t, now)
	end
	publishPhase(now)

	if state.phase == "Playing" then
		observeInputs(now)
		local pickers: { [Player]: Vector3 } = {}
		for player in ScoreService.getParticipants() do
			local root = getRoot(player)
			if root and not RagdollService.isIncapacitated(player) then
				pickers[player] = root.Position
			end
		end
		ItemSpawnService.update(now, ScoreService.participantCount(), RoundLogic.isLastSpurt(state, now), pickers)
		GimmickService.update(now)
	end
end

-- 投げてよいか（§11 フェーズ）: Countdown・Results は不可、観戦中・ラグドール中・落下中も不可
local function throwGate(player: Player): boolean
	if not RoundLogic.throwAllowed(phase()) then
		return false
	end
	if spectators[player] or RagdollService.isIncapacitated(player) then
		return false
	end
	if phase() == "Playing" and not ScoreService.isParticipant(player) then
		return false
	end
	return true
end

function RoundService.getPhase(): RoundLogic.Phase
	return phase()
end

function RoundService.start()
	state = RoundLogic.newState(os.clock())
	publishPhase(os.clock())

	ThrowService.setGate(throwGate)
	ThrowService.onInput(function(player)
		ScoreService.markInput(player, os.clock())
	end)
	ThrowService.onThrown(function(player)
		RagdollService.clearSpawnProtection(player)
	end)

	local function hookPlayer(player: Player)
		player.CharacterAdded:Connect(function()
			onCharacterAdded(player)
		end)
	end
	for _, p in Players:GetPlayers() do
		hookPlayer(p)
		onPlayerAdded(p)
	end
	Players.PlayerAdded:Connect(function(player)
		hookPlayer(player)
		onPlayerAdded(player)
	end)
	Players.PlayerRemoving:Connect(onPlayerRemoving)

	local acc = 0
	RunService.Heartbeat:Connect(function(dt)
		acc += dt
		if acc < TICK then
			return
		end
		acc = 0
		tick()
	end)
end

return RoundService
