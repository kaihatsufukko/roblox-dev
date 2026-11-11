--!strict
-- 保存データ（DataStore）の純粋な判定（docs/game-spec.md §10.3）。純Luau（Roblox API不使用）。
-- DataService が UpdateAsync の変換関数の中でここを呼ぶ。変換関数は何度も呼ばれることがあり、
-- 中で待つ（yield する）こともできないので、ここは「入力 -> 新しいレコード or 中止」の純関数だけにする。
--
-- DataStore に置くレコードの形:
--   {
--     profile = ProfileLogic.Profile,
--     session = { jobId = string, lockedAt = number } | nil, -- セッションロック（nil = だれも使っていない）
--     saveCount = number, -- 書き込むたびに +1。読み込み時の値と違えば、ほかのサーバーが書いた（古いデータでの上書きを防ぐ）
--   }

local GameConfig = require("./GameConfig")
local ProfileLogic = require("./ProfileLogic")

export type Session = { jobId: string, lockedAt: number }
export type Record = {
	profile: ProfileLogic.Profile,
	session: Session?,
	saveCount: number,
}

-- プレイヤーごとの保存の状態
--   Loading    : 読み込み中（まだ報酬・購入しない）
--   Loaded     : 読み込み成功。保存する
--   MemoryOnly : Studio など DataStore が使えない。メモリだけで遊べるが保存しない
--   WaitingLock: ほかのサーバーのロックが外れるのを裏で待ちながら読み込みを続けている（報酬・購入は止める）。
--                取れたら Loaded、LockWaitMax 秒たっても取れなければ Failed
--   Failed     : 読み込み失敗。セッション中ずっと保存しない（本物のデータを上書きしないため）。報酬・購入も止める
--   Lost       : 途中でロックを失った／ほかのサーバーが書いた。以後保存しない（報酬・購入も止める）
--   Released   : 退出時の保存が終わりロックを外した。以後保存しない
export type Status = "Loading" | "WaitingLock" | "Loaded" | "MemoryOnly" | "Failed" | "Lost" | "Released"

export type LoadResult = {
	ok: boolean,
	reason: string?, -- 失敗のとき: "locked"（リトライする価値あり）/ "corrupt" / "too_new"
	lockRemaining: number?, -- "locked" のとき: ほかのサーバーのロックが古くなるまでの秒数
	record: Record?, -- 成功のとき: 書き込むレコード（ロック取得・saveCount +1 済み）
	isNew: boolean?,
}

export type SaveResult = {
	ok: boolean,
	reason: string?, -- 失敗のとき: "missing" / "lock_lost" / "stale"
	record: Record?,
}

local DataLogic = {}

local function isFiniteNumber(v: any): boolean
	return type(v) == "number" and v == v and v ~= math.huge and v ~= -math.huge
end

local function isInteger(v: any): boolean
	return isFiniteNumber(v) and math.floor(v) == v
end

local function isItemId(v: any): boolean
	return type(v) == "string" and #v > 0 and #v <= ProfileLogic.ItemIdMaxLength
end

-- 保存されていたプロフィールの検証。足りない項目（古い版）は OK（mergeDefaults で埋める）。
-- あるのに型・値がおかしい項目は NG（勝手に 0 に直すと所持 ZENII が消えるので、読み込み失敗にする）。
function DataLogic.validateProfile(raw: any): (boolean, string?)
	if type(raw) ~= "table" then
		return false, "not_table"
	end
	local version = raw.version
	if version ~= nil then
		if not isInteger(version) or version < 1 then
			return false, "version"
		end
		if version > ProfileLogic.Version then
			return false, "too_new" -- 新しいサーバーが書いたデータ。古いコードで上書きしない
		end
	end
	local function nonNegInt(key: string): boolean
		local v = raw[key]
		return v == nil or (isInteger(v) and v >= 0)
	end
	if not nonNegInt("zenii") then
		return false, "zenii"
	end
	if not nonNegInt("roundsPlayed") then
		return false, "roundsPlayed"
	end
	if not nonNegInt("boostExpiresAt") then
		return false, "boostExpiresAt"
	end
	if not nonNegInt("pendingPassBonus") then
		return false, "pendingPassBonus"
	end
	-- 遊び方の進み具合。Parts を超える値は壊れたデータにしない（将来カードを増やしたサーバーが書いた値かもしれない）。
	-- 保存データには丸めずに残し、使うところ（TutorialService の属性）で Parts に丸める
	if not nonNegInt("tutorialDone") then
		return false, "tutorialDone"
	end
	local day = raw.lastFirstWinDay
	if day ~= nil and not (isInteger(day) and day >= -1) then
		return false, "lastFirstWinDay"
	end
	local recent = raw.recentRewards
	if recent ~= nil then
		if type(recent) ~= "table" then
			return false, "recentRewards"
		end
		local n = #recent
		for k, v in recent do
			if not isInteger(k) or k < 1 or k > n or not isFiniteNumber(v) or v < 0 then
				return false, "recentRewards"
			end
		end
	end
	local ids = raw.purchaseIds
	if ids ~= nil then
		if type(ids) ~= "table" then
			return false, "purchaseIds"
		end
		local n = #ids
		for k, v in ids do
			if
				not isInteger(k)
				or k < 1
				or k > n
				or type(v) ~= "string"
				or #v == 0
				or #v > ProfileLogic.PurchaseIdMaxLength
			then
				return false, "purchaseIds"
			end
		end
	end
	-- v4: 所持品と装備。中身の id がカタログに今あるかは見ない（商品を消しても読み込みを失敗させない。
	-- 使うときに ShopLogic が無い id を無視する）。形だけ確かめる
	local owned = raw.owned
	if owned ~= nil then
		if type(owned) ~= "table" then
			return false, "owned"
		end
		local n = #owned
		if n > ProfileLogic.OwnedMax then
			return false, "owned"
		end
		for k, v in owned do
			if not isInteger(k) or k < 1 or k > n or not isItemId(v) then
				return false, "owned"
			end
		end
	end
	local skins = raw.equippedSkins
	if skins ~= nil then
		if type(skins) ~= "table" then
			return false, "equippedSkins"
		end
		local count = 0
		for k, v in skins do
			count += 1
			if not isItemId(k) or not isItemId(v) or count > ProfileLogic.OwnedMax then
				return false, "equippedSkins"
			end
		end
	end
	if raw.equippedLanding ~= nil and not isItemId(raw.equippedLanding) then
		return false, "equippedLanding"
	end
	if raw.equippedTitle ~= nil and not isItemId(raw.equippedTitle) then
		return false, "equippedTitle"
	end
	return true, nil
end

-- 検証済みのデータに既定値を足して、今の版のプロフィールにする（元のテーブルは変えない）。
-- 知らない項目は捨てる。validateProfile が OK のものだけ渡すこと。
function DataLogic.mergeDefaults(raw: { [string]: any }): ProfileLogic.Profile
	local p = ProfileLogic.new()
	if raw.zenii ~= nil then
		p.zenii = raw.zenii
	end
	if raw.roundsPlayed ~= nil then
		p.roundsPlayed = raw.roundsPlayed
	end
	if raw.lastFirstWinDay ~= nil then
		p.lastFirstWinDay = raw.lastFirstWinDay
	end
	if raw.boostExpiresAt ~= nil then
		p.boostExpiresAt = raw.boostExpiresAt
	end
	if raw.recentRewards ~= nil then
		local list = raw.recentRewards :: { number }
		local first = math.max(1, #list - ProfileLogic.RecentRewardsMax + 1)
		for i = first, #list do
			table.insert(p.recentRewards, list[i])
		end
	end
	if raw.purchaseIds ~= nil then
		local list = raw.purchaseIds :: { string }
		local first = math.max(1, #list - ProfileLogic.PurchaseIdsMax + 1)
		for i = first, #list do
			table.insert(p.purchaseIds, list[i])
		end
	end
	-- v3 以前 -> v4: 所持品なし・標準の装備（ProfileLogic.new の既定値のまま）
	if raw.owned ~= nil then
		for _, id in raw.owned :: { string } do
			if not table.find(p.owned, id) then -- 重複は1つにまとめる
				table.insert(p.owned, id)
			end
		end
	end
	if raw.equippedSkins ~= nil then
		for item, skin in raw.equippedSkins :: { [string]: string } do
			p.equippedSkins[item] = skin
		end
	end
	if raw.equippedLanding ~= nil then
		p.equippedLanding = raw.equippedLanding
	end
	if raw.equippedTitle ~= nil then
		p.equippedTitle = raw.equippedTitle
	end
	-- 版を上げずに足した項目（無いデータは 0 のまま）。上限を超えていたら上限に丸める
	if raw.pendingPassBonus ~= nil then
		p.pendingPassBonus = math.min(raw.pendingPassBonus, GameConfig.Reward.PendingPassBonusMax)
	end
	-- 遊び方の進み具合（版を上げずに足した。docs/tutorial-spec.md §2.2）。
	-- 順番の決まり: roundsPlayed を写した「あと」に置く（前に置くと p.roundsPlayed がまだ 0 で、
	-- 何回も遊んだ人にも毎回遊び方が出てしまう。tests/data_spec の T30）
	local tutorial = GameConfig.Tutorial
	if raw.tutorialDone ~= nil then
		-- 丸めずにそのまま持つ（将来カードを増やしたサーバーが書いた 3 などを、今のサーバーが保存で 2 に戻さない）。
		-- 使うところ（TutorialService の属性）で Parts に丸める
		p.tutorialDone = raw.tutorialDone
	elseif p.roundsPlayed >= tutorial.VeteranRounds then
		p.tutorialDone = tutorial.Parts -- もう慣れている人には自動で出さない
	else
		p.tutorialDone = 0
	end
	p.version = ProfileLogic.Version
	return p
end

-- 保存用のコピー（セッション中のテーブルを DataStore 側と共有しない）
function DataLogic.copyProfile(profile: ProfileLogic.Profile): ProfileLogic.Profile
	return {
		version = profile.version,
		zenii = profile.zenii,
		lastFirstWinDay = profile.lastFirstWinDay,
		recentRewards = table.clone(profile.recentRewards),
		roundsPlayed = profile.roundsPlayed,
		boostExpiresAt = profile.boostExpiresAt,
		purchaseIds = table.clone(profile.purchaseIds),
		owned = table.clone(profile.owned),
		equippedSkins = table.clone(profile.equippedSkins),
		equippedLanding = profile.equippedLanding,
		equippedTitle = profile.equippedTitle,
		pendingPassBonus = profile.pendingPassBonus,
		tutorialDone = profile.tutorialDone,
	}
end

-- DataStore の名前。Studio では本番のデータを読み書きしないよう別の名前にする（監査 c4596c9 低6）
function DataLogic.storeName(base: string, isStudio: boolean): string
	return if isStudio then base .. "_studio" else base
end

-- Studio でテストしやすくするための ZENII の下限
DataLogic.StudioZeniiFloor = 5000

-- 【Studio 専用】読み込んだプロフィールの ZENII が StudioZeniiFloor 未満なら StudioZeniiFloor にする。変えたら true。
-- 本番では絶対に効かないこと（tests/data_spec で確認）:
--   ・isStudio は呼び出し側が RunService:IsStudio() を渡す。true（boolean）のときだけ効く（"true" や 1 は効かない）
--   ・storeName が Studio 用の DataStore（StoreName .. "_studio" = "PlayerData_v1_studio"）のときだけ効く。
--     本番の DataStore（"PlayerData_v1"）を使っているときは、isStudio が true でも変えない
--     → 増えた ZENII が書かれるのは Studio 用の DataStore（またはメモリだけ）に限られる
function DataLogic.applyStudioZeniiFloor(profile: ProfileLogic.Profile, isStudio: boolean, storeName: string): boolean
	if isStudio ~= true then
		return false
	end
	local studioStore = DataLogic.storeName(GameConfig.Data.StoreName, true)
	if storeName ~= studioStore or storeName == GameConfig.Data.StoreName then
		return false
	end
	if type(profile) ~= "table" or type(profile.zenii) ~= "number" or profile.zenii ~= profile.zenii then
		return false
	end
	if profile.zenii >= DataLogic.StudioZeniiFloor then
		return false
	end
	profile.zenii = DataLogic.StudioZeniiFloor
	return true
end

-- ほかのサーバーがロックを持っているか（同じサーバーのロック、古いロックは持っていない扱い）
function DataLogic.isLockedByOther(session: any, jobId: string, now: number, timeout: number): boolean
	if type(session) ~= "table" then
		return false
	end
	if session.jobId == jobId then
		return false
	end
	local lockedAt = session.lockedAt
	if not isFiniteNumber(lockedAt) then
		return false -- 壊れたロックは無視
	end
	return now - lockedAt < timeout
end

-- 読み込み（UpdateAsync の変換関数）: 今のレコード -> ロックを取ったレコード
function DataLogic.decideLoad(current: any, jobId: string, now: number, lockTimeout: number?): LoadResult
	local timeout = lockTimeout or GameConfig.Data.SessionLockTimeout
	if current == nil then
		return {
			ok = true,
			isNew = true,
			record = { profile = ProfileLogic.new(), session = { jobId = jobId, lockedAt = now }, saveCount = 1 },
		}
	end
	if type(current) ~= "table" then
		return { ok = false, reason = "corrupt" }
	end
	local valid, why = DataLogic.validateProfile(current.profile)
	if not valid then
		return { ok = false, reason = if why == "too_new" then "too_new" else "corrupt" }
	end
	local count = current.saveCount
	if count ~= nil and not (isInteger(count) and count >= 0) then
		return { ok = false, reason = "corrupt" }
	end
	if DataLogic.isLockedByOther(current.session, jobId, now, timeout) then
		return { ok = false, reason = "locked", lockRemaining = math.max(0, timeout - (now - current.session.lockedAt)) }
	end
	return {
		ok = true,
		isNew = false,
		record = {
			profile = DataLogic.mergeDefaults(current.profile),
			session = { jobId = jobId, lockedAt = now },
			saveCount = (count or 0) + 1,
		},
	}
end

-- 書き込み（UpdateAsync の変換関数）: 自分のロックで、読み込んだ後だれも書いていないときだけ書く。
-- release = true なら書いたあとロックを外す（退出・サーバー終了）。
function DataLogic.decideSave(
	current: any,
	jobId: string,
	expectedSaveCount: number,
	profile: ProfileLogic.Profile,
	now: number,
	release: boolean
): SaveResult
	if type(current) ~= "table" then
		return { ok = false, reason = "missing" }
	end
	local session = current.session
	if type(session) ~= "table" or session.jobId ~= jobId then
		return { ok = false, reason = "lock_lost" }
	end
	if current.saveCount ~= expectedSaveCount then
		return { ok = false, reason = "stale" }
	end
	return {
		ok = true,
		record = {
			profile = DataLogic.copyProfile(profile),
			session = if release then nil else { jobId = jobId, lockedAt = now },
			saveCount = expectedSaveCount + 1,
		},
	}
end

-- リトライの待ち（attempt = 失敗した回数 1, 2, 3...）: base, base*2, base*4 ... 上限 maxDelay
function DataLogic.retryDelay(attempt: number, base: number?, maxDelay: number?): number
	local b = base or GameConfig.Data.RetryBaseDelay
	local m = maxDelay or GameConfig.Data.RetryMaxDelay
	if not isFiniteNumber(attempt) or attempt < 1 then
		return b
	end
	return math.min(b * 2 ^ (math.floor(attempt) - 1), m)
end

-- この失敗のあとリトライするか
function DataLogic.shouldRetry(reason: string?, attempt: number, maxAttempts: number?): boolean
	local limit = maxAttempts or GameConfig.Data.MaxAttempts
	if attempt >= limit then
		return false
	end
	-- 壊れた／新しすぎるデータ、ロックを失った、ほかが書いた、は待っても直らない
	return reason ~= "corrupt" and reason ~= "too_new" and reason ~= "lock_lost" and reason ~= "stale" and reason ~= "missing"
end

-- 通常のリトライを使い切った後、ロック待ち（WaitingLock）に移るか。
-- 最後の失敗が "locked" か、途中で "locked" を見ていて最後が一時的なエラーのとき
function DataLogic.shouldWaitForLock(reason: string?, sawLocked: boolean): boolean
	if reason == "locked" then
		return true
	end
	return sawLocked and reason == "error"
end

-- ロック待ちで次に読み込むまでの秒数。待ち始めてから waited 秒。上限を過ぎたら nil（あきらめて Failed）。
-- ほかのサーバーが普通に退出処理をすればロックはすぐ外れるので interval ごとに見る。
-- ロックが古くなるまでの残り（lockRemaining）がそれより短ければ、その直後に見る
function DataLogic.lockWaitDelay(
	waited: number,
	lockRemaining: number?,
	interval: number?,
	maxWait: number?
): number?
	local step = interval or GameConfig.Data.LockWaitInterval
	local limit = maxWait or GameConfig.Data.LockWaitMax
	if not isFiniteNumber(waited) or waited >= limit then
		return nil
	end
	local delay = step
	if isFiniteNumber(lockRemaining) then
		delay = math.min(delay, (lockRemaining :: number) + 1)
	end
	delay = math.min(delay, limit - waited)
	return math.max(1, delay)
end

-- DataStore に書いてよいか（読み込みに成功し、ロックを持っている間だけ）
function DataLogic.canSave(status: Status): boolean
	return status == "Loaded"
end

-- 報酬の付与・購入をしてよいか（Studio のメモリだけモードは遊べる）
function DataLogic.canUseProfile(status: Status): boolean
	return status == "Loaded" or status == "MemoryOnly"
end

return DataLogic
