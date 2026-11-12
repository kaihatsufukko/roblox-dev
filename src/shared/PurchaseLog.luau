--!strict
-- Robux 購入の記録（purchase-grant-spec.md §12.1）。純Luau（Roblox API を直接さわらない）。
-- MonetizationService が、ProcessReceipt で付与して保存が成功したあとに、別の DataStore「PurchaseLog」に1件書く。
--
-- 付与済みの再送（AlreadyGranted）でも書く（保存のあと Granted を返す前にサーバーが落ちた購入を記録するため。監査 新9）。
--
--   - キーは u{userId}_{PurchaseId}（同じ購入が送り直されても同じキーなので増えない。ListKeysAsync の prefix
--     "u{userId}_" でその人の購入を引ける）。50文字を超えるときは PurchaseId を短いハッシュにする（PurchaseLog.key）
--   - 再送の記録（resent = true）は、もう記録があれば上書きしない（付与の前後の値が入った最初の記録を残す。merge）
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
	resent: boolean?, -- true = 付与済みの再送で書いた記録（前後の値は再送を受けたときの値）
}

-- ReceiptFlow.GrantInfo（付与の前後の値）から記録を作る
function PurchaseLog.entry(userId: number, info: { [string]: any }, now: number): Entry
	local e: Entry = {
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
	if info.resent == true then
		e.resent = true
	end
	return e
end

-- UpdateAsync で書く値。nil = 書かない（再送の記録で、もう記録がある）
function PurchaseLog.merge(old: any, entry: Entry): Entry?
	if entry.resent == true and old ~= nil then
		return nil
	end
	return entry
end

-- 使う DataStore の名前（Studio では _studio 付き）
function PurchaseLog.storeName(isStudio: boolean): string
	return DataLogic.storeName(GameConfig.Monetization.PurchaseLogStoreName, isStudio)
end

-- DataStore のキーの長さの上限（バイト）
PurchaseLog.MaxKeyLength = 50

-- 文字列の短いハッシュ（16桁の16進。FNV-1a 32bit と djb2 32bit を並べる。同じ文字列なら同じ値）
function PurchaseLog.shortHash(s: string): string
	local fnv = 2166136261
	local djb = 5381
	for i = 1, #s do
		local c = string.byte(s, i)
		fnv = bit32.bxor(fnv, c)
		-- fnv * 16777619（= 2^24 + 403）を 2^32 で割った余り（double の精度を超えないように分ける）
		fnv = (bit32.lshift(fnv, 24) + fnv * 403) % 4294967296
		djb = (djb * 33 + c) % 4294967296
	end
	return string.format("%08x%08x", fnv, djb)
end

-- DataStore のキー（u{userId}_{PurchaseId}）。50文字を超えるときは u{userId}_h{PurchaseId の短いハッシュ}
-- （同じ PurchaseId なら同じキー。"h" は GUID の文字にないので、ふつうの PurchaseId のキーとは重ならない。監査 D）
function PurchaseLog.key(entry: Entry): string
	local key = `u{entry.userId}_{entry.purchaseId}`
	if #key <= PurchaseLog.MaxKeyLength then
		return key
	end
	return `u{entry.userId}_h{PurchaseLog.shortHash(tostring(entry.purchaseId))}`
end

-- その人の記録を ListKeysAsync で引くときの prefix
function PurchaseLog.userPrefix(userId: number): string
	return `u{userId}_`
end

export type WriteDeps = {
	-- UpdateAsync（中で PurchaseLog.merge を使う。yield してよい。失敗はエラーを投げる）
	write: (key: string, entry: Entry) -> (),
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
