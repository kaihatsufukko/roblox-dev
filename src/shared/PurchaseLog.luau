--!strict
-- Robux 購入の記録（purchase-grant-spec.md §12.1）。純Luau（Roblox API を直接さわらない）。
-- MonetizationService が、ProcessReceipt で付与して保存が成功したあとに、別の DataStore「PurchaseLog」に1件書く。
--
--   - キーは PurchaseId（同じ購入が送り直されても同じキーへの上書きなので増えない）
--   - 中身: ユーザー・購入番号・商品・量（ZENII なら枚数、ブーストなら秒数）・時刻・渡す前と後の残高
--   - 書けなくても購入は取り消さない（PurchaseGranted のまま）。pcall して警告を出し、間をあけて attempts 回まで
--   - 返金されても ZENII は引かない（プロデューサー決定。記録だけ）。保存データの版は v4 のまま

local DataLogic = require("./DataLogic")
local GameConfig = require("./GameConfig")

local PurchaseLog = {}

export type Entry = {
	kind: string, -- "pack" / "boost"
	userId: number,
	purchaseId: string,
	product: string, -- "pack_s" / "pack_m" / "pack_l" / "boost_30m"
	amount: number, -- ZENII の枚数、ブーストは秒数
	time: number, -- os.time()
	zeniiBefore: number,
	zeniiAfter: number,
	boostExpiresBefore: number,
	boostExpiresAfter: number,
}

-- ReceiptFlow.GrantInfo（付与の前後の値）から記録を作る
function PurchaseLog.entry(userId: number, info: { [string]: any }, now: number): Entry
	return {
		kind = info.kind,
		userId = userId,
		purchaseId = info.purchaseId,
		product = info.key,
		amount = info.amount,
		time = now,
		zeniiBefore = info.zeniiBefore,
		zeniiAfter = info.zeniiAfter,
		boostExpiresBefore = info.boostExpiresBefore,
		boostExpiresAfter = info.boostExpiresAfter,
	}
end

-- 使う DataStore の名前（Studio では _studio 付き）
function PurchaseLog.storeName(isStudio: boolean): string
	return DataLogic.storeName(GameConfig.Monetization.PurchaseLogStoreName, isStudio)
end

-- DataStore のキー（PurchaseId そのまま）
function PurchaseLog.key(entry: Entry): string
	return entry.purchaseId
end

export type WriteDeps = {
	write: (key: string, entry: Entry) -> (), -- SetAsync（yield してよい。失敗はエラーを投げる）
	wait: (seconds: number) -> (),
	log: (message: string) -> (), -- warn
	attempts: number?,
	retryDelay: number?,
}

-- 書く（yield する。task.spawn で呼ぶ）。エラーは外に出さない。書けたら true
function PurchaseLog.write(entry: Entry, deps: WriteDeps): boolean
	local attempts = deps.attempts or GameConfig.Monetization.PurchaseLogAttempts
	local delay = deps.retryDelay or GameConfig.Monetization.PurchaseLogRetryDelay
	local key = PurchaseLog.key(entry)
	for attempt = 1, attempts do
		local ok, err = pcall(deps.write, key, entry)
		if ok then
			return true
		end
		pcall(deps.log, `[PurchaseLog] 購入の記録に失敗 {key}（{attempt}/{attempts}回目）: {err}`)
		if attempt < attempts then
			pcall(deps.wait, delay)
		end
	end
	pcall(deps.log, `[PurchaseLog] 購入の記録をあきらめました（購入は付与済み） {key} user={entry.userId} {entry.product}`)
	return false
end

return PurchaseLog
