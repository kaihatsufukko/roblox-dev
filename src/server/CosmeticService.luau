--!strict
-- 投げた物にスキンを付ける（docs/cosmetic-spec.md。release-checklist.md I1）。
-- 付けるのはサーバーだけ。作った Part と飾りは Roblox が全員に同じ形で送る（クライアントは何もしない）。
--
--   ・投げるたびに、その時点の装備と所持で決める（CosmeticLogic.resolveSkin。待たない）。
--     持っていない・分からない（Game Pass が Unknown）・返金（NotOwned）・データが使えないときは元の見た目。
--     保存した装備（profile.equippedSkins）は消さない（確認できたら次に投げた物から付く）
--   ・床の拾える物（ItemFactory.makePickup）はいつも元の見た目
--   ・本体の Size・Shape・CustomPhysicalProperties・CollisionGroup・属性・速さには触らない。変えるのは本体の Color・Material・
--     Transparency（0 にそろえる）と、飾り（元の飾りと置きかえ）・テクスチャだけ
--   ・物とスキンの組み合わせごとに型（テンプレート）を1つ作って覚え、2回目からは Clone だけ（§8.2）
--   ・GameConfig.Cosmetic.ApplySkins = false で全員元の見た目（緊急停止）。ショップに出すかは Shop.EffectReady.Skin（別）
--
-- 投げた物の本体の属性 SkinId: 付けたスキンの id（元の見た目は ""）。調べるとき用（表示・判定には使わない。§9.2）

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local CosmeticLogic = require(Shared:WaitForChild("CosmeticLogic"))
local GameConfig = require(Shared:WaitForChild("GameConfig"))
local ShopCatalog = require(Shared:WaitForChild("ShopCatalog"))
local ShopLogic = require(Shared:WaitForChild("ShopLogic"))
local ThrowConfig = require(Shared:WaitForChild("ThrowConfig"))

local ItemFactory = require(script.Parent.ItemFactory)
local MonetizationService = require(script.Parent.MonetizationService)
local SessionDataService = require(script.Parent.SessionDataService)

local CosmeticService = {}

local templates: { [string]: Part } = {} -- templateKey -> 型（Parent = nil）
local disabled: { [string]: boolean } = {} -- 確かめで落ちたスキン（付けない）
local warned: { [string]: boolean } = {} -- 同じ警告は1回だけ

local function warnOnce(key: string, message: string)
	if warned[key] then
		return
	end
	warned[key] = true
	warn(`[CosmeticService] {message}`)
end

local function rgb(c: { number }): Color3
	return Color3.fromRGB(c[1], c[2], c[3])
end

local function material(name: string): Enum.Material
	return (Enum.Material :: any)[name] :: Enum.Material
end

local function samePhysics(a: PhysicalProperties?, b: PhysicalProperties?): boolean
	if a == nil or b == nil then
		return a == b
	end
	return a.Density == b.Density
		and a.Friction == b.Friction
		and a.Elasticity == b.Elasticity
		and a.FrictionWeight == b.FrictionWeight
		and a.ElasticityWeight == b.ElasticityWeight
end

-- 見た目を本体に付ける（本体の物理・大きさには触らない）
local function applyLook(body: Part, item: ThrowConfig.ItemDef, look: ShopCatalog.SkinLook)
	body.Color = rgb(look.body.color)
	body.Material = material(look.body.material)
	body.Transparency = 0 -- はねっこの元の 0.25 も、スキンのときは 0（§3.5）
	for _, deco in look.decorations do
		local s = CosmeticLogic.toStuds(deco, item.size)
		local offset = CFrame.new(s.offset[1], s.offset[2], s.offset[3]) * CFrame.Angles(s.rotation[1], s.rotation[2], s.rotation[3])
		ItemFactory.makeDecoration(
			body,
			(Enum.PartType :: any)[deco.shape] :: Enum.PartType,
			Vector3.new(s.size[1], s.size[2], s.size[3]),
			rgb(deco.color),
			material(deco.material),
			offset
		)
	end
	for _, tex in look.textures or {} do
		if tex.image == "rbxassetid://0" then
			continue -- 未アップロードは貼らない
		end
		for _, face in tex.faces do
			local inst: Decal = if tex.kind == "Texture" then Instance.new("Texture") else Instance.new("Decal")
			inst.Texture = tex.image
			inst.Face = (Enum.NormalId :: any)[face] :: Enum.NormalId
			inst.Transparency = 0
			if tex.kind == "Texture" and tex.studsPerTile then
				local t = inst :: any
				t.StudsPerTileU = tex.studsPerTile
				t.StudsPerTileV = tex.studsPerTile
			end
			inst.Parent = body
		end
	end
end

-- 型を作る（物とスキンの組み合わせごとに1回だけ）
local function buildTemplate(item: ThrowConfig.ItemDef, skinId: string?): Part
	local body = ItemFactory.makeBody(item)
	body.Name = "Projectile_" .. item.id
	body.CFrame = CFrame.identity
	body.Anchored = false
	body.CanCollide = true
	local look = if skinId then CosmeticLogic.lookFor(skinId) else nil
	if look then
		applyLook(body, item, look)
	else
		ItemFactory.addDefaultDecorations(body, item)
	end
	if RunService:IsStudio() then
		-- スキンで強さが変わっていないこと（本番では確かめない。§7.3）
		local plain = ItemFactory.makeBody(item)
		assert(body.Size == plain.Size, `[CosmeticService] {skinId} で Size が変わった`)
		assert(body.Shape == plain.Shape, `[CosmeticService] {skinId} で Shape が変わった`)
		assert(samePhysics(body.CustomPhysicalProperties, plain.CustomPhysicalProperties), `[CosmeticService] {skinId} で CustomPhysicalProperties が変わった`)
		plain:Destroy()
	end
	return body
end

-- 付けるスキンの id（nil = 元の見た目）。表を引くだけ・待たない（§5.2）
function CosmeticService.skinFor(player: Player, itemId: string): string?
	if GameConfig.Cosmetic.ApplySkins ~= true then
		return nil
	end
	local profile = SessionDataService.get(player)
	if profile == nil then
		return nil
	end
	-- 見るのは、この物に装備しているスキンの Game Pass だけ（スキンなし・ZENII のスキンなら Pass は見ない）。
	-- peekPassState は覚えている結果を読むだけで、裏の確認も始めない（投げるたびに確認を走らせない。監査 ba18b77【中】）。
	-- Owned のときだけ持っている扱い（Unknown・NotOwned は元の見た目）
	local passes: ShopLogic.PassStates = {}
	local passKey = CosmeticLogic.passKeyFor(profile, itemId)
	if passKey then
		passes[passKey] = MonetizationService.peekPassState(player, passKey)
	end
	local skinId, why = CosmeticLogic.resolveSkin(profile, itemId, ShopLogic.passesFromStates(passes))
	if why == "no_look" then
		local raw = profile.equippedSkins[itemId]
		warnOnce(`no_look:{raw}`, `{raw} の見た目（ShopCatalog.SkinLooks）が無いので元の見た目で投げます`)
	end
	if skinId and disabled[skinId] then
		return nil
	end
	return skinId
end

-- 投げる物を作る。skinId = nil なら元の見た目（ItemFactory.makeProjectile と同じ形）
function CosmeticService.makeProjectile(item: ThrowConfig.ItemDef, cframe: CFrame, skinId: string?): Part
	local key = CosmeticLogic.templateKey(item.id, skinId)
	local template = templates[key]
	if template == nil then
		template = buildTemplate(item, skinId)
		templates[key] = template
	end
	local part = (template :: Part):Clone()
	part.CFrame = cframe
	-- 飾りも同じ位置へ（Parent に入れる前なので Weld はまだ効かない。ItemFactory の makeDecoration と同じく直接置く）
	for _, child in part:GetChildren() do
		if child:IsA("BasePart") then
			local weld = child:FindFirstChildOfClass("Weld")
			if weld then
				child.CFrame = cframe * weld.C0
			end
		end
	end
	return part
end

-- ThrowService.setProjectileBuilder に渡す入口。待たない。
-- 付ける処理で何か失敗しても投げるのは止めない（元の見た目で作る）
function CosmeticService.buildFor(player: Player, item: ThrowConfig.ItemDef, cframe: CFrame): Part
	local ok, result = pcall(function(): Part
		local skinId = CosmeticService.skinFor(player, item.id)
		local part = CosmeticService.makeProjectile(item, cframe, skinId)
		part:SetAttribute("SkinId", skinId or "")
		return part
	end)
	if ok then
		return result
	end
	warnOnce(`build:{item.id}`, `スキンを付けられなかったので元の見た目で投げます: {result}`)
	local part = ItemFactory.makeProjectile(item, cframe)
	part:SetAttribute("SkinId", "")
	return part
end

-- 全スキンの見た目を確かめる（1回だけ）。だめなスキンは警告して「付けない」に入れる。
-- Studio では、表のまちがい（素材・項目・色など）はエラーで止める。はみ出しだけで落ちたもの
-- （DecorationMargin の値で決まる。cosmetic-spec.md §12 #1）は止めずに警告だけ（値を変えるだけで動くように）
function CosmeticService.start()
	local bad = CosmeticLogic.validateAll()
	local fatal: { string } = {}
	for skinId, reasons in bad do
		disabled[skinId] = true
		local text = table.concat(reasons, " / ")
		warn(`[CosmeticService] {skinId} は付けません（元の見た目で投げます）: {text}`)
		if not CosmeticLogic.onlyOverflow(reasons) then
			table.insert(fatal, `{skinId}: {text}`)
		end
	end
	if #fatal > 0 and RunService:IsStudio() then
		error(`[CosmeticService] スキンの見た目の表にまちがいがあります:\n{table.concat(fatal, "\n")}`)
	end
end

return CosmeticService
