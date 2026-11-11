--!strict
-- DataStore の読み書き（docs/game-spec.md §10.3）。判定は DataLogic（純Luau、Lune でテスト）。
--
-- 決まり:
--   - 読み込みは UpdateAsync でセッションロックを取りながら行い、失敗したらリトライ（間隔を伸ばしながら最大 MaxAttempts 回）
--   - それでもほかのサーバーのロックが残っていたら（前のサーバーが落ちた直後など）、DataStatus = "WaitingLock" にして
--     裏で LockWaitInterval 秒ごとに読み込みを続ける。取れたら Loaded、LockWaitMax 秒たっても取れなければ Failed
--   - 読み込みに失敗したプレイヤーは、セッション中ずっと保存しない（空のデータで本物を上書きしないため）。報酬・購入も止める
--   - 書き込みは UpdateAsync。自分のロック＆読み込み後だれも書いていない（saveCount が同じ）ときだけ書く
--     → ロックを失った／ほかのサーバーが書いたら、以後このサーバーでは保存しない（古いデータで上書きしない）
--   - 退出時（ロックを外す）、AutoSaveInterval ごと、ラウンドの報酬付与後に保存
--   - game:BindToClose で全員分を保存し、終わるまで待つ（上限 CloseTimeout 秒）
--   - Studio で DataStore が使えない（API アクセス無効・未公開）ときはメモリだけで動く（保存しない）
--   - Studio で DataStore が使えるときは、本番とは別の DataStore（StoreName .. "_studio"）を使う

local DataStoreService = game:GetService("DataStoreService")
local HttpService = game:GetService("HttpService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local DataLogic = require(Shared:WaitForChild("DataLogic"))
local GameConfig = require(Shared:WaitForChild("GameConfig"))
local ProfileLogic = require(Shared:WaitForChild("ProfileLogic"))

local SessionDataService = require(script.Parent.SessionDataService)

local DataService = {}

local cfg = GameConfig.Data

type Mode = "Detecting" | "DataStore" | "Memory"

type PlayerState = {
	userId: number,
	profile: ProfileLogic.Profile?,
	status: DataLogic.Status,
	saveCount: number, -- 最後に読み書きしたときの saveCount
	saving: boolean,
}

local mode: Mode = "Detecting"
local store: DataStore? = nil
local closing = false
-- サーバーごとのロックの持ち主 ID（Studio では JobId が空なので作る）
local jobId = if game.JobId ~= "" then game.JobId else "studio-" .. HttpService:GenerateGUID(false)

local states: { [Player]: PlayerState } = {}
-- 退出後、保存が終わるまでの状態（同じ人がすぐ戻ってきたとき、保存が終わるまで読み込みを待つため）
local leaving: { [number]: PlayerState } = {}

local function keyOf(userId: number): string
	return cfg.KeyPrefix .. tostring(userId)
end

local function setStatus(player: Player, state: PlayerState, status: DataLogic.Status)
	state.status = status
	SessionDataService.setStatus(player, status)
end

local function detectMode()
	if game.PlaceId == 0 or game.GameId == 0 then
		mode = "Memory" -- 未公開のプレイス（DataStore は使えない）
	else
		local ok, ds = pcall(function()
			-- Studio では StoreName .. "_studio"（開発者本人の本番データを書き換えない）
			return DataStoreService:GetDataStore(DataLogic.storeName(cfg.StoreName, RunService:IsStudio()))
		end)
		if not ok then
			mode = "Memory"
		elseif RunService:IsStudio() then
			-- Studio で API アクセスが無効だと、ここでエラーになる
			local probeOk = pcall(function()
				(ds :: DataStore):GetAsync("__studio_probe")
			end)
			if probeOk then
				store = ds
				mode = "DataStore"
			else
				mode = "Memory"
			end
		else
			store = ds
			mode = "DataStore"
		end
	end
	if mode == "Memory" then
		warn("[DataService] DataStore が使えないため、メモリだけで動きます（保存しません）")
	end
end

local function waitForMode()
	while mode == "Detecting" do
		task.wait()
	end
end

-- 同じ人の前回の保存（退出時）が終わるまで待つ
local function waitForPreviousSave(userId: number)
	local deadline = os.clock() + cfg.CloseTimeout
	while leaving[userId] and os.clock() < deadline do
		task.wait(0.1)
	end
end

-- UpdateAsync を1回呼ぶ。transform は DataLogic の判定（純関数）を返す
local function updateOnce(userId: number, transform: (any) -> any?): (boolean, string?)
	local ds = store :: DataStore
	local ok, err = pcall(function()
		ds:UpdateAsync(keyOf(userId), function(current)
			return transform(current)
		end)
	end)
	return ok, if ok then nil else tostring(err)
end

-- 保存（release = true ならロックを外す）。成功したら true
local function saveState(player: Player, state: PlayerState, release: boolean): boolean
	while state.saving do
		task.wait()
	end
	if mode ~= "DataStore" or not DataLogic.canSave(state.status) or state.profile == nil then
		return false
	end
	state.saving = true
	local profile = state.profile :: ProfileLogic.Profile
	local saved = false
	local attempt = 0
	while true do
		attempt += 1
		local result: DataLogic.SaveResult? = nil
		local ok, err = updateOnce(state.userId, function(current)
			local r = DataLogic.decideSave(current, jobId, state.saveCount, profile, os.time(), release)
			result = r
			return if r.ok then r.record else nil -- nil = 書かない
		end)
		local r = result :: DataLogic.SaveResult?
		if ok and r and r.ok and r.record then
			state.saveCount = r.record.saveCount
			saved = true
			break
		end
		local reason = if not ok then "error" else (if r then r.reason else "error")
		warn(`[DataService] 保存に失敗 {state.userId}（{attempt}回目）: {reason} {err or ""}`)
		if ok and r and not r.ok then
			-- ロックを失った／ほかのサーバーが書いた: 以後このサーバーでは保存しない
			setStatus(player, state, "Lost")
			break
		end
		if not DataLogic.shouldRetry(reason, attempt) then
			break
		end
		task.wait(DataLogic.retryDelay(attempt))
	end
	if saved and release then
		setStatus(player, state, "Released")
	end
	state.saving = false
	return saved
end

local function load(player: Player)
	local userId = player.UserId
	SessionDataService.beginLoading(player)
	local state: PlayerState = { userId = userId, profile = nil, status = "Loading", saveCount = 0, saving = false }
	states[player] = state

	waitForMode()
	if player.Parent ~= Players then
		return
	end
	if mode == "Memory" then
		state.profile = ProfileLogic.new()
		state.status = "MemoryOnly"
		SessionDataService.attach(player, state.profile, "MemoryOnly")
		return
	end

	waitForPreviousSave(userId)
	local attempt = 0
	local sawLocked = false
	local waitStartedAt: number? = nil -- ロック待ち（WaitingLock）に入った時刻
	while player.Parent == Players and not closing do
		attempt += 1
		local result: DataLogic.LoadResult? = nil
		local ok, err = updateOnce(userId, function(current)
			local r = DataLogic.decideLoad(current, jobId, os.time())
			result = r
			return if r.ok then r.record else nil
		end)
		local r = result :: DataLogic.LoadResult?
		if ok and r and r.ok and r.record then
			state.profile = DataLogic.copyProfile(r.record.profile)
			state.saveCount = r.record.saveCount
			state.status = "Loaded"
			if player.Parent ~= Players then
				-- 読み込み中に退出していた: 取ったロックをすぐ外す（PlayerRemoving はもう終わっている）
				leaving[userId] = state
				saveState(player, state, true)
				if leaving[userId] == state then
					leaving[userId] = nil
				end
				return
			end
			SessionDataService.attach(player, state.profile, "Loaded")
			return
		end
		local reason = if not ok then "error" else (if r then r.reason else "error")
		if reason == "locked" then
			sawLocked = true
		end
		if waitStartedAt == nil then
			warn(`[DataService] 読み込みに失敗 {userId}（{attempt}回目）: {reason} {err or ""}`)
			if DataLogic.shouldRetry(reason, attempt) then
				task.wait(DataLogic.retryDelay(attempt))
				continue
			end
			if not DataLogic.shouldWaitForLock(reason, sawLocked) then
				break
			end
			-- 前のサーバーのロックが残っている（落ちた直後など）: 裏で読み込みを続ける（監査 2-6）
			waitStartedAt = os.clock()
			setStatus(player, state, "WaitingLock")
		elseif not DataLogic.shouldWaitForLock(reason, sawLocked) then
			warn(`[DataService] ロック待ち中の読み込みに失敗 {userId}: {reason} {err or ""}`)
			break -- 壊れたデータなど、待っても直らない
		end
		local delay = DataLogic.lockWaitDelay(os.clock() - (waitStartedAt :: number), if r then r.lockRemaining else nil)
		if delay == nil then
			warn(`[DataService] ほかのサーバーのロックが外れないため読み込みをあきらめます {userId}`)
			break
		end
		task.wait(delay)
	end
	-- 失敗: このセッションでは保存しない・報酬も購入も止める
	state.status = "Failed"
	if player.Parent == Players then
		SessionDataService.attach(player, nil, "Failed")
	end
end

local function onPlayerRemoving(player: Player)
	local state = states[player]
	if not state then
		return
	end
	leaving[state.userId] = state
	saveState(player, state, true)
	if leaving[state.userId] == state then
		leaving[state.userId] = nil
	end
	states[player] = nil
	SessionDataService.detach(player)
end

local function onClose()
	closing = true
	if mode ~= "DataStore" then
		return
	end
	local pending = 0
	for player, state in states do
		if DataLogic.canSave(state.status) then
			pending += 1
			task.spawn(function()
				saveState(player, state, true)
				pending -= 1
			end)
		end
	end
	-- 全員分（PlayerRemoving 側で保存中のものも含む）が終わるまで待つ
	local deadline = os.clock() + cfg.CloseTimeout
	while os.clock() < deadline do
		local busy = pending > 0
		for _, state in states do
			if state.saving then
				busy = true
			end
		end
		if not busy and next(leaving) == nil then
			break
		end
		task.wait(0.1)
	end
end

-- 今すぐ保存（ラウンドの報酬付与後・ProcessReceipt 用）。保存できなかったら false
function DataService.saveNow(player: Player): boolean
	local state = states[player]
	if not state or player.Parent ~= Players then
		return false
	end
	return saveState(player, state, false)
end

-- DataStore に保存される状態か（購入処理は true のときだけ PurchaseGranted を返せる）
function DataService.canSave(player: Player): boolean
	local state = states[player]
	return mode == "DataStore" and state ~= nil and DataLogic.canSave(state.status)
end

function DataService.isMemoryOnly(): boolean
	return mode == "Memory"
end

function DataService.start()
	task.spawn(detectMode)

	for _, p in Players:GetPlayers() do
		task.spawn(load, p)
	end
	Players.PlayerAdded:Connect(load)
	Players.PlayerRemoving:Connect(onPlayerRemoving)
	game:BindToClose(onClose)

	-- 定期オートセーブ
	task.spawn(function()
		while not closing do
			task.wait(cfg.AutoSaveInterval)
			if closing or mode ~= "DataStore" then
				continue
			end
			for player, state in states do
				if DataLogic.canSave(state.status) and player.Parent == Players then
					task.spawn(saveState, player, state, false)
				end
			end
		end
	end)
end

return DataService
