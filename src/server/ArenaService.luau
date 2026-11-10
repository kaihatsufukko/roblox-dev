--!strict
-- アリーナの位置・大きさの取得と、実行時フォルダの用意。
-- 編集時に置かれた Workspace のパーツは読むだけ（消さない・動かさない・プロパティを変えない）。
-- 実行時に作る物はすべて Workspace 直下の専用フォルダ（GameConfig.RuntimeFolders）に入れる。

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local ArenaLogic = require(Shared:WaitForChild("ArenaLogic"))
local GameConfig = require(Shared:WaitForChild("GameConfig"))

local ArenaService = {}

local bounds: ArenaLogic.ArenaBounds
local folders: { [string]: Folder } = {}
local arenaInstance: Instance? = nil

local function getOrCreateFolder(name: string): Folder
	local existing = Workspace:FindFirstChild(name)
	if existing and existing:IsA("Folder") then
		return existing
	end
	local folder = Instance.new("Folder")
	folder.Name = name
	folder.Parent = Workspace
	return folder
end

local function toVector3(v: ArenaLogic.Vec3): Vector3
	return Vector3.new(v.x, v.y, v.z)
end

-- 床を探すレイ: 実行時フォルダとキャラクターは無視する
local function groundParams(includeOnly: Instance?): RaycastParams
	local params = RaycastParams.new()
	if includeOnly then
		params.FilterType = Enum.RaycastFilterType.Include
		params.FilterDescendantsInstances = { includeOnly }
	else
		params.FilterType = Enum.RaycastFilterType.Exclude
		local ignore: { Instance } = {}
		for _, f in folders do
			table.insert(ignore, f)
		end
		for _, p in Players:GetPlayers() do
			if p.Character then
				table.insert(ignore, p.Character)
			end
		end
		params.FilterDescendantsInstances = ignore
	end
	params.IgnoreWater = true
	return params
end

local function detectArena(): ArenaLogic.ArenaBounds
	local cfg = GameConfig.Arena
	local found = Workspace:FindFirstChild(cfg.WorkspaceName)
	if found and (found:IsA("Model") or found:IsA("BasePart")) then
		local cf: CFrame, size: Vector3
		if found:IsA("Model") then
			cf, size = found:GetBoundingBox()
		else
			local part = found :: BasePart
			cf, size = part.CFrame, part.Size
		end
		local top = cf.Position.Y + size.Y / 2
		local floorY = top
		local hit = Workspace:Raycast(
			Vector3.new(cf.Position.X, top + 1, cf.Position.Z),
			Vector3.new(0, -(size.Y + 2), 0),
			groundParams(found)
		)
		if hit then
			floorY = hit.Position.Y
		end
		arenaInstance = found
		print(`[ArenaService] Workspace.{cfg.WorkspaceName} を使用（{math.floor(size.X)}×{math.floor(size.Z)}, 床 Y={floorY}）`)
		return ArenaLogic.newBounds({ x = cf.Position.X, y = floorY, z = cf.Position.Z }, size.X, size.Z)
	end
	-- このプレイスの既定（Workspace.Arena は無く、床は地形）
	local b = ArenaLogic.defaultBounds()
	print(`[ArenaService] GameConfig.Arena の確定値を使用（Center=({b.center.x}, {b.center.y}, {b.center.z}), HalfSize={cfg.HalfSize}, KillY={b.killY}）`)
	return b
end

function ArenaService.start()
	for key, name in GameConfig.RuntimeFolders do
		folders[key] = getOrCreateFolder(name)
	end
	bounds = detectArena()
end

function ArenaService.getBounds(): ArenaLogic.ArenaBounds
	return bounds
end

function ArenaService.getArenaInstance(): Instance?
	return arenaInstance
end

-- "Projectiles" | "Items" | "Gimmicks"
function ArenaService.getFolder(key: string): Folder
	local f = folders[key]
	assert(f, `unknown runtime folder {key}`)
	return f
end

function ArenaService.center(): Vector3
	return toVector3(bounds.center)
end

function ArenaService.radius(): number
	return ArenaLogic.radius(bounds)
end

-- (x, z) の床の高さ。見つからなければアリーナの床の高さ。
function ArenaService.groundYAt(x: number, z: number): number
	local fromY = bounds.center.y + 200
	local hit = Workspace:Raycast(Vector3.new(x, fromY, z), Vector3.new(0, -400, 0), groundParams(nil))
	if hit and hit.Position.Y > bounds.killY then
		return hit.Position.Y
	end
	return bounds.center.y
end

-- 割合で書いた相対座標 -> 床の上 height studs の位置
function ArenaService.relativePoint(rel: { x: number, z: number }, height: number): Vector3
	local x, z = ArenaLogic.relativeToWorld(bounds, rel)
	return Vector3.new(x, ArenaService.groundYAt(x, z) + height, z)
end

-- 中心から角度 angle（ラジアン）、距離 dist の床の上 height studs の位置
function ArenaService.polarPoint(angle: number, dist: number, height: number): Vector3
	local x = bounds.center.x + math.cos(angle) * dist
	local z = bounds.center.z + math.sin(angle) * dist
	return Vector3.new(x, ArenaService.groundYAt(x, z) + height, z)
end

-- 投げてよい位置か（キャラがアリーナの範囲内・高さも妥当）
function ArenaService.canThrowFrom(pos: Vector3): boolean
	return ArenaLogic.canThrowFrom(bounds, { x = pos.X, y = pos.Y, z = pos.Z })
end

-- 実行時フォルダ（投射物・アイテム・ギミック）
function ArenaService.runtimeFolders(): { Instance }
	local list: { Instance } = {}
	for _, f in folders do
		table.insert(list, f)
	end
	return list
end

function ArenaService.isRingOut(pos: Vector3): boolean
	return ArenaLogic.isRingOut(bounds, { x = pos.X, y = pos.Y, z = pos.Z })
end

-- プレイヤーの出現位置（Config の SpawnPoints から）。中心を向く。
function ArenaService.spawnCFrames(): { CFrame }
	local list = {}
	local c = ArenaService.center()
	for _, rel in GameConfig.Arena.SpawnPoints do
		local pos = ArenaService.relativePoint(rel, GameConfig.Arena.SpawnHeight)
		local look = Vector3.new(c.X, pos.Y, c.Z)
		if (look - pos).Magnitude < 1e-3 then
			table.insert(list, CFrame.new(pos))
		else
			table.insert(list, CFrame.lookAt(pos, look))
		end
	end
	return list
end

return ArenaService
