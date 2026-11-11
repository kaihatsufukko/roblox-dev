--!strict
-- 移動距離のチェック（テレポート対策。docs/game-spec.md §11）。判定は Shared/MovementLogic（Lune でテスト）。
-- 毎フレーム HumanoidRootPart の位置を観測し、時間に応じてたまる「動ける距離」を超えて動いたら
-- しばらく投げ（ThrowService）と拾い（RoundService → ItemSpawnService）を無視する。大きく超えたとき（約1.5秒分）だけ
-- 最後に信頼できた位置へ PivotTo で戻す（戻したあと RollbackGrace 秒は、遅れて届いた古い位置で弾き直さない）。
-- 戻すのは1人 RollbackMinInterval 秒に1回まで（戻している間も投げ・拾いは無視したまま）。
-- 調べない: ラグドール中・落下中（RagdollService が setIncapacitatedCheck で渡す）、キャラ出現。
-- サーバーのテレポート（RagdollService.teleport → teleported）: 基準をすぐテレポート先にし、
--   TeleportGrace 秒はテレポート先よりテレポート前の位置に近い位置を古い位置の遅延として無視する（MovementLogic.teleport）。
-- 調べ続けて速さを上乗せ: 起き上がり・落下から戻った直後、歩きのボヨンパッド（GimmickService）。
-- このモジュールはほかのサービスを require しない（循環を避けるため）。

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local GameConfig = require(Shared:WaitForChild("GameConfig"))
local MovementLogic = require(Shared:WaitForChild("MovementLogic"))

local MovementService = {}

local cfg = GameConfig.Movement

type Entry = { tracker: MovementLogic.Tracker, incapacitated: boolean, lastRollbackAt: number }

local entries: { [Player]: Entry } = {}

-- ラグドール中・落下中か（RagdollService が設定する）
local incapacitatedCheck: (Player) -> boolean = function()
	return false
end

local function getEntry(player: Player): Entry?
	local e = entries[player]
	if not e then
		if player.Parent ~= Players then
			return nil
		end
		e = { tracker = MovementLogic.newTracker(), incapacitated = false, lastRollbackAt = -math.huge }
		entries[player] = e
	end
	return e
end

local function getRootAndHumanoid(player: Player): (BasePart?, Humanoid?)
	local character = player.Character
	if not character then
		return nil, nil
	end
	local humanoid = character:FindFirstChildOfClass("Humanoid")
	local root = character:FindFirstChild("HumanoidRootPart")
	if humanoid and humanoid.Health > 0 and root and root:IsA("BasePart") then
		return root, humanoid
	end
	return nil, nil
end

-- 1人分を観測する。怪しい移動なら true
local function observe(player: Player, now: number): boolean
	local e = getEntry(player)
	if not e then
		return false
	end
	local root, humanoid = getRootAndHumanoid(player)
	if not root or not humanoid then
		e.tracker.lastPos = nil
		return false
	end
	local incap = incapacitatedCheck(player)
	if e.incapacitated and not incap then
		-- 起き上がった・落下から戻った直後はノックバックの惰性で速く動くことがある。
		-- 調べるのは止めず、今の水平速度（まだサーバー所有の間に測った値）だけ許容を足す
		local v = root.AssemblyLinearVelocity
		local horizontal = math.min(Vector3.new(v.X, 0, v.Z).Magnitude, cfg.RecoverMaxExtraSpeed)
		MovementLogic.boost(e.tracker, now, cfg.RagdollRecoverBoost, horizontal)
	end
	e.incapacitated = incap
	local p = root.Position
	local suspicious =
		MovementLogic.observe(e.tracker, { x = p.X, y = p.Y, z = p.Z }, now, humanoid.WalkSpeed, incap)
	if suspicious and now - e.lastRollbackAt >= cfg.RollbackMinInterval then
		-- 最後に信頼できた位置へ戻す（向きはそのまま、水平の速度は消す）。1人 RollbackMinInterval 秒に1回まで
		-- （戻さなかった分も基準は戻す先のままなので、次の観測でまた弾かれ、間隔があけば戻す）
		local target = MovementLogic.rollbackTarget(e.tracker)
		local character = player.Character
		if target and character then
			e.lastRollbackAt = now
			local delta = Vector3.new(target.x, target.y, target.z) - root.Position
			if delta.X == delta.X and delta.Magnitude < math.huge then
				character:PivotTo(character:GetPivot() + delta)
			else
				-- 今の位置が NaN などのとき
				character:PivotTo(CFrame.new(target.x, target.y, target.z))
			end
			local lv = root.AssemblyLinearVelocity
			root.AssemblyLinearVelocity = Vector3.new(0, if lv.Y == lv.Y then lv.Y else 0, 0)
		end
	end
	return suspicious
end

function MovementService.setIncapacitatedCheck(check: (Player) -> boolean)
	incapacitatedCheck = check
end

-- seconds 秒のあいだ調べない（キャラ出現など、行き先をサーバーが知らないとき）
function MovementService.exempt(player: Player, seconds: number?)
	local e = getEntry(player)
	if e then
		MovementLogic.exempt(e.tracker, os.clock(), seconds or cfg.SpawnExempt)
	end
end

-- サーバーが from から position へテレポートした（RagdollService.teleport が PivotTo の直後に呼ぶ。from は PivotTo 前の位置）。
-- 基準をすぐテレポート先にする。調べない時間は作らない
function MovementService.teleported(player: Player, position: Vector3, from: Vector3?)
	local e = getEntry(player)
	if e then
		local _, humanoid = getRootAndHumanoid(player)
		local walkSpeed = if humanoid then humanoid.WalkSpeed else cfg.MinWalkSpeed
		local fromPos = if from then { x = from.X, y = from.Y, z = from.Z } else nil
		MovementLogic.teleport(
			e.tracker,
			os.clock(),
			{ x = position.X, y = position.Y, z = position.Z },
			walkSpeed,
			fromPos
		)
	end
end

-- seconds 秒のあいだ、調べ続けたまま水平の速さを extraSpeed だけ上乗せする（歩きのボヨンパッドなど）
function MovementService.boost(player: Player, seconds: number, extraSpeed: number)
	local e = getEntry(player)
	if e then
		MovementLogic.boost(e.tracker, os.clock(), seconds, extraSpeed)
	end
end

-- 今の位置で観測し直してから、投げ・拾いを受け付けてよいかを返す
-- （フレームの途中で瞬間移動して投げる場合も、ここで捕まえる）
function MovementService.verify(player: Player): boolean
	local now = os.clock()
	observe(player, now)
	local e = entries[player]
	return e == nil or MovementLogic.isTrusted(e.tracker, now)
end

-- 今の移動を本人の操作として数えてよいか（放置判定用。サーバーのテレポート直後・怪しい移動の直後は false）
function MovementService.isPlayerDriven(player: Player): boolean
	local e = entries[player]
	return e ~= nil and MovementLogic.isPlayerDriven(e.tracker, os.clock())
end

local warned: { [Player]: number } = {}

function MovementService.start()
	local function onPlayer(player: Player)
		player.CharacterAdded:Connect(function()
			MovementService.exempt(player, cfg.SpawnExempt)
		end)
	end
	for _, p in Players:GetPlayers() do
		onPlayer(p)
	end
	Players.PlayerAdded:Connect(onPlayer)
	Players.PlayerRemoving:Connect(function(player)
		entries[player] = nil
		warned[player] = nil
	end)

	RunService.Heartbeat:Connect(function()
		local now = os.clock()
		for _, player in Players:GetPlayers() do
			if observe(player, now) and now - (warned[player] or -math.huge) >= 10 then
				warned[player] = now
				warn(`[MovementService] 歩ける距離を超えた移動: {player.Name}({player.UserId})`)
			end
		end
	end)
end

return MovementService
