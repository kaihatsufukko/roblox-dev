--!strict
-- 自分のキャラのラグドール状態をサーバーに合わせる（見た目と操作のため）。
-- 物理はラグドール中サーバーが持つ（ノックバックを打ち消すチート対策）。ここでは Humanoid の状態だけ合わせ、
-- 起き上がったら GettingUp にして操作を戻す。

local Players = game:GetService("Players")

local player = Players.LocalPlayer

local RagdollController = {}

local function apply()
	local character = player.Character
	local humanoid = character and character:FindFirstChildOfClass("Humanoid")
	if not humanoid then
		return
	end
	if player:GetAttribute("Ragdolled") == true then
		humanoid:ChangeState(Enum.HumanoidStateType.Physics)
	elseif humanoid:GetState() == Enum.HumanoidStateType.Physics then
		humanoid:ChangeState(Enum.HumanoidStateType.GettingUp)
	end
end

function RagdollController.start()
	player:GetAttributeChangedSignal("Ragdolled"):Connect(apply)
	player.CharacterAdded:Connect(function()
		task.defer(apply)
	end)
end

return RagdollController
