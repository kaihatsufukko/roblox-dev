--!strict
-- ショップの純粋な判定（docs/ui-spec.md §2・§5.3、economy-and-shop.md §6）。純Luau（Roblox API不使用）。
-- サーバー（ShopService）は購入・装備・Robux 購入画面の可否をここで決める。
-- クライアント（ShopController / ResultController）はカードの表示状態をここで決める（表示だけ。最終判断はサーバー）。

local DataLogic = require("./DataLogic")
local GameConfig = require("./GameConfig")
local ProfileLogic = require("./ProfileLogic")
local ShopCatalog = require("./ShopCatalog")

local ShopLogic = {}

export type PassState = "Owned" | "NotOwned" | "Unknown"

export type EquippedState = {
	skins: { [string]: string },
	landing: string,
	title: string,
}

-- ProfileUpdated / ShopGetState の中身（ui-spec.md §5.2）
export type ProfileView = {
	reason: string,
	owned: { string },
	passes: { [string]: boolean },
	equipped: EquippedState,
	rewardAverage: number,
}

-- ショップを使えるフェーズ（ui-spec.md §2.1。属性がまだ無いときは Waiting 扱い）
function ShopLogic.isShopPhase(phase: any): boolean
	return phase == nil or phase == "Waiting" or phase == "Intermission" or phase == "Results"
end

-- 引数の商品 id（1〜64 文字の文字列）
function ShopLogic.isValidItemId(v: any): boolean
	return type(v) == "string" and #v >= 1 and #v <= ProfileLogic.ItemIdMaxLength
end

-- データが使えないときの code（ui-spec.md §5.3 #4）。読み込み中・ロック待ちは data_loading、それ以外は data_failed
function ShopLogic.dataCode(status: any): string
	if status == nil or status == "Loading" or status == "WaitingLock" then
		return "data_loading"
	end
	return "data_failed"
end

-- 購入・装備・報酬に使ってよいデータの状態か（DataLogic.canUseProfile と同じ。属性の値をそのまま渡せる）
function ShopLogic.isDataUsable(status: any): boolean
	return type(status) == "string" and DataLogic.canUseProfile(status :: any)
end

-- Game Pass の所持（キー -> 持っているか）。Owned のときだけ true。nil・false・キーが無い = 持っていない扱い
export type Passes = { [string]: boolean }
-- Game Pass の所持の3状態（キー -> 状態）。装備の判定で Unknown を「確認中」と区別するのに使う
export type PassStates = { [string]: PassState }

-- 持っているか。passes は省略できない（渡し忘れても Game Pass の物は「持っていない」になる向き。監査 中1）。
--   Game Pass の物（entry.pass）: 最初に見る。passes[entry.pass] == true のときだけ（priceCoins = 0 でも無料ではない。
--     保存データの owned に id が紛れ込んでいても見ない。所持は保存しない purchase-grant-spec.md §4.3）
--   無料の標準品: 常に所持
--   それ以外: 保存データの owned にある
-- Game Pass の物を見ない所（ZENII の購入など）でも {} を渡す
function ShopLogic.isOwned(profile: ProfileLogic.Profile, entry: ShopCatalog.ShopEntry, passes: Passes): boolean
	if entry.pass ~= nil then
		return type(passes) == "table" and passes[entry.pass] == true
	end
	return ShopCatalog.isFree(entry) or table.find(profile.owned, entry.id) ~= nil
end

-- 所持品の id（無料の標準品・持っている Game Pass の物を含む。カタログに無い id は出さない）
function ShopLogic.ownedIds(profile: ProfileLogic.Profile, passes: Passes): { string }
	local out = {}
	for _, entry in ShopCatalog.Entries do
		if ShopLogic.isOwned(profile, entry, passes) then
			table.insert(out, entry.id)
		end
	end
	return out
end

-- ZENII での購入の可否（ui-spec.md §5.3 ShopPurchase #6〜#9）。価格はカタログの値だけを使う
function ShopLogic.canPurchase(profile: ProfileLogic.Profile, itemId: any): (boolean, string, ShopCatalog.ShopEntry?)
	if not ShopLogic.isValidItemId(itemId) then
		return false, "bad_request", nil
	end
	local entry = ShopCatalog.get(itemId)
	if entry == nil or entry.pass ~= nil or entry.priceCoins <= 0 then
		return false, "not_found", nil -- 無い／Game Pass の物（ZENII では買えない）／無料の標準品（買う物ではない）
	end
	if not ShopCatalog.isListed(entry) then
		-- 効果がまだ無いカテゴリ（GameConfig.Shop.EffectReady が false。release-checklist.md I5）。
		-- ショップに出していないので売らない（持っている人の所持はそのまま）
		return false, "not_for_sale", entry
	end
	if ShopLogic.isOwned(profile, entry, {}) then -- Game Pass の物は上で断っている
		return false, "already_owned", entry
	end
	if profile.zenii < entry.priceCoins then
		return false, "insufficient", entry
	end
	return true, "ok", entry
end

-- 購入を反映する（canPurchase が ok のものだけ渡す）。新しい残高を返す
function ShopLogic.applyPurchase(profile: ProfileLogic.Profile, entry: ShopCatalog.ShopEntry): number
	profile.zenii -= entry.priceCoins
	table.insert(profile.owned, entry.id)
	return profile.zenii
end

-- Game Pass の物（entry.pass）を今売っているか: ショップに出していて（ShopCatalog.isListed）、
-- その Game Pass が売れる状態（本物の ID・granted = true。isRobuxForSale）。Game Pass でない物は false。
-- 売る前の物は、持っていても装備できず（canEquip）、装備の記録があっても付けない（equippedState。監査 074b98a【中】）
function ShopLogic.isPassItemOnSale(entry: ShopCatalog.ShopEntry): boolean
	if entry.pass == nil then
		return false
	end
	local product = ShopCatalog.getRobux(entry.pass)
	return product ~= nil and ShopCatalog.isListed(entry) and ShopLogic.isRobuxForSale(product)
end

-- 装備の可否（ui-spec.md §5.3 ShopEquip #5〜#7）。equip = false は「はずす」（スキンだけ）。
-- Game Pass の物（purchase-grant-spec.md §4.5）: はずすのは状態に関係なく ok、Owned → ok、
-- 売る前（ShopCatalog.isListed / isRobuxForSale のどちらかが false）→ "not_for_sale"（監査 4852d50【低】）、
-- Unknown → "checking"（確認中。持っていないとは言わない）、NotOwned・passStates なし → "not_owned"
function ShopLogic.canEquip(
	profile: ProfileLogic.Profile,
	itemId: any,
	equip: any,
	passStates: PassStates?
): (boolean, string, ShopCatalog.ShopEntry?)
	if not ShopLogic.isValidItemId(itemId) or (equip ~= nil and type(equip) ~= "boolean") then
		return false, "bad_request", nil
	end
	local entry = ShopCatalog.get(itemId)
	if entry == nil then
		return false, "not_found", nil
	end
	if entry.category == "Emote" then
		return false, "not_equippable", entry -- エモートは装備しない（所持していればホイールに出る）
	end
	if equip == false and entry.category ~= "Skin" then
		return false, "not_equippable", entry -- 着地エフェクト・称号ははずせない（何か1つは必ず装備）
	end
	if entry.category == "Skin" and entry.targetItemId == nil then
		return false, "not_equippable", entry
	end
	if entry.pass ~= nil then
		if equip == false then
			return true, "ok", entry -- 7a: はずすのは持っていなくてもできる
		end
		-- 売る前の物（ショップに出していない・granted = false・仮 ID）は、持っていても装備させない（監査 4852d50【低】）
		if not ShopLogic.isPassItemOnSale(entry) then
			return false, "not_for_sale", entry
		end
		local state = if passStates then passStates[entry.pass] else nil
		if state == "Owned" then
			return true, "ok", entry
		elseif state == "Unknown" then
			return false, "checking", entry
		end
		return false, "not_owned", entry
	end
	if not ShopLogic.isOwned(profile, entry, ShopLogic.passesFromStates(passStates)) then
		return false, "not_owned", entry
	end
	return true, "ok", entry
end

-- 3状態の表から、所持の表（Owned のときだけ true）を作る
function ShopLogic.passesFromStates(states: PassStates?): Passes
	local out: Passes = {}
	if states then
		for key, state in states do
			out[key] = state == "Owned"
		end
	end
	return out
end

-- 装備を反映する（canEquip が ok のものだけ渡す）。保存データが変わったら true（同じ物の再装備などは false = 保存不要）
function ShopLogic.applyEquip(profile: ProfileLogic.Profile, entry: ShopCatalog.ShopEntry, equip: boolean): boolean
	if entry.category == "Skin" then
		local target = entry.targetItemId :: string
		if equip then
			if profile.equippedSkins[target] == entry.id then
				return false
			end
			profile.equippedSkins[target] = entry.id
			return true
		elseif profile.equippedSkins[target] == entry.id then
			profile.equippedSkins[target] = nil
			return true
		end
		return false
	elseif entry.category == "Landing" then
		if profile.equippedLanding == entry.id then
			return false
		end
		profile.equippedLanding = entry.id
		return true
	elseif entry.category == "Title" then
		if profile.equippedTitle == entry.id then
			return false
		end
		profile.equippedTitle = entry.id
		return true
	end
	return false
end

-- 今の装備（保存データの値のうち、カタログにあって所持しているものだけ。それ以外は標準に戻す）。
-- 返す表から外すだけで、保存データ（profile.equippedSkins）の値は消さない（Game Pass が Unknown の間も残り、
-- Owned と確認できたら自動で戻る。purchase-grant-spec.md §4.3）。
-- Game Pass の物は、売る前（isPassItemOnSale が false）なら持っていても外す（記録は残すので、売り始めれば自動で戻る。
-- 監査 074b98a【中】。投げるときの CosmeticLogic.resolveSkin もこれを使う）
function ShopLogic.equippedState(profile: ProfileLogic.Profile, passes: Passes): EquippedState
	local function usable(entry: ShopCatalog.ShopEntry): boolean
		if entry.pass ~= nil and not ShopLogic.isPassItemOnSale(entry) then
			return false
		end
		return ShopLogic.isOwned(profile, entry, passes)
	end
	local skins = {}
	for target, id in profile.equippedSkins do
		local entry = ShopCatalog.get(id)
		if entry and entry.category == "Skin" and entry.targetItemId == target and usable(entry) then
			skins[target] = id
		end
	end
	local function pick(id: string, category: ShopCatalog.Category, default: string): string
		local entry = ShopCatalog.get(id)
		if entry and entry.category == category and usable(entry) then
			return id
		end
		return default
	end
	return {
		skins = skins,
		landing = pick(profile.equippedLanding, "Landing", ProfileLogic.DefaultLanding),
		title = pick(profile.equippedTitle, "Title", ProfileLogic.DefaultTitle),
	}
end

-- 「あと約Nラウンド」の平均（ui-spec.md §2.4.2）: 5ラウンド以上遊んだら max(25, 直近の平均)、それ以外は 25
function ShopLogic.rewardAverage(profile: ProfileLogic.Profile): number
	local cfg = GameConfig.Shop
	local base = cfg.RewardAverageBase
	local recent = profile.recentRewards
	if profile.roundsPlayed < cfg.RewardAverageMinRounds or #recent == 0 then
		return base
	end
	local sum = 0
	for _, v in recent do
		sum += v
	end
	return math.max(base, sum / #recent)
end

-- 不足分を何ラウンドで稼げるか（切り上げ）。0 以下なら 0
function ShopLogic.roundsToAfford(shortfall: number, average: number?): number
	local avg = average or GameConfig.Shop.RewardAverageBase
	if not (avg > 0) then
		avg = GameConfig.Shop.RewardAverageBase
	end
	if not (shortfall > 0) then
		return 0
	end
	return math.ceil(shortfall / avg)
end

-- 「あと約Nラウンド」の文言
function ShopLogic.roundsText(shortfall: number, average: number?): string
	local n = ShopLogic.roundsToAfford(shortfall, average)
	if n > GameConfig.Shop.RoundsToAffordCap then
		return `あと約{GameConfig.Shop.RoundsToAffordCap}ラウンド以上`
	end
	return `あと約{n}ラウンド`
end

-- ProfileUpdated の中身（ui-spec.md §5.2）
function ShopLogic.profileView(profile: ProfileLogic.Profile, reason: string, passes: Passes): ProfileView
	return {
		reason = reason,
		owned = ShopLogic.ownedIds(profile, passes),
		passes = if type(passes) == "table" then passes else {},
		equipped = ShopLogic.equippedState(profile, passes),
		rewardAverage = ShopLogic.rewardAverage(profile),
	}
end

-- 結果画面の「もうすぐ買える」（ui-spec.md §3.2）: 持っていない ZENII 商品のうち、価格 − 所持 が一番小さい物
-- （Game Pass の物は ZENII で買えないので出さない。ショップに出していない物も出さない）
function ShopLogic.nextTarget(owned: { string }, zenii: number): ShopCatalog.ShopEntry?
	local best: ShopCatalog.ShopEntry? = nil
	for _, entry in ShopCatalog.Entries do
		if entry.pass == nil and entry.priceCoins > 0 and ShopCatalog.isListed(entry) and not table.find(owned, entry.id) then
			if best == nil or entry.priceCoins - zenii < best.priceCoins - zenii then
				best = entry
			end
		end
	end
	return best
end

---------------------------------------------------------------------------
-- Robux 商品
---------------------------------------------------------------------------

-- 売れる状態か（本物の ID があり、付与の処理もある）。そうでなければ「準備中」
function ShopLogic.isRobuxForSale(product: ShopCatalog.RobuxProduct, id: any?): boolean
	local realId = if id == nil then product.idOf() else id
	return product.granted and type(realId) == "number" and realId > 0 and realId == math.floor(realId)
end

export type PromptContext = {
	phase: any,
	dataStatus: any, -- DataStatus 属性の値
	canSave: boolean, -- DataStore に保存できる（Developer Product の ProcessReceipt に必要）
	doublePass: PassState, -- 2倍パスの所持（MonetizationService）
	canPromptBoost: boolean, -- MonetizationService.canPromptBoost
	ownsPass: boolean?, -- その Game Pass を持っているか（2倍パス以外。わからないなら nil）
	productId: number?, -- テスト用に ID を差し替える（nil = GameConfig の値）
}

-- ShopPromptRobux の判定（ui-spec.md §5.3 ShopPromptRobux）。"ok" なら購入画面を出してよい
function ShopLogic.robuxPromptCode(key: any, ctx: PromptContext): string
	local product = ShopCatalog.getRobux(key)
	if product == nil then
		return "bad_request"
	end
	if not ShopLogic.isShopPhase(ctx.phase) then
		return "phase"
	end
	if not ShopLogic.isDataUsable(ctx.dataStatus) then
		return ShopLogic.dataCode(ctx.dataStatus)
	end
	if not ShopLogic.isRobuxForSale(product, ctx.productId) or not ShopCatalog.isRobuxListed(product) then
		return "not_for_sale" -- 限定スキンはスキンの効果ができるまで売らない（release-checklist.md I5）
	end
	if product.key == "double_pass" then
		if ctx.doublePass == "Owned" then
			return "already_owned"
		elseif ctx.doublePass == "Unknown" then
			return "checking"
		end
	elseif product.kind == "GamePass" then
		if ctx.ownsPass == true then
			return "already_owned"
		elseif ctx.ownsPass == nil then
			return "checking"
		end
	end
	if product.key == "boost_30m" then
		if ctx.doublePass == "Owned" then
			return "has_double_pass"
		elseif ctx.doublePass == "Unknown" then
			return "checking"
		end
		if not ctx.canPromptBoost then
			-- データは使えるが DataStore に保存できない（Studio のメモリだけ等）。ProcessReceipt が付与できない
			return "not_for_sale"
		end
	elseif product.kind == "Product" and not ctx.canSave then
		return "not_for_sale"
	end
	return "ok"
end

---------------------------------------------------------------------------
-- クライアントの表示状態（表示だけ。最終判断はサーバー）
---------------------------------------------------------------------------

-- Game Pass のカード（2倍パス ui-spec.md §2.6.1、ネオンスキンセット purchase-grant-spec.md §4.2）。
-- 知らないキー・Game Pass でないキーは "Preparing"（売らない）
export type PassCardState = "Purchased" | "Preparing" | "Unavailable" | "Checking" | "Buy"
function ShopLogic.passCardState(key: any, passState: any, dataStatus: any, productId: any?): PassCardState
	local product = ShopCatalog.getRobux(key)
	if product == nil or product.kind ~= "GamePass" then
		return "Preparing"
	end
	if passState == "Owned" then
		return "Purchased"
	end
	if not ShopLogic.isRobuxForSale(product, productId) then
		return "Preparing"
	end
	if not ShopLogic.isDataUsable(dataStatus) then
		return "Unavailable"
	end
	if passState ~= "NotOwned" then
		return "Checking" -- Unknown・属性がまだ無い
	end
	return "Buy"
end

-- 2倍パスのカード（passCardState("double_pass", ...) と同じ。前からある名前）
function ShopLogic.doublePassCardState(passState: any, dataStatus: any, productId: any?): PassCardState
	return ShopLogic.passCardState("double_pass", passState, dataStatus, productId)
end

-- 30分ブーストのカード（ui-spec.md §2.6.2）。2倍パス所持者には出さない（Hidden）。
-- 2倍パスの所持を確認中（Unknown）のあいだは「確認中…」で押せない
export type BoostCardState = "Hidden" | "Preparing" | "Unavailable" | "Checking" | "Buy" | "Extend"
function ShopLogic.boostCardState(
	passState: any,
	canBuyBoost: any,
	dataStatus: any,
	remaining: number,
	productId: any?
): BoostCardState
	local product = ShopCatalog.getRobux("boost_30m") :: ShopCatalog.RobuxProduct
	if passState == "Owned" then
		return "Hidden"
	end
	if not ShopLogic.isRobuxForSale(product, productId) then
		return "Preparing"
	end
	if not ShopLogic.isDataUsable(dataStatus) then
		return "Unavailable"
	end
	if passState ~= "NotOwned" then
		return "Checking" -- Unknown（属性がまだ無いときも）
	end
	if canBuyBoost ~= true then
		-- 所持なしと確認済みなのに買えない: Studio のメモリだけ（保存できないので付与できない）は使えない、
		-- それ以外は CanBuyBoost の属性がまだ届いていないだけ
		return if dataStatus == "Loaded" then "Checking" else "Unavailable"
	end
	return if remaining > 0 then "Extend" else "Buy"
end

-- ZENII 商品のカード（ui-spec.md §2.4.2。優先順位: 使えない ＞ 処理中 ＞ 装備中 ＞ 所持 ＞ 買える／不足）。
-- Game Pass の物（ネオンスキン。purchase-grant-spec.md §4.2）は所持を passState（その Game Pass の3状態）だけで決め、
-- 持っていなければ 売っていない（仮 ID・付与処理なし）→ "Preparing" ＞ Unknown・未着 → "Checking" ＞ NotOwned → "Limited"。
-- owned（ProfileUpdated の所持一覧）に id があっても Game Pass の物は見ない
export type ItemCardState = "Unavailable" | "Processing" | "Equipped" | "Owned" | "Buy" | "Short" | "Limited" | "Checking" | "Preparing"
function ShopLogic.itemCardState(
	entry: ShopCatalog.ShopEntry,
	owned: { string },
	equipped: EquippedState?,
	zenii: number?,
	dataUsable: boolean,
	processing: boolean,
	passState: any?,
	passProductId: any?
): ItemCardState
	if not dataUsable then
		return "Unavailable"
	end
	if processing then
		return "Processing"
	end
	local isOwned
	if entry.pass ~= nil then
		isOwned = passState == "Owned"
		if not isOwned then
			local product = ShopCatalog.getRobux(entry.pass)
			if product == nil or not ShopLogic.isRobuxForSale(product, passProductId) then
				return "Preparing"
			end
			return if passState == "NotOwned" then "Limited" else "Checking"
		end
	else
		isOwned = ShopCatalog.isFree(entry) or table.find(owned, entry.id) ~= nil
	end
	if isOwned and entry.pass ~= nil and not ShopLogic.isPassItemOnSale(entry) then
		return "Preparing" -- 売る前のパス物は、持っていても装備ボタンを出さない
	end
	if isOwned then
		local eq = equipped
		if eq then
			if
				(entry.category == "Skin" and eq.skins[entry.targetItemId or ""] == entry.id)
				or (entry.category == "Landing" and eq.landing == entry.id)
				or (entry.category == "Title" and eq.title == entry.id)
			then
				return "Equipped"
			end
		end
		return "Owned"
	end
	return if (zenii or 0) >= entry.priceCoins then "Buy" else "Short"
end

return ShopLogic
