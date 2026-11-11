--!strict
-- RemoteEvent / RemoteFunction を ReplicatedStorage.Shared の下に実行時に作る（名前ごとに1回だけ）。
-- 前回の実行で残った同名の Remote は作り直す。

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")

local Remotes = {}

local cache: { [string]: Instance } = {}

local function make(name: string, className: string): Instance
	local existing = cache[name]
	if existing then
		assert(existing.ClassName == className, `Remote {name} は {existing.ClassName} として作成済み`)
		return existing
	end
	local old = Shared:FindFirstChild(name)
	if old then
		old:Destroy()
	end
	local remote = Instance.new(className)
	remote.Name = name
	remote.Parent = Shared
	cache[name] = remote
	return remote
end

function Remotes.event(name: string): RemoteEvent
	return make(name, "RemoteEvent") :: RemoteEvent
end

-- RemoteFunction（クライアント -> サーバーの InvokeServer だけに使う。InvokeClient は使わない）
function Remotes.func(name: string): RemoteFunction
	return make(name, "RemoteFunction") :: RemoteFunction
end

return Remotes
