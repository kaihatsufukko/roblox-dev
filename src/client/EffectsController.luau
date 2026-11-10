--!strict
-- 見た目だけの演出（判定には一切使わない）。
--   ・"Spin" 属性の付いた物（床のアイテム、まと）をローカルで回す
--   ・"Pulse" 属性の付いたボヨンパッドの上面を上下に脈動
--   ・GameFx: 命中・ボヨン・まと破壊の演出、歩いてパッドに乗ったときの小ジャンプ
--   ・Invulnerable 属性のプレイヤーを半透明で点滅

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local GameConfig = require(Shared:WaitForChild("GameConfig"))

local player = Players.LocalPlayer

local EffectsController = {}

local SPIN_SPEED = math.rad(90) -- 1秒あたり
local PULSE_AMPLITUDE = 0.25

local spinning: { [BasePart]: boolean } = {}
local pulsing: { [BasePart]: CFrame } = {} -- Top パーツ -> 元の CFrame
local fxFolder: Folder

local function watchFolder(folder: Instance)
	local function consider(inst: Instance)
		if not inst:IsA("BasePart") then
			return
		end
		if inst:GetAttribute("Spin") then
			spinning[inst] = true
		end
		if inst:GetAttribute("Pulse") then
			local top = inst:FindFirstChild("Top")
			if top and top:IsA("BasePart") then
				pulsing[top] = top.CFrame
			end
		end
	end
	for _, d in folder:GetDescendants() do
		consider(d)
	end
	folder.DescendantAdded:Connect(consider)
	folder.DescendantRemoving:Connect(function(inst)
		if inst:IsA("BasePart") then
			spinning[inst] = nil
			pulsing[inst] = nil
		end
	end)
end

local function burst(position: Vector3, color: Color3, size: number)
	local p = Instance.new("Part")
	p.Shape = Enum.PartType.Ball
	p.Size = Vector3.one * 0.5
	p.Position = position
	p.Anchored = true
	p.CanCollide = false
	p.CanTouch = false
	p.CanQuery = false
	p.Material = Enum.Material.Neon
	p.Color = color
	p.Transparency = 0.2
	p.Parent = fxFolder
	local tween = TweenService:Create(p, TweenInfo.new(0.35, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), {
		Size = Vector3.one * size,
		Transparency = 1,
	})
	tween:Play()
	tween.Completed:Once(function()
		p:Destroy()
	end)
end

local function popupText(position: Vector3, text: string, color: Color3)
	local anchor = Instance.new("Part")
	anchor.Anchored = true
	anchor.CanCollide = false
	anchor.CanTouch = false
	anchor.CanQuery = false
	anchor.Transparency = 1
	anchor.Size = Vector3.one * 0.2
	anchor.Position = position
	anchor.Parent = fxFolder
	local bb = Instance.new("BillboardGui")
	bb.Size = UDim2.fromOffset(200, 50)
	bb.StudsOffset = Vector3.new(0, 3, 0)
	bb.AlwaysOnTop = true
	bb.Parent = anchor
	local label = Instance.new("TextLabel")
	label.Size = UDim2.fromScale(1, 1)
	label.BackgroundTransparency = 1
	label.Font = Enum.Font.GothamBlack
	label.TextScaled = true
	label.Text = text
	label.TextColor3 = color
	label.TextStrokeTransparency = 0.3
	label.Parent = bb
	TweenService:Create(bb, TweenInfo.new(0.8), { StudsOffset = Vector3.new(0, 6, 0) }):Play()
	TweenService:Create(label, TweenInfo.new(0.8), { TextTransparency = 1, TextStrokeTransparency = 1 }):Play()
	task.delay(0.85, function()
		anchor:Destroy()
	end)
end

local function onFx(payload: any)
	if type(payload) ~= "table" then
		return
	end
	local kind = payload.kind
	local pos = payload.position
	if kind == "WalkBounce" then
		-- 歩いてパッドに乗った: 自分のキャラはクライアント所有なのでここで跳ねさせる（点数なし）
		local character = player.Character
		local humanoid = character and character:FindFirstChildOfClass("Humanoid")
		local root = character and character:FindFirstChild("HumanoidRootPart")
		if humanoid and root and root:IsA("BasePart") and player:GetAttribute("Ragdolled") ~= true then
			humanoid:ChangeState(Enum.HumanoidStateType.Jumping)
			local v = root.AssemblyLinearVelocity
			local up = tonumber(payload.velocity) or GameConfig.Gimmick.BouncePad.WalkLaunch
			root.AssemblyLinearVelocity = Vector3.new(v.X, up, v.Z)
		end
		return
	end
	if typeof(pos) ~= "Vector3" then
		return
	end
	if kind == "Hit" then
		burst(pos, Color3.fromRGB(255, 240, 180), 5)
	elseif kind == "PadBounce" then
		burst(pos, Color3.fromRGB(255, 100, 200), 10)
		popupText(pos, "ボヨン!", Color3.fromRGB(255, 120, 210))
	elseif kind == "PadFlash" then
		burst(pos, Color3.fromRGB(255, 160, 220), 7)
	elseif kind == "TargetBreak" then
		burst(pos, Color3.fromRGB(255, 80, 80), 8)
		popupText(pos, "パリーン!", Color3.fromRGB(255, 230, 120))
	end
end

local blinking: { [Player]: boolean } = {}

-- 無敵中だけ書き換え、終わったら1回だけ 0 に戻す（カメラのズームによる透明化とぶつからないように）
local function updateBlink(t: number)
	local blinkOn = math.floor(t * 8) % 2 == 0
	for _, p in Players:GetPlayers() do
		local character = p.Character
		local invuln = p:GetAttribute("Invulnerable") == true
		if character and (invuln or blinking[p]) then
			local modifier = if invuln and blinkOn then 0.6 else 0
			for _, d in character:GetDescendants() do
				if d:IsA("BasePart") and d.Name ~= "HumanoidRootPart" then
					d.LocalTransparencyModifier = modifier
				end
			end
		end
		blinking[p] = if invuln then true else nil
	end
end

function EffectsController.start()
	fxFolder = Instance.new("Folder")
	fxFolder.Name = "LocalFx"
	fxFolder.Parent = Workspace.CurrentCamera or Workspace

	task.spawn(function()
		for _, name in { GameConfig.RuntimeFolders.Items, GameConfig.RuntimeFolders.Gimmicks } do
			local folder = Workspace:WaitForChild(name, 30)
			if folder then
				watchFolder(folder)
			end
		end
	end)

	local fx = Shared:WaitForChild("GameFx") :: RemoteEvent
	fx.OnClientEvent:Connect(onFx)

	local blinkAcc = 0
	RunService.RenderStepped:Connect(function(dt)
		local t = os.clock()
		for part in spinning do
			local model = part.Parent
			local rot = CFrame.Angles(0, SPIN_SPEED * dt, 0)
			if model and model:IsA("Model") and model.PrimaryPart == part then
				model:PivotTo(model:GetPivot() * rot)
			else
				part.CFrame = part.CFrame * rot
			end
		end
		for top, base in pulsing do
			top.CFrame = base + Vector3.new(0, (math.sin(t * 3) + 1) * 0.5 * PULSE_AMPLITUDE, 0)
		end
		blinkAcc += dt
		if blinkAcc >= 1 / 30 then
			blinkAcc = 0
			updateBlink(t)
		end
	end)
end

return EffectsController
