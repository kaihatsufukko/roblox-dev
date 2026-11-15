--!strict
-- Game Pass の所持の確認とキャッシュ（purchase-grant-spec.md §4.2・§10.2）。純Luau（Roblox API を直接さわらない）。
-- MonetizationService が UserOwnsGamePassAsync・task.wait を deps に入れて使う。Lune では偽の ownsAsync で試す。
--
--   - キーごと（"double_pass" / "neon_set"、あとで単品限定スキンの id）に、プレイヤーごとの true / false / nil を持つ。
--     nil = わからない（未確認・確認失敗）。状態は MonetizationLogic.passState（仮 ID なら "NotOwned"）
--   - 確認に失敗したら retryDelay 秒あけて attempts 回までやり直す。確認中・確認済みなら何もしない。
--     全部失敗したら failCooldown 秒（既定 60）その人・そのキーの refresh を始めない（confirmPurchase は止めない）。
--     deps.schedule があれば、休み明けに1回だけ確認し直す予約をする（監査 074b98a【低】）
--   - 一度 true になったら、あとから来た false で消さない（MonetizationLogic.mergePassCheck）
--   - 購入の知らせ（wasPurchased）だけでは Owned にしない。confirmPurchase で Roblox に聞き直して true のときだけ
--   - 所持は保存データに書かない（毎回 Roblox に聞く。§4.3）

local GameConfig = require("./GameConfig")
local MonetizationLogic = require("./MonetizationLogic")

local PassChecker = {}
PassChecker.__index = PassChecker

export type Deps = {
	passId: (key: string) -> any, -- キー -> Game Pass の ID（GameConfig.Monetization を毎回読む）
	ownsAsync: (player: any, passId: number) -> (boolean, boolean), -- (確認できたか, 持っているか)。yield してよい
	wait: (seconds: number) -> (),
	isPresent: (player: any) -> boolean,
	-- 確認できたとき（状態が変わらなくても呼ぶ）。購入の確認（confirmPurchase）を始めて Unknown にしたときも呼ぶ
	onChecked: ((player: any, key: string) -> ())?,
	attempts: number?, -- 既定 3
	retryDelay: number?, -- 既定 5
	confirmAttempts: number?, -- 購入の確認の回数（既定 GameConfig.Monetization.PassConfirmAttempts）
	confirmRetryDelay: number?, -- その間隔（既定 GameConfig.Monetization.PassConfirmRetryDelay）
	confirmLateDelays: { number }?, -- そのあと聞き直す間隔（既定 GameConfig.Monetization.PassConfirmLateDelays）
	-- 購入の確認中に refresh を始める間隔の下限（既定 GameConfig.Monetization.PassConfirmRefreshInterval）
	confirmRefreshInterval: number?,
	-- 購入の確認の待ち（最大 240 秒）を、この秒数ごとに区切って「ほかの確認が Owned を書いたか」を見る。
	-- nil なら区切らない（MonetizationService は GameConfig.Monetization.PassConfirmPollInterval を渡す）
	confirmPollInterval: number?,
	clock: (() -> number)?, -- 秒の時計（既定 os.clock）
	-- refresh が attempts 回とも失敗したら、その人・そのキーの refresh をこの秒数始めない
	-- （既定 GameConfig.Monetization.PassCheckFailCooldown。購入の確認中・confirmPurchase には効かない。監査 4852d50【中】）
	failCooldown: number?,
	-- seconds 秒後に fn を1回呼ぶ（MonetizationService は task.delay）。あれば、refresh が全部失敗して休みに入ったとき、
	-- 休み明けに1回だけ確認し直す予約をする（同じ人・同じキーで重複させない。退出・確認済みなら何もしない。監査 074b98a【低】）
	schedule: ((seconds: number, fn: () -> ()) -> ())?,
}

export type Checker = typeof(setmetatable(
	{} :: {
		deps: Deps,
		cache: { [any]: { [string]: boolean } },
		checking: { [any]: { [string]: boolean } },
		confirming: { [any]: { [string]: boolean } },
		confirmRefreshAt: { [any]: { [string]: number } }, -- 購入の確認中に refresh を始めた時刻
		discards: { [any]: { [string]: () -> () } }, -- 購入の確認中の discardPending（呼んだら消す。1回だけ）
		failUntil: { [any]: { [string]: number } }, -- refresh が全部失敗したあと、次の refresh を始めてよい時刻
		retryScheduled: { [any]: { [string]: boolean } }, -- 休み明けの確認を予約済み
	},
	PassChecker
))

function PassChecker.new(deps: Deps): Checker
	return setmetatable(
		{
			deps = deps,
			cache = {},
			checking = {},
			confirming = {},
			confirmRefreshAt = {},
			discards = {},
			failUntil = {},
			retryScheduled = {},
		},
		PassChecker
	)
end

-- キャッシュの値（true / false / nil）
function PassChecker.cached(self: Checker, player: any, key: string): boolean?
	local t = self.cache[player]
	return if t then t[key] else nil
end

local function clockNow(self: Checker): number
	return (self.deps.clock or os.clock)()
end

local function clearFail(self: Checker, player: any, key: string)
	local t = self.failUntil[player]
	if t then
		t[key] = nil
	end
end

-- refresh が全部失敗したあとの休み中か（購入の確認中は休まない。監査 4852d50【中】）
function PassChecker.isCoolingDown(self: Checker, player: any, key: string): boolean
	if self:isConfirming(player, key) then
		return false
	end
	local t = self.failUntil[player]
	local untilAt = if t then t[key] else nil
	return untilAt ~= nil and clockNow(self) < untilAt
end

-- 今の状態（キャッシュだけ。待たない）
function PassChecker.state(self: Checker, player: any, key: string): MonetizationLogic.PassState
	return MonetizationLogic.passState(self:cached(player, key), self.deps.passId(key))
end

-- 裏の確認（refresh）を今始める意味があるか: Unknown・まだいる・確認中でない・休み中でない
-- （MonetizationService の refreshInBackground がこれで決めてから task.spawn する）
function PassChecker.canStartRefresh(self: Checker, player: any, key: string): boolean
	local busy = self.checking[player]
	return self:state(player, key) == "Unknown"
		and self.deps.isPresent(player)
		and not (busy and busy[key])
		and not self:isCoolingDown(player, key)
end

-- 休み明けの確認を1回だけ予約する（deps.schedule が無ければ何もしない。予約済みなら重ねない）
local function scheduleRetry(self: Checker, player: any, key: string, seconds: number)
	local schedule = self.deps.schedule
	if schedule == nil then
		return
	end
	local s = self.retryScheduled[player]
	if s == nil then
		s = {}
		self.retryScheduled[player] = s
	end
	if s[key] then
		return
	end
	s[key] = true
	schedule(math.max(seconds, 0), function()
		local cur = self.retryScheduled[player]
		if cur == nil or cur[key] ~= true then
			return -- 退出した（forget 済み）
		end
		cur[key] = nil
		if not self.deps.isPresent(player) or self:state(player, key) ~= "Unknown" then
			return -- 退出した・その間に確認できた
		end
		if self:isCoolingDown(player, key) then
			-- 時計の差で少し早く呼ばれた: 残りを待ってもう一度
			local t = self.failUntil[player]
			local untilAt = if t then t[key] else nil
			scheduleRetry(self, player, key, if untilAt then untilAt - clockNow(self) else 0)
			return
		end
		self:refresh(player, key)
	end)
end

-- 購入の確認の discardPending を1回だけ呼ぶ（エラーは無視）
local function runDiscard(self: Checker, player: any, key: string)
	local t = self.discards[player]
	local f = if t then t[key] else nil
	if t and f then
		t[key] = nil
		pcall(f)
	end
end

local function setCache(self: Checker, player: any, key: string, value: boolean)
	local t = self.cache[player]
	if t == nil then
		t = {}
		self.cache[player] = t
	end
	t[key] = value
end

-- 1回確かめる（yield する）。確認できたら true
function PassChecker.checkOnce(self: Checker, player: any, key: string): boolean
	local id = self.deps.passId(key)
	if not MonetizationLogic.isRealId(id) then
		return true -- 仮 ID: 聞くまでもなく NotOwned
	end
	local okCall, ok, owns = pcall(self.deps.ownsAsync, player, id)
	if not okCall or not ok then
		return false -- キャッシュしない（わからないのまま）
	end
	if not self.deps.isPresent(player) then
		return true
	end
	if self:isConfirming(player, key) and owns ~= true then
		-- 購入の確認中は false を書かない（confirmPurchase が決める）。true は書く（反映を待たせない。監査 C）
		return true
	end
	if self:isConfirming(player, key) and owns == true then
		-- 購入の確認中にこちらが Owned を書く: 確認中に貯まった分を先に捨てる（Owned のあとの精算で払わないように）
		runDiscard(self, player, key)
	end
	setCache(self, player, key, MonetizationLogic.mergePassCheck(self:cached(player, key), owns == true))
	local f = self.deps.onChecked
	if f then
		local okNotify, err = pcall(f, player, key)
		if not okNotify then
			warn(`[PassChecker] onChecked failed: {err}`) -- 通知のエラーで checking を外し忘れない
		end
	end
	return true
end

-- 「わからない」なら確かめる（失敗したら retryDelay 秒あけて attempts 回まで）。確認中・確認済みなら何もしない。
-- yield するので、待ちたくない所では task.spawn で呼ぶ。最後の状態を返す
function PassChecker.refresh(self: Checker, player: any, key: string): MonetizationLogic.PassState
	local busy = self.checking[player]
	if self:state(player, key) ~= "Unknown" or (busy and busy[key]) or not self.deps.isPresent(player) then
		return self:state(player, key)
	end
	if self:isCoolingDown(player, key) then
		return self:state(player, key) -- 前の refresh が全部失敗した: しばらく聞かない（監査 4852d50【中】）
	end
	if self:isConfirming(player, key) then
		-- 購入の確認中は、始めるのを confirmRefreshInterval 秒に1回までにする（Unknown の間に何度も聞かない。監査 C）
		local now = clockNow(self)
		local interval = self.deps.confirmRefreshInterval or GameConfig.Monetization.PassConfirmRefreshInterval
		local at = self.confirmRefreshAt[player]
		if at == nil then
			at = {}
			self.confirmRefreshAt[player] = at
		end
		local last = at[key]
		if last ~= nil and now - last < interval then
			return self:state(player, key)
		end
		at[key] = now
	end
	if busy == nil then
		busy = {}
		self.checking[player] = busy
	end
	busy[key] = true
	local attempts = self.deps.attempts or 3
	local checked = false
	for attempt = 1, attempts do
		if not self.deps.isPresent(player) then
			break
		end
		if self:checkOnce(player, key) then
			checked = true
			break
		end
		if attempt < attempts then
			self.deps.wait(self.deps.retryDelay or 5)
		end
	end
	local after = self.checking[player]
	if after then
		after[key] = nil
	end
	if checked then
		clearFail(self, player, key)
	elseif after ~= nil and self.deps.isPresent(player) and not self:isConfirming(player, key) then
		-- 全部失敗した（退出・購入の確認中は除く）: failCooldown 秒は次の refresh を始めない（監査 4852d50【中】）
		local t = self.failUntil[player]
		if t == nil then
			t = {}
			self.failUntil[player] = t
		end
		local cooldown = self.deps.failCooldown or GameConfig.Monetization.PassCheckFailCooldown
		t[key] = clockNow(self) + cooldown
		-- 休み明けに1回だけ確認し直す（次に誰かが呼ぶまで Unknown のままにしない。監査 074b98a【低】）
		scheduleRetry(self, player, key, cooldown)
	end
	return self:state(player, key)
end

-- 購入の知らせ（PromptGamePassPurchaseFinished の wasPurchased = true）を受けたとき。
-- wasPurchased だけでは Owned にしない（クライアントの都合で届く値なので）。UserOwnsGamePassAsync で確かめ直す（監査 中2）:
--   - もう Owned / 仮 ID: 何もしない（false）
--   - 確かめている間は Unknown（前が NotOwned でも。onChecked で知らせる）。ほかの確認（refresh）の false は書かない
--   - true が返ったら discardPending（あれば）を呼んでから Owned にして onChecked、true（＝今買えた）を返す
--   - 失敗・false なら confirmRetryDelay 秒あけて confirmAttempts 回（既定 5）まで。反映が遅れて false が来ることがあるため
--   - それでも true にならなければ、confirmLateDelays（既定 30・60・120・240 秒）の間隔をあけて聞き直す（監査 新8）
--   - 最後まで true にならなければ Unknown のまま（false が続いても NotOwned に決めない。払ったのに使えなくなるのを防ぐ）
--   - 聞き直している間も「確認中」なので、ほかの確認（refresh）の false は書かない。true は書く（監査 C）。
--     そのときは次に聞く番で、聞かずに「今買えた」として終える。待ちは confirmPollInterval 秒ごとに区切って見るので、
--     その間隔のうちに終わる（お知らせを最大 240 秒の待ちの終わりまで遅らせない）
--   - discardPending（あれば）は、確認中に貯まった分（2倍パスの差額）を捨てる口。1回だけ、次のどれかで呼ぶ:
--     確認が Owned を書く直前 / 確認中に refresh が Owned を書く直前（checkOnce）/ Owned にならずに終わったとき
--     （そのあとの refresh で Owned になっても、確認中に貯まった分は払わない）。退出したときは呼ばない
--   - onStart（あれば）は確認を始めたとき（Unknown にする前）に1回だけ呼ぶ（監査 新8 の残り: 買う前の差額を捨てる）
-- yield するので task.spawn で呼ぶ。同じ人・同じキーで確認中なら何もしない（false）
function PassChecker.confirmPurchase(
	self: Checker,
	player: any,
	key: string,
	discardPending: (() -> ())?,
	onStart: (() -> ())?
): boolean
	local id = self.deps.passId(key)
	if not MonetizationLogic.isRealId(id) or self:cached(player, key) == true or not self.deps.isPresent(player) then
		return false
	end
	local confirming = self.confirming[player]
	if confirming == nil then
		confirming = {}
		self.confirming[player] = confirming
	end
	if confirming[key] then
		return false
	end
	confirming[key] = true
	-- 購入したら休みを解く（この確認はクールダウンに関係なく聞く。終わっても Unknown なら次の refresh はすぐ聞ける）
	clearFail(self, player, key)
	if onStart then
		pcall(onStart)
	end
	if discardPending then
		local d = self.discards[player]
		if d == nil then
			d = {}
			self.discards[player] = d
		end
		d[key] = discardPending
	end
	local t = self.cache[player]
	if t then
		t[key] = nil -- 確かめている間は Unknown
	end
	local function notify()
		local f = self.deps.onChecked
		if f then
			local okNotify, err = pcall(f, player, key)
			if not okNotify then
				warn(`[PassChecker] onChecked failed: {err}`)
			end
		end
	end
	notify()
	local mcfg = GameConfig.Monetization
	local attempts = self.deps.confirmAttempts or mcfg.PassConfirmAttempts
	local delay = self.deps.confirmRetryDelay or mcfg.PassConfirmRetryDelay
	-- 聞く前に待つ秒数の並び（1回目は待たない）
	local delays: { number } = {}
	for attempt = 1, attempts do
		table.insert(delays, if attempt == 1 then 0 else delay)
	end
	for _, d in self.deps.confirmLateDelays or mcfg.PassConfirmLateDelays do
		table.insert(delays, d)
	end
	-- d 秒待つ。confirmPollInterval があれば区切り、退出・ほかの確認の Owned が見えたらすぐ戻る
	local function waitFor(d: number)
		local poll = self.deps.confirmPollInterval
		if poll == nil or poll <= 0 or poll >= d then
			self.deps.wait(d)
			return
		end
		local left = d
		while left > 0 do
			local step = math.min(poll, left)
			self.deps.wait(step)
			left -= step
			if not self.deps.isPresent(player) or self.confirming[player] == nil or self:cached(player, key) == true then
				return
			end
		end
	end
	local owned = false
	for _, d in delays do
		if d > 0 then
			waitFor(d)
		end
		if not self.deps.isPresent(player) or self.confirming[player] == nil then
			break
		end
		if self:cached(player, key) == true then
			owned = true -- 待っている間にほかの確認（refresh）が true を書いた
			break
		end
		local okCall, ok, owns = pcall(self.deps.ownsAsync, player, id)
		if okCall and ok and owns == true then
			owned = true
			break
		end
	end
	local after = self.confirming[player]
	if after then
		after[key] = nil
	end
	if not self.deps.isPresent(player) or self.confirming[player] == nil then
		return false -- 退出した（forget 済み）
	end
	-- 確認中に貯まった分を捨てる（Owned でも、Owned にならずに終わっても。refresh が捨て済みなら何もしない）
	runDiscard(self, player, key)
	if owned then
		setCache(self, player, key, true)
		notify()
		return true
	end
	-- false が続いても NotOwned にしない（Unknown のまま）
	notify()
	return false
end

-- 購入の確認中か（テスト・表示用）
function PassChecker.isConfirming(self: Checker, player: any, key: string): boolean
	local t = self.confirming[player]
	return t ~= nil and t[key] == true
end

-- 退出したとき
function PassChecker.forget(self: Checker, player: any)
	self.cache[player] = nil
	self.checking[player] = nil
	self.confirming[player] = nil
	self.confirmRefreshAt[player] = nil
	self.discards[player] = nil
	self.failUntil[player] = nil
	self.retryScheduled[player] = nil -- 予約は呼ばれても何もしない
end

return PassChecker
