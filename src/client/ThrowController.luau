--!strict
-- 入力: 左クリック/タッチを押したら ThrowChargeStart、離したら ThrowRelease(方向) を送る。
-- 強さ（チャージ時間）とアイテムはサーバーが決める。クライアント側のチャージ時刻は UI 表示用のみ。
-- 方向はマウスならマウスのヒット地点へ、タッチならカメラの向き。

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local UserInputService = game:GetService("UserInputService")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local ThrowConfig = require(Shared:WaitForChild("ThrowConfig"))

local player = Players.LocalPlayer

local ThrowController = {}

local MAX_AIM_DISTANCE = 1000

local chargeStartedAt: number? = nil
local chargeInput: InputObject? = nil -- チャージを始めた入力（マルチタッチ対策）

local function getRootPart(): BasePart?
	local character = player.Character
	local root = character and character:FindFirstChild("HumanoidRootPart")
	if root and root:IsA("BasePart") then
		return root
	end
	return nil
end

-- 画面座標からワールドへレイを飛ばし、キャラから当たった地点への方向を返す
local function directionFromScreenPoint(screenPos: Vector2, root: BasePart): Vector3?
	local camera = Workspace.CurrentCamera
	if not camera then
		return nil
	end
	local ray = camera:ViewportPointToRay(screenPos.X, screenPos.Y)

	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Exclude
	local ignore: { Instance } = {}
	if player.Character then
		table.insert(ignore, player.Character)
	end
	local projectiles = Workspace:FindFirstChild("Projectiles")
	if projectiles then
		table.insert(ignore, projectiles)
	end
	params.FilterDescendantsInstances = ignore

	local result = Workspace:Raycast(ray.Origin, ray.Direction * MAX_AIM_DISTANCE, params)
	local target = if result then result.Position else ray.Origin + ray.Direction * MAX_AIM_DISTANCE
	local dir = target - root.Position
	if dir.Magnitude < 1e-3 then
		return nil
	end
	return dir.Unit
end

local function computeAimDirection(input: InputObject): Vector3?
	local root = getRootPart()
	local camera = Workspace.CurrentCamera
	if not root or not camera then
		return nil
	end
	if input.UserInputType == Enum.UserInputType.MouseButton1 then
		local dir = directionFromScreenPoint(UserInputService:GetMouseLocation(), root)
		if dir then
			return dir
		end
	end
	-- タッチ（またはマウスで取れなかった場合）はカメラの向き
	return camera.CFrame.LookVector
end

local function isThrowInput(input: InputObject): boolean
	return input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch
end

local function beginCharge(input: InputObject, startRemote: RemoteEvent)
	if chargeInput then
		return
	end
	chargeInput = input
	chargeStartedAt = os.clock()
	startRemote:FireServer()
end

local function releaseCharge(input: InputObject, releaseRemote: RemoteEvent)
	local current = chargeInput
	if current == nil or chargeStartedAt == nil then
		return
	end
	-- タッチは同じ指（InputObject）だけ、マウスは種類で一致を見る
	local same = if input.UserInputType == Enum.UserInputType.Touch
		then input == current
		else input.UserInputType == current.UserInputType
	if not same then
		return
	end
	chargeInput = nil
	chargeStartedAt = nil

	local dir = computeAimDirection(input)
	if not dir then
		-- 送らなければサーバー側のチャージは次の Start で上書きされるか、古くなって無効になる
		return
	end
	releaseRemote:FireServer({ x = dir.X, y = dir.Y, z = dir.Z })
end

-- 0..1 のチャージ率（UI 用）
function ThrowController.getChargeAlpha(): number
	if chargeStartedAt == nil then
		return 0
	end
	return math.clamp((os.clock() - chargeStartedAt) / ThrowConfig.MaxChargeTime, 0, 1)
end

function ThrowController.start()
	local startRemote = Shared:WaitForChild("ThrowChargeStart") :: RemoteEvent
	local releaseRemote = Shared:WaitForChild("ThrowRelease") :: RemoteEvent

	UserInputService.InputBegan:Connect(function(input, gameProcessed)
		-- UI ボタンやサムスティック上の入力は無視
		if gameProcessed or not isThrowInput(input) then
			return
		end
		beginCharge(input, startRemote)
	end)

	-- 離したときは gameProcessed でも解除する（押しっぱなし防止）
	UserInputService.InputEnded:Connect(function(input)
		if isThrowInput(input) then
			releaseCharge(input, releaseRemote)
		end
	end)
end

return ThrowController
