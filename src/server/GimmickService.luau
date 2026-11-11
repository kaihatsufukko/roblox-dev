--!strict
-- ギミック（docs/game-spec.md §8）。すべてスクリプトで生成し Workspace.RuntimeGimmicks に入れる。
--   ボヨンパッド: ラグドール中のプレイヤーが触れたら上向き 120 で打ち上げ＋最後に当てた人に +20（1命中1回）。
--                 歩いて乗ったら 60 で軽く跳ねる（点数なし）。投射物は光って跳ね返す。
--   まと      : Playing 開始5秒後に1個。投射物が当たると割れて投げた人に +30。8秒後に別の位置。

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Debris = game:GetService("Debris")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local GameConfig = require(Shared:WaitForChild("GameConfig"))

local ArenaService = require(script.Parent.ArenaService)
local ItemFactory = require(script.Parent.ItemFactory)
local MovementService = require(script.Parent.MovementService)
local RagdollService = require(script.Parent.RagdollService)
local Remotes = require(script.Parent.Remotes)
local ScoreService = require(script.Parent.ScoreService)

local GimmickService = {}

type Pad = {
	base: BasePart,
	top: BasePart,
	launchCooldownUntil: number, -- ラグドール打ち上げ（パッドごと）
	walkCooldown: { [Player]: number }, -- 歩いて乗ったとき（パッド×プレイヤーごと）
	projectileCooldown: { [BasePart]: number },
}

local pads: { Pad } = {}
local gimmicksFolder: Folder
local fxRemote: RemoteEvent
local rng = Random.new()

local targetModel: Model? = nil
local targetSpawnAt = math.huge
local targetActive = false
local lastTargetPos: Vector3? = nil

local PAD_COLOR = BrickColor.new("Hot pink")

local function playerFromPart(inst: Instance): Player?
	local model = inst:FindFirstAncestorOfClass("Model")
	while model do
		if model:FindFirstChildOfClass("Humanoid") then
			return Players:GetPlayerFromCharacter(model)
		end
		model = model:FindFirstAncestorOfClass("Model")
	end
	return nil
end

local function isProjectile(part: BasePart): boolean
	return part:IsDescendantOf(ArenaService.getFolder("Projectiles")) and part:GetAttribute("OwnerUserId") ~= nil
end

local function makeDisc(name: string, diameter: number, thickness: number, cf: CFrame, color: BrickColor, material: Enum.Material): Part
	local p = Instance.new("Part")
	p.Name = name
	p.Shape = Enum.PartType.Cylinder
	p.Size = Vector3.new(thickness, diameter, diameter)
	p.CFrame = cf
	p.BrickColor = color
	p.Material = material
	p.Anchored = true
	p.TopSurface = Enum.SurfaceType.Smooth
	p.BottomSurface = Enum.SurfaceType.Smooth
	return p
end

---------------------------------------------------------------------------
-- ボヨンパッド
---------------------------------------------------------------------------

local function onPadTouched(pad: Pad, hit: BasePart)
	local now = os.clock()
	local cfg = GameConfig.Gimmick.BouncePad
	if isProjectile(hit) then
		local untilT = pad.projectileCooldown[hit]
		if untilT and now < untilT then
			return
		end
		pad.projectileCooldown[hit] = now + 0.3
		local v = hit.AssemblyLinearVelocity
		hit.AssemblyLinearVelocity = Vector3.new(v.X, math.max(v.Y, 0) + cfg.ProjectileBoost, v.Z)
		fxRemote:FireAllClients({ kind = "PadFlash", position = pad.top.Position })
		return
	end
	local player = playerFromPart(hit)
	if not player then
		return
	end
	if RagdollService.isRagdolled(player) then
		if now < pad.launchCooldownUntil then
			return
		end
		pad.launchCooldownUntil = now + cfg.PointCooldown
		RagdollService.launch(player, cfg.Launch)
		ScoreService.onPadBounce(player, now)
		fxRemote:FireAllClients({ kind = "PadBounce", position = pad.top.Position })
	elseif not RagdollService.isIncapacitated(player) then
		local untilT = pad.walkCooldown[player]
		if untilT and now < untilT then
			return
		end
		pad.walkCooldown[player] = now + cfg.PointCooldown
		-- 跳ねた直後も移動距離チェック（テレポート対策）は続け、パッドの水平速度ぶんだけ許容を足す
		MovementService.boost(player, GameConfig.Movement.PadBoost, GameConfig.Movement.PadExtraSpeed)
		-- 歩いているキャラはクライアント所有なので、本人のクライアントで速度を与える（点数なし）
		fxRemote:FireClient(player, { kind = "WalkBounce", velocity = cfg.WalkLaunch, position = pad.top.Position })
		fxRemote:FireAllClients({ kind = "PadFlash", position = pad.top.Position })
	end
end

local function createPads()
	local cfg = GameConfig.Gimmick.BouncePad
	local dist = ArenaService.radius() * cfg.RadiusFraction
	for i = 1, cfg.Count do
		local angle = (i - 1) * (2 * math.pi / cfg.Count)
		local ground = ArenaService.polarPoint(angle, dist, 0)
		local baseCf = CFrame.new(ground + Vector3.new(0, cfg.Thickness / 2, 0)) * ItemFactory.CYLINDER_UPRIGHT
		local base = makeDisc(`BouncePad{i}`, cfg.Diameter, cfg.Thickness, baseCf, PAD_COLOR, Enum.Material.Neon)
		base:SetAttribute("Pulse", true)
		local topCf = CFrame.new(ground + Vector3.new(0, cfg.Thickness + 0.1, 0)) * ItemFactory.CYLINDER_UPRIGHT
		local top = makeDisc("Top", cfg.Diameter - 2, 0.2, topCf, BrickColor.new("White"), Enum.Material.SmoothPlastic)
		top.CanCollide = false
		top.Parent = base
		base.Parent = gimmicksFolder
		local pad: Pad = {
			base = base,
			top = top,
			launchCooldownUntil = 0,
			walkCooldown = {},
			projectileCooldown = {},
		}
		base.Touched:Connect(function(hit)
			onPadTouched(pad, hit)
		end)
		top.Touched:Connect(function(hit)
			onPadTouched(pad, hit)
		end)
		table.insert(pads, pad)
	end
end

---------------------------------------------------------------------------
-- まと
---------------------------------------------------------------------------

local function shatter(position: Vector3)
	for _ = 1, 10 do
		local shard = Instance.new("Part")
		shard.Name = "Shard"
		shard.Size = Vector3.one * rng:NextNumber(0.3, 0.7)
		shard.BrickColor = if rng:NextNumber() < 0.5 then BrickColor.new("Bright red") else BrickColor.new("White")
		shard.Material = Enum.Material.SmoothPlastic
		shard.CFrame = CFrame.new(position)
		shard.CanCollide = false
		shard.CanTouch = false
		shard.CanQuery = false
		shard.Parent = gimmicksFolder
		shard.AssemblyLinearVelocity = Vector3.new(rng:NextNumber(-25, 25), rng:NextNumber(10, 35), rng:NextNumber(-25, 25))
		Debris:AddItem(shard, 1)
	end
end

local function chooseTargetPosition(): Vector3
	local cfg = GameConfig.Gimmick.Target
	local maxDist = ArenaService.radius() * cfg.AreaFraction
	local best = ArenaService.center()
	for _ = 1, 10 do
		local angle = rng:NextNumber(0, 2 * math.pi)
		local dist = math.sqrt(rng:NextNumber()) * maxDist
		local pos = ArenaService.polarPoint(angle, dist, rng:NextNumber(cfg.MinHeight, cfg.MaxHeight))
		best = pos
		local last = lastTargetPos
		if last == nil or (pos - last).Magnitude >= cfg.Diameter * 2 then
			break
		end
	end
	return best
end

local function destroyTarget()
	if targetModel then
		targetModel:Destroy()
		targetModel = nil
	end
end

local function spawnTarget()
	destroyTarget()
	local cfg = GameConfig.Gimmick.Target
	local pos = chooseTargetPosition()
	lastTargetPos = pos
	local model = Instance.new("Model")
	model.Name = "Target"
	-- 縦向きの円柱（X 軸が水平なので、そのまま置くと面が横を向く）
	local face = makeDisc("Face", cfg.Diameter, 0.4, CFrame.new(pos), BrickColor.new("White"), Enum.Material.SmoothPlastic)
	face.Parent = model
	local ring = makeDisc("Ring", cfg.Diameter / 2, 0.5, CFrame.new(pos), BrickColor.new("Bright red"), Enum.Material.SmoothPlastic)
	ring.Parent = model
	local core = Instance.new("Part")
	core.Name = "Core"
	core.Shape = Enum.PartType.Ball
	core.Size = Vector3.one * 0.8
	core.CFrame = CFrame.new(pos)
	core.Material = Enum.Material.Neon
	core.BrickColor = BrickColor.new("Bright yellow")
	core.Anchored = true
	core.Parent = model
	model.PrimaryPart = face
	face:SetAttribute("Spin", true)
	model.Parent = gimmicksFolder
	targetModel = model

	local broken = false
	local function onTouched(hit: BasePart)
		if broken or not isProjectile(hit) then
			return
		end
		broken = true
		local now = os.clock()
		local owner = Players:GetPlayerByUserId(hit:GetAttribute("OwnerUserId") :: number)
		ScoreService.onTargetHit(owner, now)
		fxRemote:FireAllClients({ kind = "TargetBreak", position = pos })
		shatter(pos)
		destroyTarget()
		targetSpawnAt = now + cfg.Respawn
	end
	for _, p in model:GetChildren() do
		if p:IsA("BasePart") then
			p.Touched:Connect(onTouched)
		end
	end
end

---------------------------------------------------------------------------

function GimmickService.start()
	gimmicksFolder = ArenaService.getFolder("Gimmicks")
	fxRemote = Remotes.event("GameFx")
	createPads()
	Players.PlayerRemoving:Connect(function(player)
		for _, pad in pads do
			pad.walkCooldown[player] = nil
		end
	end)
end

function GimmickService.startRound(now: number)
	targetActive = GameConfig.Gimmick.Target.Enabled
	targetSpawnAt = now + GameConfig.Gimmick.Target.FirstDelay
	lastTargetPos = nil
end

function GimmickService.stopRound()
	targetActive = false
	targetSpawnAt = math.huge
	destroyTarget()
end

function GimmickService.update(now: number)
	if targetActive and targetModel == nil and now >= targetSpawnAt then
		targetSpawnAt = math.huge
		spawnTarget()
	end
	-- 消えた投射物のクールダウン記録を掃除
	for _, pad in pads do
		for part, untilT in pad.projectileCooldown do
			if now >= untilT or not part.Parent then
				pad.projectileCooldown[part] = nil
			end
		end
	end
end

return GimmickService
