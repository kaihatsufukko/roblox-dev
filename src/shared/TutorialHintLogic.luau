--!strict
-- Playing 中の状況ヒントの判定（docs/tutorial-spec.md §7）。純Luau（乱数・Roblox API なし。Lune でテスト）。
-- クライアント（TutorialHintController）が出来事を note* で知らせ、0.2秒ごとと出来事の直後に decide を呼ぶ。
-- 何もサーバーに送らない。数えた回数はセッション中だけ（保存しない）。
--
--   H1 何もしないで10秒 / H2 チャージしていない / H3 はじめて場外にされた / H4 はじめて自分で落ちた
--   H5 はじめて物を拾った（物ごと）/ H6 拾っていない / H7 はじめて場外にした
--
-- 出来事（H3・H4・H5・H7）は次の decide で使うか捨てる（ためない）。
-- 仕様との違い（理由）: H3・H4 は「ラグドール中」「チャージ中」でも出す。場外の瞬間はクライアントの Ragdolled 属性が
-- まだ true のことがあり（サーバーは場外で起こすが属性の届くのが位置より遅れる）、止めると H3 が出なくなるため。
-- それ以外の止める条件（Playing 以外・不参加・観戦・残り10秒・GO 直後・1ラウンドの上限）は H3・H4 にも効く。

local GameConfig = require("./GameConfig")

local TutorialHintLogic = {}

export type HintId = "H1" | "H2" | "H3" | "H4" | "H5" | "H6" | "H7"

-- 同じ瞬間に2つ満たしたときの優先順（§7.2）
TutorialHintLogic.Priority = { "H3", "H4", "H7", "H5", "H1", "H6", "H2" } :: { string }

-- セッションの回数上限
TutorialHintLogic.Limits = { H1 = 2, H2 = 1, H3 = 1, H4 = 1, H5 = 4, H6 = 1, H7 = 1 } :: { [string]: number }

-- 15秒の間隔・ラグドール中・チャージ中を無視して出してよい（出ているものは入れ替え）
local URGENT = { H3 = true, H4 = true } :: { [string]: boolean }

export type Facts = {
	phase: string?, -- Shared の RoundPhase
	participant: boolean, -- RoundParticipant == true
	spectator: boolean, -- RoundSpectator == true
	lastSpurt: boolean, -- LastSpurt == true
	ragdolled: boolean, -- Ragdolled == true
	charging: boolean, -- ThrowController.isCharging()
	itemsOnField: number, -- Workspace.RuntimeItems の物の数
}

export type State = {
	enabled: boolean, -- ヒントを出す人か（§2.4 の判定、または目次でオン）
	roundsDone: number, -- 参加したラウンドの数（Playing が終わったとき参加していた回数）
	counts: { [string]: number }, -- ヒントごとに出した回数
	pickedShown: { [string]: boolean }, -- H5 を出した物
	everPicked: boolean, -- このセッションで1回でも拾った
	throws: number, -- このセッションで受け付けた投げ（CooldownEndsAt が変わった回数）
	weakThrows: number,
	goodThrow: boolean,
	playingSince: number?, -- このラウンドの GO の時刻（Playing 中だけ）
	lastThrowAt: number?, -- 最後に受け付けた投げの時刻
	idleShownAt: number?, -- 最後に H1 を出した時刻（出したらまた数え直す）
	roundShown: number, -- このラウンドで出した数
	lastShownAt: number?,
	showingUntil: number?, -- 今出ているヒントが消える時刻
	pending: { [string]: any }, -- 次の decide で使う出来事（H3/H4/H7 = true、H5 = 物の id）
}

function TutorialHintLogic.new(enabled: boolean?): State
	return {
		enabled = enabled ~= false,
		roundsDone = 0,
		counts = {},
		pickedShown = {},
		everPicked = false,
		throws = 0,
		weakThrows = 0,
		goodThrow = false,
		playingSince = nil,
		lastThrowAt = nil,
		idleShownAt = nil,
		roundShown = 0,
		lastShownAt = nil,
		showingUntil = nil,
		pending = {},
	}
end

local cfg = GameConfig.Tutorial

local function underLimit(state: State, id: string): boolean
	return (state.counts[id] or 0) < TutorialHintLogic.Limits[id]
end

-- GO（Playing になった）
function TutorialHintLogic.startRound(state: State, now: number)
	state.playingSince = now
	state.lastThrowAt = nil
	state.idleShownAt = nil
	state.roundShown = 0
	state.pending = {}
end

-- Playing が終わった。participated = そのラウンドに参加していた
function TutorialHintLogic.endRound(state: State, participated: boolean)
	if participated and state.playingSince ~= nil then
		state.roundsDone += 1
	end
	state.playingSince = nil
	state.pending = {}
end

-- サーバーが投げを受け付けた（CooldownEndsAt が変わった）。alpha = 離したときのチャージ率（表示用の値）
function TutorialHintLogic.noteThrow(state: State, alpha: number, now: number)
	state.throws += 1
	state.lastThrowAt = now
	if alpha ~= alpha then
		return
	end
	if alpha >= cfg.GoodChargeAlpha then
		state.goodThrow = true
	elseif alpha < cfg.WeakChargeAlpha then
		state.weakThrows += 1
	end
end

-- 自分の位置が場外になった（false -> true）。lastRagdollAt = 最後に Ragdolled が true になった時刻
function TutorialHintLogic.noteRingOut(state: State, now: number, lastRagdollAt: number?)
	if lastRagdollAt ~= nil and now - lastRagdollAt <= GameConfig.Hit.RingOutCreditWindow then
		state.pending.H3 = true
	end
end

function TutorialHintLogic.noteSelfFall(state: State)
	state.pending.H4 = true
end

function TutorialHintLogic.noteScoredRingOut(state: State)
	state.pending.H7 = true
end

function TutorialHintLogic.notePickup(state: State, itemId: any)
	state.everPicked = true
	if type(itemId) == "string" and not state.pickedShown[itemId] then
		state.pending.H5 = itemId
	end
end

-- 目次の「ヒントを出す」
function TutorialHintLogic.setEnabled(state: State, on: boolean)
	state.enabled = on
end

-- 今の条件で満たしているヒント（優先順の前から）
local function candidates(state: State, facts: Facts, now: number): { string }
	local list = {}
	local since = state.playingSince :: number
	for _, id in TutorialHintLogic.Priority do
		if not underLimit(state, id) then
			continue
		end
		local ok = false
		if id == "H3" or id == "H4" or id == "H7" then
			ok = state.pending[id] == true
		elseif id == "H5" then
			ok = type(state.pending.H5) == "string"
		elseif id == "H1" then
			if state.throws < cfg.IdleHintStopThrows then
				local ref = math.max(since, state.lastThrowAt or since, state.idleShownAt or since)
				ok = now - ref >= cfg.IdleHintSeconds
			end
		elseif id == "H6" then
			ok = not state.everPicked and now - since >= cfg.PickupHintSeconds and facts.itemsOnField >= 1
		elseif id == "H2" then
			ok = not state.goodThrow and state.weakThrows >= cfg.WeakChargeCount
		end
		if ok then
			table.insert(list, id)
		end
	end
	return list
end

-- 出すヒントを決める。出すなら (id, 引数) を返し、出したことを state に記録する（回数・時刻）。
-- 引数は H5 の物の id だけ。出来事（pending）は使っても使わなくても消す（ためない）
function TutorialHintLogic.decide(state: State, facts: Facts, now: number): (string?, any)
	local since = state.playingSince
	local list: { string } = {}
	local blocked = not state.enabled
		or state.roundsDone >= cfg.HintRounds
		or facts.phase ~= "Playing"
		or since == nil
		or not facts.participant
		or facts.spectator
		or facts.lastSpurt
		or now - (since :: number) < cfg.GoQuietSeconds
		or state.roundShown >= cfg.HintMaxPerRound
	if not blocked then
		list = candidates(state, facts, now)
	end
	local pickedItem = state.pending.H5
	state.pending = {}
	if #list == 0 then
		return nil, nil
	end
	local showing = state.showingUntil ~= nil and now < (state.showingUntil :: number)
	local tooSoon = state.lastShownAt ~= nil and now - (state.lastShownAt :: number) < cfg.HintGap
	local busy = facts.ragdolled or facts.charging
	for _, id in list do
		if URGENT[id] or not (showing or tooSoon or busy) then
			state.counts[id] = (state.counts[id] or 0) + 1
			state.roundShown += 1
			state.lastShownAt = now
			state.showingUntil = now + cfg.HintSeconds
			if id == "H1" then
				state.idleShownAt = now
			end
			if id == "H5" then
				state.pickedShown[pickedItem] = true
				return id, pickedItem
			end
			return id, nil
		end
	end
	return nil, nil
end

return TutorialHintLogic
