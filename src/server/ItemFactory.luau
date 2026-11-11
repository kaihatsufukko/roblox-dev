--!strict
-- 投げる物の見た目と物理パーツを作る（docs/game-spec.md §7.3）。
-- 当たり判定・物理は本体の Part 1つだけ。飾りは CanCollide/CanTouch/CanQuery=false, Massless=true で溶接する。

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local ThrowConfig = require(Shared:WaitForChild("ThrowConfig"))

local ItemFactory = {}

local MATERIALS: { [string]: Enum.Material } = {
	Ball = Enum.Material.SmoothPlastic,
	Bouncer = Enum.Material.Neon,
	BeachBall = Enum.Material.SmoothPlastic,
	Barrel = Enum.Material.Wood,
	Crate = Enum.Material.WoodPlanks,
}

-- 円柱の軸（X）を縦に向ける回転
local CYLINDER_UPRIGHT = CFrame.Angles(0, 0, math.rad(90))

local function makeDecoration(
	body: BasePart,
	shape: Enum.PartType,
	size: Vector3,
	color: Color3,
	material: Enum.Material,
	offset: CFrame
): Part
	local deco = Instance.new("Part")
	deco.Name = "Decoration"
	deco.Shape = shape
	deco.Size = size
	deco.Color = color
	deco.Material = material
	deco.CanCollide = false
	deco.CanTouch = false
	deco.CanQuery = false
	deco.Massless = true
	deco.Anchored = false
	deco.CastShadow = false
	deco.CFrame = body.CFrame * offset
	local weld = Instance.new("Weld")
	weld.Part0 = body
	weld.Part1 = deco
	weld.C0 = offset
	weld.Parent = deco
	deco.Parent = body
	return deco
end

local function addDecorations(body: BasePart, item: ThrowConfig.ItemDef)
	local s = item.size
	if item.id == "Bouncer" then
		-- 中に白い小球（見た目用）
		makeDecoration(body, Enum.PartType.Ball, Vector3.one * s * 0.5, Color3.new(1, 1, 1), Enum.Material.SmoothPlastic, CFrame.identity)
	elseif item.id == "BeachBall" then
		-- 白い細い円柱を十字に2本（帯に見える）
		local band = Vector3.new(0.15, s * 1.01, s * 1.01)
		makeDecoration(body, Enum.PartType.Cylinder, band, Color3.new(1, 1, 1), Enum.Material.SmoothPlastic, CFrame.identity)
		makeDecoration(
			body,
			Enum.PartType.Cylinder,
			band,
			Color3.new(1, 1, 1),
			Enum.Material.SmoothPlastic,
			CFrame.Angles(0, math.rad(90), 0)
		)
	elseif item.id == "Barrel" then
		-- 両端に濃い茶色の薄い円柱
		local cap = Vector3.new(0.12, s * 1.02, s * 1.02)
		local dark = Color3.fromRGB(80, 50, 30)
		for _, sign in { 1, -1 } do
			makeDecoration(body, Enum.PartType.Cylinder, cap, dark, Enum.Material.Wood, CFrame.new(sign * (s / 2 - 0.05), 0, 0))
		end
	elseif item.id == "Crate" then
		-- 各辺に細い枠
		local t = 0.2
		local h = s / 2 - t / 2 + 0.02
		local dark = Color3.fromRGB(70, 45, 25)
		for _, a in { -1, 1 } do
			for _, b in { -1, 1 } do
				makeDecoration(body, Enum.PartType.Block, Vector3.new(s + 0.04, t, t), dark, Enum.Material.WoodPlanks, CFrame.new(0, a * h, b * h))
				makeDecoration(body, Enum.PartType.Block, Vector3.new(t, s + 0.04, t), dark, Enum.Material.WoodPlanks, CFrame.new(a * h, 0, b * h))
				makeDecoration(body, Enum.PartType.Block, Vector3.new(t, t, s + 0.04), dark, Enum.Material.WoodPlanks, CFrame.new(a * h, b * h, 0))
			end
		end
	end
end

-- 本体の Part（形・大きさ・元の色・素材・物理）。CustomPhysicalProperties は必ずここで入れる（素材を変えても重さが変わらないように）
local function makeBody(item: ThrowConfig.ItemDef): Part
	local part = Instance.new("Part")
	if item.shape == "Ball" then
		part.Shape = Enum.PartType.Ball
	elseif item.shape == "Cylinder" then
		part.Shape = Enum.PartType.Cylinder
	else
		part.Shape = Enum.PartType.Block
	end
	part.Size = Vector3.new(item.size, item.size, item.size)
	part.BrickColor = BrickColor.new(item.color)
	part.Material = MATERIALS[item.id] or Enum.Material.SmoothPlastic
	if item.id == "Bouncer" then
		part.Transparency = 0.25 -- 中の小球が見えるように（見た目のみ）
	end
	part.CustomPhysicalProperties = PhysicalProperties.new(item.density, item.friction, item.elasticity)
	return part
end

-- 投げる投射物（物理あり）。CFrame を決めてから呼ぶと飾りもその位置に付く。
function ItemFactory.makeProjectile(item: ThrowConfig.ItemDef, cframe: CFrame): Part
	local part = makeBody(item)
	part.Name = "Projectile_" .. item.id
	part.CFrame = cframe
	part.Anchored = false
	part.CanCollide = true
	addDecorations(part, item)
	return part
end

-- 床に浮かぶ拾える物（物理なし。足元に光る円）。クライアントが "Spin" 属性を見て回す。
function ItemFactory.makePickup(item: ThrowConfig.ItemDef, position: Vector3): Model
	local model = Instance.new("Model")
	model.Name = "Pickup_" .. item.id
	local body = makeBody(item)
	body.Name = "Body"
	body.CFrame = CFrame.new(position)
	body.Anchored = true
	body.CanCollide = false
	body.CanTouch = false
	body.CanQuery = false
	body.Parent = model
	addDecorations(body, item)

	local ring = Instance.new("Part")
	ring.Name = "Glow"
	ring.Shape = Enum.PartType.Cylinder
	ring.Size = Vector3.new(0.1, item.size + 2, item.size + 2)
	ring.CFrame = CFrame.new(position - Vector3.new(0, item.size / 2 + 1.2, 0)) * CYLINDER_UPRIGHT
	ring.Material = Enum.Material.Neon
	ring.BrickColor = BrickColor.new(item.color)
	ring.Transparency = 0.4
	ring.Anchored = true
	ring.CanCollide = false
	ring.CanTouch = false
	ring.CanQuery = false
	ring.CastShadow = false
	ring.Parent = model

	model.PrimaryPart = body
	model:SetAttribute("ItemId", item.id)
	body:SetAttribute("Spin", true)
	return model
end

ItemFactory.CYLINDER_UPRIGHT = CYLINDER_UPRIGHT

-- スキンを付ける処理（CosmeticService）から使う（docs/cosmetic-spec.md §7.3）。
--   makeBody              : 本体（元の見た目・物理）。スキンの処理は色・素材・Transparency だけを変える
--   addDefaultDecorations : 元の見た目の飾り（スキンなしのときだけ付ける。スキンは置きかえる §3.5）
--   makeDecoration        : 飾りを1つ（Weld で本体に付ける。CanCollide/CanTouch/CanQuery=false、Massless、CastShadow=false）
ItemFactory.makeBody = makeBody
ItemFactory.addDefaultDecorations = addDecorations
ItemFactory.makeDecoration = makeDecoration

return ItemFactory
