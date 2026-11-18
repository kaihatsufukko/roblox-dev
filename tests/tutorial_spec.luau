--!strict
-- 遊び方表示（docs/tutorial-spec.md §13.2〜§13.5）: TutorialLogic / TutorialHintLogic / TutorialText / UiAssets
-- 保存データ（T1〜T8・T30）は data_spec、設定（T28）は config_spec

local GameConfig = require("../src/shared/GameConfig")
local H = require("./harness")
local ThrowConfig = require("../src/shared/ThrowConfig")
local TutorialHintLogic = require("../src/shared/TutorialHintLogic")
local TutorialLogic = require("../src/shared/TutorialLogic")
local TutorialText = require("../src/shared/TutorialText")
local UiAssets = require("../src/shared/UiAssets")
local fs = require("@lune/fs")

local NAN = 0 / 0
local KINDS = { "Pc", "Touch", "Gamepad" }

-- Playing 中・参加中で、止める条件が何もない facts
local function F(over: { [string]: any }?): TutorialHintLogic.Facts
	local f: { [string]: any } = {
		phase = "Playing",
		participant = true,
		spectator = false,
		lastSpurt = false,
		ragdolled = false,
		charging = false,
		itemsOnField = 0,
	}
	for k, v in over or {} do
		f[k] = v
	end
	return f :: any
end

local function playing(): TutorialHintLogic.State
	local s = TutorialHintLogic.new(true)
	TutorialHintLogic.startRound(s, 0)
	return s
end

-- スペースを除いた文字数
local function len(text: string): number
	local stripped = string.gsub(string.gsub(text, " ", ""), "　", "")
	return utf8.len(stripped) or #stripped
end

-- 文に分ける（。！!？? の後ろで区切る）
local function sentences(text: string): { string }
	local out = {}
	local cur = ""
	for _, code in utf8.codes(text) do
		local ch = utf8.char(code)
		cur ..= ch
		if ch == "。" or ch == "！" or ch == "!" or ch == "？" or ch == "?" then
			table.insert(out, cur)
			cur = ""
		end
	end
	if len(cur) > 0 then
		table.insert(out, cur)
	end
	return out
end

-- 画面に出るすべての文言
local function allTexts(): { string }
	local list = {}
	local function add(t: string?)
		if t and t ~= "" then
			table.insert(list, t)
		end
	end
	for n = 1, TutorialText.CardCount do
		for _, kind in KINDS do
			local c = TutorialText.card(n, kind)
			add(c.title)
			for _, b in c.body do
				add(b)
			end
			add(c.tiers)
			add(c.small)
			add(c.footer)
			add(c.controlSub)
			if c.control then
				add(c.control.text)
			end
			for _, r in c.rows or {} do
				add(r.name)
				add(r.line)
				add(r.uses)
			end
		end
	end
	for _, id in TutorialText.HintIds do
		for _, kind in KINDS do
			if id == "H5" then
				for _, item in ThrowConfig.ItemOrder do
					add(TutorialText.hint(id, kind, item))
				end
			else
				add(TutorialText.hint(id, kind))
			end
		end
	end
	for _, t in TutorialText.Toasts :: any do
		add(t)
	end
	for _, t in TutorialText.Buttons :: any do
		add(t)
	end
	for _, t in TutorialText.PartTitle do
		add(t)
	end
	return list
end

local function contains(text: string, word: string): boolean
	return string.find(text, word, 1, true) ~= nil
end

return function()
	local check, eq = H.check, H.eq
	local cfg = GameConfig.Tutorial

	---------------------------------------------------------------------------
	H.section("TutorialLogic.autoPart（T9）")
	do
		eq("T9 nil -> wait", TutorialLogic.autoPart(nil, nil), "wait")
		eq("T9 Loading -> wait", TutorialLogic.autoPart("Loading", nil), "wait")
		eq("T9 Loading（古い値があっても）-> wait", TutorialLogic.autoPart("Loading", 0), "wait")
		eq("T9 Loaded+0 -> A", TutorialLogic.autoPart("Loaded", 0), "A")
		eq("T9 Loaded+1 -> B", TutorialLogic.autoPart("Loaded", 1), "B")
		eq("T9 Loaded+2 -> nil", TutorialLogic.autoPart("Loaded", 2), nil)
		eq("T9 MemoryOnly+0（Studio）-> A", TutorialLogic.autoPart("MemoryOnly", 0, nil, true), "A")
		eq("T9 MemoryOnly+1（Studio）-> B", TutorialLogic.autoPart("MemoryOnly", 1, nil, true), "B")
		eq("T9 MemoryOnly+2（Studio）-> nil", TutorialLogic.autoPart("MemoryOnly", 2, nil, true), nil)
		-- 本番で DataStore が使えず MemoryOnly: 全員が新しいデータなので自動では出さない（監査 2026-11-12）
		eq("本番 MemoryOnly+0 -> nil", TutorialLogic.autoPart("MemoryOnly", 0, nil, false), nil)
		eq("本番 MemoryOnly+0（isStudio 省略）-> nil", TutorialLogic.autoPart("MemoryOnly", 0), nil)
		eq("本番 MemoryOnly+0 StudioAutoShow=true でも nil", TutorialLogic.autoPart("MemoryOnly", 0, true, false), nil)
		eq("本番 Loaded+0 は出す", TutorialLogic.autoPart("Loaded", 0, nil, false), "A")
		eq("Studio MemoryOnly 属性まだ -> wait", TutorialLogic.autoPart("MemoryOnly", nil, nil, true), "wait")
		eq("Loaded+3（将来の値）-> nil", TutorialLogic.autoPart("Loaded", 3), nil)
		for _, st in { "WaitingLock", "Failed", "Lost", "Released" } do
			eq(`T9 {st} -> nil`, TutorialLogic.autoPart(st, 0), nil)
		end
		eq("Loaded で属性がまだ -> wait", TutorialLogic.autoPart("Loaded", nil), "wait")
		eq("おかしな値 -> nil", TutorialLogic.autoPart("Loaded", "0"), nil)
		eq("StudioAutoShow=false: MemoryOnly -> nil", TutorialLogic.autoPart("MemoryOnly", 0, false), nil)
		eq("StudioAutoShow=false: Studio の MemoryOnly も nil", TutorialLogic.autoPart("MemoryOnly", 0, false, true), nil)
		eq("StudioAutoShow=false: Loaded は出す", TutorialLogic.autoPart("Loaded", 0, false), "A")
		-- 出さないときの代わりと、ヒントを出す人（§2.4）
		eq("fallback WaitingLock -> glow", TutorialLogic.fallbackAction("WaitingLock"), "glow")
		eq("fallback Failed -> toast", TutorialLogic.fallbackAction("Failed"), "toast")
		eq("fallback Lost -> toast", TutorialLogic.fallbackAction("Lost"), "toast")
		eq("fallback Loaded -> nil", TutorialLogic.fallbackAction("Loaded"), nil)
		eq("hintTarget Loaded+0", TutorialLogic.hintTarget("Loaded", 0), true)
		eq("hintTarget Loaded+1", TutorialLogic.hintTarget("Loaded", 1), false)
		eq("hintTarget Loaded+2", TutorialLogic.hintTarget("Loaded", 2), false)
		eq("hintTarget WaitingLock", TutorialLogic.hintTarget("WaitingLock", nil), false)
		eq("hintTarget Failed（不明）", TutorialLogic.hintTarget("Failed", nil), true)
		eq("hintTarget Lost（不明）", TutorialLogic.hintTarget("Lost", nil), true)
		eq("hintTarget Loading -> まだ", TutorialLogic.hintTarget("Loading", nil), nil)
		eq("hintTarget Loaded 属性まだ -> まだ", TutorialLogic.hintTarget("Loaded", nil), nil)
		eq("hintTarget Studio MemoryOnly+0", TutorialLogic.hintTarget("MemoryOnly", 0, true), true)
		eq("hintTarget Studio MemoryOnly+2", TutorialLogic.hintTarget("MemoryOnly", 2, true), false)
		eq("hintTarget Studio MemoryOnly 属性まだ -> まだ", TutorialLogic.hintTarget("MemoryOnly", nil, true), nil)
		eq("hintTarget 本番 MemoryOnly+0 -> 出さない", TutorialLogic.hintTarget("MemoryOnly", 0, false), false)
		eq("hintTarget 本番 MemoryOnly（isStudio 省略）-> 出さない", TutorialLogic.hintTarget("MemoryOnly", 0), false)
		eq("hintTarget 本番 Loaded+0 は出す", TutorialLogic.hintTarget("Loaded", 0, false), true)
	end

	---------------------------------------------------------------------------
	H.section("TutorialLogic.stageToSend（「見た」の送り直し。監査 2026-11-12）")
	do
		local GAP, RETRY = 1.1, 3
		local send = TutorialLogic.stageToSend
		eq("まだ何も見ていない -> 送らない", send(0, 0, 0, -math.huge, 0, GAP, RETRY), nil)
		eq("見終わった -> すぐ送る", send(1, 0, 0, -math.huge, 10, GAP, RETRY), 1)
		eq("属性が追いついた -> 送らない", send(1, 1, 1, 10, 20, GAP, RETRY), nil)
		eq("属性が先に大きい -> 送らない", send(1, 2, 1, 10, 20, GAP, RETRY), nil)
		-- レート制限で 2 つ目が捨てられた: 送った値は消えず、RETRY 秒後にまた送る
		eq("1 を送った直後に 2 -> 間隔待ち", send(2, 0, 1, 10, 10.5, GAP, RETRY), nil)
		eq("間隔が空いたら 2 を送る", send(2, 0, 1, 10, 11.2, GAP, RETRY), 2)
		eq("2 が捨てられて属性 1 のまま -> RETRY 前は待つ", send(2, 1, 2, 11.2, 13, GAP, RETRY), nil)
		eq("2 が捨てられて属性 1 のまま -> RETRY 後に送り直す", send(2, 1, 2, 11.2, 14.2, GAP, RETRY), 2)
		eq("属性が 2 になったら止まる", send(2, 2, 2, 14.2, 30, GAP, RETRY), nil)
		-- 属性が無い（データが使えない）: 最初の1回は送るが、送り直しはしない
		eq("属性なし: 初回は送る", send(1, nil, 0, -math.huge, 5, GAP, RETRY), 1)
		eq("属性なし: 送り直さない", send(1, nil, 1, 5, 100, GAP, RETRY), nil)
		eq("属性なし: 新しい値は送る", send(2, nil, 1, 5, 100, GAP, RETRY), 2)
		eq("あとで属性が付いた（追いついていない）-> 送り直す", send(2, 0, 2, 100, 104, GAP, RETRY), 2)
		eq("属性 NaN は無い扱い", send(1, NAN, 1, 5, 100, GAP, RETRY), nil)
		-- 送り直しの間隔はレート制限（毎秒 RateLimits.TutorialDone 回）より長い: 送り直しが自分で捨てられない
		check("ResendSeconds > レート制限の間隔", cfg.ResendSeconds > 1 / GameConfig.RateLimits.TutorialDone)
		-- 何度送っても間隔は gap 以上
		local now, last, lastStage, fired = 0, -math.huge, 0, {}
		for _ = 1, 400 do
			now += 0.25
			local st = send(2, 1, lastStage, last, now, GAP, RETRY)
			if st then
				table.insert(fired, now - (if last == -math.huge then 0 else last))
				last, lastStage = now, st
			end
		end
		local minGap = math.huge
		for i = 2, #fired do
			minGap = math.min(minGap, fired[i])
		end
		check("送り直しは RETRY 秒以上あく", #fired >= 2 and minGap >= RETRY)
	end

	---------------------------------------------------------------------------
	H.section("TutorialLogic.applyDone / validStage（T10）")
	do
		eq("T10 0->1", TutorialLogic.applyDone(0, 1), 1)
		eq("T10 0->2", TutorialLogic.applyDone(0, 2), 2)
		eq("T10 1->2", TutorialLogic.applyDone(1, 2), 2)
		eq("T10 2->1 は変えない", TutorialLogic.applyDone(2, 1), nil)
		eq("T10 1->1 は変えない", TutorialLogic.applyDone(1, 1), nil)
		eq("T10 2->2 は変えない", TutorialLogic.applyDone(2, 2), nil)
		for _, bad in { 0, 3, -1, 1.5, NAN, math.huge, -math.huge, "2", "1", true } :: { any } do
			eq(`T10 stage {tostring(bad)} -> nil`, TutorialLogic.applyDone(0, bad), nil)
			check(`T10 validStage {tostring(bad)} false`, not TutorialLogic.validStage(bad))
		end
		eq("T10 stage nil -> nil", TutorialLogic.applyDone(0, nil), nil)
		check("T10 validStage nil false", not TutorialLogic.validStage(nil))
		check("validStage 1", TutorialLogic.validStage(1))
		check("validStage Parts", TutorialLogic.validStage(cfg.Parts))
		eq("今の値がおかしいときは 0 として扱う", TutorialLogic.applyDone(NAN, 1), 1)
	end

	---------------------------------------------------------------------------
	H.section("TutorialLogic.inputKind（T11）")
	do
		for i = 1, 8 do
			eq(`T11 Gamepad{i}`, TutorialLogic.inputKind(`Gamepad{i}`, true, true, true), "Gamepad")
		end
		eq("T11 Touch", TutorialLogic.inputKind("Touch", true, true, false), "Touch")
		for _, name in { "MouseButton1", "MouseButton2", "MouseButton3", "MouseMovement", "MouseWheel", "Keyboard" } do
			eq(`T11 {name} -> Pc`, TutorialLogic.inputKind(name, true, true, true), "Pc")
		end
		eq("T11 未入力のタッチ端末 -> Touch", TutorialLogic.inputKind("None", true, false, false), "Touch")
		eq("T11 未入力のコンソール -> Gamepad", TutorialLogic.inputKind("None", false, false, true), "Gamepad")
		eq("T11 未入力の PC -> Pc", TutorialLogic.inputKind("None", false, true, false), "Pc")
		eq("T11 キーボード付きタブレットでキー -> Pc", TutorialLogic.inputKind("Keyboard", true, true, false), "Pc")
		eq("T11 キーボード付きタブレット未入力 -> Pc", TutorialLogic.inputKind("None", true, true, false), "Pc")
		eq("T11 Gamepad9 は Gamepad ではない", TutorialLogic.inputKind("Gamepad9", false, true, false), "Pc")
		eq("T11 nil -> 端末で決める", TutorialLogic.inputKind(nil, true, false, false), "Touch")
		-- 表にない種類（Focus・TextInput・None など）は前の結果をそのまま使う（監査 2026-11-12）
		for _, name in { "Focus", "TextInput", "None", "Accelerometer", "Gyro", "InputMethod" } do
			eq(`{name} + 前 Gamepad -> Gamepad`, TutorialLogic.inputKind(name, false, true, true, "Gamepad"), "Gamepad")
			eq(`{name} + 前 Touch -> Touch`, TutorialLogic.inputKind(name, true, true, false, "Touch"), "Touch")
			eq(`{name} + 前 Pc -> Pc`, TutorialLogic.inputKind(name, true, false, false, "Pc"), "Pc")
		end
		eq("前の結果があっても表にある種類はそちら", TutorialLogic.inputKind("Touch", true, true, false, "Pc"), "Touch")
		eq("前の結果がおかしな値なら端末で決める", TutorialLogic.inputKind("Focus", true, false, false, "Xbox"), "Touch")
		eq("前の結果なし: Focus は端末で決める", TutorialLogic.inputKind("Focus", false, false, true), "Gamepad")
		eq("knownInputKind Focus -> nil", TutorialLogic.knownInputKind("Focus"), nil)
		eq("knownInputKind Gamepad3", TutorialLogic.knownInputKind("Gamepad3"), "Gamepad")
		eq("knownInputKind MouseWheel", TutorialLogic.knownInputKind("MouseWheel"), "Pc")
	end

	---------------------------------------------------------------------------
	H.section("TutorialLogic.canAutoOpen（T12）")
	do
		check("T12 Waiting は可", TutorialLogic.canAutoOpen("Waiting", nil, false, false, false))
		check("T12 Waiting 残り 0 でも可", TutorialLogic.canAutoOpen("Waiting", 0, false, false, false))
		check("T12 Intermission 残り 6.0 は可", TutorialLogic.canAutoOpen("Intermission", 6.0, false, false, false))
		check("T12 Intermission 残り 5.99 は不可", not TutorialLogic.canAutoOpen("Intermission", 5.99, false, false, false))
		check("Intermission 残り不明は不可", not TutorialLogic.canAutoOpen("Intermission", nil, false, false, false))
		check("Intermission 残り NaN は不可", not TutorialLogic.canAutoOpen("Intermission", NAN, false, false, false))
		for _, ph in { "Countdown", "Playing", "Results" } do
			check(`T12 {ph} は不可`, not TutorialLogic.canAutoOpen(ph, 60, false, false, false))
		end
		check("T12 ショップを開いている", not TutorialLogic.canAutoOpen("Waiting", nil, true, false, false))
		check("T12 データの全画面中", not TutorialLogic.canAutoOpen("Waiting", nil, false, true, false))
		check("T12 観戦中", not TutorialLogic.canAutoOpen("Waiting", nil, false, false, true))
		eq("MinOpenSeconds 6", cfg.MinOpenSeconds, 6)
	end

	---------------------------------------------------------------------------
	H.section("TutorialLogic 自動表示のセッション記録（§3.2）")
	do
		local a = TutorialLogic.newAuto()
		local p, c = TutorialLogic.pickAuto(a, "A")
		check("最初は前半のカード1", p == "A" and c == 1)
		check("wait / nil は出さない", TutorialLogic.pickAuto(a, "wait") == nil and TutorialLogic.pickAuto(a, nil) == nil)
		TutorialLogic.noteAutoOpened(a, "A")
		check("1回目の途中で閉じた: まだあきらめない", not TutorialLogic.noteInterrupted(a, "A", 2))
		p, c = TutorialLogic.pickAuto(a, "A")
		check("閉じたカード（2）から出し直す", p == "A" and c == 2)
		TutorialLogic.noteAutoOpened(a, "A")
		check("2回目も途中で閉じた: あきらめる（光らせる）", TutorialLogic.noteInterrupted(a, "A", 3))
		eq("MaxAutoTries を超えたら出さない", TutorialLogic.pickAuto(a, "A"), nil)

		local b = TutorialLogic.newAuto()
		TutorialLogic.noteAutoOpened(b, "A")
		TutorialLogic.noteFinished(b, "A")
		eq("前半を見たセッション: Results 前は後半を出さない", TutorialLogic.pickAuto(b, "B"), nil)
		TutorialLogic.noteResults(b)
		p, c = TutorialLogic.pickAuto(b, "B")
		check("Results を見たあと後半（カード4）", p == "B" and c == 4)
		local fresh = TutorialLogic.newAuto()
		p = TutorialLogic.pickAuto(fresh, "B")
		eq("前のセッションで前半だけ見た人: 最初の待ち時間に後半", p, "B")
		check("isMenuPhase", TutorialLogic.isMenuPhase(nil) and TutorialLogic.isMenuPhase("Results") and not TutorialLogic.isMenuPhase("Countdown"))
	end

	---------------------------------------------------------------------------
	H.section("TutorialHintLogic 止める条件（T13）")
	do
		local blockers: { [string]: { [string]: any } } = {
			["Playing 以外"] = { phase = "Intermission" },
			["参加していない"] = { participant = false },
			["観戦中"] = { spectator = true },
			["残り10秒"] = { lastSpurt = true },
			["ラグドール中"] = { ragdolled = true },
			["チャージ中"] = { charging = true },
		}
		for name, over in blockers do
			local s = playing()
			eq(`T13 {name} -> 出さない（H1 の条件はそろっている）`, TutorialHintLogic.decide(s, F(over), 12), nil)
			eq(`T13 {name} のあと条件が外れれば出る`, TutorialHintLogic.decide(s, F(), 12), "H1")
		end
		for _, name in { "Playing 以外", "参加していない", "観戦中", "残り10秒" } do
			local s = playing()
			TutorialHintLogic.noteSelfFall(s)
			eq(`T13 {name} は H4 も止める`, TutorialHintLogic.decide(s, F(blockers[name]), 12), nil)
		end
		local s = playing()
		TutorialHintLogic.noteSelfFall(s)
		eq("T13 GO から 2秒以内は出さない", TutorialHintLogic.decide(s, F(), 1.9), nil)
		eq("T13 出来事はためない（2秒後に出直さない）", TutorialHintLogic.decide(s, F(), 2.5), nil)
		local s2 = TutorialHintLogic.new(true)
		eq("Playing が始まる前（startRound なし）は出さない", TutorialHintLogic.decide(s2, F(), 100), nil)
	end

	---------------------------------------------------------------------------
	H.section("TutorialHintLogic H1 何もしないで10秒（T14）")
	do
		local s = playing()
		eq("T14 9.9秒は出ない", TutorialHintLogic.decide(s, F(), 9.9), nil)
		eq("T14 10秒で出る", TutorialHintLogic.decide(s, F(), 10), "H1")

		local t = playing()
		TutorialHintLogic.noteThrow(t, 0.5, 5)
		eq("T14 投げたら数え直す（14.9）", TutorialHintLogic.decide(t, F(), 14.9), nil)
		eq("T14 投げてから10秒で出る", TutorialHintLogic.decide(t, F(), 15), "H1")
		eq("T14 出したあとも数え直す（25 は間隔15秒の前）", TutorialHintLogic.decide(t, F(), 25), nil)
		eq("T14 2回目", TutorialHintLogic.decide(t, F(), 30), "H1")
		eq("T14 2回出したら出ない", TutorialHintLogic.decide(t, F(), 50), nil)

		local u = TutorialHintLogic.new(true)
		for i = 1, cfg.IdleHintStopThrows do
			TutorialHintLogic.noteThrow(u, 0.5, i)
		end
		TutorialHintLogic.startRound(u, 10)
		eq("T14 このセッションで5回投げたら出ない", TutorialHintLogic.decide(u, F(), 40), nil)
		eq("T14 IdleHintSeconds 10", cfg.IdleHintSeconds, 10)
	end

	---------------------------------------------------------------------------
	H.section("TutorialHintLogic H2 チャージしていない（T15）")
	do
		local s = playing()
		for i = 1, 3 do
			TutorialHintLogic.noteThrow(s, 0.1, 2 + i)
		end
		eq("T15 弱いチャージ3回では出ない", TutorialHintLogic.decide(s, F(), 5.5), nil)
		TutorialHintLogic.noteThrow(s, 0.2, 6)
		eq("T15 4回で出る", TutorialHintLogic.decide(s, F(), 6.5), "H2")
		TutorialHintLogic.noteThrow(s, 0.2, 30)
		eq("H2 は1回だけ", TutorialHintLogic.decide(s, F(), 30.5), nil)

		local t = playing()
		TutorialHintLogic.noteThrow(t, 0.1, 3)
		TutorialHintLogic.noteThrow(t, 0.7, 4)
		for i = 1, 4 do
			TutorialHintLogic.noteThrow(t, 0.1, 4 + i)
		end
		eq("T15 途中で 0.6 以上が1回あれば出ない", TutorialHintLogic.decide(t, F(), 9), nil)
		local u = playing()
		for i = 1, 4 do
			TutorialHintLogic.noteThrow(u, if i == 2 then 0.4 else 0.1, 2 + i)
		end
		eq("中くらい（0.25〜0.6）は弱いに数えない", TutorialHintLogic.decide(u, F(), 7), nil)
	end

	---------------------------------------------------------------------------
	H.section("TutorialHintLogic H3 はじめて場外にされた（T16）")
	do
		local s = playing()
		TutorialHintLogic.noteRingOut(s, 20, 14.0)
		eq("T16 場外の 6.0秒前にラグドール -> 出る", TutorialHintLogic.decide(s, F(), 20), "H3")
		TutorialHintLogic.startRound(s, 100)
		TutorialHintLogic.noteThrow(s, 0.7, 119) -- H1（何もしない）が出ないように
		TutorialHintLogic.noteRingOut(s, 120, 118)
		eq("T16 2回目の場外では出ない", TutorialHintLogic.decide(s, F(), 120), nil)

		local t = playing()
		TutorialHintLogic.noteThrow(t, 0.7, 19)
		TutorialHintLogic.noteRingOut(t, 20, 13.9)
		eq("T16 6.1秒前 -> 出ない", TutorialHintLogic.decide(t, F(), 20), nil)
		TutorialHintLogic.noteRingOut(t, 20, nil)
		eq("ラグドールしていない -> 出ない", TutorialHintLogic.decide(t, F(), 20), nil)
		TutorialHintLogic.noteSelfFall(t)
		eq("T16 そのときは H4（自分で落ちた）を待つ", TutorialHintLogic.decide(t, F(), 20.5), "H4")

		local u = playing()
		TutorialHintLogic.noteRingOut(u, 20, 18)
		eq("H3 はラグドール中でも出す（場外の瞬間は属性が遅れる）", TutorialHintLogic.decide(u, F({ ragdolled = true }), 20), "H3")
	end

	---------------------------------------------------------------------------
	H.section("TutorialHintLogic H5 はじめて物を拾った（T17）")
	do
		local s = playing()
		TutorialHintLogic.notePickup(s, "Bouncer")
		local id, arg = TutorialHintLogic.decide(s, F(), 5)
		check("T17 はじめての物 -> H5", id == "H5" and arg == "Bouncer")
		TutorialHintLogic.startRound(s, 100)
		TutorialHintLogic.notePickup(s, "Bouncer")
		eq("T17 同じ物を2回拾っても1回だけ", TutorialHintLogic.decide(s, F(), 103), nil)
		TutorialHintLogic.notePickup(s, "Crate")
		id, arg = TutorialHintLogic.decide(s, F(), 104)
		check("T17 違う物なら出る", id == "H5" and arg == "Crate")
		check("H5 は最大4回", TutorialHintLogic.Limits.H5 == 4)
	end

	---------------------------------------------------------------------------
	H.section("TutorialHintLogic 間隔・1ラウンドの数・同時に1つ（T18）")
	do
		local s = playing()
		TutorialHintLogic.notePickup(s, "Bouncer")
		eq("T18 1つ目", TutorialHintLogic.decide(s, F(), 5), "H5")
		TutorialHintLogic.notePickup(s, "Crate")
		eq("T18 出ている間の次の条件は捨てる", TutorialHintLogic.decide(s, F(), 6), nil)
		TutorialHintLogic.notePickup(s, "Barrel")
		eq("T18 消えたあとでも 15秒たつまで出さない", TutorialHintLogic.decide(s, F(), 12), nil)
		check("T18 ためない（20秒で木箱・タルは出ない）", TutorialHintLogic.decide(s, F(), 20) ~= "H5")
		eq("HintGap 15", cfg.HintGap, 15)

		local t = TutorialHintLogic.new(true)
		TutorialHintLogic.startRound(t, 0)
		local items = { "Bouncer", "Crate", "Barrel", "BeachBall" }
		local shown = 0
		for i, item in items do
			for k = 1, 4 do
				TutorialHintLogic.noteThrow(t, 0.7, (i - 1) * 15 + 2 + k * 0.1) -- H1 が出ないように投げ続ける
			end
			TutorialHintLogic.notePickup(t, item)
			if TutorialHintLogic.decide(t, F(), (i - 1) * 15 + 3) == "H5" then
				shown += 1
			end
		end
		eq("T18 1ラウンド3つまで", shown, cfg.HintMaxPerRound)
		TutorialHintLogic.startRound(t, 200)
		TutorialHintLogic.notePickup(t, "BeachBall")
		eq("次のラウンドでは出せる", TutorialHintLogic.decide(t, F(), 203), "H5")
	end

	---------------------------------------------------------------------------
	H.section("TutorialHintLogic H3・H4 は間隔を無視（T19）")
	do
		local s = playing()
		TutorialHintLogic.notePickup(s, "Bouncer")
		eq("T19 H5", TutorialHintLogic.decide(s, F(), 5), "H5")
		TutorialHintLogic.noteSelfFall(s)
		eq("T19 出ている間でも H4 は入れ替えて出す", TutorialHintLogic.decide(s, F(), 6), "H4")
		TutorialHintLogic.noteRingOut(s, 7, 5)
		eq("T19 H3 も 15秒を待たない", TutorialHintLogic.decide(s, F(), 7), "H3")
		eq("T19 1ラウンド3つになった", s.roundShown, 3)
		TutorialHintLogic.noteScoredRingOut(s)
		eq("ほかのヒントも上限で出ない", TutorialHintLogic.decide(s, F(), 30), nil)

		local t = playing()
		for i, item in { "Bouncer", "Crate", "Barrel" } do
			TutorialHintLogic.notePickup(t, item)
			TutorialHintLogic.noteThrow(t, 0.7, i * 16 - 1)
			TutorialHintLogic.decide(t, F(), i * 16)
		end
		eq("3つ出した", t.roundShown, 3)
		TutorialHintLogic.noteSelfFall(t)
		eq("T19 H4 でも 1ラウンド3つの上限は守る", TutorialHintLogic.decide(t, F(), 60), nil)
	end

	---------------------------------------------------------------------------
	H.section("TutorialHintLogic 回数の期間・オンオフ（T20）")
	do
		local s = TutorialHintLogic.new(true)
		for i = 1, cfg.HintRounds do
			TutorialHintLogic.startRound(s, i * 100)
			TutorialHintLogic.endRound(s, true)
		end
		TutorialHintLogic.startRound(s, 1000)
		TutorialHintLogic.noteSelfFall(s)
		eq("T20 参加したラウンドが HintRounds を超えたら出ない", TutorialHintLogic.decide(s, F(), 1010), nil)
		TutorialHintLogic.setEnabled(s, true)
		TutorialHintLogic.noteSelfFall(s)
		eq("T20 オンでも出ない", TutorialHintLogic.decide(s, F(), 1011), nil)

		local t = TutorialHintLogic.new(true)
		for i = 1, cfg.HintRounds + 2 do
			TutorialHintLogic.startRound(t, i * 100)
			TutorialHintLogic.endRound(t, false)
		end
		TutorialHintLogic.startRound(t, 1000)
		TutorialHintLogic.noteSelfFall(t)
		eq("参加していないラウンドは数えない", TutorialHintLogic.decide(t, F(), 1010), "H4")

		local u = playing()
		TutorialHintLogic.setEnabled(u, false)
		TutorialHintLogic.noteSelfFall(u)
		eq("T20 オフにしたら何も出ない（H4 も）", TutorialHintLogic.decide(u, F(), 20), nil)
		eq("T20 オフで H1 も出ない", TutorialHintLogic.decide(u, F(), 30), nil)
		TutorialHintLogic.setEnabled(u, true)
		eq("オンに戻したら出る", TutorialHintLogic.decide(u, F(), 31), "H1")
		eq("new(false) は出さない", TutorialHintLogic.new(false).enabled, false)
	end

	---------------------------------------------------------------------------
	H.section("TutorialHintLogic 優先順（T21）")
	do
		local s = playing()
		TutorialHintLogic.notePickup(s, "Crate")
		TutorialHintLogic.noteScoredRingOut(s)
		TutorialHintLogic.noteSelfFall(s)
		TutorialHintLogic.noteRingOut(s, 20, 19)
		eq("T21 H3 > H4 > H7 > H5", TutorialHintLogic.decide(s, F(), 20), "H3")

		local t = playing()
		TutorialHintLogic.notePickup(t, "Crate")
		TutorialHintLogic.noteScoredRingOut(t)
		TutorialHintLogic.noteSelfFall(t)
		eq("T21 H4 > H7 > H5", TutorialHintLogic.decide(t, F(), 20), "H4")

		local u = playing()
		TutorialHintLogic.notePickup(u, "Crate")
		TutorialHintLogic.noteScoredRingOut(u)
		eq("T21 H7 > H5 > H1", TutorialHintLogic.decide(u, F(), 20), "H7")

		local v = playing()
		TutorialHintLogic.notePickup(v, "Crate")
		eq("T21 H5 > H1", TutorialHintLogic.decide(v, F(), 20), "H5")

		local w = playing()
		for i = 1, 4 do
			TutorialHintLogic.noteThrow(w, 0.1, i * 0.1) -- 弱い4回（H2）。GO 直後なので H1 の数えは 0 から
		end
		eq("T21 H1 > H6 > H2", TutorialHintLogic.decide(w, F({ itemsOnField = 2 }), 25), "H1")

		local x = TutorialHintLogic.new(true)
		for i = 1, 5 do
			TutorialHintLogic.noteThrow(x, 0.1, i * 0.1) -- 5回投げたので H1 は出ない
		end
		TutorialHintLogic.startRound(x, 0)
		eq("T21 H6 > H2", TutorialHintLogic.decide(x, F({ itemsOnField = 1 }), 25), "H6")
		eq("H6 は物が1つもなければ出ない", TutorialHintLogic.decide(TutorialHintLogic.new(true), F(), 25), nil)
		local y = TutorialHintLogic.new(true)
		for i = 1, 5 do
			TutorialHintLogic.noteThrow(y, 0.1, i * 0.1)
		end
		TutorialHintLogic.startRound(y, 0)
		eq("H6 は物が無ければ H2", TutorialHintLogic.decide(y, F({ itemsOnField = 0 }), 25), "H2")
		eq("Priority の並び", table.concat(TutorialHintLogic.Priority, ">"), "H3>H4>H7>H5>H1>H6>H2")
	end

	---------------------------------------------------------------------------
	H.section("TutorialText 数字は Config から（T22・T23・T24）")
	do
		local c2 = TutorialText.card(2, "Pc")
		check("T22 カード2の秒数 = MaxChargeTime", contains(c2.body[2], `{ThrowConfig.MaxChargeTime}秒`), c2.body[2])
		local c3 = TutorialText.card(3, "Pc")
		check("T22 カード3 場外 +RingOut", contains(c3.body[2], `+{GameConfig.Score.RingOut}点`), c3.body[2])
		check("T22 カード3 自分で落ちる SelfFall", contains(c3.body[2], `{GameConfig.Score.SelfFall}点`), c3.body[2])
		eq("カード3 段階の言葉（小さい順）", c3.tiers, "ナイス! → グッド! → グレート! → ホームラン!")
		local c4 = TutorialText.card(4, "Pc")
		local rows = c4.rows :: { TutorialText.ItemRow }
		eq("T23 行の数 = ItemOrder", #rows, #ThrowConfig.ItemOrder)
		for i, id in ThrowConfig.ItemOrder do
			local r = rows[i]
			local rule = GameConfig.ItemRules[id]
			eq(`T23 {i} 番目は {id}`, r and r.itemId, id)
			eq(`T22 {id} 名前 = displayName`, r.name, ThrowConfig.Items[id].displayName)
			local expectedUses = if rule.usesPerPickup == nil then "いつでも" else `{rule.usesPerPickup}回`
			eq(`T22 {id} 回数 = usesPerPickup`, r.uses, expectedUses)
			if rule.maxVictims >= 2 then
				check(`T22 {id} 人数 = maxVictims`, contains(r.line, `{rule.maxVictims}人に 当たる`), r.line)
			else
				check(`T22 {id} 1人の物は人数を書かない`, not contains(r.line, "人に"), r.line)
			end
		end
		eq("ボールは いつでも", TutorialText.usesText("Ball"), "いつでも")
		eq("はねっこ 2人", TutorialText.itemLine("Bouncer"), "よく はねて 2人に 当たる")
		eq("タル 3人", TutorialText.itemLine("Barrel"), "ころがって 3人に 当たる")
		eq("H5 の例", TutorialText.hint("H5", "Pc", "Crate"), "木箱: いちばん ふっとぶ（2回）")
		eq("H4 の点", TutorialText.hint("H4", "Pc"), `自分で 落ちると {GameConfig.Score.SelfFall}点。ふちに 気をつけて`)
		eq("H7 の点", TutorialText.hint("H7", "Pc"), `ナイス場外！ +{GameConfig.Score.RingOut}点`)
		check("H3 の秒 = RespawnDelay", contains(TutorialText.hint("H3", "Pc"), `{GameConfig.Hit.RespawnDelay}秒`))
		for _, kind in KINDS do
			for _, n in { 1, 2 } do
				local c = TutorialText.card(n, kind)
				check(`T24 {kind} カード{n} 操作の行`, c.control ~= nil and c.control.text ~= "", kind)
				check(`T24 {kind} カード{n} 2行目`, c.controlSub ~= nil and c.controlSub ~= "", kind)
			end
		end
		check("Pc のカード1 は左クリック", contains((TutorialText.card(1, "Pc").control :: any).text, "左クリック"))
		check("Touch のカード1 は投げるボタンの絵", (TutorialText.card(1, "Touch").control :: any).icon == "touch_button")
		check("Gamepad のカード1 は R2", (TutorialText.card(1, "Gamepad").control :: any).icon == "key:ButtonR2")
		check("H1 は端末で変わる", TutorialText.hint("H1", "Pc") ~= TutorialText.hint("H1", "Touch") and TutorialText.hint("H1", "Touch") ~= TutorialText.hint("H1", "Gamepad"))
		check("知らない端末は Pc", (TutorialText.card(1, "Other").control :: any).text == (TutorialText.card(1, "Pc").control :: any).text)
	end

	---------------------------------------------------------------------------
	H.section("TutorialText 言葉のきまり（T25・T26・T27）")
	do
		local texts = allTexts()
		check("文言がある", #texts > 40)
		local bad25, bad27 = {}, {}
		for _, t in texts do
			for _, w in { "強くなる", "有利", "勝てる" } do
				if contains(t, w) then
					table.insert(bad25, t)
				end
			end
			for _, w in { "保留", "あとで受け取れます" } do
				if contains(t, w) then
					table.insert(bad27, t)
				end
			end
		end
		eq("T25 「強くなる」「有利」「勝てる」が無い", table.concat(bad25, " / "), "")
		check("T25 カード5に「見た目だけ」", contains(TutorialText.card(5, "Pc").small or "", "見た目だけ"))
		eq("T27 「保留」「あとで受け取れます」が無い", table.concat(bad27, " / "), "")

		local long = {}
		for n = 1, TutorialText.CardCount do
			for _, kind in KINDS do
				local c = TutorialText.card(n, kind)
				if len(c.title) > 16 then
					table.insert(long, c.title)
				end
				check(`本文は2行まで（カード{n}）`, #c.body <= 2)
				for _, b in c.body do
					for _, sentence in sentences(b) do
						if len(sentence) > 24 then
							table.insert(long, sentence)
						end
					end
				end
			end
		end
		eq("T26 見出し16字・本文の1文24字以内", table.concat(long, " / "), "")
		local longHints = {}
		for _, id in TutorialText.HintIds do
			for _, kind in KINDS do
				local items = if id == "H5" then ThrowConfig.ItemOrder else { "" }
				for _, item in items do
					local h = TutorialText.hint(id, kind, item)
					check(`ヒント {id} {kind} がある`, h ~= "")
					if len(h) > 26 then
						table.insert(longHints, h)
					end
				end
			end
		end
		eq("T26 ヒントは26字以内", table.concat(longHints, " / "), "")
		eq("len はスペースを数えない", len("あ い　う"), 3)
	end

	---------------------------------------------------------------------------
	H.section("UiAssets の遊び方のアイコン（T29）")
	do
		for _, name in { "btn_help", "icon_hint", "icon_mouse_left", "icon_touch_hold" } do
			check(`T29 UiAssets.Ids.{name}`, UiAssets.Ids[name] ~= nil)
		end
		eq("T29 Fallback btn_help", UiAssets.Fallback.btn_help, "？")
		eq("T29 Fallback icon_hint", UiAssets.Fallback.icon_hint, "！")
	end
	---------------------------------------------------------------------------
	H.section("1ページ目の光る円に箱の絵")
	do
		local src = fs.readFile("src/client/TutorialController.luau")
		check("ring に item_crate を重ねる", string.find(src, 'UiUtil.icon("item_crate", f, UDim2.fromScale(0.6, 0.6)', 1, true) ~= nil)
		check("item_crate は本物の画像", not UiAssets.isPlaceholder(UiAssets.get("item_crate")))
	end
end
