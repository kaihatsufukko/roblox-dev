--!strict
-- サーバー側の投げる処理。
--   ThrowChargeStart()      : 押し始め。サーバー時刻を記録
--   ThrowRelease(direction) : 離した。経過時間から power を計算して投射物を生成
-- クライアントから受け取るのは方向だけ。アイテム・強さ・クールダウン・同時数・生成位置はサーバーが決める。
-- 方向の上下角はサーバーで -30°〜+60° に丸める（ThrowLogic.clampPitch）。
-- 投げる物はサーバーの heldItemId / heldUses（拾った特殊アイテム）→ なければ常備のボール。
-- 監査（§11）:
--   ・キャラ（HumanoidRootPart）がアリーナの範囲内（ArenaService.canThrowFrom）でなければ無視
--   ・キャラから出現位置までサーバーで Raycast し、壁・床（CanCollide の既存パーツ・地形）があれば拒否
--   ・Remote は RemoteGuard で 1人1秒10回まで。拒否は RemoteGuard がまとめて warn する
--   ・MaxChargeTime を超えて押し続けた場合は満タンで投げる
--   ・退出後に遅れて届いた Remote では state を作り直さない
--
-- Player の属性（HUD 表示用。判定には使わない）:
--   HeldItemId / HeldUses   今投げる物と残り回数（ボールは HeldUses = -1 = 無制限）
--   CooldownEndsAt          クールダウンが終わる時刻（workspace:GetServerTimeNow() 基準）
--   CooldownDuration        そのクールダウンの長さ（秒）

local Debris = game:GetService("Debris")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local GameConfig = require(Shared:WaitForChild("GameConfig"))
local ThrowConfig = require(Shared:WaitForChild("ThrowConfig"))
local ThrowLogic = require(Shared:WaitForChild("ThrowLogic"))

local ArenaService = require(script.Parent.ArenaService)
local CollisionGroups = require(script.Parent.CollisionGroups)
local HitService = require(script.Parent.HitService)
local ItemFactory = require(script.Parent.ItemFactory)
local RemoteGuard = require(script.Parent.RemoteGuard)
local Remotes = require(script.Parent.Remotes)

local ThrowService = {}

local states: { [Player]: ThrowLogic.ThrowState } = {}
local projectilesFolder: Folder

-- 投げてよいか（フェーズ・観戦・ラグドールなど）。RoundService が設定する。
local throwGate: (Player) -> boolean = function()
	return true
end
local inputCallbacks: { (Player) -> () } = {}
local thrownCallbacks: { (Player, string) -> () } = {}

-- 退出後（PlayerRemoving 後に遅れて届いた Remote など）は nil を返し、state を作り直さない
local function getState(player: Player): ThrowLogic.ThrowState?
	local state = states[player]
	if not state then
		if player.Parent ~= Players then
			return nil
		end
		state = ThrowLogic.newState()
		states[player] = state
	end
	return state
end

local function publish(player: Player, state: ThrowLogic.ThrowState)
	local current = ThrowLogic.currentItemId(state)
	player:SetAttribute("HeldItemId", current)
	player:SetAttribute("HeldUses", if state.heldItemId ~= nil then state.heldUses else -1)
end

local function publishCooldown(player: Player, duration: number)
	player:SetAttribute("CooldownDuration", duration)
	player:SetAttribute("CooldownEndsAt", Workspace:GetServerTimeNow() + duration)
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

local function fireCallbacks(player: Player)
	for _, cb in inputCallbacks do
		task.spawn(cb, player)
	end
end

-- 拒否の記録（1件ずつ warn せず RemoteGuard がまとめて出す）
local function reject(player: Player, reason: string)
	RemoteGuard.reject(player, "ThrowRelease", reason)
end

-- キャラの中心から出現位置までに壁・床があるか。
-- キャラ・実行時フォルダ（投射物・アイテム・ギミック）は無視し、CanCollide のパーツと地形だけを見る。
-- 半径ぶんは伸ばさない（下向き -30° のビーチボールなどで平らな床に当たって誤って拒否するため）。
local function isSpawnBlocked(from: Vector3, to: Vector3): boolean
	local delta = to - from
	local length = delta.Magnitude
	if length < 1e-3 then
		return false
	end
	local ignore: { Instance } = ArenaService.runtimeFolders()
	for _, p in Players:GetPlayers() do
		if p.Character then
			table.insert(ignore, p.Character)
		end
	end
	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Exclude
	params.FilterDescendantsInstances = ignore
	params.RespectCanCollide = true
	params.IgnoreWater = true
	return Workspace:Raycast(from, delta, params) ~= nil
end

local function onChargeStart(player: Player)
	local state = getState(player)
	if not state then
		return
	end
	ThrowLogic.beginCharge(state, os.clock())
	fireCallbacks(player)
end

local function onRelease(player: Player, direction: any)
	local state = getState(player)
	if not state then
		return
	end
	local now = os.clock()
	-- 検証結果に関係なくチャージは消費する（1 回の Start で複数回投げられないように）
	local chargeStartedAt = ThrowLogic.takeCharge(state)
	local dirTable = toVec3Table(direction)

	local ok, reason = ThrowLogic.validateRelease(state, chargeStartedAt, dirTable, now)
	if not ok then
		-- 連打（クールダウン中・同時数上限）は普通のプレイでも起きるので記録しない
		if reason ~= "cooldown" and reason ~= "too_many_projectiles" then
			reject(player, reason or "invalid")
		end
		return
	end

	-- フェーズ（Countdown・Results は不可）・観戦・ラグドール中などはサーバーが判断
	if not throwGate(player) then
		return
	end

	local root = getRootPart(player)
	if not root then
		return
	end
	-- キャラがアリーナの範囲内（水平・高さ）にいなければ無視
	if not ArenaService.canThrowFrom(root.Position) then
		reject(player, "out_of_arena")
		return
	end

	-- アイテムと強さはサーバー側の状態・時刻だけで決める
	local itemId = ThrowLogic.currentItemId(state)
	local item = ThrowConfig.getItem(itemId) :: ThrowConfig.ItemDef
	local power = ThrowLogic.powerFromTimestamps(chargeStartedAt :: number, now)
	local d = ThrowLogic.clampPitch(dirTable) :: ThrowLogic.Vec3
	local dir = Vector3.new(d.x, d.y, d.z)
	local speed = ThrowLogic.computeSpeed(item.id, power)

	local origin = root.Position + dir * ThrowLogic.spawnOffset(item.id)
	-- 壁の向こう・床の下に出さない
	if isSpawnBlocked(root.Position, origin) then
		reject(player, "spawn_blocked")
		return
	end
	-- 円柱は X 軸が長さ方向なので、lookAt だと軸が進行方向と直角になり床で前に転がる（§7.1）
	local part = ItemFactory.makeProjectile(item, CFrame.lookAt(origin, origin + dir))
	part.CollisionGroup = CollisionGroups.Projectiles
	part:SetAttribute("OwnerUserId", player.UserId)
	part:SetAttribute("ItemId", item.id)

	ThrowLogic.recordThrow(state, item.id, now)
	ThrowLogic.consumeHeldUse(state, item.id)
	publish(player, state)
	publishCooldown(player, item.cooldown)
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

	HitService.track(part, player, item.id)
	Debris:AddItem(part, ThrowConfig.ProjectileLifetime)

	fireCallbacks(player)
	for _, cb in thrownCallbacks do
		task.spawn(cb, player, item.id)
	end
end

-- 装備変更（サーバー内から呼ぶ。クライアント要求を通す場合は呼び出し側で所持確認などをすること）
function ThrowService.setEquippedItem(player: Player, itemId: string): boolean
	local state = getState(player)
	if not state then
		return false
	end
	local ok = ThrowLogic.setEquippedItem(state, itemId)
	publish(player, state)
	return ok
end

function ThrowService.getEquippedItem(player: Player): string
	local state = getState(player)
	return if state then state.equippedItemId else ThrowConfig.DefaultItemId
end

function ThrowService.getCurrentItem(player: Player): string
	local state = getState(player)
	return if state then ThrowLogic.currentItemId(state) else ThrowConfig.DefaultItemId
end

-- 特殊アイテムを拾わせる（ItemSpawnService がサーバーで距離を確認してから呼ぶ）
function ThrowService.pickUp(player: Player, itemId: string): boolean
	local state = getState(player)
	if not state then
		return false
	end
	local ok = ThrowLogic.pickUpItem(state, itemId)
	if ok then
		publish(player, state)
	end
	return ok
end

function ThrowService.clearAllHeld()
	for player, state in states do
		ThrowLogic.clearHeldItem(state)
		publish(player, state)
	end
end

function ThrowService.clearProjectiles()
	projectilesFolder:ClearAllChildren()
end

function ThrowService.setGate(gate: (Player) -> boolean)
	throwGate = gate
end

-- 入力（チャージ開始・投げた）があったとき。放置判定に使う
function ThrowService.onInput(callback: (Player) -> ())
	table.insert(inputCallbacks, callback)
end

-- 投げたとき（出現保護の解除など）
function ThrowService.onThrown(callback: (Player, string) -> ())
	table.insert(thrownCallbacks, callback)
end

function ThrowService.start()
	-- 実行時フォルダは ArenaService が作る（編集時の Workspace には触れない）
	projectilesFolder = ArenaService.getFolder("Projectiles")

	RemoteGuard.connect(Remotes.event("ThrowChargeStart"), GameConfig.RateLimits.ThrowChargeStart, function(player)
		onChargeStart(player)
	end)
	RemoteGuard.connect(Remotes.event("ThrowRelease"), GameConfig.RateLimits.ThrowRelease, onRelease)

	local function onPlayer(player: Player)
		local state = getState(player)
		if state then
			publish(player, state)
		end
	end
	for _, p in Players:GetPlayers() do
		onPlayer(p)
	end
	Players.PlayerAdded:Connect(onPlayer)
	Players.PlayerRemoving:Connect(function(player)
		states[player] = nil
	end)
end

return ThrowService
