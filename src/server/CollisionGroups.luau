--!strict
-- CollisionGroup（docs/game-spec.md §5.1）
-- 投射物（Projectiles）とキャラクター（Characters）は物理的にぶつからない。
-- 命中はサーバーの Spherecast/Blockcast で判定し、ノックバックはスクリプトで一定に与える。

local PhysicsService = game:GetService("PhysicsService")
local Players = game:GetService("Players")

local CollisionGroups = {}

CollisionGroups.Projectiles = "Projectiles"
CollisionGroups.Characters = "Characters"

local function setGroup(inst: Instance)
	if inst:IsA("BasePart") then
		inst.CollisionGroup = CollisionGroups.Characters
	end
end

local function onCharacter(character: Model)
	for _, d in character:GetDescendants() do
		setGroup(d)
	end
	character.DescendantAdded:Connect(setGroup)
end

function CollisionGroups.start()
	for _, name in { CollisionGroups.Projectiles, CollisionGroups.Characters } do
		if not PhysicsService:IsCollisionGroupRegistered(name) then
			PhysicsService:RegisterCollisionGroup(name)
		end
	end
	PhysicsService:CollisionGroupSetCollidable(CollisionGroups.Projectiles, CollisionGroups.Characters, false)

	local function onPlayer(player: Player)
		if player.Character then
			onCharacter(player.Character)
		end
		player.CharacterAdded:Connect(onCharacter)
	end
	for _, p in Players:GetPlayers() do
		onPlayer(p)
	end
	Players.PlayerAdded:Connect(onPlayer)
end

return CollisionGroups
