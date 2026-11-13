--!strict
-- スキンを付ける処理（docs/cosmetic-spec.md §10.1）。見た目の表・付けるときの判定・ほかとの関係。
-- サーバーの組み立て（CosmeticService）は Roblox API を使うので、ここではつなぎ方をソースで確かめるだけ。

local fs = require("@lune/fs")
local CosmeticLogic = require("../src/shared/CosmeticLogic")
local GameConfig = require("../src/shared/GameConfig")
local H = require("./harness")
local MonetizationLogic = require("../src/shared/MonetizationLogic")
local ProfileLogic = require("../src/shared/ProfileLogic")
local ShopCatalog = require("../src/shared/ShopCatalog")
local ShopLogic = require("../src/shared/ShopLogic")
local ThrowConfig = require("../src/shared/ThrowConfig")

local NEON_IDS = { "skin_ball_neonnight", "skin_bouncer_neonnight", "skin_beach_neonnight", "skin_barrel_neonnight", "skin_crate_neonnight" }
-- §4 で「帯 ○」の物（余白 0 に決まったら作り直す物。§12 #1）
local BANDED = {
	"skin_ball_melon",
	"skin_ball_planet",
	"skin_bouncer_candy",
	"skin_barrel_drum",
	"skin_barrel_cake",
	"skin_crate_gift",
	"skin_crate_treasure",
	"skin_ball_neonnight",
	"skin_beach_neonnight",
	"skin_barrel_neonnight",
	"skin_crate_neonnight",
}
local LIMITED_ID = "skin_ball_golden"

local function sortedKeys(t: { [string]: any }): { string }
	local out = {}
	for k in t do
		table.insert(out, k)
	end
	table.sort(out)
	return out
end

local function skinIds(): { string }
	local out = {}
	for _, e in ShopCatalog.Entries do
		if e.category == "Skin" then
			table.insert(out, e.id)
		end
	end
	table.sort(out)
	return out
end

local function near3(a: { number }, b: { number }, eps: number?): boolean
	for i = 1, 3 do
		if not H.near(a[i], b[i], eps or 1e-6) then
			return false
		end
	end
	return true
end

local function hasReason(reasons: { string }, needle: string): boolean
	for _, r in reasons do
		if string.find(r, needle, 1, true) then
			return true
		end
	end
	return false
end

-- 全部持っているプロフィール（ZENII のスキン）
local function richProfile(): ProfileLogic.Profile
	local p = ProfileLogic.new()
	for _, e in ShopCatalog.Entries do
		if e.category == "Skin" and e.pass == nil then
			table.insert(p.owned, e.id)
		end
	end
	return p
end

return function()
	local check, eq = H.check, H.eq

	H.section("cosmetic: 設定（§9.3）")
	do
		local c = GameConfig.Cosmetic
		eq("ApplySkins = true", c.ApplySkins, true)
		eq("DecorationMargin = 0.03（§12 #1 決定）", c.DecorationMargin, 0.03)
		eq("MaxDecorations = 12", c.MaxDecorations, 12)
		eq("MaxTextures = 2", c.MaxTextures, 2)
		-- EffectReady.Skin は変えない（ショップに出すのは §6.2 手順 3）。neon_set もまだ売らない（手順 4）
		eq("EffectReady.Skin still false", GameConfig.Shop.EffectReady.Skin, false)
		eq("neon_set.granted still false", (ShopCatalog.getRobux("neon_set") :: any).granted, false)
	end

	H.section("cosmetic: 見た目の表（§3.4・§10.1）")
	do
		-- カタログのスキン全部に見た目があり、見た目のキーは全部カタログのスキン
		eq("SkinLooks keys = catalog skin ids", table.concat(sortedKeys(ShopCatalog.SkinLooks :: any), ","), table.concat(skinIds(), ","))
		eq("skin count (11 ZENII + 5 neon + 1 limited golden)", #skinIds(), 17)
		-- 今の表は全部ルールどおり
		local bad = CosmeticLogic.validateAll()
		local lines = {}
		for id, reasons in bad do
			table.insert(lines, `{id}: {table.concat(reasons, "; ")}`)
		end
		check("validateAll: all looks valid", #lines == 0, table.concat(lines, " | "))

		-- 素材は AllowedMaterials の中だけ（Glass・ForceField は入っていない）
		check("AllowedMaterials has no Glass / ForceField", table.find(ShopCatalog.AllowedMaterials, "Glass") == nil and table.find(ShopCatalog.AllowedMaterials, "ForceField") == nil)
		eq("AllowedMaterials count (§3.1)", #ShopCatalog.AllowedMaterials, 15)
		local matOk, colorOk, shapeOk, ballOk, keysOk, countOk, texOk, extentOk = true, true, true, true, true, true, true, true
		local extentDetail = ""
		local allowedTop = { body = true, decorations = true, textures = true }
		local allowedDeco = { shape = true, size = true, offset = true, rotation = true, color = true, material = true }
		local function rgbOk(c: any): boolean
			if type(c) ~= "table" or #c ~= 3 then
				return false
			end
			for _, v in c do
				if type(v) ~= "number" or v ~= math.floor(v) or v < 0 or v > 255 then
					return false
				end
			end
			return true
		end
		for id, look in ShopCatalog.SkinLooks do
			local entry = ShopCatalog.get(id) :: ShopCatalog.ShopEntry
			local item = ThrowConfig.getItem(entry.targetItemId) :: ThrowConfig.ItemDef
			for k in look :: any do
				if not allowedTop[k] then
					keysOk = false
				end
			end
			for k in look.body :: any do
				if k ~= "color" and k ~= "material" then
					keysOk = false
				end
			end
			if not table.find(ShopCatalog.AllowedMaterials, look.body.material) then
				matOk = false
			end
			if not rgbOk(look.body.color) then
				colorOk = false
			end
			if #look.decorations > GameConfig.Cosmetic.MaxDecorations then
				countOk = false
			end
			local textures = look.textures or {}
			if #textures > GameConfig.Cosmetic.MaxTextures then
				countOk = false
			end
			-- 球の物（Ball / Bouncer / BeachBall）にテクスチャは無い
			if item.shape == "Ball" and #textures > 0 then
				texOk = false
			end
			for _, d in look.decorations do
				for k in d :: any do
					if not allowedDeco[k] then
						keysOk = false
					end
				end
				if not table.find(ShopCatalog.AllowedMaterials, d.material) then
					matOk = false
				end
				if not rgbOk(d.color) then
					colorOk = false
				end
				if d.shape ~= "Ball" and d.shape ~= "Block" and d.shape ~= "Cylinder" then
					shapeOk = false
				end
				if d.shape == "Ball" and not (d.size[1] == d.size[2] and d.size[2] == d.size[3]) then
					ballOk = false
				end
				-- 物ごとの大きさで、外形が本体の箱 + 余白の中
				local ext = CosmeticLogic.decorationExtent(d)
				for axis = 1, 3 do
					if ext[axis] * item.size > item.size / 2 + GameConfig.Cosmetic.DecorationMargin + 1e-9 then
						extentOk = false
						extentDetail ..= `{id}[{axis}] `
					end
				end
			end
		end
		check("only allowed keys (body: color/material, deco: shape/size/offset/rotation/color/material)", keysOk)
		check("materials all in AllowedMaterials", matOk)
		check("colors are 3 integers 0..255", colorOk)
		check("decoration shapes are Ball / Block / Cylinder", shapeOk)
		check("Ball decorations have 3 equal sizes", ballOk)
		check("extent × item.size <= item.size/2 + DecorationMargin (every decoration)", extentOk, extentDetail)
		check("decorations <= MaxDecorations, textures <= MaxTextures", countOk)
		check("no textures on sphere items (Ball / Bouncer / BeachBall)", texOk)

		-- §4 の飾りの数
		local counts = {
			skin_ball_melon = 3,
			skin_ball_neon = 0,
			skin_ball_planet = 3,
			skin_bouncer_candy = 3,
			skin_bouncer_mirror = 0,
			skin_beach_dot = 8,
			skin_beach_moon = 4,
			skin_barrel_drum = 2,
			skin_barrel_cake = 2,
			skin_crate_gift = 2,
			skin_crate_treasure = 12,
			skin_ball_neonnight = 1,
			skin_bouncer_neonnight = 3,
			skin_beach_neonnight = 2,
			skin_barrel_neonnight = 2,
			skin_crate_neonnight = 12,
			skin_ball_golden = 4,
		}
		local countBad = ""
		for id, n in counts do
			local look = ShopCatalog.SkinLooks[id]
			if look == nil or #look.decorations ~= n then
				countBad ..= id .. " "
			end
		end
		check("decoration counts match §4", countBad == "", countBad)
		-- 本体の素材・色（いくつか）
		eq("mirror is Foil (no Reflectance)", ShopCatalog.SkinLooks.skin_bouncer_mirror.body.material, "Foil")
		eq("neon ball (ZENII) is Neon", ShopCatalog.SkinLooks.skin_ball_neon.body.material, "Neon")
		-- ゴールデンボール（§4.3.1）: 金色 (255,195,40) Foil、白 (255,255,255) Neon の小さい球 直径 0.24 を斜め 4 か所
		do
			local golden = ShopCatalog.SkinLooks[LIMITED_ID]
			check("golden body (255,195,40) Foil", near3(golden.body.color, { 255, 195, 40 }) and golden.body.material == "Foil")
			check("golden has no textures", golden.textures == nil or #golden.textures == 0)
			local decoOk, dirs = true, {}
			for _, d in golden.decorations do
				local o = d.offset or { 0, 0, 0 }
				if d.shape ~= "Ball" or not near3(d.size, { 0.24, 0.24, 0.24 }) or not near3(d.color, { 255, 255, 255 }) or d.material ~= "Neon" or d.rotation ~= nil then
					decoOk = false
				end
				-- 中心は斜めの表面（各軸 ±0.2887 = 半径 0.5）
				for i = 1, 3 do
					if not H.near(math.abs(o[i]), 0.2887, 1e-4) then
						decoOk = false
					end
				end
				dirs[`{math.sign(o[1])},{math.sign(o[2])},{math.sign(o[3])}`] = true
			end
			check("golden decorations: white Neon balls d=0.24 on diagonal surface", decoOk)
			local nDirs = 0
			for _ in dirs do
				nDirs += 1
			end
			eq("golden decorations: 4 distinct diagonal directions", nDirs, 4)
			-- 外形は本体の箱の中（余白 0 でも通る。帯ではない）
			local entry = ShopCatalog.get(LIMITED_ID) :: ShopCatalog.ShopEntry
			local item = ThrowConfig.getItem(entry.targetItemId) :: ThrowConfig.ItemDef
			local okZero, whyZero = CosmeticLogic.validateLook(golden, item, { margin = 0 })
			check("golden valid with margin 0", okZero, table.concat(whyZero, "; "))
			check("golden is not banded", table.find(BANDED, LIMITED_ID) == nil)
			check("golden distinct from ZENII neon ball (color / material)", ShopCatalog.SkinLooks.skin_ball_neon.body.material ~= "Foil")
		end
	end

	H.section("cosmetic: 余白 0 のとき落ちるスキン（§12 #1）")
	do
		local bad = CosmeticLogic.validateAll({ margin = 0 })
		local failed = sortedKeys(bad)
		local expected = table.clone(BANDED)
		table.sort(expected)
		eq("margin 0: failing skins = §4 の帯 ○（11）", table.concat(failed, ","), table.concat(expected, ","))
		eq("margin 0: 11 skins", #failed, 11)
		local onlyOverflow = true
		for _, reasons in bad do
			if not CosmeticLogic.onlyOverflow(reasons) then
				onlyOverflow = false
			end
		end
		check("margin 0: reasons are only overflow (値を変えるだけで切りかわる)", onlyOverflow)
		-- 0.03 なら全部通る（今の値）
		check("margin 0.03: none fail", next(CosmeticLogic.validateAll({ margin = 0.03 })) == nil)
		-- 0.03 より小さくすると、ちょうど 0.03 はみ出す物（木箱のリボン 1.02 × 3）は落ちる
		check("margin 0.029: crate gift fails", CosmeticLogic.validateAll({ margin = 0.029 }).skin_crate_gift ~= nil)
	end

	H.section("cosmetic: decorationExtent（手計算と合う）")
	do
		-- 回していない箱
		check("box no rotation", near3(CosmeticLogic.decorationExtent({ shape = "Block", size = { 0.4, 0.2, 0.1 }, offset = { 0.1, -0.2, 0 }, color = { 0, 0, 0 }, material = "Plastic" }), { 0.3, 0.3, 0.05 }))
		-- Y で 90° 回した円柱（長さの向き X が Z になる）
		check("cylinder Y 90°", near3(CosmeticLogic.decorationExtent({ shape = "Cylinder", size = { 0.04, 1.01, 1.01 }, rotation = { 0, 90, 0 }, color = { 0, 0, 0 }, material = "Plastic" }), { 0.505, 0.505, 0.02 }))
		-- Z で 90° 回した円柱（長さの向きが Y。赤道の帯）
		check("cylinder Z 90°", near3(CosmeticLogic.decorationExtent({ shape = "Cylinder", size = { 0.04, 1.01, 1.01 }, rotation = { 0, 0, 90 }, color = { 0, 0, 0 }, material = "Plastic" }), { 0.505, 0.02, 0.505 }))
		-- 斜めの球（§3.3 の例: 0.2887 + 0.14 = 0.4287）
		local diag = CosmeticLogic.decorationExtent({ shape = "Ball", size = { 0.28, 0.28, 0.28 }, offset = { 0.2887, 0.2887, 0.2887 }, color = { 0, 0, 0 }, material = "Plastic" })
		check("diagonal ball 0.2887 + 0.14", near3(diag, { 0.4287, 0.4287, 0.4287 }))
		check("diagonal ball inside 0.5", diag[1] < 0.5)
		-- 回転行列は CFrame.Angles と同じ（Rx·Ry·Rz）: Y 90° で X 軸は -Z へ
		local m = CosmeticLogic.rotationMatrix({ 0, 90, 0 })
		check("rotationMatrix Y 90: X axis -> -Z", H.near(m[1][1], 0, 1e-9) and H.near(m[3][1], -1, 1e-9))
		-- クレーター・キャンディの棒: 円柱の X 軸（長さの向き）が置いた位置の向き（外向き）
		local axisOk = true
		for _, d in ShopCatalog.SkinLooks.skin_beach_moon.decorations do
			local r = CosmeticLogic.rotationMatrix(d.rotation)
			local o = d.offset :: { number }
			local len = math.sqrt(o[1] ^ 2 + o[2] ^ 2 + o[3] ^ 2)
			if not near3({ r[1][1], r[2][1], r[3][1] }, { o[1] / len, o[2] / len, o[3] / len }, 1e-3) then
				axisOk = false
			end
		end
		check("moon craters face outward (X axis = offset direction)", axisOk)
		local stick = ShopCatalog.SkinLooks.skin_bouncer_candy.decorations[1]
		local r = CosmeticLogic.rotationMatrix(stick.rotation)
		check("candy stick points diagonally down (1,-1,1)", near3({ r[1][1], r[2][1], r[3][1] }, { 1 / math.sqrt(3), -1 / math.sqrt(3), 1 / math.sqrt(3) }, 1e-3))
		-- 棒の外形が はねっこ（1.5）の箱 + 余白の中（§4.1「テストで合わせる」）
		local stickExt = CosmeticLogic.decorationExtent(stick)
		local stickMax = math.max(stickExt[1], stickExt[2], stickExt[3]) * 1.5
		check("candy stick within bouncer box + margin", stickMax <= 0.75 + GameConfig.Cosmetic.DecorationMargin, `{stickMax}`)
		-- toStuds
		local s = CosmeticLogic.toStuds({ shape = "Block", size = { 1, 0.5, 0.25 }, offset = { 0.5, 0, -0.25 }, rotation = { 0, 180, 90 }, color = { 0, 0, 0 }, material = "Plastic" }, 2)
		check("toStuds size", near3(s.size, { 2, 1, 0.5 }))
		check("toStuds offset", near3(s.offset, { 1, 0, -0.5 }))
		check("toStuds rotation radians", near3(s.rotation, { 0, math.pi, math.pi / 2 }))
	end

	H.section("cosmetic: わざと悪い見た目は落ちる（理由を全部返す）")
	do
		local ball = ThrowConfig.getItem("Ball") :: ThrowConfig.ItemDef
		local crate = ThrowConfig.getItem("Crate") :: ThrowConfig.ItemDef
		local decos = {}
		for _ = 1, 13 do
			table.insert(decos, { shape = "Ball", size = { 0.1, 0.1, 0.1 }, color = { 1, 2, 3 }, material = "Plastic" })
		end
		-- はみ出し（中心から x = 0.6）
		table.insert(decos, { shape = "Block", size = { 0.2, 0.2, 0.2 }, offset = { 0.6, 0, 0 }, color = { 1, 2, 3 }, material = "Plastic" })
		local badLook: any = {
			body = { color = { 10, 20, 30 }, material = "Glass", transparency = 0.5 },
			decorations = decos,
			reflectance = 0.3,
		}
		local ok, reasons = CosmeticLogic.validateLook(badLook, ball)
		check("bad look -> false", not ok)
		check("reason: transparency key", hasReason(reasons, "transparency"))
		check("reason: reflectance key", hasReason(reasons, "reflectance"))
		check("reason: Glass material", hasReason(reasons, "Glass"))
		check("reason: 14 decorations > 12", hasReason(reasons, "14 個"))
		check("reason: overflow", hasReason(reasons, CosmeticLogic.OverflowPrefix))
		check("not only overflow", not CosmeticLogic.onlyOverflow(reasons))
		-- 物理の項目（本体の size / shape / density / friction / elasticity）は書けない
		for _, k in { "size", "shape", "density", "friction", "elasticity", "transparency", "reflectance" } do
			local look: any = { body = { color = { 1, 1, 1 }, material = "Plastic" }, decorations = {} }
			look.body[k] = 1
			local okK, rs = CosmeticLogic.validateLook(look, ball)
			check(`body.{k} -> fails`, not okK and hasReason(rs, k))
		end
		do
			local look: any = { body = { color = { 1, 1, 1 }, material = "Plastic" }, decorations = { { shape = "Ball", size = { 0.1, 0.1, 0.1 }, color = { 1, 1, 1 }, material = "Plastic", transparency = 0.5 } } }
			local okT, rs = CosmeticLogic.validateLook(look, ball)
			check("decoration transparency -> fails", not okT and hasReason(rs, "transparency"))
		end
		-- 知らない素材・ForceField・色の範囲・Ball の大きさ・知らない形
		local function fails(look: any, item: ThrowConfig.ItemDef, needle: string): boolean
			local okX, rs = CosmeticLogic.validateLook(look, item)
			return not okX and hasReason(rs, needle)
		end
		check("unknown material fails", fails({ body = { color = { 1, 1, 1 }, material = "Lava" }, decorations = {} }, ball, "Lava"))
		check("ForceField fails", fails({ body = { color = { 1, 1, 1 }, material = "ForceField" }, decorations = {} }, ball, "ForceField"))
		check("color 256 fails", fails({ body = { color = { 256, 0, 0 }, material = "Plastic" }, decorations = {} }, ball, "色"))
		check("color 1.5 fails", fails({ body = { color = { 1.5, 0, 0 }, material = "Plastic" }, decorations = {} }, ball, "色"))
		check("color 2 numbers fails", fails({ body = { color = { 1, 0 }, material = "Plastic" }, decorations = {} }, ball, "色"))
		check("Ball deco unequal size fails", fails({ body = { color = { 1, 1, 1 }, material = "Plastic" }, decorations = { { shape = "Ball", size = { 0.1, 0.2, 0.1 }, color = { 1, 1, 1 }, material = "Plastic" } } }, ball, "Ball の size"))
		check("Wedge deco fails", fails({ body = { color = { 1, 1, 1 }, material = "Plastic" }, decorations = { { shape = "Wedge", size = { 0.1, 0.1, 0.1 }, color = { 1, 1, 1 }, material = "Plastic" } } }, ball, "Wedge"))
		-- テクスチャ: 球には貼らない・3つ以上はだめ・木箱の面ならよい・タルは両端だけ
		local tex = { kind = "Decal", image = "rbxassetid://0", faces = { "Front" } }
		check("texture on Ball fails", fails({ body = { color = { 1, 1, 1 }, material = "Plastic" }, decorations = {}, textures = { tex } }, ball, "球"))
		check("texture on Crate ok", (CosmeticLogic.validateLook({ body = { color = { 1, 1, 1 }, material = "Plastic" }, decorations = {}, textures = { tex } } :: any, crate)))
		check("3 textures fail", fails({ body = { color = { 1, 1, 1 }, material = "Plastic" }, decorations = {}, textures = { tex, tex, tex } }, crate, "上限 2"))
		local barrel = ThrowConfig.getItem("Barrel") :: ThrowConfig.ItemDef
		check("barrel Front (curved) fails", fails({ body = { color = { 1, 1, 1 }, material = "Plastic" }, decorations = {}, textures = { tex } }, barrel, "平らな面"))
		check("barrel Left ok", (CosmeticLogic.validateLook({ body = { color = { 1, 1, 1 }, material = "Plastic" }, decorations = {}, textures = { { kind = "Decal", image = "rbxassetid://0", faces = { "Left" } } } } :: any, barrel)))
		check("studsPerTile on Decal fails", fails({ body = { color = { 1, 1, 1 }, material = "Plastic" }, decorations = {}, textures = { { kind = "Decal", image = "rbxassetid://0", faces = { "Top" }, studsPerTile = 2 } } }, crate, "studsPerTile"))
		check("validateLook non-table -> false", not (CosmeticLogic.validateLook(nil, ball)))
	end

	H.section("cosmetic: resolveSkin（付けるときの判定 §5.2）")
	do
		local resolve = CosmeticLogic.resolveSkin
		eq("profile nil -> nil", resolve(nil, "Ball", {}, true), nil)
		local p = richProfile()
		eq("no equip -> nil", resolve(p, "Ball", {}, true), nil)
		p.equippedSkins.Ball = "skin_ball_melon"
		eq("owned ZENII skin equipped -> id", resolve(p, "Ball", {}, true), "skin_ball_melon")
		eq("other item not affected", resolve(p, "Crate", {}, true), nil)
		-- 装備の値はあるが owned に無い（データがおかしい）
		local q = ProfileLogic.new()
		q.equippedSkins.Ball = "skin_ball_planet"
		eq("equipped but not owned -> nil", resolve(q, "Ball", {}, true), nil)
		eq("not owned keeps saved equip", q.equippedSkins.Ball, "skin_ball_planet")
		-- 別の物のスキン・知らない id・着地エフェクトの id
		p.equippedSkins.Ball = "skin_crate_gift"
		eq("other item's skin -> nil", resolve(p, "Ball", {}, true), nil)
		p.equippedSkins.Ball = "skin_nope"
		eq("unknown id -> nil", resolve(p, "Ball", {}, true), nil)
		p.equippedSkins.Ball = "land_dust"
		eq("landing id -> nil", resolve(p, "Ball", {}, true), nil)
		local weird: any = ProfileLogic.new()
		weird.equippedSkins.Ball = 123
		eq("non-string equip value -> nil", resolve(weird, "Ball", {}, true), nil)
		eq("non-string itemId -> nil", resolve(richProfile(), 5, {}, true), nil)

		-- ネオンスキン（売っているとき。売る前は持っていても付けない: audit_074b98a_spec）
		local n = ProfileLogic.new()
		n.equippedSkins.Ball = "skin_ball_neonnight"
		H.withEffectReady(nil, function()
			H.withGranted({ "neon_set" }, function()
				eq("neon: passes true -> id", resolve(n, "Ball", { neon_set = true }, true), "skin_ball_neonnight")
				eq("neon: passes false -> nil", resolve(n, "Ball", { neon_set = false }, true), nil)
				eq("neon: Unknown (passesFromStates) -> nil", resolve(n, "Ball", ShopLogic.passesFromStates({ neon_set = "Unknown" }), true), nil)
				eq("neon: no key -> nil", resolve(n, "Ball", {}, true), nil)
				eq("neon: passes nil -> nil", resolve(n, "Ball", nil, true), nil)
				eq("neon: Owned (passesFromStates) -> id", resolve(n, "Ball", ShopLogic.passesFromStates({ neon_set = "Owned" }), true), "skin_ball_neonnight")
				-- 返金: true -> false で元の見た目。保存した装備は消えない
				local before = resolve(n, "Ball", { neon_set = true }, true)
				local after = resolve(n, "Ball", { neon_set = false }, true)
				check("refund: true -> false gives nil", before == "skin_ball_neonnight" and after == nil)
				eq("refund: saved equip kept", n.equippedSkins.Ball, "skin_ball_neonnight")
				eq("re-buy: back without re-equip", resolve(n, "Ball", { neon_set = true }, true), "skin_ball_neonnight")
				-- 緊急停止
				eq("applySkins false -> nil (owned ZENII)", resolve(richProfile(), "Ball", {}, false), nil)
				eq("applySkins false -> nil (neon owned)", resolve(n, "Ball", { neon_set = true }, false), nil)
				local saved = GameConfig.Cosmetic.ApplySkins
				GameConfig.Cosmetic.ApplySkins = false
				local off = resolve(n, "Ball", { neon_set = true })
				GameConfig.Cosmetic.ApplySkins = saved
				eq("applySkins omitted reads GameConfig (false -> nil)", off, nil)
				eq("applySkins omitted reads GameConfig (true -> id)", resolve(n, "Ball", { neon_set = true }), "skin_ball_neonnight")
			end)
		end)
		-- EffectReady.Skin が true でも false でも同じ
		local results: { [string]: string } = {}
		for _, flag in { true, false } do
			H.withEffectReady({ Skin = flag, Title = true }, function()
				local r = richProfile()
				r.equippedSkins = { Ball = "skin_ball_planet", Crate = "skin_crate_neonnight", Barrel = "skin_barrel_drum" }
				local out = {}
				for _, item in ThrowConfig.ItemOrder do
					table.insert(out, `{item}={resolve(r, item, { neon_set = true }, true) or "-"}`)
				end
				results[tostring(flag)] = table.concat(out, ",")
			end)
		end
		check("EffectReady.Skin true/false gives same result", results["true"] == results["false"] and results["true"] ~= nil, `{results["true"]} vs {results["false"]}`)

		-- equippedState と同じ答え（全スキン × 持っている／持っていない）
		local same, total = true, 0
		local detail = ""
		for _, e in ShopCatalog.Entries do
			if e.category ~= "Skin" then
				continue
			end
			for _, owned in { true, false } do
				local prof = ProfileLogic.new()
				prof.equippedSkins[e.targetItemId :: string] = e.id
				if owned and e.pass == nil then
					table.insert(prof.owned, e.id)
				end
				local passes = {}
				if e.pass then
					passes[e.pass] = owned
				end
				for _, item in ThrowConfig.ItemOrder do
					total += 1
					local a = resolve(prof, item, passes, true)
					local b = ShopLogic.equippedState(prof, passes).skins[item]
					if a ~= b then
						same = false
						detail ..= `{e.id}/{owned}/{item} `
					end
				end
			end
		end
		check(`resolveSkin == equippedState.skins (total {total})`, same and total == 17 * 2 * 5, detail)
	end

	H.section("cosmetic: 単品限定スキン ゴールデンボール（§4.3.1）")
	do
		local entry = ShopCatalog.get(LIMITED_ID) :: ShopCatalog.ShopEntry
		check("entry exists (Skin / Ball / Limited)", entry ~= nil and entry.category == "Skin" and entry.targetItemId == "Ball" and entry.rarity == "Limited")
		eq("entry name", entry.displayName, "ゴールデンボール")
		-- §12 #4: 単品限定スキンは ゴールデンボール 1種だけ（ほかの案は今は作らない）
		eq("limited pass ids = golden only", table.concat(sortedKeys(GameConfig.Monetization.LimitedSkinPassIds), ","), LIMITED_ID)
		local limitedProducts = {}
		for _, p in ShopCatalog.RobuxProducts do
			if p.group == "Limited" and p.key ~= "neon_set" then
				table.insert(limitedProducts, p.key)
			end
		end
		eq("limited robux products = golden only", table.concat(limitedProducts, ","), LIMITED_ID)
		check("no old placeholder id", ShopCatalog.get("skin_ball_limited01") == nil and ShopCatalog.getRobux("skin_ball_limited01") == nil and ShopCatalog.SkinLooks["skin_ball_limited01"] == nil)
		check("dragon / treasure-crate proposals not built", ShopCatalog.get("skin_barrel_dragon") == nil and ShopCatalog.get("skin_crate_royal") == nil)
		eq("robux product name", (ShopCatalog.getRobux(LIMITED_ID) :: any).displayName, "ゴールデンボール")
		eq("limited product not granted yet", (ShopCatalog.getRobux(LIMITED_ID) :: any).granted, false)
		eq("pass key = skin id", entry.pass, LIMITED_ID)
		local product = ShopCatalog.getRobux(LIMITED_ID) :: ShopCatalog.RobuxProduct
		check("robux product GamePass / Limited / 75 R$", product ~= nil and product.kind == "GamePass" and product.group == "Limited" and product.priceRobux == 75)
		eq("pass id config", GameConfig.Monetization.LimitedSkinPassIds[LIMITED_ID], 2088236381)
		eq("idOf reads config", product.idOf(), 2088236381)
		check("not free", not ShopCatalog.isFree(entry))
		-- 今の設定（Skin = false）: 本物の ID があってもショップに出さない
		check("real id but Skin hidden (config): not listed", not ShopCatalog.isRobuxListed(product) and not ShopCatalog.isListed(entry))
		local function inBallList(): boolean
			for _, e in ShopCatalog.list("Skin", "Ball") do
				if e.id == LIMITED_ID then
					return true
				end
			end
			return false
		end
		-- スキンを出す設定にすると、本物の ID が入っているので出る（granted = false なので買う画面は「準備中」）
		H.withEffectReady(nil, function()
			check("real id + Skin listed: robux product and entry listed", ShopCatalog.isRobuxListed(product) and ShopCatalog.isListed(entry))
			check("real id + Skin listed: in list(Skin, Ball)", inBallList())
			check("not granted -> not for sale yet", not ShopLogic.isRobuxForSale(product))
			check("neon set still listed when Skin listed", ShopCatalog.isRobuxListed(ShopCatalog.getRobux("neon_set") :: any))
			-- ID が 0 なら出ない（元の値に必ず戻す）
			local realId = GameConfig.Monetization.LimitedSkinPassIds[LIMITED_ID]
			GameConfig.Monetization.LimitedSkinPassIds[LIMITED_ID] = 0
			local hidden = not ShopCatalog.isRobuxListed(product) and not ShopCatalog.isListed(entry) and not inBallList()
			GameConfig.Monetization.LimitedSkinPassIds[LIMITED_ID] = realId
			check("ID 0: hidden even if Skin listed", hidden)
		end)
		eq("pass id restored", GameConfig.Monetization.LimitedSkinPassIds[LIMITED_ID], 2088236381)
		-- 仮 ID（0）の Game Pass は NotOwned（所持の確認で持っていることにならない）。本物の ID で答えがまだなら Unknown
		eq("placeholder pass state -> NotOwned", MonetizationLogic.passState(nil, 0), "NotOwned")
		eq("config pass state, no answer -> Unknown", MonetizationLogic.passState(nil, product.idOf()), "Unknown")
		-- 所持あり・なし・返金で付く・付かない（ネオンスキンセットと同じしくみ）
		local p = ProfileLogic.new()
		p.equippedSkins.Ball = LIMITED_ID
		H.withEffectReady(nil, function()
			H.withGranted({ LIMITED_ID }, function()
				eq("limited: Owned (on sale) -> id", CosmeticLogic.resolveSkin(p, "Ball", ShopLogic.passesFromStates({ [LIMITED_ID] = "Owned" }), true), LIMITED_ID)
			end)
		end)
		eq("limited: Owned before sale -> nil", CosmeticLogic.resolveSkin(p, "Ball", ShopLogic.passesFromStates({ [LIMITED_ID] = "Owned" }), true), nil)
		eq("limited: NotOwned -> nil", CosmeticLogic.resolveSkin(p, "Ball", ShopLogic.passesFromStates({ [LIMITED_ID] = "NotOwned" }), true), nil)
		eq("limited: Unknown -> nil", CosmeticLogic.resolveSkin(p, "Ball", ShopLogic.passesFromStates({ [LIMITED_ID] = "Unknown" }), true), nil)
		eq("limited: neon_set does not unlock it", CosmeticLogic.resolveSkin(p, "Ball", { neon_set = true }, true), nil)
		eq("limited: refund keeps saved equip", p.equippedSkins.Ball, LIMITED_ID)
		-- 装備も同じ判定（canEquip の Game Pass の流れ）
		-- 今（Skin を出さない・granted = false）は持っていても装備できない（監査 4852d50【低】）
		eq("limited canEquip Owned before sale -> not_for_sale", select(2, ShopLogic.canEquip(p, LIMITED_ID, true, { [LIMITED_ID] = "Owned" })), "not_for_sale")
		-- 売り始めたら（Skin を出す・granted = true）所持の3状態で決まる
		H.withEffectReady(nil, function()
			H.withGranted({ LIMITED_ID }, function()
				eq("limited canEquip Owned -> ok", select(2, ShopLogic.canEquip(p, LIMITED_ID, true, { [LIMITED_ID] = "Owned" })), "ok")
				eq("limited canEquip Unknown -> checking", select(2, ShopLogic.canEquip(p, LIMITED_ID, true, { [LIMITED_ID] = "Unknown" })), "checking")
				eq("limited canEquip NotOwned -> not_owned", select(2, ShopLogic.canEquip(p, LIMITED_ID, true, { [LIMITED_ID] = "NotOwned" })), "not_owned")
			end)
		end)
		-- ZENII では買えない
		local rich = ProfileLogic.new()
		rich.zenii = 1000000
		H.withEffectReady(nil, function()
			check("limited: not purchasable with ZENII", not (ShopLogic.canPurchase(rich, LIMITED_ID)))
		end)
		-- ZENII の購入（レシート）の表には入らない（Game Pass）
		local inReceipts = false
		for _, pr in MonetizationLogic.productTable({ [LIMITED_ID] = 999, boost_30m = 1 }) do
			if pr.key == LIMITED_ID then
				inReceipts = true
			end
		end
		check("limited never in receipt table", not inReceipts)
	end

	H.section("cosmetic: ほかとの関係（§10.1）")
	do
		-- ネオンと単品限定の id が重ならない。単品に neonnight なし。ZENII のスキンとも重ならない
		local ok = true
		for skinId in GameConfig.Monetization.LimitedSkinPassIds do
			local e = ShopCatalog.get(skinId)
			if table.find(NEON_IDS, skinId) or string.find(skinId, "neonnight", 1, true) or e == nil or e.pass ~= skinId then
				ok = false
			end
		end
		check("limited ids distinct from neon / no neonnight / pass = own id", ok)
		check("limited id is not a ZENII skin id (e.g. skin_crate_treasure)", (ShopCatalog.get("skin_crate_treasure") :: any).pass == nil and GameConfig.Monetization.LimitedSkinPassIds.skin_crate_treasure == nil)
		check("limited ids follow skin_<item>_<name>", (function()
			for skinId in GameConfig.Monetization.LimitedSkinPassIds do
				if not string.match(skinId, "^skin_%a+_%w+$") then
					return false
				end
			end
			return true
		end)())
		-- templateKey が物とスキンの組み合わせごとにちがう
		local seen: { [string]: boolean } = {}
		local unique, n = true, 0
		for _, item in ThrowConfig.ItemOrder do
			local keys = { CosmeticLogic.templateKey(item, nil) }
			for _, e in ShopCatalog.Entries do
				if e.category == "Skin" then
					table.insert(keys, CosmeticLogic.templateKey(item, e.id))
				end
			end
			for _, k in keys do
				n += 1
				if seen[k] then
					unique = false
				end
				seen[k] = true
			end
		end
		check(`templateKey unique ({n})`, unique)
		eq("templateKey no skin", CosmeticLogic.templateKey("Ball", nil), "Ball|")
		eq("templateKey skin", CosmeticLogic.templateKey("Ball", "skin_ball_neon"), "Ball|skin_ball_neon")
		eq("lookFor known", CosmeticLogic.lookFor("skin_ball_neon"), ShopCatalog.SkinLooks.skin_ball_neon)
		eq("lookFor unknown", CosmeticLogic.lookFor("nope"), nil)
		eq("lookFor non-string", CosmeticLogic.lookFor(1), nil)

		-- 保存データは v4 のまま。項目も増えていない
		eq("ProfileLogic.Version 4", ProfileLogic.Version, 4)
		eq(
			"ProfileLogic.new() keys unchanged",
			table.concat(sortedKeys(ProfileLogic.new() :: any), ","),
			"boostExpiresAt,equippedLanding,equippedSkins,equippedTitle,lastFirstWinDay,owned,pendingPassBonus,purchaseIds,recentRewards,roundsPlayed,tutorialDone,version,zenii"
		)

		-- 強さ（ThrowConfig.Items・GameConfig.ItemRules）が変わっていない
		local items = {
			Ball = "Ball,2,0.7,0.5,0.3,40,120,0.5",
			Bouncer = "Ball,1.5,0.3,0.95,0.1,50,130,0.7",
			BeachBall = "Ball,4,0.05,0.7,0.5,35,75,0.8",
			Barrel = "Cylinder,2.5,0.6,0.2,0.4,35,90,1.1",
			Crate = "Block,3,1,0.1,0.8,30,80,1.4",
		}
		for id, want in items do
			local it = ThrowConfig.Items[id]
			eq(`ThrowConfig.Items.{id} unchanged`, `{it.shape},{it.size},{it.density},{it.elasticity},{it.friction},{it.baseSpeed},{it.maxSpeed},{it.cooldown}`, want)
		end
		local rules = {
			Ball = "55,30,1.2,1,nil,0,Sphere",
			Bouncer = "35,25,0.8,2,3,30,Sphere",
			BeachBall = "30,45,1,1,3,30,Sphere",
			Barrel = "60,20,1.4,3,2,20,Block",
			Crate = "90,40,1.8,1,2,20,Block",
		}
		for id, want in rules do
			local r = GameConfig.ItemRules[id]
			eq(`ItemRules.{id} unchanged`, `{r.knockback},{r.upward},{r.ragdollTime},{r.maxVictims},{tostring(r.usesPerPickup)},{r.spawnWeight},{r.castShape}`, want)
		end
	end

	H.section("cosmetic: サーバーのつなぎ方（ソース）")
	do
		local throwSrc = fs.readFile("src/server/ThrowService.luau")
		local initSrc = fs.readFile("src/server/init.server.luau")
		local cosSrc = fs.readFile("src/server/CosmeticService.luau")
		local factorySrc = fs.readFile("src/server/ItemFactory.luau")
		local remotesSrc = fs.readFile("src/server/Remotes.luau")
		check("ThrowService has setProjectileBuilder", string.find(throwSrc, "function ThrowService.setProjectileBuilder", 1, true) ~= nil)
		check("ThrowService builds via projectileBuilder", string.find(throwSrc, "projectileBuilder(player, item,", 1, true) ~= nil)
		check("ThrowService does not require CosmeticService", string.find(throwSrc, "require(script.Parent.CosmeticService)", 1, true) == nil)
		check("ThrowService default builder is ItemFactory.makeProjectile", string.find(throwSrc, "return ItemFactory.makeProjectile(item, cframe)", 1, true) ~= nil)
		local monStart = string.find(initSrc, "MonetizationService.start()", 1, true)
		local cosStart = string.find(initSrc, "CosmeticService.start()", 1, true)
		check("init: CosmeticService.start after MonetizationService.start", monStart ~= nil and cosStart ~= nil and cosStart > monStart)
		check("init: setProjectileBuilder(CosmeticService.buildFor)", string.find(initSrc, "ThrowService.setProjectileBuilder(CosmeticService.buildFor)", 1, true) ~= nil)
		-- 重さ・大きさ・当たりには触らない（CustomPhysicalProperties・Size・CollisionGroup・Massless を書かない）
		check("CosmeticService never writes CustomPhysicalProperties", string.find(cosSrc, "CustomPhysicalProperties%s*=") == nil)
		check("CosmeticService never writes Size / Shape / CollisionGroup", string.find(cosSrc, "%.Size%s*=[^=]") == nil and string.find(cosSrc, "%.Shape%s*=[^=]") == nil and string.find(cosSrc, "CollisionGroup%s*=") == nil)
		check("CosmeticService never writes Reflectance / Massless", string.find(cosSrc, "Reflectance%s*=") == nil and string.find(cosSrc, "Massless%s*=") == nil)
		-- 投げるたびに全 Pass を見ない（裏の確認も始めない）。装備したスキンの Pass だけを peekPassState で読む（監査 ba18b77【中】）
		check("CosmeticService does not call passStates / passStateFor", string.find(cosSrc, "MonetizationService.passStates(", 1, true) == nil and string.find(cosSrc, "MonetizationService.passStateFor(", 1, true) == nil)
		check("CosmeticService reads only the equipped skin's pass via peekPassState", string.find(cosSrc, "CosmeticLogic.passKeyFor(profile, itemId)", 1, true) ~= nil and string.find(cosSrc, "MonetizationService.peekPassState(player, passKey)", 1, true) ~= nil)
		check("CosmeticService still uses resolveSkin + passesFromStates", string.find(cosSrc, "CosmeticLogic.resolveSkin(profile, itemId, ShopLogic.passesFromStates(passes))", 1, true) ~= nil)
		check("CosmeticService reuses templates with Clone", string.find(cosSrc, ":Clone()", 1, true) ~= nil and string.find(cosSrc, "templates[key] = template", 1, true) ~= nil)
		check("CosmeticService sets SkinId attribute", string.find(cosSrc, 'SetAttribute("SkinId"', 1, true) ~= nil)
		check("CosmeticService does not yield (no task.wait / WaitForChild in throws)", string.find(cosSrc, "task.wait", 1, true) == nil and string.find(cosSrc, "Async", 1, true) == nil)
		check("CosmeticService uses no Remotes / MeshPart / effects", string.find(cosSrc, "Remotes", 1, true) == nil and string.find(cosSrc, "MeshPart", 1, true) == nil and string.find(cosSrc, "ParticleEmitter", 1, true) == nil)
		check("no Cosmetic remote added", string.find(remotesSrc, "Cosmetic", 1, true) == nil and string.find(remotesSrc, "Skin", 1, true) == nil)
		-- makeBody は CustomPhysicalProperties を必ず入れる（素材を変えても重さが変わらない理由。§3.1）
		check("ItemFactory.makeBody sets CustomPhysicalProperties", string.find(factorySrc, "part.CustomPhysicalProperties = PhysicalProperties.new(item.density, item.friction, item.elasticity)", 1, true) ~= nil)
		check("ItemFactory exports makeBody / addDefaultDecorations", string.find(factorySrc, "ItemFactory.makeBody = makeBody", 1, true) ~= nil and string.find(factorySrc, "ItemFactory.addDefaultDecorations = addDecorations", 1, true) ~= nil)
		-- 元の見た目は変えない（はねっこの 0.25 はそのまま。§12 #2）
		check("default bouncer Transparency 0.25 unchanged (§12 #2)", string.find(factorySrc, "part.Transparency = 0.25", 1, true) ~= nil)
		check("skin bodies get Transparency 0", string.find(cosSrc, "body.Transparency = 0", 1, true) ~= nil)
	end
end
