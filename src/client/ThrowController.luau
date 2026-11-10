--!strict
-- 入力: 押したら ThrowChargeStart、離したら ThrowRelease(方向) を送る。
-- 強さ（チャージ時間）とアイテムはサーバーが決める。クライアント側のチャージ時刻は UI 表示用のみ。
-- 照準（docs/game-spec.md §4.1）:
--   PC（左クリック）       : マウスカーソルの位置へ、カメラから Raycast した点に向けて
--   スマホ（投げるボタン）・ゲームパッド（R2） : 画面中央の照準（レティクル）方向（ViewportPointToRay）
--   スマホのボタンと R2 は ContextActionService の1つのアクション。マウスは UserInputService。
-- ウィンドウのフォーカスが外れたらチャージを解除する（WindowFocusReleased）。
-- 上下角の制限はサーバーで行う（ここでは丸めない）。

local ContextActionService = game:GetService("ContextActionService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local UserInputService = game:GetService("UserInputService")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local ThrowConfig = require(Shared:WaitForChild("ThrowConfig"))

local player = Players.LocalPlayer

local ThrowController = {}

local MAX_AIM_DISTANCE = 1000

type Source = "Mouse" | "Gamepad" | "Button"

local chargeStartedAt: number? = nil
local chargeSource: Source? = nil
local startRemote: RemoteEvent
local releaseRemote: RemoteEvent

local function getRootPart(): BasePart?
	local character = player.Character
	local root = character and character:FindFirstChild("HumanoidRootPart")
	if root and root:IsA("BasePart") then
		return root
	end
	return nil
end

-- 画面座標からワールドへレイを飛ばし、キャラから当たった地点への方向を返す
-- （GetMouseLocation と同じビューポート座標。GUI インセットは含まない）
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
	for _, name in { "Projectiles", "RuntimeItems" } do
		local folder = Workspace:FindFirstChild(name)
		if folder then
			table.insert(ignore, folder)
		end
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

local function computeAimDirection(source: Source): Vector3?
	local root = getRootPart()
	local camera = Workspace.CurrentCamera
	if not root or not camera then
		return nil
	end
	local screenPos: Vector2
	if source == "Mouse" then
		screenPos = UserInputService:GetMouseLocation()
	else
		-- 画面中央の照準（HUD のレティクルは IgnoreGuiInset=true の画面中央に置いてあるので一致する）
		screenPos = camera.ViewportSize / 2
	end
	local dir = directionFromScreenPoint(screenPos, root)
	if dir then
		return dir
	end
	return camera.CFrame.LookVector
end

-- ContextActionService のアクション名（スマホの投げるボタンとゲームパッド R2）
ThrowController.ActionName = "WWW_Throw"

local function beginCharge(source: Source)
	if chargeSource then
		return
	end
	chargeSource = source
	chargeStartedAt = os.clock()
	startRemote:FireServer()
end

local function releaseCharge(source: Source)
	if chargeSource == nil or chargeSource ~= source or chargeStartedAt == nil then
		return
	end
	chargeSource = nil
	chargeStartedAt = nil

	local dir = computeAimDirection(source)
	if not dir then
		-- 送らなければサーバー側のチャージは次の Start で上書きされるか、古くなって無効になる
		return
	end
	releaseRemote:FireServer({ x = dir.X, y = dir.Y, z = dir.Z })
end

-- 送らずにチャージだけ捨てる（ウィンドウのフォーカスが外れたときなど）。
-- サーバー側のチャージは次の ThrowChargeStart で上書きされる。
local function cancelCharge()
	chargeSource = nil
	chargeStartedAt = nil
end

-- 0..1 のチャージ率（UI 用）
function ThrowController.getChargeAlpha(): number
	if chargeStartedAt == nil then
		return 0
	end
	return math.clamp((os.clock() - chargeStartedAt) / ThrowConfig.MaxChargeTime, 0, 1)
end

function ThrowController.isCharging(): boolean
	return chargeStartedAt ~= nil
end

-- ContextActionService のハンドラ（スマホの投げるボタン・ゲームパッド R2）
local function onAction(_: string, state: Enum.UserInputState, input: InputObject): Enum.ContextActionResult
	local source: Source = if input.UserInputType == Enum.UserInputType.Touch then "Button" else "Gamepad"
	if state == Enum.UserInputState.Begin then
		beginCharge(source)
	elseif state == Enum.UserInputState.End then
		releaseCharge(source)
	elseif state == Enum.UserInputState.Cancel then
		if chargeSource == source then
			cancelCharge()
		end
	end
	return Enum.ContextActionResult.Sink
end

function ThrowController.start()
	startRemote = Shared:WaitForChild("ThrowChargeStart") :: RemoteEvent
	releaseRemote = Shared:WaitForChild("ThrowRelease") :: RemoteEvent

	-- スマホ: createTouchButton=true で投げるボタンを作る（見た目と位置は MobileControls が整える）
	-- ゲームパッド: R2
	ContextActionService:BindAction(ThrowController.ActionName, onAction, true, Enum.KeyCode.ButtonR2)

	-- PC: 左クリック（UI ボタン上のクリックは無視）
	UserInputService.InputBegan:Connect(function(input, gameProcessed)
		if gameProcessed or input.UserInputType ~= Enum.UserInputType.MouseButton1 then
			return
		end
		beginCharge("Mouse")
	end)
	-- 離したときは gameProcessed でも解除する（押しっぱなし防止）
	UserInputService.InputEnded:Connect(function(input)
		if input.UserInputType == Enum.UserInputType.MouseButton1 then
			releaseCharge("Mouse")
		end
	end)

	-- ウィンドウのフォーカスが外れたら離した入力が届かないので、チャージを解除する（投げない）
	UserInputService.WindowFocusReleased:Connect(cancelCharge)
end

return ThrowController
