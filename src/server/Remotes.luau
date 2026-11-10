--!strict
-- RemoteEvent を ReplicatedStorage.Shared の下に実行時に作る（名前ごとに1回だけ）。
-- 前回の実行で残った同名の Remote は作り直す。

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")

local Remotes = {}

local cache: { [string]: RemoteEvent } = {}

function Remotes.event(name: string): RemoteEvent
	local existing = cache[name]
	if existing then
		return existing
	end
	local old = Shared:FindFirstChild(name)
	if old then
		old:Destroy()
	end
	local remote = Instance.new("RemoteEvent")
	remote.Name = name
	remote.Parent = Shared
	cache[name] = remote
	return remote
end

return Remotes
