--!strict
-- 【Studio 専用】ZENII の下限（DataLogic.applyStudioZeniiFloor）。本番では絶対に効かないことを確かめる

local fs = require("@lune/fs")
local DataLogic = require("../src/shared/DataLogic")
local GameConfig = require("../src/shared/GameConfig")
local H = require("./harness")
local ProfileLogic = require("../src/shared/ProfileLogic")

return function()
	local check, eq = H.check, H.eq
	local FLOOR = DataLogic.StudioZeniiFloor
	local LIVE = GameConfig.Data.StoreName
	local STUDIO = DataLogic.storeName(LIVE, true)

	local function withZenii(z: number): ProfileLogic.Profile
		local p = ProfileLogic.new()
		p.zenii = z
		return p
	end

	H.section("Studio ZENII 下限: 前提")
	eq("floor is 5000", FLOOR, 5000)
	eq("live store name", LIVE, "PlayerData_v1")
	eq("studio store name", STUDIO, "PlayerData_v1_studio")

	H.section("Studio ZENII 下限: Studio + Studio 用ストアでだけ効く")
	do
		local p = withZenii(0)
		check("0 -> raised", DataLogic.applyStudioZeniiFloor(p, true, STUDIO))
		eq("0 -> 5000", p.zenii, FLOOR)
		local q = withZenii(FLOOR - 1)
		check("4999 -> raised", DataLogic.applyStudioZeniiFloor(q, true, STUDIO))
		eq("4999 -> 5000", q.zenii, FLOOR)
		local r = withZenii(FLOOR)
		check("5000 unchanged", not DataLogic.applyStudioZeniiFloor(r, true, STUDIO) and r.zenii == FLOOR)
		local s = withZenii(12345)
		check("more than floor never lowered", not DataLogic.applyStudioZeniiFloor(s, true, STUDIO) and s.zenii == 12345)
	end

	H.section("Studio ZENII 下限: 本番では絶対に効かない")
	do
		for _, z in { 0, 1, FLOOR - 1 } do
			local p = withZenii(z)
			check(`live (isStudio=false, live store) zenii={z} unchanged`, not DataLogic.applyStudioZeniiFloor(p, false, LIVE) and p.zenii == z)
			local q = withZenii(z)
			check(`isStudio=false even with studio store zenii={z} unchanged`, not DataLogic.applyStudioZeniiFloor(q, false, STUDIO) and q.zenii == z)
			local r = withZenii(z)
			check(`isStudio=true but live store zenii={z} unchanged (本番ストアに書かない)`, not DataLogic.applyStudioZeniiFloor(r, true, LIVE) and r.zenii == z)
		end
		-- truthy でも boolean の true 以外は効かない
		for _, v in { "true", 1, {} :: any } do
			local p = withZenii(0)
			check(`isStudio={typeof(v)} truthy non-boolean ignored`, not DataLogic.applyStudioZeniiFloor(p, v :: any, STUDIO) and p.zenii == 0)
		end
		for _, name in { "", "PlayerData_v2_studio", "playerdata_v1_studio", LIVE .. "_studio_x" } do
			local p = withZenii(0)
			check(`other store "{name}" unchanged`, not DataLogic.applyStudioZeniiFloor(p, true, name) and p.zenii == 0)
		end
		local nanProfile = withZenii(0 / 0)
		check("NaN zenii left alone", not DataLogic.applyStudioZeniiFloor(nanProfile, true, STUDIO))
	end

	H.section("Studio ZENII 下限: DataService の呼び方")
	do
		-- 呼び出し側が RunService:IsStudio() と、それから作った DataStore 名だけを渡していること
		local src = fs.readFile("src/server/DataService.luau")
		check(
			"store name derived from IsStudio()",
			string.find(src, "local activeStoreName = DataLogic.storeName(cfg.StoreName, RunService:IsStudio())", 1, true) ~= nil
		)
		check(
			"floor applied with IsStudio() and activeStoreName",
			string.find(src, "DataLogic.applyStudioZeniiFloor(profile, RunService:IsStudio(), activeStoreName)", 1, true) ~= nil
		)
		check("DataStore opened with activeStoreName", string.find(src, "GetDataStore(activeStoreName)", 1, true) ~= nil)
		local _, calls = string.gsub(src, "GetDataStore%(", "")
		eq("only one GetDataStore call", calls, 1)
		local _, direct = string.gsub(src, "DataLogic%.applyStudioZeniiFloor%(", "")
		eq("pure function called in one place only", direct, 1)
	end
end
