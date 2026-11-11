--!strict
-- ショップの Remote（docs/ui-spec.md §5）。判定は ShopLogic（純Luau、Lune でテスト）。
--
--   ShopPurchase    (RemoteFunction) itemId -> { ok, code, itemId?, balance? }      ZENII で買う
--   ShopEquip       (RemoteFunction) itemId, equip? -> { ok, code, equipped? }       装備する／はずす
--   ShopPromptRobux (RemoteFunction) productKey -> { ok, code }                      Robux の購入画面を出す
--   ShopGetState    (RemoteFunction) -> ProfileView?                                 今の所持・装備（取りこぼし対策）
--   ProfileUpdated  (RemoteEvent S->C) ProfileView                                   所持・装備が変わった
--
-- 決まり:
--   - クライアントから受け取るのは商品 id（と equip の true/false）だけ。価格・残高・所持は
--     サーバーの ShopCatalog と保存データだけで決める（ui-spec.md §2.7、game-spec.md §11）
--   - どの Remote も最初に RemoteGuard.allow でレート制限。超えたら { ok = false, code = "rate_limited" }
--   - Countdown / Playing 中は断る（phase）。データが使えない（読み込み中・失敗）ときも断る（data_loading / data_failed）
--   - 1人の購入・装備は1つずつ（busy）。処理の途中でエラーが出ても guarded が busy を外す
--   - DataStore は待たない。変わったら DataService.markDirty で印を付けるだけ（FlushInterval 秒ごとにまとめて保存）。
--     同じ物の再装備など変わっていなければ印も付けない
--   - Robux 商品は購入画面を出すだけ。付与は MonetizationService（ProcessReceipt / PromptGamePassPurchaseFinished）

local MarketplaceService = game:GetService("MarketplaceService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local GameConfig = require(Shared:WaitForChild("GameConfig"))
local ShopCatalog = require(Shared:WaitForChild("ShopCatalog"))
local ShopLogic = require(Shared:WaitForChild("ShopLogic"))

local DataService = require(script.Parent.DataService)
local MonetizationService = require(script.Parent.MonetizationService)
local RemoteGuard = require(script.Parent.RemoteGuard)
local Remotes = require(script.Parent.Remotes)
local SessionDataService = require(script.Parent.SessionDataService)

local ShopService = {}

local limits = GameConfig.RateLimits
local profileUpdated: RemoteEvent
local busy: { [Player]: boolean } = {}

type Reply = { [string]: any }

local function fail(code: string, extra: Reply?): Reply
	local r: Reply = extra or {}
	r.ok = false
	r.code = code
	return r
end

local function phaseOk(): boolean
	return ShopLogic.isShopPhase(Shared:GetAttribute("RoundPhase"))
end

-- Game Pass の所持（Owned のときだけ true。所持は保存データではなく MonetizationService のキャッシュ）
-- （RewardService の称号の表示にも使う。待たない）
local function passesOf(player: Player): ShopLogic.Passes
	return ShopLogic.passesFromStates(MonetizationService.passStates(player))
end
ShopService.passesOf = passesOf

-- 所持・装備をクライアントに送る（データが使えないときは送らない）
function ShopService.pushProfile(player: Player, reason: string)
	local profile = SessionDataService.get(player)
	if profile and player.Parent == Players and profileUpdated then
		profileUpdated:FireClient(player, ShopLogic.profileView(profile, reason, passesOf(player)))
	end
end

-- OnServerInvoke の中身を pcall で包む（エラーでもクライアントを待たせず、busy も外れるように）
local function guarded(name: string, handler: (Player, ...any) -> Reply?): (Player, ...any) -> Reply?
	return function(player: Player, ...: any): Reply?
		if not RemoteGuard.allow(player, name, (limits :: any)[name]) then
			return if name == "ShopGetState" then nil else fail("rate_limited")
		end
		local wasBusy = busy[player] == true
		local ok, result = pcall(handler, player, ...)
		if not wasBusy then
			-- このハンドラーの前に busy でなかったなら、途中でエラーが出ても必ず外す
			-- （"busy" で断った呼び出しは、処理中の別の呼び出しの busy を外さない）
			busy[player] = nil
		end
		if not ok then
			warn(`[ShopService] {name} でエラー {player.UserId}: {result}`)
			return if name == "ShopGetState" then nil else fail("bad_request")
		end
		return result
	end
end

local function onPurchase(player: Player, itemId: any): Reply
	if not ShopLogic.isValidItemId(itemId) then
		RemoteGuard.reject(player, "ShopPurchase", "bad_request")
		return fail("bad_request")
	end
	if not phaseOk() then
		return fail("phase")
	end
	local profile = SessionDataService.get(player)
	if not profile then
		return fail(ShopLogic.dataCode(SessionDataService.status(player)))
	end
	-- Robux の購入（ZENIIパック）を付与して保存の結果を待っている間も断る（保存失敗の取り消しで残高が合わなくなるため。
	-- purchase-grant-spec.md §2.4）
	if busy[player] or MonetizationService.isGranting(player) then
		return fail("busy")
	end
	busy[player] = true
	local ok, code, entry = ShopLogic.canPurchase(profile, itemId)
	local reply: Reply
	if ok and entry then
		local balance = SessionDataService.applyPurchase(player, entry)
		if balance == nil then
			reply = fail(ShopLogic.dataCode(SessionDataService.status(player)))
		else
			ShopService.pushProfile(player, "purchase")
			DataService.markDirty(player)
			reply = { ok = true, code = "ok", itemId = entry.id, balance = balance }
		end
	else
		if code == "not_found" then
			RemoteGuard.reject(player, "ShopPurchase", "not_found")
		end
		reply = fail(code, { itemId = itemId, balance = profile.zenii })
	end
	busy[player] = nil
	return reply
end

local function onEquip(player: Player, itemId: any, equip: any): Reply
	if not ShopLogic.isValidItemId(itemId) or (equip ~= nil and type(equip) ~= "boolean") then
		RemoteGuard.reject(player, "ShopEquip", "bad_request")
		return fail("bad_request")
	end
	if not phaseOk() then
		return fail("phase")
	end
	local profile = SessionDataService.get(player)
	if not profile then
		return fail(ShopLogic.dataCode(SessionDataService.status(player)))
	end
	if busy[player] then
		return fail("busy")
	end
	busy[player] = true
	local wantEquip = equip ~= false
	-- Game Pass の物（ネオンスキン）は所持のキャッシュだけを見る（待たない。Unknown なら "checking" で、裏で確認し直す）
	local states = MonetizationService.passStates(player)
	local ok, code, entry = ShopLogic.canEquip(profile, itemId, wantEquip, states)
	local reply: Reply
	local applied, changed = false, false
	if ok and entry then
		applied, changed = SessionDataService.applyEquip(player, entry, wantEquip)
	end
	if ok and entry and applied then
		ShopService.pushProfile(player, "equip")
		if changed then
			DataService.markDirty(player)
		end
		reply = { ok = true, code = "ok", itemId = entry.id, equipped = ShopLogic.equippedState(profile, ShopLogic.passesFromStates(states)) }
	else
		reply = fail(if ok then ShopLogic.dataCode(SessionDataService.status(player)) else code, { itemId = itemId })
	end
	busy[player] = nil
	return reply
end

local function onPromptRobux(player: Player, key: any): Reply
	local product = ShopCatalog.getRobux(key)
	if product == nil then
		RemoteGuard.reject(player, "ShopPromptRobux", "bad_request")
		return fail("bad_request")
	end
	-- 2倍パス以外の Game Pass（ネオンスキンセット）: Owned → true、NotOwned → false、Unknown → nil（"checking"）
	local ownsPass: boolean? = nil
	if product.kind == "GamePass" and product.key ~= "double_pass" then
		local s = MonetizationService.passStateFor(player, product.key)
		ownsPass = if s == "Owned" then true elseif s == "NotOwned" then false else nil
	end
	local code = ShopLogic.robuxPromptCode(key, {
		phase = Shared:GetAttribute("RoundPhase"),
		dataStatus = SessionDataService.status(player),
		canSave = DataService.canSave(player),
		doublePass = MonetizationService.passState(player),
		canPromptBoost = MonetizationService.canPromptBoost(player),
		ownsPass = ownsPass,
	})
	if code ~= "ok" then
		return fail(code)
	end
	local id = product.idOf()
	local ok, err = pcall(function()
		if product.kind == "GamePass" then
			MarketplaceService:PromptGamePassPurchase(player, id)
		else
			MarketplaceService:PromptProductPurchase(player, id)
		end
	end)
	if not ok then
		warn(`[ShopService] 購入画面を出せませんでした {player.UserId} {product.key}: {err}`)
		return fail("not_for_sale")
	end
	return { ok = true, code = "ok" }
end

local function onGetState(player: Player): Reply?
	local profile = SessionDataService.get(player)
	if not profile then
		return nil
	end
	return ShopLogic.profileView(profile, "load", passesOf(player)) :: any
end

local function onPlayerAdded(player: Player)
	player:GetAttributeChangedSignal("DataStatus"):Connect(function()
		if ShopLogic.isDataUsable(player:GetAttribute("DataStatus")) then
			ShopService.pushProfile(player, "load")
		end
	end)
end

function ShopService.start()
	profileUpdated = Remotes.event("ProfileUpdated")
	Remotes.func("ShopPurchase").OnServerInvoke = guarded("ShopPurchase", onPurchase)
	Remotes.func("ShopEquip").OnServerInvoke = guarded("ShopEquip", onEquip)
	Remotes.func("ShopPromptRobux").OnServerInvoke = guarded("ShopPromptRobux", onPromptRobux)
	Remotes.func("ShopGetState").OnServerInvoke = guarded("ShopGetState", onGetState)

	for _, p in Players:GetPlayers() do
		onPlayerAdded(p)
	end
	Players.PlayerAdded:Connect(onPlayerAdded)
	Players.PlayerRemoving:Connect(function(player)
		busy[player] = nil
	end)
	MonetizationService.onPassChanged(function(player)
		ShopService.pushProfile(player, "robux")
	end)
	MonetizationService.onRobuxGranted(function(player, info)
		if info.kind ~= "pass" then -- Game Pass は onPassChanged で送る
			ShopService.pushProfile(player, "robux")
		end
	end)
end

return ShopService
