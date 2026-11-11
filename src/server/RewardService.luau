--!strict
-- 結果発表時の順位付け・報酬計算・付与（docs/game-spec.md §3.5, §9）。
-- 計算は RankLogic / RewardLogic、付与は SessionDataService、保存は DataService。
-- 退出したプレイヤーはランキングから消え、報酬なし。
-- データの読み込み中・読み込み失敗のプレイヤーには付与しない（reward.unavailable = true）。
-- ZENII 倍率（2倍パス・ブースト）は支給額だけ。順位（RankLogic）と点数には一切かけない。

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local GameConfig = require(Shared:WaitForChild("GameConfig"))
local ProfileLogic = require(Shared:WaitForChild("ProfileLogic"))
local RankLogic = require(Shared:WaitForChild("RankLogic"))
local RewardLogic = require(Shared:WaitForChild("RewardLogic"))
local ShopLogic = require(Shared:WaitForChild("ShopLogic"))

local Remotes = require(script.Parent.Remotes)
local DataService = require(script.Parent.DataService)
local ScoreService = require(script.Parent.ScoreService)
local SessionDataService = require(script.Parent.SessionDataService)

local RewardService = {}

local resultsRemote: RemoteEvent

export type RoundSummary = {
	voided: boolean,
	startPlayers: number,
	endedAt: number,
	participants: { [Player]: ScoreService.Participant },
}

-- プライベートサーバー（VIP サーバー）か。予約サーバー（PrivateServerOwnerId = 0）は対象外。
local function isPrivateServer(): boolean
	return game.PrivateServerId ~= "" and game.PrivateServerOwnerId ~= 0
end

-- passUnknown: 2倍パスをまだ確認できていない（所持なしとして計算した）
export type MultiplierFlags = { hasDoublePass: boolean, boostActive: boolean, passUnknown: boolean? }

-- ZENII 倍率の判定。init.server.luau で MonetizationService.multiplierFlags に差し替える。
-- grant は Heartbeat の tick の中で呼ばれるので、provider は待ってはいけない（キャッシュだけを見る。監査 2-2）
local multiplierProvider: (Player) -> MultiplierFlags = function()
	return { hasDoublePass = false, boostActive = false }
end

local function multiplierFlags(player: Player): MultiplierFlags
	local ok, flags = pcall(multiplierProvider, player)
	if ok and type(flags) == "table" then
		return flags
	end
	return { hasDoublePass = false, boostActive = false, passUnknown = true }
end

-- MonetizationService から差し替える
function RewardService.setMultiplierProvider(provider: (Player) -> MultiplierFlags)
	multiplierProvider = provider
end

-- Game Pass の所持（キー -> Owned なら true。待たない）。称号の表示（ShopLogic.equippedState）に渡す。
-- init.server.luau で ShopService.passesOf に差し替える。差し替える前は何も持っていない扱い（{}）
local passesProvider: (Player) -> ShopLogic.Passes = function()
	return {}
end
function RewardService.setPassesProvider(provider: (Player) -> ShopLogic.Passes)
	passesProvider = provider
end

local function passesOf(player: Player): ShopLogic.Passes
	local ok, passes = pcall(passesProvider, player)
	return if ok and type(passes) == "table" then passes else {}
end

-- 2倍パスが「わからない」まま渡したとき、その差額（RewardLogic.doublePassShortfall）を渡して呼ぶ。
-- init.server.luau で MonetizationService.recordUnknownPassReward に差し替える（待ってはいけない。保存はこの後 grant が行う）
local onPassUnknownReward: ((Player, number) -> ())? = nil
function RewardService.setOnPassUnknownReward(handler: (Player, number) -> ())
	onPassUnknownReward = handler
end

-- 付与した人ごとに呼ぶ（ShopService が ProfileUpdated(reason = "reward") を送る。「あと約Nラウンド」の平均の更新）
local onGranted: ((Player) -> ())? = nil
function RewardService.setOnGranted(handler: (Player) -> ())
	onGranted = handler
end

function RewardService.start()
	resultsRemote = Remotes.event("RoundResults")
end

-- 順位・報酬を計算して付与し、全員に RoundResults を送る
function RewardService.grant(summary: RoundSummary)
	local byKey: { [string]: ScoreService.Participant } = {}
	local inputs: { RankLogic.RankInput } = {}
	for player, p in summary.participants do
		if player.Parent == Players then
			local key = tostring(player.UserId)
			byKey[key] = p
			table.insert(inputs, {
				key = key,
				score = p.stats.score,
				ringOuts = p.stats.ringOuts,
				hits = p.stats.hits,
			})
		end
	end
	local ranked = RankLogic.rank(inputs)

	-- 順位表とハイライト
	local entries = {}
	local longest: { name: string, distance: number }? = nil
	local maxCombo: { name: string, count: number }? = nil
	for _, e in ranked do
		local p = byKey[e.key]
		local name = p.player.DisplayName
		-- 称号（ui-spec.md §3.1 entries[i].title）。データが使えない人は出さない
		local titleProfile = SessionDataService.get(p.player)
		table.insert(entries, {
			userId = p.player.UserId,
			name = name,
			rank = e.rank,
			score = e.score,
			ringOuts = e.ringOuts,
			hits = e.hits,
			title = if titleProfile then ShopLogic.equippedState(titleProfile, passesOf(p.player)).title else nil,
		})
		if p.stats.longestDistance > 0 and (longest == nil or p.stats.longestDistance > longest.distance) then
			longest = { name = name, distance = math.floor(p.stats.longestDistance + 0.5) }
		end
		if p.stats.combo.maxCount >= 2 and (maxCombo == nil or p.stats.combo.maxCount > maxCombo.count) then
			maxCombo = { name = name, count = p.stats.combo.maxCount }
		end
	end

	local day = RewardLogic.dayKey(os.time())
	local rewards: { [Player]: { [string]: any } } = {}
	for _, e in ranked do
		local p = byKey[e.key]
		local profile = SessionDataService.get(p.player)
		if not profile then
			-- 読み込み中・失敗中: 付与しない（あとで本物のデータを上書きしないため）
			rewards[p.player] = {
				unavailable = true,
				dataStatus = SessionDataService.status(p.player),
				myRank = e.rank,
			}
			continue
		end
		local flags = multiplierFlags(p.player)
		local breakdown = RewardLogic.compute({
			participatedSeconds = summary.endedAt - p.joinedAt,
			roundSeconds = GameConfig.Round.RoundTime,
			wasIdle = p.wasIdle,
			voided = summary.voided,
			rank = e.rank,
			startPlayers = summary.startPlayers,
			score = e.score,
			validHits = p.stats.hits,
			gimmickScores = p.stats.gimmickScores,
			firstWinAvailable = ProfileLogic.isFirstWinAvailable(profile, day),
			-- ZENII 倍率は支給額だけにかかる（順位・点数は上で決定済み）
			hasDoublePass = flags.hasDoublePass,
			boostActive = flags.boostActive,
			privateServer = isPrivateServer(),
		})
		local balance = SessionDataService.applyReward(p.player, breakdown, day)
		if balance == nil then
			-- 付与できなかった（退出・データ状態の変化）: もらえたような表示を送らない
			rewards[p.player] = {
				unavailable = true,
				dataStatus = SessionDataService.status(p.player),
				myRank = e.rank,
			}
			continue
		end
		if flags.passUnknown == true and onPassUnknownReward then
			-- 等倍（またはブースト）で渡した: 2倍パスだった場合の差額を貯める（確認できたら足す・捨てる）。
			-- 下の保存で報酬と一緒に書かれる
			local handler = onPassUnknownReward
			local shortfall = RewardLogic.doublePassShortfall(breakdown)
			local okHook, err = pcall(handler, p.player, shortfall)
			if not okHook then
				warn(`[RewardService] 2倍パスの差額の記録に失敗 {p.player.UserId}: {err}`)
			end
			-- 所持がもう確定していればその場で精算されることがあるので、残高を取り直す
			local after = SessionDataService.get(p.player)
			if after then
				balance = after.zenii
			end
		end
		DataService.markDirty(p.player) -- §3 Results: 付与と保存（FlushInterval 秒以内にまとめて保存）
		if onGranted then
			task.spawn(onGranted, p.player)
		end
		rewards[p.player] = {
			participation = breakdown.participation,
			rank = breakdown.rank,
			score = breakdown.score,
			firstWin = breakdown.firstWin,
			base = breakdown.base,
			multiplier = breakdown.multiplier,
			privateServer = breakdown.privateFactor < 1,
			total = breakdown.total,
			balance = balance,
			passUnknown = flags.passUnknown == true, -- 2倍パスを確認できず等倍で計算した
			activityMet = RewardLogic.meetsActivity(p.stats.hits, p.stats.gimmickScores), -- ui-spec.md §3.1
			myRank = e.rank,
		}
	end

	local privateServer = isPrivateServer()
	for _, player in Players:GetPlayers() do
		local mine = summary.participants[player]
		resultsRemote:FireClient(player, {
			voided = summary.voided,
			privateServer = privateServer, -- 参加していない人にも出す（ui-spec.md §3.1）
			entries = entries,
			longest = longest,
			maxCombo = maxCombo,
			reward = rewards[player], -- 参加していない人は nil
			myScore = if mine and player.Parent == Players then table.clone(mine.scoreKinds) else nil, -- 本人のスコア内訳
		})
	end
end

return RewardService
