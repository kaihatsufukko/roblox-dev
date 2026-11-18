-- UiAssets の番号が「画像（Image、種類1）」かを Roblox の公開APIで確かめる。
-- デカール（種類13）などが混ざっていたら失敗にする。使い方: lune run tools/check_asset_types
local fs = require("@lune/fs")
local net = require("@lune/net")
local process = require("@lune/process")
local task = require("@lune/task")
local serde = require("@lune/serde")

local src = fs.readFile("src/shared/UiAssets.luau")
local bad, checked = 0, 0
for key, id in string.gmatch(src, '([%w_]+)%s*=%s*"rbxassetid://(%d+)"') do
	if id ~= "0" then
		checked += 1
		local res
		for _ = 1, 3 do
			local ok, r = pcall(net.request, "https://economy.roblox.com/v2/assets/" .. id .. "/details")
			if ok and r.ok then
				res = r
				break
			end
			task.wait(2)
		end
		if not res then
			print(("?? %s (%s): 種類を確かめられませんでした"):format(key, id))
			bad += 1
		else
			local t = serde.decode("json", res.body).AssetTypeId
			if t ~= 1 then
				print(("NG %s (%s): 種類%s（画像は1。13はデカール）"):format(key, id, tostring(t)))
				bad += 1
			end
		end
	end
end
print(("%d個中 %d個が画像ではない/確認できない"):format(checked, bad))
process.exit(if bad == 0 then 0 else 1)
