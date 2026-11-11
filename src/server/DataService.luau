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
--   - データが変わったら markDirty で印を付けるだけ。FlushInterval 秒に1回、印の付いた人をまとめて順番待ちに入れ、
--     SaveWorkers 人分ずつ保存する（SaveQueueLogic）。同じ物の再装備など変わっていなければ印も付けない
--   - 退出時（ロックを外す）の保存は順番待ちの先頭に入れる。AutoSaveInterval ごとに全員を順番待ちに入れる（ロックの更新）
--   - saveNow はすぐ保存（Robux の購入 ProcessReceipt 用）
--   - game:BindToClose: 順番待ちのまだ始まっていない保存を取り出し（SaveQueueLogic.takeAll）、退出待ちの人も含めて
--     全員を同時にロックを外して保存し（印の付いたデータも含む）、終わるまで待つ（上限 CloseTimeout 秒）
--   - Studio で DataStore が使えない（API アクセス無効・未公開）ときはメモリだけで動く（保存しない）
--   - Studio で DataStore が使えるときは、本番とは別の DataStore（StoreName .. "_studio"）を使う
--   - Studio だけ、読み込んだ ZENII が DataLogic.StudioZeniiFloor 未満なら引き上げる（applyStudioZeniiFloor。本番では効かない）

local DataStoreService = game:GetService("DataStoreService")
local HttpService = game:GetService("HttpService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local DataLogic = require(Shared:WaitForChild("DataLogic"))
local GameConfig = require(Shared:WaitForChild("GameConfig"))
local ProfileLogic = require(Shared:WaitForChild("ProfileLogic"))
local SaveQueueLogic = require(Shared:WaitForChild("SaveQueueLogic"))

local SessionDataService = require(script.Parent.SessionDataService)

local DataService = {}

local cfg = GameConfig.Data

type Mode = "Detecting" | "DataStore" | "Memory"

type PlayerState = {
	player: Player,
	userId: number,
	profile: ProfileLogic.Profile?,
	status: DataLogic.Status,
	saveCount: number, -- 最後に読み書きしたときの saveCount
	saving: boolean,
	releasing: boolean, -- ロックを外す保存を順番待ちに入れて、まだ終わっていない
}

local mode: Mode = "Detecting"
local store: DataStore? = nil
local closing = false
-- サーバーごとのロックの持ち主 ID（Studio では JobId が空なので作る）
local jobId = if game.JobId ~= "" then game.JobId else "studio-" .. HttpService:GenerateGUID(false)

local states: { [Player]: PlayerState } = {}
-- 退出後、保存が終わるまでの状態（同じ人がすぐ戻ってきたとき、保存が終わるまで読み込みを待つため）
local leaving: { [number]: PlayerState } = {}
-- まとめ保存の印と順番待ち（キーは PlayerState）
local scheduler = SaveQueueLogic.new(cfg.FlushInterval)

local function keyOf(userId: number): string
	return cfg.KeyPrefix .. tostring(userId)
end

local function setStatus(player: Player, state: PlayerState, status: DataLogic.Status)
	state.status = status
	SessionDataService.setStatus(player, status)
end

-- 使う DataStore の名前。Studio では StoreName .. "_studio"（開発者本人の本番データを書き換えない）
local activeStoreName = DataLogic.storeName(cfg.StoreName, RunService:IsStudio())

-- 【Studio 専用】ZENII を StudioZeniiFloor まで足す。本番（IsStudio() が false）では何もしない。
-- activeStoreName が Studio 用（PlayerData_v1_studio）のときだけ効くので、本番の DataStore には書かれない
local function applyStudioZeniiFloor(profile: ProfileLogic.Profile)
	if DataLogic.applyStudioZeniiFloor(profile, RunService:IsStudio(), activeStoreName) then
		print(`[DataService] Studio: ZENII を {DataLogic.StudioZeniiFloor} にしました（{activeStoreName}）`)
	end
end

local function detectMode()
	if game.PlaceId == 0 or game.GameId == 0 then
		mode = "Memory" -- 未公開のプレイス（DataStore は使えない）
	else
		local ok, ds = pcall(function()
			return DataStoreService:GetDataStore(activeStoreName)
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

-- 保存（release = true ならロックを外す）。成功したら true。
-- deadline（os.clock の時刻）があれば、それを過ぎる待ちはせずにやり直しをやめる（サーバー終了時）
local function saveState(player: Player, state: PlayerState, release: boolean, deadline: number?): boolean
	while state.saving do
		task.wait()
	end
	if mode ~= "DataStore" or not DataLogic.canSave(state.status) or state.profile == nil then
		return false
	end
	state.saving = true
	-- 書く直前に印を消す（書いている間に変わったら、また印が付いて次のまとめで書く）
	SaveQueueLogic.clearDirty(scheduler, state)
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
		local delay = DataLogic.retryDelay(attempt)
		if deadline and os.clock() + delay > deadline then
			break
		end
		task.wait(delay)
	end
	if saved and release then
		setStatus(player, state, "Released")
	elseif not saved and DataLogic.canSave(state.status) then
		SaveQueueLogic.markDirty(scheduler, state) -- 書けなかった: 次のまとめでもう一度
	end
	state.saving = false
	return saved
end

-- ロックを外す保存を順番待ちの先頭に入れて（まとめ保存より先に行う）、終わるまで待つ
local function releaseAndWait(state: PlayerState)
	if mode ~= "DataStore" or not DataLogic.canSave(state.status) then
		return
	end
	state.releasing = true
	SaveQueueLogic.pushRelease(scheduler, state)
	while state.releasing do
		task.wait(0.1)
	end
end

-- 順番待ちの保存を1つ行う
local function runJob(job: SaveQueueLogic.Job)
	local state = job.key :: PlayerState
	if job.kind == "release" then
		saveState(state.player, state, true)
		state.releasing = false
	elseif not closing and not state.releasing and states[state.player] == state then
		-- サーバー終了中のまとめ保存は捨てる（onClose がロックを外す保存で最新のデータを書く）
		saveState(state.player, state, false)
	end
end

local function saveWorker()
	while true do
		local job = SaveQueueLogic.pop(scheduler)
		if job then
			local ok, err = pcall(runJob, job)
			if not ok then
				warn(`[DataService] 保存の処理でエラー: {err}`)
				local state = job.key :: PlayerState
				state.saving = false
				state.releasing = false
			end
		else
			task.wait(0.1)
		end
	end
end

local function load(player: Player)
	local userId = player.UserId
	SessionDataService.beginLoading(player)
	local state: PlayerState = {
		player = player,
		userId = userId,
		profile = nil,
		status = "Loading",
		saveCount = 0,
		saving = false,
		releasing = false,
	}
	states[player] = state

	waitForMode()
	if player.Parent ~= Players then
		return
	end
	if mode == "Memory" then
		state.profile = ProfileLogic.new()
		applyStudioZeniiFloor(state.profile :: ProfileLogic.Profile)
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
			applyStudioZeniiFloor(state.profile :: ProfileLogic.Profile)
			state.saveCount = r.record.saveCount
			state.status = "Loaded"
			if player.Parent ~= Players then
				-- 読み込み中に退出していた: 取ったロックをすぐ外す（PlayerRemoving はもう終わっている）
				leaving[userId] = state
				releaseAndWait(state)
				SaveQueueLogic.forget(scheduler, state)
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
	releaseAndWait(state)
	SaveQueueLogic.forget(scheduler, state)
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
	local deadline = os.clock() + cfg.CloseTimeout
	-- 順番待ちのまだ始まっていない保存（退出時の release も含む）を取り出す。ワーカー（SaveWorkers 人ずつ）に
	-- 任せると、人数が多いとき CloseTimeout に間に合わない（監査 中3）。ここで全員を同時に保存する
	local taken = SaveQueueLogic.takeAll(scheduler)
	local targets: { [PlayerState]: boolean } = {}
	for _, state in states do
		targets[state] = true
	end
	for _, state in leaving do
		targets[state] = true -- 退出して release を待っていた人
	end
	for _, job in taken do
		targets[job.key :: PlayerState] = true
	end
	-- 全員を同時に、ロックを外して保存する（印の付いたデータもここで書かれる）。
	-- ワーカーがもう書いている最中の人は、saveState がそれを待ってから見る（ロックを外せていれば Released なので何もしない。
	-- 失敗していればここでもう一度外す）。保存できない状態（Failed / Lost / Released / メモリだけ）は何もしない
	local pending = 0
	for state in targets do
		pending += 1
		task.spawn(function()
			local ok, err = pcall(saveState, state.player, state, true, deadline)
			if not ok then
				warn(`[DataService] 終了時の保存でエラー {state.userId}: {err}`)
				state.saving = false
			end
			state.releasing = false -- 退出処理（releaseAndWait）の待ちを終える
			pending -= 1
		end)
	end
	-- 全員分が終わるまで待つ（上限 CloseTimeout 秒。Roblox の猶予は 30 秒）
	while pending > 0 and os.clock() < deadline do
		task.wait(0.1)
	end
	if pending > 0 then
		warn(`[DataService] 終了時の保存が {cfg.CloseTimeout} 秒で終わらなかった人数: {pending}`)
	end
end

-- データが変わった印を付ける（FlushInterval 秒ごとのまとめ保存で書く）。変わっていないときは呼ばないこと
function DataService.markDirty(player: Player)
	local state = states[player]
	if state and mode == "DataStore" and DataLogic.canSave(state.status) and not state.releasing then
		SaveQueueLogic.markDirty(scheduler, state)
	end
end

-- 今すぐ保存（Robux の購入 ProcessReceipt 用。結果を待って PurchaseGranted を返すため）。保存できなかったら false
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

	-- 順番待ちの保存を行う（SaveWorkers 人分ずつ。退出時の保存は先頭に入っている）
	for _ = 1, cfg.SaveWorkers do
		task.spawn(saveWorker)
	end

	-- まとめ保存: 印の付いた人を FlushInterval 秒に1回、順番待ちに入れる
	task.spawn(function()
		while not closing do
			task.wait(1)
			if not closing and mode == "DataStore" then
				SaveQueueLogic.tick(scheduler, os.clock())
			end
		end
	end)

	-- 定期オートセーブ（変わっていなくても書いてロックの時刻を更新する）
	task.spawn(function()
		while not closing do
			task.wait(cfg.AutoSaveInterval)
			if closing or mode ~= "DataStore" then
				continue
			end
			for player, state in states do
				if DataLogic.canSave(state.status) and player.Parent == Players then
					SaveQueueLogic.pushFlush(scheduler, state)
				end
			end
		end
	end)
end

return DataService
