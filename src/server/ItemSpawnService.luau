--!strict
-- アイテムの出現・拾う判定・消滅（docs/game-spec.md §4.4）。
-- Playing 中だけ出す。拾うのはサーバーが HumanoidRootPart との距離を確認したときだけ
-- （クライアントの「拾った」通知は使わない）。歩ける距離を超えて動いた直後は拾えない（MovementService）。

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local GameConfig = require(Shared:WaitForChild("GameConfig"))
local SpawnLogic = require(Shared:WaitForChild("SpawnLogic"))
local ThrowConfig = require(Shared:WaitForChild("ThrowConfig"))

local ArenaService = require(script.Parent.ArenaService)
local ItemFactory = require(script.Parent.ItemFactory)
local MovementService = require(script.Parent.MovementService)
local Remotes = require(script.Parent.Remotes)
local ThrowService = require(script.Parent.ThrowService)

local ItemSpawnService = {}

type FieldItem = {
	model: Model,
	itemId: string,
	spawnedAt: number,
	position: Vector3,
}

local active = false
local items: { [number]: FieldItem } = {} -- ポイント番号 -> 床の物
local points: { Vector3 } = {}
local lastPoint: number? = nil
local nextSpawnAt = math.huge
local rng = Random.new()
local itemsFolder: Folder
local fxRemote: RemoteEvent

local ITEM_HOVER = 3 -- 床からの高さ

local function countOnField(): number
	local n = 0
	for _ in items do
		n += 1
	end
	return n
end

local function removeAt(index: number)
	local it = items[index]
	if it then
		items[index] = nil
		it.model:Destroy()
	end
end

local function spawnOne(now: number): boolean
	if not SpawnLogic.canSpawn(countOnField()) then
		return false
	end
	local occupied: { [number]: boolean } = {}
	for i in items do
		occupied[i] = true
	end
	local index = SpawnLogic.choosePoint(#points, occupied, lastPoint, rng:NextNumber())
	if not index then
		return false
	end
	local itemId = SpawnLogic.pickItem(rng:NextNumber())
	local item = itemId and ThrowConfig.getItem(itemId)
	if not itemId or not item then
		return false
	end
	local model = ItemFactory.makePickup(item, points[index])
	model.Parent = itemsFolder
	items[index] = { model = model, itemId = itemId, spawnedAt = now, position = points[index] }
	lastPoint = index
	return true
end

function ItemSpawnService.start()
	itemsFolder = ArenaService.getFolder("Items")
	fxRemote = Remotes.event("GameFx")
	-- 出現ポイントの目印（スクリプトで生成）
	local markers = Instance.new("Folder")
	markers.Name = "SpawnMarkers"
	markers.Parent = itemsFolder
	for i, rel in GameConfig.Arena.ItemSpawnPoints do
		local pos = ArenaService.relativePoint(rel, ITEM_HOVER)
		points[i] = pos
		local marker = Instance.new("Part")
		marker.Name = `ItemPoint{i}`
		marker.Shape = Enum.PartType.Cylinder
		marker.Size = Vector3.new(0.1, 5, 5)
		marker.CFrame = CFrame.new(pos.X, pos.Y - ITEM_HOVER + 0.06, pos.Z) * ItemFactory.CYLINDER_UPRIGHT
		marker.Material = Enum.Material.SmoothPlastic
		marker.Color = Color3.fromRGB(255, 255, 255)
		marker.Transparency = 0.7
		marker.Anchored = true
		marker.CanCollide = false
		marker.CanTouch = false
		marker.CanQuery = false
		marker.CastShadow = false
		marker.Parent = markers
	end
end

-- Playing 開始: 最初に InitialCount 個
function ItemSpawnService.startRound(now: number, playerCount: number)
	ItemSpawnService.stopRound()
	active = true
	for _ = 1, GameConfig.ItemSpawn.InitialCount do
		spawnOne(now)
	end
	nextSpawnAt = now + SpawnLogic.interval(playerCount, false)
end

function ItemSpawnService.stopRound()
	active = false
	nextSpawnAt = math.huge
	lastPoint = nil
	for index in items do
		removeAt(index)
	end
end

-- RoundService から定期的に呼ぶ。
-- pickers: 拾える状態のプレイヤーと HumanoidRootPart の位置
function ItemSpawnService.update(now: number, playerCount: number, lastSpurt: boolean, pickers: { [Player]: Vector3 })
	if not active then
		return
	end
	local cfg = GameConfig.ItemSpawn
	-- 消滅
	for index, it in items do
		if now - it.spawnedAt >= cfg.Lifetime then
			removeAt(index)
		end
	end
	-- 拾う（サーバーで距離を確認）
	for index, it in items do
		for player, rootPos in pickers do
			-- 前回位置から歩ける距離を超えて動いた直後（テレポート）は拾えない
			if (rootPos - it.position).Magnitude <= cfg.PickupRadius and MovementService.verify(player) then
				if ThrowService.pickUp(player, it.itemId) then
					removeAt(index)
					fxRemote:FireClient(player, { kind = "Pickup", itemId = it.itemId })
					break
				end
			end
		end
	end
	-- ラストスパートに入ったら、待ち中の出現も短い間隔に合わせる
	if lastSpurt then
		local short = SpawnLogic.interval(playerCount, true)
		if nextSpawnAt - now > short then
			nextSpawnAt = now + short
		end
	end
	-- 出現（人数が変わったら次の出現から新しい間隔）
	if now >= nextSpawnAt then
		spawnOne(now)
		nextSpawnAt = now + SpawnLogic.interval(playerCount, lastSpurt)
	end
end

return ItemSpawnService
