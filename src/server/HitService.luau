--!strict
-- 命中判定（docs/game-spec.md §5.1）。サーバーのみ。クライアントからの「当たった」報告は受け付けない。
-- 毎 Heartbeat、前フレーム位置 → 今の位置の間を Spherecast（球）／Blockcast（木箱・タル）し、
-- さらに今の位置で重なり判定（シェイプキャストは最初から重なっている物を検出しないため）をする。
-- 1つの投射物が当てられる人数は ItemRules.maxVictims、同じ相手には1回だけ、自分には当たらない。

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local GameConfig = require(Shared:WaitForChild("GameConfig"))
local KnockbackLogic = require(Shared:WaitForChild("KnockbackLogic"))

local RagdollService = require(script.Parent.RagdollService)
local Remotes = require(script.Parent.Remotes)
local ScoreService = require(script.Parent.ScoreService)

local HitService = {}

type Tracked = {
	part: BasePart,
	owner: Player,
	itemId: string,
	rule: GameConfig.ItemRule,
	victims: { [Player]: boolean },
	victimCount: number,
	prevPos: Vector3,
	prevVel: Vector3,
}

local tracked: { [BasePart]: Tracked } = {}
local fxRemote: RemoteEvent

local MIN_CAST = 0.01

function HitService.track(part: BasePart, owner: Player, itemId: string)
	local rule = GameConfig.getItemRule(itemId)
	if not rule then
		return
	end
	tracked[part] = {
		part = part,
		owner = owner,
		itemId = itemId,
		rule = rule,
		victims = {},
		victimCount = 0,
		prevPos = part.Position,
		prevVel = part.AssemblyLinearVelocity,
	}
	part.Destroying:Once(function()
		tracked[part] = nil
	end)
end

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

-- 今当てられる相手のキャラクター一覧（投げた本人・この投射物で当てた人を除く）
local function candidates(t: Tracked, hittable: { [Player]: Model }): { Instance }
	local list: { Instance } = {}
	for player, character in hittable do
		if player ~= t.owner and not t.victims[player] then
			table.insert(list, character)
		end
	end
	return list
end

local function castOnce(t: Tracked, include: { Instance }, fromPos: Vector3, toPos: Vector3): (Player?, Vector3?)
	local part = t.part
	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Include
	params.FilterDescendantsInstances = include
	local delta = toPos - fromPos
	if delta.Magnitude > MIN_CAST then
		local result: RaycastResult?
		if t.rule.castShape == "Block" then
			local rotation = part.CFrame - part.CFrame.Position
			result = Workspace:Blockcast(CFrame.new(fromPos) * rotation, part.Size, delta, params)
		else
			result = Workspace:Spherecast(fromPos, part.Size.X / 2, delta, params)
		end
		if result then
			local victim = playerFromPart(result.Instance)
			if victim then
				return victim, result.Position
			end
		end
	end
	-- 今の位置で重なっているか
	local overlap = OverlapParams.new()
	overlap.FilterType = Enum.RaycastFilterType.Include
	overlap.FilterDescendantsInstances = include
	local parts: { BasePart }
	if t.rule.castShape == "Block" then
		parts = Workspace:GetPartBoundsInBox(part.CFrame, part.Size, overlap)
	else
		parts = Workspace:GetPartBoundsInRadius(toPos, part.Size.X / 2, overlap)
	end
	for _, p in parts do
		local victim = playerFromPart(p)
		if victim then
			return victim, toPos
		end
	end
	return nil, nil
end

local function applyHit(t: Tracked, victim: Player, hitPos: Vector3, now: number)
	t.victims[victim] = true
	t.victimCount += 1
	local character = victim.Character
	local root = character and character:FindFirstChild("HumanoidRootPart")
	local victimPos = if root and root:IsA("BasePart") then root.Position else hitPos
	local travel = t.prevVel
	if travel.Magnitude < 1 then
		travel = t.part.AssemblyLinearVelocity
	end
	local fallback = victimPos - t.part.Position
	local kb = KnockbackLogic.compute(
		t.itemId,
		math.max(t.prevVel.Magnitude, t.part.AssemblyLinearVelocity.Magnitude),
		{ x = travel.X, y = travel.Y, z = travel.Z },
		{ x = fallback.X, y = fallback.Y, z = fallback.Z }
	)
	if not kb then
		return
	end
	-- 点数（Playing 中の参加者同士だけ hitId が返る）→ ノックバック（フリープレイでもする）
	local hitId = ScoreService.onHit(if t.owner.Parent == Players then t.owner else nil, victim, now)
	RagdollService.knockback(victim, Vector3.new(kb.velocity.x, kb.velocity.y, kb.velocity.z), kb.ragdollTime, hitId)
	fxRemote:FireAllClients({ kind = "Hit", position = hitPos, itemId = t.itemId })
end

local function step()
	if next(tracked) == nil then
		return
	end
	local now = os.clock()
	-- 当てられる状態のキャラクターを1回だけ集める
	local hittable: { [Player]: Model } = {}
	for _, player in Players:GetPlayers() do
		local character = player.Character
		local humanoid = character and character:FindFirstChildOfClass("Humanoid")
		if character and humanoid and humanoid.Health > 0 and RagdollService.isHittable(player, now) then
			hittable[player] = character
		end
	end

	for part, t in tracked do
		if not part.Parent then
			tracked[part] = nil
			continue
		end
		local curPos = part.Position
		local fromPos = t.prevPos
		local guard = 0
		while t.victimCount < t.rule.maxVictims and guard < t.rule.maxVictims do
			guard += 1
			local include = candidates(t, hittable)
			if #include == 0 then
				break
			end
			local victim, hitPos = castOnce(t, include, fromPos, curPos)
			if not victim or not hitPos then
				break
			end
			hittable[victim] = nil -- 同じフレームでほかの投射物にも当たらない（ラグドール開始で無敵）
			applyHit(t, victim, hitPos, now)
		end
		t.prevPos = curPos
		t.prevVel = part.AssemblyLinearVelocity
	end
end

function HitService.start()
	fxRemote = Remotes.event("GameFx")
	RunService.Heartbeat:Connect(step)
end

return HitService
