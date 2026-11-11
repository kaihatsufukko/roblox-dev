--!strict
-- ショップの所持・装備（ProfileUpdated / ShopGetState。docs/ui-spec.md §5.2）をクライアントで1か所に持つ。
-- ShopController と ResultController（「もうすぐ買える」）が読む。表示用だけで、最終判断はサーバー。
-- ZENII・ブースト期限・2倍パス・データの状態は Player 属性から読む（値の出どころを1つにするため）。

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local ShopLogic = require(Shared:WaitForChild("ShopLogic"))

local player = Players.LocalPlayer

local ShopState = {}

ShopState.view = nil :: ShopLogic.ProfileView?

local listeners: { (ShopLogic.ProfileView?) -> () } = {}

local function isView(v: any): boolean
	return type(v) == "table"
		and type(v.owned) == "table"
		and type(v.equipped) == "table"
		and type(v.equipped.skins) == "table"
		and type(v.rewardAverage) == "number"
end

local function set(v: any)
	if not isView(v) then
		return
	end
	ShopState.view = v
	for _, fn in listeners do
		task.spawn(fn, v)
	end
end

-- 所持・装備が変わったら呼ぶ
function ShopState.onChanged(fn: (ShopLogic.ProfileView?) -> ())
	table.insert(listeners, fn)
end

function ShopState.dataStatus(): string?
	return player:GetAttribute("DataStatus") :: string?
end

function ShopState.dataUsable(): boolean
	return ShopLogic.isDataUsable(ShopState.dataStatus())
end

function ShopState.zenii(): number?
	return player:GetAttribute("Zenii") :: number?
end

function ShopState.rewardAverage(): number
	local v = ShopState.view
	return if v then v.rewardAverage else 25
end

function ShopState.owned(): { string }
	local v = ShopState.view
	return if v then v.owned else {}
end

-- 最新をサーバーに聞く（ProfileUpdated の取りこぼし対策）
function ShopState.refresh()
	task.spawn(function()
		local remote = Shared:WaitForChild("ShopGetState") :: RemoteFunction
		local ok, result = pcall(function()
			return remote:InvokeServer()
		end)
		if ok then
			set(result)
		end
	end)
end

function ShopState.start()
	local updated = Shared:WaitForChild("ProfileUpdated") :: RemoteEvent
	updated.OnClientEvent:Connect(set)
	player:GetAttributeChangedSignal("DataStatus"):Connect(function()
		if ShopState.dataUsable() then
			ShopState.refresh()
		end
	end)
	if ShopState.dataUsable() then
		ShopState.refresh()
	end
end

return ShopState
