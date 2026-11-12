--!strict
-- スキンを付ける処理の純粋な判定（docs/cosmetic-spec.md §5.2・§7.2）。純Luau（Roblox API不使用。Lune でテスト）。
-- 付けるのはサーバーの CosmeticService だけ。ここは「どのスキンを付けるか」「見た目の表が正しいか」を決めるだけ。
--
--   resolveSkin   : 投げるたびに、その時点の装備と所持から付けるスキンの id（nil = 元の見た目）
--   validateLook  : 見た目の表（ShopCatalog.SkinLooks）がルール（§3）に合っているか。だめな理由を全部返す
--   decorationExtent / toStuds / templateKey : 組み立て用の計算

local GameConfig = require("./GameConfig")
local ProfileLogic = require("./ProfileLogic")
local ShopCatalog = require("./ShopCatalog")
local ShopLogic = require("./ShopLogic")
local ThrowConfig = require("./ThrowConfig")

local CosmeticLogic = {}

export type Vec3 = { number }

-- 付けるスキンの id。上から順に見て、どれかに当てはまったら nil（元の見た目。§5.2）:
--   1 applySkins が false（省略で GameConfig.Cosmetic.ApplySkins。緊急停止）
--   2 プロフィールが使えない（nil。読み込み中・失敗）
--   3〜5 装備が無い・カタログに無い・別の物のスキン・持っていない（ShopLogic.equippedState と同じ判定を使う）
--   6 見た目の表（SkinLooks）に無い（2つ目の戻り値 "no_look"。サーバーが警告を1回出す）
-- passes は ShopLogic.passesFromStates の表（Owned のときだけ true。Unknown・NotOwned は「持っていない」）。
-- GameConfig.Shop.EffectReady は見ない（ショップで売るかの印で、付けるかどうかとは別。§6.1）。
-- 保存データ（profile.equippedSkins）は書きかえない
function CosmeticLogic.resolveSkin(
	profile: ProfileLogic.Profile?,
	itemId: any,
	passes: ShopLogic.Passes?,
	applySkins: boolean?
): (string?, string?)
	local apply = if applySkins == nil then GameConfig.Cosmetic.ApplySkins else applySkins
	if apply ~= true then
		return nil, "disabled"
	end
	if profile == nil then
		return nil, "no_profile"
	end
	if type(itemId) ~= "string" or type(profile.equippedSkins) ~= "table" then
		return nil, "none"
	end
	local id = ShopLogic.equippedState(profile, passes or {}).skins[itemId]
	if id == nil then
		return nil, "none"
	end
	if ShopCatalog.SkinLooks[id] == nil then
		return nil, "no_look"
	end
	return id, nil
end

-- その物に装備しているスキンが Game Pass の物なら、その Pass のキー（それ以外は nil）。
-- 投げるときに見る Game Pass をこの1つだけにする（全部の Pass を聞かない。監査 ba18b77【中】）。
-- nil のときは passes = {} で resolveSkin を呼べば同じ結果になる（Game Pass でない物は passes を見ない）
function CosmeticLogic.passKeyFor(profile: ProfileLogic.Profile?, itemId: any): string?
	if profile == nil or type(itemId) ~= "string" or type(profile.equippedSkins) ~= "table" then
		return nil
	end
	local id = profile.equippedSkins[itemId]
	local entry = if type(id) == "string" then ShopCatalog.get(id) else nil
	if entry == nil or entry.category ~= "Skin" or entry.targetItemId ~= itemId then
		return nil
	end
	return entry.pass
end

-- 見た目の表を引くだけ
function CosmeticLogic.lookFor(skinId: any): ShopCatalog.SkinLook?
	if type(skinId) ~= "string" then
		return nil
	end
	return ShopCatalog.SkinLooks[skinId]
end

-- 使い回しの型（テンプレート）のキー。スキンなしは "Ball|"
function CosmeticLogic.templateKey(itemId: string, skinId: string?): string
	return `{itemId}|{skinId or ""}`
end

-- CFrame.Angles(rx, ry, rz)（度）と同じ回転行列（= Rx · Ry · Rz）。行列 m[i][j]
function CosmeticLogic.rotationMatrix(rotation: Vec3?): { { number } }
	local r = rotation or { 0, 0, 0 }
	local ax, ay, az = math.rad(r[1]), math.rad(r[2]), math.rad(r[3])
	local cx, sx = math.cos(ax), math.sin(ax)
	local cy, sy = math.cos(ay), math.sin(ay)
	local cz, sz = math.cos(az), math.sin(az)
	return {
		{ cy * cz, -cy * sz, sy },
		{ cx * sz + sx * sy * cz, cx * cz - sx * sy * sz, -sx * cy },
		{ sx * sz - cx * sy * cz, sx * cz + cx * sy * sz, cx * cy },
	}
end

-- 飾りを回したあとの外形（外接する箱）の半分の大きさ（本体比。中心からの距離）。
-- |offset_i| + Σ_j |R_ij| × size_j / 2（形に関係なく箱として測る。円柱・球を斜めにしたときは少し大きめに出る＝安全側）
function CosmeticLogic.decorationExtent(deco: ShopCatalog.DecoDef): Vec3
	local m = CosmeticLogic.rotationMatrix(deco.rotation)
	local off = deco.offset or { 0, 0, 0 }
	local out = {}
	for i = 1, 3 do
		local e = math.abs(off[i])
		for j = 1, 3 do
			e += math.abs(m[i][j]) * deco.size[j] / 2
		end
		out[i] = e
	end
	return out
end

-- 本体比の飾りを studs になおす（本体は一辺 itemSize の箱）。rotation はラジアン
function CosmeticLogic.toStuds(deco: ShopCatalog.DecoDef, itemSize: number): { size: Vec3, offset: Vec3, rotation: Vec3 }
	local off = deco.offset or { 0, 0, 0 }
	local rot = deco.rotation or { 0, 0, 0 }
	return {
		size = { deco.size[1] * itemSize, deco.size[2] * itemSize, deco.size[3] * itemSize },
		offset = { off[1] * itemSize, off[2] * itemSize, off[3] * itemSize },
		rotation = { math.rad(rot[1]), math.rad(rot[2]), math.rad(rot[3]) },
	}
end

---------------------------------------------------------------------------
-- 見た目の表の確かめ（§3・§8.1・§10.1）
---------------------------------------------------------------------------

export type ValidateConfig = {
	margin: number?, -- 片側にはみ出してよい studs（既定 GameConfig.Cosmetic.DecorationMargin）
	maxDecorations: number?, -- 既定 GameConfig.Cosmetic.MaxDecorations
	maxTextures: number?, -- 既定 GameConfig.Cosmetic.MaxTextures
}

local LOOK_KEYS = { body = true, decorations = true, textures = true }
local BODY_KEYS = { color = true, material = true }
local DECO_KEYS = { shape = true, size = true, offset = true, rotation = true, color = true, material = true }
local TEXTURE_KEYS = { kind = true, image = true, faces = true, studsPerTile = true }
local SHAPES = { Ball = true, Block = true, Cylinder = true }
local FACES = { Front = true, Back = true, Top = true, Bottom = true, Left = true, Right = true }
-- 物の形ごとの平らな面（テクスチャ/デカールを貼ってよい面）。球には貼らない
local FLAT_FACES: { [string]: { [string]: boolean } } = {
	Block = FACES,
	Cylinder = { Left = true, Right = true }, -- 円柱は X が長さの向きなので、両端は Left / Right
}

-- はみ出しの理由の印（DecorationMargin を 0 にしたときに落ちる物を見分ける）
CosmeticLogic.OverflowPrefix = "overflow:"

local function isMaterial(name: any): boolean
	return type(name) == "string" and table.find(ShopCatalog.AllowedMaterials, name) ~= nil
end

local function isRgb(c: any): boolean
	if type(c) ~= "table" or #c ~= 3 then
		return false
	end
	for k, v in c do
		if type(k) ~= "number" or type(v) ~= "number" or v ~= math.floor(v) or v < 0 or v > 255 then
			return false
		end
	end
	return true
end

local function isVec3(v: any, positive: boolean): boolean
	if type(v) ~= "table" or #v ~= 3 then
		return false
	end
	for k, n in v do
		if type(k) ~= "number" or type(n) ~= "number" or n ~= n or math.abs(n) == math.huge then
			return false
		end
		if positive and n <= 0 then
			return false
		end
	end
	return true
end

local function unknownKeys(t: any, allowed: { [string]: boolean }, where: string, reasons: { string })
	if type(t) ~= "table" then
		return
	end
	for k in t do
		if type(k) ~= "string" or not allowed[k] then
			table.insert(reasons, `{where}: 書いてはいけない項目 {tostring(k)}`)
		end
	end
end

-- 見た目がルールに合っているか。だめな理由を全部返す（ok のときは空）。
-- item = 付ける相手の物（ThrowConfig.Items。大きさ・形を使う）
function CosmeticLogic.validateLook(look: any, item: ThrowConfig.ItemDef, config: ValidateConfig?): (boolean, { string })
	local cfg = GameConfig.Cosmetic
	local margin = if config and config.margin ~= nil then config.margin else cfg.DecorationMargin
	local maxDeco = if config and config.maxDecorations ~= nil then config.maxDecorations else cfg.MaxDecorations
	local maxTex = if config and config.maxTextures ~= nil then config.maxTextures else cfg.MaxTextures
	local reasons: { string } = {}
	if type(look) ~= "table" then
		return false, { "look: 表ではない" }
	end
	unknownKeys(look, LOOK_KEYS, "look", reasons)

	-- 本体（色・素材だけ）
	local body = look.body
	if type(body) ~= "table" then
		table.insert(reasons, "body: 無い")
	else
		unknownKeys(body, BODY_KEYS, "body", reasons)
		if not isRgb(body.color) then
			table.insert(reasons, "body: 色が 0〜255 の整数3つではない")
		end
		if not isMaterial(body.material) then
			table.insert(reasons, `body: 使えない素材 {tostring(body.material)}`)
		end
	end

	-- 飾り
	local decos = look.decorations
	if type(decos) ~= "table" then
		table.insert(reasons, "decorations: 無い")
		decos = {}
	end
	if #decos > maxDeco then
		table.insert(reasons, `decorations: 飾りが {#decos} 個（上限 {maxDeco}）`)
	end
	local limit = item.size / 2 + margin -- studs
	for i, deco in decos do
		local where = `decorations[{i}]`
		if type(deco) ~= "table" then
			table.insert(reasons, `{where}: 表ではない`)
			continue
		end
		unknownKeys(deco, DECO_KEYS, where, reasons)
		local shapeOk = type(deco.shape) == "string" and SHAPES[deco.shape] == true
		if not shapeOk then
			table.insert(reasons, `{where}: 使えない形 {tostring(deco.shape)}`)
		end
		local sizeOk = isVec3(deco.size, true)
		if not sizeOk then
			table.insert(reasons, `{where}: size が正の数3つではない`)
		elseif deco.shape == "Ball" and not (deco.size[1] == deco.size[2] and deco.size[2] == deco.size[3]) then
			table.insert(reasons, `{where}: Ball の size が3つ同じではない`)
		end
		local offsetOk = deco.offset == nil or isVec3(deco.offset, false)
		if not offsetOk then
			table.insert(reasons, `{where}: offset が数3つではない`)
		end
		local rotationOk = deco.rotation == nil or isVec3(deco.rotation, false)
		if not rotationOk then
			table.insert(reasons, `{where}: rotation が数3つではない`)
		end
		if not isRgb(deco.color) then
			table.insert(reasons, `{where}: 色が 0〜255 の整数3つではない`)
		end
		if not isMaterial(deco.material) then
			table.insert(reasons, `{where}: 使えない素材 {tostring(deco.material)}`)
		end
		if sizeOk and offsetOk and rotationOk then
			local ext = CosmeticLogic.decorationExtent(deco)
			for axis = 1, 3 do
				local studs = ext[axis] * item.size
				if studs > limit + 1e-9 then
					local name = ({ "x", "y", "z" })[axis]
					table.insert(
						reasons,
						`{CosmeticLogic.OverflowPrefix} {where} の {name} が {string.format("%.4f", studs)} studs（上限 {string.format("%.4f", limit)}）`
					)
				end
			end
		end
	end

	-- テクスチャ/デカール（平らな面だけ。球には貼らない）
	local textures = look.textures
	if textures ~= nil then
		if type(textures) ~= "table" then
			table.insert(reasons, "textures: 表ではない")
		else
			if #textures > maxTex then
				table.insert(reasons, `textures: {#textures} 個（上限 {maxTex}）`)
			end
			local flat = FLAT_FACES[item.shape]
			if #textures > 0 and flat == nil then
				table.insert(reasons, `textures: 球（{item.id}）には貼らない`)
			end
			for i, tex in textures do
				local where = `textures[{i}]`
				if type(tex) ~= "table" then
					table.insert(reasons, `{where}: 表ではない`)
					continue
				end
				unknownKeys(tex, TEXTURE_KEYS, where, reasons)
				if tex.kind ~= "Decal" and tex.kind ~= "Texture" then
					table.insert(reasons, `{where}: kind は Decal か Texture`)
				end
				if type(tex.image) ~= "string" or string.sub(tex.image, 1, 13) ~= "rbxassetid://" then
					table.insert(reasons, `{where}: image は rbxassetid://...`)
				end
				if tex.studsPerTile ~= nil and (tex.kind ~= "Texture" or type(tex.studsPerTile) ~= "number" or tex.studsPerTile <= 0) then
					table.insert(reasons, `{where}: studsPerTile は Texture のときだけ（正の数）`)
				end
				if type(tex.faces) ~= "table" or #tex.faces == 0 then
					table.insert(reasons, `{where}: faces が無い`)
				else
					for _, face in tex.faces do
						if not FACES[face] then
							table.insert(reasons, `{where}: 知らない面 {tostring(face)}`)
						elseif flat ~= nil and not flat[face] then
							table.insert(reasons, `{where}: {item.id} の {face} は平らな面ではない`)
						end
					end
				end
			end
		end
	end
	return #reasons == 0, reasons
end

-- 理由が全部「はみ出し」か（DecorationMargin の決め方だけで落ちている。データのまちがいではない）
function CosmeticLogic.onlyOverflow(reasons: { string }): boolean
	if #reasons == 0 then
		return false
	end
	for _, r in reasons do
		if string.sub(r, 1, #CosmeticLogic.OverflowPrefix) ~= CosmeticLogic.OverflowPrefix then
			return false
		end
	end
	return true
end

-- カタログの全スキンを確かめる。だめなスキンの id -> 理由（全部よければ空の表）。
-- 見た目が無いスキン・付ける物が無いスキンも入れる
function CosmeticLogic.validateAll(config: ValidateConfig?): { [string]: { string } }
	local out: { [string]: { string } } = {}
	for _, entry in ShopCatalog.Entries do
		if entry.category ~= "Skin" then
			continue
		end
		local item = ThrowConfig.getItem(entry.targetItemId)
		local look = ShopCatalog.SkinLooks[entry.id]
		if item == nil then
			out[entry.id] = { `targetItemId {tostring(entry.targetItemId)} が ThrowConfig に無い` }
		elseif look == nil then
			out[entry.id] = { "SkinLooks に見た目が無い" }
		else
			local ok, reasons = CosmeticLogic.validateLook(look, item, config)
			if not ok then
				out[entry.id] = reasons
			end
		end
	end
	return out
end

return CosmeticLogic
