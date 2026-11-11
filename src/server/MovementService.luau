--!strict
-- 移動距離のチェック（テレポート対策。docs/game-spec.md §11）。判定は Shared/MovementLogic（Lune でテスト）。
-- 毎フレーム HumanoidRootPart の位置を観測し、歩ける距離（WalkSpeed × 経過時間 + 余裕）を超えて動いたら
-- しばらく投げ（ThrowService）と拾い（RoundService → ItemSpawnService）を無視する。
-- 除外: ラグドール中・落下中（RagdollService が setIncapacitatedCheck で渡す）とその直後、
--       サーバーのテレポート（RagdollService.teleport）、歩きのボヨンパッド（GimmickService）、キャラ出現。
-- このモジュールはほかのサービスを require しない（循環を避けるため）。

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local GameConfig = require(Shared:WaitForChild("GameConfig"))
local MovementLogic = require(Shared:WaitForChild("MovementLogic"))

local MovementService = {}

local cfg = GameConfig.Movement

type Entry = { tracker: MovementLogic.Tracker, incapacitated: boolean }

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
		e = { tracker = MovementLogic.newTracker(), incapacitated = false }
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
		-- 起き上がった・落下から戻った直後はノックバックの惰性で速く動くことがある
		MovementLogic.exempt(e.tracker, now, cfg.RagdollRecoverExempt)
	end
	e.incapacitated = incap
	local p = root.Position
	return MovementLogic.observe(e.tracker, { x = p.X, y = p.Y, z = p.Z }, now, humanoid.WalkSpeed, incap)
end

function MovementService.setIncapacitatedCheck(check: (Player) -> boolean)
	incapacitatedCheck = check
end

-- seconds 秒のあいだ調べない（サーバーのテレポート・パッドなど）
function MovementService.exempt(player: Player, seconds: number?)
	local e = getEntry(player)
	if e then
		MovementLogic.exempt(e.tracker, os.clock(), seconds or cfg.TeleportExempt)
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
