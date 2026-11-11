--!strict
-- ノックバック・ラグドール・無敵時間・距離計測・場外とリスポーン（docs/game-spec.md §5.2〜§5.4）。
--
-- 被弾したら HumanoidRootPart を一時的にサーバー所有（SetNetworkOwner(nil)）にして速度を与え、
-- Humanoid を Physics 状態にして関節（Motor6D）を BallSocketConstraint に置き換える。
-- 起き上がったら関節を戻し、所有権を本人に返す。距離はサーバーで測る（水平距離）。
--
-- Player の属性（クライアントの表示用）:
--   Ragdolled: boolean     ラグドール中（クライアントは自分の Humanoid の状態を合わせる）
--   Invulnerable: boolean  起き上がり後の無敵・出現保護（半透明で点滅）

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local ArenaLogic = require(Shared:WaitForChild("ArenaLogic"))
local GameConfig = require(Shared:WaitForChild("GameConfig"))

local ArenaService = require(script.Parent.ArenaService)
local MovementService = require(script.Parent.MovementService)
local ScoreService = require(script.Parent.ScoreService)

local RagdollService = {}

type Measure = {
	hitId: number,
	startPos: Vector3,
	startedAt: number,
}

type Status = {
	ragdolled: boolean,
	ragdollEndsAt: number,
	invulnUntil: number,
	protectUntil: number,
	falling: boolean,
	spectator: boolean,
	measure: Measure?,
	lastPos: Vector3?,
	teleportGen: number, -- テレポート・リスポーンのたびに +1（場外後の遅れたテレポートが新しい位置を上書きしないため）
	saved: { [BasePart]: boolean }, -- ラグドール前の CanCollide
	ragdollObjects: { Instance },
	disabledMotors: { Motor6D },
}

local statuses: { [Player]: Status } = {}
local rng = Random.new()

local ragdollEndedCallbacks: { (Player) -> () } = {}

local function getStatus(player: Player): Status
	local s = statuses[player]
	if not s then
		s = {
			ragdolled = false,
			ragdollEndsAt = 0,
			invulnUntil = 0,
			protectUntil = 0,
			falling = false,
			spectator = false,
			measure = nil,
			lastPos = nil,
			teleportGen = 0,
			saved = {},
			ragdollObjects = {},
			disabledMotors = {},
		}
		statuses[player] = s
	end
	return s
end

local function getParts(player: Player): (Model?, Humanoid?, BasePart?)
	local character = player.Character
	if not character then
		return nil, nil, nil
	end
	local humanoid = character:FindFirstChildOfClass("Humanoid")
	local root = character:FindFirstChild("HumanoidRootPart")
	if humanoid and humanoid.Health > 0 and root and root:IsA("BasePart") then
		return character, humanoid, root
	end
	return character, nil, nil
end

local function setOwner(root: BasePart, owner: Player?)
	if root:IsDescendantOf(workspace) and root:CanSetNetworkOwnership() then
		pcall(function()
			root:SetNetworkOwner(owner)
		end)
	end
end

local function horizontalDistance(a: Vector3, b: Vector3): number
	return ArenaLogic.horizontalDistance({ x = a.X, y = a.Y, z = a.Z }, { x = b.X, y = b.Y, z = b.Z })
end

-- 関節を BallSocket に置き換える（Root ジョイントは残して HumanoidRootPart を体に付けたままにする）
local function applyRagdollJoints(character: Model, s: Status)
	for _, d in character:GetDescendants() do
		if d:IsA("Motor6D") and d.Name ~= "Root" and d.Name ~= "RootJoint" and d.Enabled then
			local part0, part1 = d.Part0, d.Part1
			if part0 and part1 then
				local a0 = Instance.new("Attachment")
				a0.Name = "RagdollAttachment"
				a0.CFrame = d.C0
				a0.Parent = part0
				local a1 = Instance.new("Attachment")
				a1.Name = "RagdollAttachment"
				a1.CFrame = d.C1
				a1.Parent = part1
				local socket = Instance.new("BallSocketConstraint")
				socket.Name = "RagdollSocket"
				socket.Attachment0 = a0
				socket.Attachment1 = a1
				socket.LimitsEnabled = true
				socket.UpperAngle = 70
				socket.TwistLimitsEnabled = true
				socket.TwistLowerAngle = -45
				socket.TwistUpperAngle = 45
				socket.Parent = part1
				table.insert(s.ragdollObjects, a0)
				table.insert(s.ragdollObjects, a1)
				table.insert(s.ragdollObjects, socket)
				d.Enabled = false
				table.insert(s.disabledMotors, d)
			end
		end
	end
	-- 手足が床をすり抜けないように当たりを付ける（終わったら戻す）
	for _, d in character:GetDescendants() do
		if d:IsA("BasePart") and d.Name ~= "HumanoidRootPart" and not d:FindFirstAncestorOfClass("Accessory") then
			s.saved[d] = d.CanCollide
			d.CanCollide = true
		end
	end
end

local function removeRagdollJoints(s: Status)
	for _, obj in s.ragdollObjects do
		obj:Destroy()
	end
	s.ragdollObjects = {}
	for _, motor in s.disabledMotors do
		if motor.Parent then
			motor.Enabled = true
		end
	end
	s.disabledMotors = {}
	for part, canCollide in s.saved do
		if part.Parent then
			part.CanCollide = canCollide
		end
	end
	s.saved = {}
end

local function setAttr(player: Player, name: string, value: any)
	if player:GetAttribute(name) ~= value then
		player:SetAttribute(name, value)
	end
end

-- 距離計測を終わらせて点数へ（ラウンド外・計測なしなら何もしない）
local function finishMeasure(player: Player, s: Status, endPos: Vector3?)
	local m = s.measure
	if not m then
		return
	end
	s.measure = nil
	local pos = endPos or s.lastPos
	if pos then
		ScoreService.onDistance(m.hitId, horizontalDistance(m.startPos, pos))
	end
end

local function endRagdoll(player: Player, s: Status, now: number, giveInvuln: boolean)
	if not s.ragdolled then
		return
	end
	s.ragdolled = false
	removeRagdollJoints(s)
	local _, humanoid, root = getParts(player)
	if humanoid then
		humanoid:ChangeState(Enum.HumanoidStateType.GettingUp)
	end
	if root then
		setOwner(root, player)
	end
	if giveInvuln then
		s.invulnUntil = math.max(s.invulnUntil, now + GameConfig.Hit.RagdollInvulnAfter)
	end
	setAttr(player, "Ragdolled", false)
	for _, cb in ragdollEndedCallbacks do
		task.spawn(cb, player)
	end
end

function RagdollService.onRagdollEnded(callback: (Player) -> ())
	table.insert(ragdollEndedCallbacks, callback)
end

-- 命中を受けられるか（ラグドール中・起き上がり後の無敵・出現保護・落下中・観戦中は不可）
function RagdollService.isHittable(player: Player, now: number): boolean
	local s = statuses[player]
	if not s then
		return true
	end
	return not (s.ragdolled or s.falling or s.spectator or now < s.invulnUntil or now < s.protectUntil)
end

function RagdollService.isRagdolled(player: Player): boolean
	local s = statuses[player]
	return s ~= nil and s.ragdolled
end

-- 投げる・拾うができない状態（ラグドール中・落下中）
function RagdollService.isIncapacitated(player: Player): boolean
	local s = statuses[player]
	return s ~= nil and (s.ragdolled or s.falling)
end

function RagdollService.setSpectator(player: Player, on: boolean)
	getStatus(player).spectator = on
end

function RagdollService.giveSpawnProtection(player: Player, seconds: number?)
	local s = getStatus(player)
	s.protectUntil = os.clock() + (seconds or GameConfig.Hit.SpawnProtection)
end

-- 自分が投げたら出現保護は即解除（§5.3）
function RagdollService.clearSpawnProtection(player: Player)
	local s = statuses[player]
	if s then
		s.protectUntil = 0
	end
end

-- 被弾: ノックバックを与えてラグドールにする。hitId があれば距離を測る。
function RagdollService.knockback(victim: Player, velocity: Vector3, ragdollTime: number, hitId: number?)
	local character, humanoid, root = getParts(victim)
	if not character or not humanoid or not root then
		return
	end
	local s = getStatus(victim)
	local now = os.clock()
	if s.ragdolled then
		return
	end
	setOwner(root, nil)
	s.ragdolled = true
	s.ragdollEndsAt = now + ragdollTime
	humanoid:ChangeState(Enum.HumanoidStateType.Physics)
	applyRagdollJoints(character, s)
	root.AssemblyLinearVelocity = velocity
	root.AssemblyAngularVelocity = Vector3.new(rng:NextNumber(-4, 4), rng:NextNumber(-4, 4), rng:NextNumber(-4, 4))
	setAttr(victim, "Ragdolled", true)
	if hitId then
		s.measure = { hitId = hitId, startPos = root.Position, startedAt = now }
	end
end

-- ボヨンパッドの打ち上げ（ラグドール中、サーバー所有のとき）: 上向き速度を upSpeed にする
function RagdollService.launch(player: Player, upSpeed: number)
	local _, _, root = getParts(player)
	if not root then
		return
	end
	local v = root.AssemblyLinearVelocity
	root.AssemblyLinearVelocity = Vector3.new(v.X, upSpeed, v.Z)
end

-- テレポート（速度リセット）
function RagdollService.teleport(player: Player, cf: CFrame)
	local character, _, root = getParts(player)
	if not character or not root then
		return
	end
	local from = root.Position -- PivotTo 前の位置（遅れて届く古い位置の判定に使う）
	character:PivotTo(cf)
	root.AssemblyLinearVelocity = Vector3.zero
	root.AssemblyAngularVelocity = Vector3.zero
	local s = getStatus(player)
	s.lastPos = root.Position
	s.teleportGen += 1
	MovementService.teleported(player, root.Position, from)
end

function RagdollService.randomSpawnCFrame(): CFrame
	local list = ArenaService.spawnCFrames()
	return list[rng:NextInteger(1, #list)]
end

-- 全員を起こして計測を打ち切る（Countdown 開始時など）
function RagdollService.recoverAll()
	local now = os.clock()
	for player, s in statuses do
		s.measure = nil
		endRagdoll(player, s, now, false)
		s.invulnUntil = 0
	end
end

local function onRingOut(player: Player, s: Status, now: number)
	s.falling = true
	-- 場外が距離確定より先なら距離点は入れない（計測は捨てる）
	s.measure = nil
	endRagdoll(player, s, now, false)
	ScoreService.onRingOut(player, now)
	-- テレポートまでの間に Workspace.FallenPartsDestroyHeight まで落ちて死なないよう、その場で止めておく
	local _, _, root = getParts(player)
	if root then
		root.AssemblyLinearVelocity = Vector3.zero
		root.Anchored = true
	end
	local gen = s.teleportGen
	task.delay(GameConfig.Hit.RespawnDelay, function()
		if root and root.Parent then
			root.Anchored = false
		end
		if player.Parent ~= Players then
			return
		end
		local st = statuses[player]
		if not st then
			return
		end
		-- その間に Countdown の出現位置やリスポーンで別の場所へ送られていたら、そちらを優先する（上書きしない）
		if st.teleportGen == gen then
			RagdollService.teleport(player, RagdollService.randomSpawnCFrame())
			st.protectUntil = os.clock() + GameConfig.Hit.SpawnProtection
		end
		local _, _, newRoot = getParts(player)
		if newRoot then
			setOwner(newRoot, player)
		end
		st.falling = false
	end)
end

local function step()
	local now = os.clock()
	for _, player in Players:GetPlayers() do
		local s = getStatus(player)
		local _, _, root = getParts(player)
		if root then
			local pos = root.Position
			-- 距離計測: 起き上がった瞬間 or 被弾から DistanceMeasureTimeout 秒
			if s.ragdolled and now >= s.ragdollEndsAt then
				endRagdoll(player, s, now, true)
				finishMeasure(player, s, pos)
			end
			local m = s.measure
			if m and now - m.startedAt >= GameConfig.Hit.DistanceMeasureTimeout then
				finishMeasure(player, s, pos)
			end
			if not s.falling and ArenaService.isRingOut(pos) then
				onRingOut(player, s, now)
			else
				s.lastPos = pos
			end
		elseif s.ragdolled and now >= s.ragdollEndsAt then
			endRagdoll(player, s, now, false)
		end
		setAttr(player, "Invulnerable", now < s.invulnUntil or now < s.protectUntil)
	end
end

-- キャラが死んだ（ラグドール中の Esc →「リセット」など。監査 2-2）:
-- 計測中なら最後に見えた位置で距離点を確定し、そのうえで場外として扱う
-- （6秒以内に当てた人がいればその人に場外点、いなければ本人の自爆 -20）。
-- 落下中（場外処理済み）・観戦中は何もしない。ラウンド外・参加者以外は ScoreService 側で無視される。
local function onDied(player: Player)
	local s = statuses[player]
	if not s or s.falling or s.spectator then
		return
	end
	finishMeasure(player, s, nil)
	s.falling = true -- 二重に場外にしない（CharacterAdded で戻る）
	ScoreService.onRingOut(player, os.clock())
end

local function hookCharacter(player: Player, character: Model)
	local humanoid = character:FindFirstChildOfClass("Humanoid") or character:WaitForChild("Humanoid", 10)
	if not humanoid or not humanoid:IsA("Humanoid") then
		return
	end
	humanoid.Died:Once(function()
		-- キャラが入れ替わった後に遅れて届いた Died は無視
		if player.Character == character then
			onDied(player)
		end
	end)
end

function RagdollService.start()
	MovementService.setIncapacitatedCheck(RagdollService.isIncapacitated)

	local function onPlayer(player: Player)
		player.CharacterAdded:Connect(function(character)
			-- リスポーン（死亡など）: 状態を戻して出現保護
			local s = getStatus(player)
			s.ragdolled = false
			s.ragdollObjects = {}
			s.disabledMotors = {}
			s.saved = {}
			s.measure = nil
			s.falling = false
			s.teleportGen += 1
			s.protectUntil = os.clock() + GameConfig.Hit.SpawnProtection
			setAttr(player, "Ragdolled", false)
			task.spawn(hookCharacter, player, character)
		end)
		if player.Character then
			task.spawn(hookCharacter, player, player.Character)
		end
	end
	for _, p in Players:GetPlayers() do
		onPlayer(p)
	end
	Players.PlayerAdded:Connect(onPlayer)

	Players.PlayerRemoving:Connect(function(player)
		local s = statuses[player]
		if s then
			-- 退出者の距離計測は、その時点（最後に見えた位置）で打ち切る（§3.4）
			finishMeasure(player, s, nil)
		end
		statuses[player] = nil
	end)

	RunService.Heartbeat:Connect(step)
end

return RagdollService
