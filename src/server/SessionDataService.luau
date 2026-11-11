--!strict
-- セッション中（メモリ上）のプレイヤーデータ。読み込み・保存は DataService が行い、ここに attach する。
-- 報酬・購入は get() が返すプロフィールだけに書く。読み込み中・読み込み失敗（DataLogic.canUseProfile が false）の
-- プレイヤーは get() が nil を返すので、報酬・購入は止まる。
--
-- Player の属性（表示用）:
--   Zenii          所持 ZENII
--   BoostExpiresAt 30分ブーストの期限（os.time。0 = なし）
--   DataStatus     DataLogic.Status（"Failed" / "Lost" なら再接続を促す。"WaitingLock" は自動で読み込むまで待つ）

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local DataLogic = require(Shared:WaitForChild("DataLogic"))
local MonetizationLogic = require(Shared:WaitForChild("MonetizationLogic"))
local ProfileLogic = require(Shared:WaitForChild("ProfileLogic"))
local RewardLogic = require(Shared:WaitForChild("RewardLogic"))
local ShopCatalog = require(Shared:WaitForChild("ShopCatalog"))
local ShopLogic = require(Shared:WaitForChild("ShopLogic"))

local SessionDataService = {}

type Entry = { profile: ProfileLogic.Profile?, status: DataLogic.Status }

local entries: { [Player]: Entry } = {}

local function publish(player: Player, entry: Entry)
	player:SetAttribute("DataStatus", entry.status)
	local profile = entry.profile
	if profile and DataLogic.canUseProfile(entry.status) then
		player:SetAttribute("Zenii", profile.zenii)
		player:SetAttribute("BoostExpiresAt", profile.boostExpiresAt)
	end
end

-- 読み込み開始（プロフィールはまだない）
function SessionDataService.beginLoading(player: Player)
	local entry: Entry = { profile = nil, status = "Loading" }
	entries[player] = entry
	publish(player, entry)
end

-- 読み込み結果をつなぐ。Failed のときは profile = nil
function SessionDataService.attach(player: Player, profile: ProfileLogic.Profile?, status: DataLogic.Status)
	local entry: Entry = { profile = profile, status = status }
	entries[player] = entry
	publish(player, entry)
end

function SessionDataService.setStatus(player: Player, status: DataLogic.Status)
	local entry = entries[player]
	if entry then
		entry.status = status
		publish(player, entry)
	end
end

function SessionDataService.status(player: Player): DataLogic.Status?
	local entry = entries[player]
	return if entry then entry.status else nil
end

-- 報酬・購入に使ってよいプロフィール（読み込み中・失敗中は nil）
function SessionDataService.get(player: Player): ProfileLogic.Profile?
	local entry = entries[player]
	if entry and entry.profile and DataLogic.canUseProfile(entry.status) then
		return entry.profile
	end
	return nil
end

-- DataService が保存するときに使う（状態の判定は DataService 側）
function SessionDataService.getForSave(player: Player): ProfileLogic.Profile?
	local entry = entries[player]
	return if entry then entry.profile else nil
end

function SessionDataService.detach(player: Player)
	entries[player] = nil
end

-- 報酬を加算して新しい残高を返す。プロフィールが使えないときは nil（付与しない）
function SessionDataService.applyReward(player: Player, breakdown: RewardLogic.RewardBreakdown, day: number): number?
	local profile = SessionDataService.get(player)
	if not profile then
		return nil
	end
	local balance = ProfileLogic.applyReward(profile, breakdown, day)
	player:SetAttribute("Zenii", balance)
	return balance
end

-- 2倍パスの所持が「わからない」まま渡したラウンドの差額を貯める（上限あり）。プロフィールが使えないときは何もしない
function SessionDataService.addPendingPassBonus(player: Player, amount: number)
	local profile = SessionDataService.get(player)
	if profile then
		ProfileLogic.addPendingPassBonus(profile, amount)
	end
end

-- 貯めた差額を精算する（Owned なら ZENII に足す、NotOwned なら捨てる、Unknown なら何もしない）。
-- 足した額と、書き換えたか（保存が必要か）を返す。プロフィールが使えない（読み込み中・Failed・WaitingLock など）ときは何もしない
function SessionDataService.settlePendingPassBonus(player: Player, state: MonetizationLogic.PassState): (number, boolean)
	local profile = SessionDataService.get(player)
	if not profile then
		return 0, false
	end
	local granted, changed = MonetizationLogic.settlePendingPassBonus(profile, state)
	if granted > 0 then
		player:SetAttribute("Zenii", profile.zenii)
	end
	return granted, changed
end

-- 30分ブーストの購入を付与する（延長＋PurchaseId の記録）。取り消し用の情報を返す。
-- プロフィールが使えないときは nil。保存と結果の判定は呼ぶ側（MonetizationService.processReceipt）
function SessionDataService.applyBoostPurchase(
	player: Player,
	purchaseId: string,
	now: number
): MonetizationLogic.PurchaseUndo?
	local profile = SessionDataService.get(player)
	if not profile then
		return nil
	end
	local expires, undo = MonetizationLogic.applyBoostPurchase(profile, purchaseId, now)
	player:SetAttribute("BoostExpiresAt", expires)
	return undo
end

-- ZENII での購入を反映する（判定は ShopService が ShopLogic.canPurchase で済ませておく）。新しい残高。
-- プロフィールが使えないときは nil（何もしない）
function SessionDataService.applyPurchase(player: Player, entry: ShopCatalog.ShopEntry): number?
	local profile = SessionDataService.get(player)
	if not profile then
		return nil
	end
	local balance = ShopLogic.applyPurchase(profile, entry)
	player:SetAttribute("Zenii", balance)
	return balance
end

-- 装備を反映する。プロフィールが使えないときは false。2つ目は保存データが変わったか（変わっていなければ保存不要）
function SessionDataService.applyEquip(player: Player, entry: ShopCatalog.ShopEntry, equip: boolean): (boolean, boolean)
	local profile = SessionDataService.get(player)
	if not profile then
		return false, false
	end
	return true, ShopLogic.applyEquip(profile, entry, equip)
end

-- applyBoostPurchase の取り消し（保存に失敗したとき）
function SessionDataService.undoBoostPurchase(player: Player, undo: MonetizationLogic.PurchaseUndo)
	local entry = entries[player]
	local profile = if entry then entry.profile else nil
	if not profile then
		return
	end
	MonetizationLogic.undoBoostPurchase(profile, undo)
	if player.Parent then
		player:SetAttribute("BoostExpiresAt", profile.boostExpiresAt)
	end
end

return SessionDataService
