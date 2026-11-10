--!strict
-- サーバー側の投げる処理。
--   ThrowChargeStart()      : 押し始め。サーバー時刻を記録
--   ThrowRelease(direction) : 離した。経過時間から power を計算して投射物を生成
-- クライアントから受け取るのは方向だけ。アイテム・強さ・クールダウン・同時数・生成位置はサーバーが決める。

local Debris = game:GetService("Debris")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local ThrowConfig = require(Shared:WaitForChild("ThrowConfig"))
local ThrowLogic = require(Shared:WaitForChild("ThrowLogic"))

local ThrowService = {}

local states: { [Player]: ThrowLogic.ThrowState } = {}
local projectilesFolder: Folder

local function getState(player: Player): ThrowLogic.ThrowState
	local state = states[player]
	if not state then
		state = ThrowLogic.newState()
		states[player] = state
	end
	return state
end

-- Vector3 / {x,y,z} どちらで来ても純ロジック用テーブルにする
local function toVec3Table(dir: any): any
	if typeof(dir) == "Vector3" then
		return { x = dir.X, y = dir.Y, z = dir.Z }
	end
	return dir
end

local function getRootPart(player: Player): BasePart?
	local character = player.Character
	if not character then
		return nil
	end
	local humanoid = character:FindFirstChildOfClass("Humanoid")
	if not humanoid or humanoid.Health <= 0 then
		return nil
	end
	local root = character:FindFirstChild("HumanoidRootPart")
	if root and root:IsA("BasePart") then
		return root
	end
	return nil
end

local function makeProjectile(item: ThrowConfig.ItemDef): Part
	local part = Instance.new("Part")
	part.Name = "Projectile_" .. item.id
	if item.shape == "Ball" then
		part.Shape = Enum.PartType.Ball
	elseif item.shape == "Cylinder" then
		part.Shape = Enum.PartType.Cylinder
	else
		part.Shape = Enum.PartType.Block
	end
	part.Size = Vector3.new(item.size, item.size, item.size)
	part.BrickColor = BrickColor.new(item.color)
	part.CustomPhysicalProperties = PhysicalProperties.new(item.density, item.friction, item.elasticity)
	part.Anchored = false
	part.CanCollide = true
	return part
end

local function onChargeStart(player: Player)
	ThrowLogic.beginCharge(getState(player), os.clock())
end

local function onRelease(player: Player, direction: any)
	local state = getState(player)
	local now = os.clock()
	-- 検証結果に関係なくチャージは消費する（1 回の Start で複数回投げられないように）
	local chargeStartedAt = ThrowLogic.takeCharge(state)
	local dirTable = toVec3Table(direction)

	local ok, reason = ThrowLogic.validateRelease(state, chargeStartedAt, dirTable, now)
	if not ok then
		-- 連打・長押し放置はよくあるので warn は控えめに
		if reason ~= "cooldown" and reason ~= "too_many_projectiles" and reason ~= "stale_charge" then
			warn(`[ThrowService] rejected {player.Name}: {reason}`)
		end
		return
	end

	local root = getRootPart(player)
	if not root then
		return
	end

	-- アイテムと強さはサーバー側の状態・時刻だけで決める
	local item = ThrowConfig.getItem(state.equippedItemId) :: ThrowConfig.ItemDef
	local power = ThrowLogic.powerFromTimestamps(chargeStartedAt :: number, now)
	local d = ThrowLogic.normalizeDirection(dirTable)
	local dir = Vector3.new(d.x, d.y, d.z)
	local speed = ThrowLogic.computeSpeed(item.id, power)

	local origin = root.Position + dir * ThrowLogic.spawnOffset(item.id)
	local part = makeProjectile(item)
	part.CFrame = CFrame.lookAt(origin, origin + dir)
	part:SetAttribute("OwnerUserId", player.UserId)
	part:SetAttribute("ItemId", item.id)

	ThrowLogic.recordThrow(state, item.id, now)
	part.Destroying:Once(function()
		-- 退出済みプレイヤーの state は消えているので参照し直す
		local s = states[player]
		if s then
			ThrowLogic.releaseProjectile(s)
		end
	end)

	part.Parent = projectilesFolder
	part:SetNetworkOwner(nil) -- 物理はサーバーが持つ
	part.AssemblyLinearVelocity = dir * speed

	Debris:AddItem(part, ThrowConfig.ProjectileLifetime)
end

local function createRemote(name: string): RemoteEvent
	local old = Shared:FindFirstChild(name)
	if old then
		old:Destroy()
	end
	local remote = Instance.new("RemoteEvent")
	remote.Name = name
	remote.Parent = Shared
	return remote
end

-- 装備変更（サーバー内から呼ぶ。クライアント要求を通す場合は呼び出し側で所持確認などをすること）
function ThrowService.setEquippedItem(player: Player, itemId: string): boolean
	return ThrowLogic.setEquippedItem(getState(player), itemId)
end

function ThrowService.getEquippedItem(player: Player): string
	return getState(player).equippedItemId
end

function ThrowService.start()
	-- 実行時に作る（編集時の Workspace には触れない）
	local existing = Workspace:FindFirstChild("Projectiles")
	if existing and existing:IsA("Folder") then
		projectilesFolder = existing
	else
		projectilesFolder = Instance.new("Folder")
		projectilesFolder.Name = "Projectiles"
		projectilesFolder.Parent = Workspace
	end

	createRemote("ThrowChargeStart").OnServerEvent:Connect(onChargeStart)
	createRemote("ThrowRelease").OnServerEvent:Connect(onRelease)

	Players.PlayerRemoving:Connect(function(player)
		states[player] = nil
	end)
end

return ThrowService
