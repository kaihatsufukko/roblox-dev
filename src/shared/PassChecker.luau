--!strict
-- Game Pass の所持の確認とキャッシュ（purchase-grant-spec.md §4.2・§10.2）。純Luau（Roblox API を直接さわらない）。
-- MonetizationService が UserOwnsGamePassAsync・task.wait を deps に入れて使う。Lune では偽の ownsAsync で試す。
--
--   - キーごと（"double_pass" / "neon_set"、あとで単品限定スキンの id）に、プレイヤーごとの true / false / nil を持つ。
--     nil = わからない（未確認・確認失敗）。状態は MonetizationLogic.passState（仮 ID なら "NotOwned"）
--   - 確認に失敗したら retryDelay 秒あけて attempts 回までやり直す。確認中・確認済みなら何もしない
--   - 一度 true になったら、あとから来た false で消さない（MonetizationLogic.mergePassCheck）
--   - 所持は保存データに書かない（毎回 Roblox に聞く。§4.3）

local MonetizationLogic = require("./MonetizationLogic")

local PassChecker = {}
PassChecker.__index = PassChecker

export type Deps = {
	passId: (key: string) -> any, -- キー -> Game Pass の ID（GameConfig.Monetization を毎回読む）
	ownsAsync: (player: any, passId: number) -> (boolean, boolean), -- (確認できたか, 持っているか)。yield してよい
	wait: (seconds: number) -> (),
	isPresent: (player: any) -> boolean,
	onChecked: ((player: any, key: string) -> ())?, -- 確認できたとき（状態が変わらなくても呼ぶ）
	attempts: number?, -- 既定 3
	retryDelay: number?, -- 既定 5
}

export type Checker = typeof(setmetatable(
	{} :: {
		deps: Deps,
		cache: { [any]: { [string]: boolean } },
		checking: { [any]: { [string]: boolean } },
	},
	PassChecker
))

function PassChecker.new(deps: Deps): Checker
	return setmetatable({ deps = deps, cache = {}, checking = {} }, PassChecker)
end

-- キャッシュの値（true / false / nil）
function PassChecker.cached(self: Checker, player: any, key: string): boolean?
	local t = self.cache[player]
	return if t then t[key] else nil
end

-- 今の状態（キャッシュだけ。待たない）
function PassChecker.state(self: Checker, player: any, key: string): MonetizationLogic.PassState
	return MonetizationLogic.passState(self:cached(player, key), self.deps.passId(key))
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
	setCache(self, player, key, MonetizationLogic.mergePassCheck(self:cached(player, key), owns == true))
	local f = self.deps.onChecked
	if f then
		f(player, key)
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
	if busy == nil then
		busy = {}
		self.checking[player] = busy
	end
	busy[key] = true
	local attempts = self.deps.attempts or 3
	for attempt = 1, attempts do
		if not self.deps.isPresent(player) or self:checkOnce(player, key) then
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
	return self:state(player, key)
end

-- このセッションで買った（PromptGamePassPurchaseFinished で wasPurchased）。本物の ID のときだけ Owned にする。
-- それまで Owned でなかったら true（＝今買えた）を返す
function PassChecker.markPurchased(self: Checker, player: any, key: string): boolean
	if not MonetizationLogic.isRealId(self.deps.passId(key)) then
		return false
	end
	local before = self:cached(player, key)
	setCache(self, player, key, true)
	return before ~= true
end

-- 退出したとき
function PassChecker.forget(self: Checker, player: any)
	self.cache[player] = nil
	self.checking[player] = nil
end

return PassChecker
