--!strict
-- 遊び方表示の判定（docs/tutorial-spec.md §2.4・§3・§5.1・§11.1）。純Luau（Roblox API不使用。Lune でテスト）。
-- サーバー（TutorialService）は validStage / applyDone だけを使う。ほかはクライアントの表示用。
-- ここの結果はゲームの結果（点数・ZENII・強さ）に一切使わない。

local GameConfig = require("./GameConfig")

local TutorialLogic = {}

export type InputKind = "Pc" | "Touch" | "Gamepad"
export type Part = "A" | "B" -- A = 前半（カード1〜3）/ B = 後半（カード4〜5）

-- まとまりごとのカード番号と、見終わったときに送る値（TutorialDone の stage）
TutorialLogic.Cards = {
	A = { 1, 2, 3 },
	B = { 4, 5 },
} :: { [string]: { number } }
TutorialLogic.Stage = { A = 1, B = 2 } :: { [string]: number }

local function isInteger(v: any): boolean
	return type(v) == "number" and v == v and v ~= math.huge and v ~= -math.huge and math.floor(v) == v
end

-- クライアントから届いた stage が受け付けられる値か（整数 1〜Parts。NaN・小数・範囲外・文字列は不可）
function TutorialLogic.validStage(stage: any): boolean
	return isInteger(stage) and stage >= 1 and stage <= GameConfig.Tutorial.Parts
end

-- 見終わった値を反映する。今より大きいときだけ新しい値、変えないときは nil（減らさない）
function TutorialLogic.applyDone(current: any, stage: any): number?
	if not TutorialLogic.validStage(stage) then
		return nil
	end
	local cur = if isInteger(current) and current >= 0 then current else 0
	if stage > cur then
		return stage
	end
	return nil
end

-- 自動で出すまとまり（§2.4 の表）。
--   "wait" = まだ決めない（読み込み前。Loaded でも TutorialDone 属性がまだ届いていなければ待つ）
--   "A" / "B" = 前半・後半を出す / nil = 出さない
-- MemoryOnly で出すのは Studio のときだけ（isStudio。省略時 false）。本番で DataStore が使えず MemoryOnly になった
-- サーバーでは全員が新しいデータで始まるので、慣れた人にも出てしまうのを防ぐ（監査 2026-11-12）。
-- studioAutoShow（省略時 GameConfig.Tutorial.StudioAutoShow）が false なら Studio でも MemoryOnly では出さない
function TutorialLogic.autoPart(status: any, done: any, studioAutoShow: boolean?, isStudio: boolean?): string?
	if status == nil or status == "Loading" then
		return "wait"
	end
	if status ~= "Loaded" and status ~= "MemoryOnly" then
		return nil -- WaitingLock / Failed / Lost / Released / 知らない値
	end
	local allowStudio = if studioAutoShow == nil then GameConfig.Tutorial.StudioAutoShow else studioAutoShow
	if status == "MemoryOnly" and not (allowStudio and isStudio == true) then
		return nil
	end
	if done == nil then
		return "wait" -- DataStatus が先に届き、TutorialDone 属性がまだ（サーバーは DataStatus を見てから書く）
	end
	if not isInteger(done) or done < 0 then
		return nil -- おかしな値: 出さない（ボタンからは見られる）
	end
	if done == 0 then
		return "A"
	elseif done < GameConfig.Tutorial.Parts then
		return "B"
	end
	return nil
end

-- 自動で出さないときの代わり（§2.4）: "glow" = 「あそびかた」ボタンを光らせる / "toast" = 全画面案内のあとトースト / nil
function TutorialLogic.fallbackAction(status: any): string?
	if status == "WaitingLock" then
		return "glow"
	elseif status == "Failed" or status == "Lost" then
		return "toast"
	end
	return nil
end

-- 状況ヒント（§7）を出す人か。セッションの最初に1回だけ決める（呼び出し側が最初の結果を覚える）。
-- nil = まだ決まらない（読み込み中。決まるまでは「不明」として出す）
-- MemoryOnly は Studio（isStudio = true）のときだけ新しい人として扱う。本番の MemoryOnly は前に遊んだか分からないので出さない
function TutorialLogic.hintTarget(status: any, done: any, isStudio: boolean?): boolean?
	if status == "MemoryOnly" and isStudio ~= true then
		return false
	end
	if status == "Failed" or status == "Lost" then
		return true -- 新しい人か分からない
	end
	if status == "WaitingLock" then
		return false -- 前に遊んだことがある人
	end
	if status == "Loaded" or status == "MemoryOnly" then
		if done == nil then
			return nil
		end
		return done == 0
	end
	return nil -- 属性なし / Loading
end

-- 自動でカードを開いてよいか（§3.1）。remaining = フェーズの残り秒
--   Waiting はいつも可、Intermission は残り MinOpenSeconds 以上、それ以外（Countdown / Playing / Results / nil）は不可。
--   ショップを開いている・データの全画面案内中（blocked）・観戦中は不可
function TutorialLogic.canAutoOpen(phase: any, remaining: any, shopOpen: boolean, blocked: boolean, spectator: boolean): boolean
	if shopOpen or blocked or spectator then
		return false
	end
	if phase == "Waiting" then
		return true
	end
	if phase == "Intermission" then
		return type(remaining) == "number" and remaining == remaining and remaining >= GameConfig.Tutorial.MinOpenSeconds
	end
	return false
end

-- カードや「あそびかた」ボタンを出してよいフェーズ（ShopLogic.isShopPhase と同じ。属性がまだ無いときは Waiting 扱い）
function TutorialLogic.isMenuPhase(phase: any): boolean
	return phase == nil or phase == "Waiting" or phase == "Intermission" or phase == "Results"
end

-- 最後の入力の種類（Enum の .Name）から決まる操作の種類。表にない種類（Focus・TextInput・None など）は nil
function TutorialLogic.knownInputKind(lastInputType: any): InputKind?
	if type(lastInputType) ~= "string" then
		return nil
	end
	if string.match(lastInputType, "^Gamepad[1-8]$") then
		return "Gamepad"
	end
	if lastInputType == "Touch" then
		return "Touch"
	end
	if string.match(lastInputType, "^MouseButton") or lastInputType == "MouseMovement" or lastInputType == "MouseWheel" or lastInputType == "Keyboard" then
		return "Pc"
	end
	return nil
end

-- 入力が変わるたびに呼んで「前に表にある種類」を更新する。表にない種類なら previous のまま
function TutorialLogic.rememberInputKind(lastInputType: any, previous: InputKind?): InputKind?
	return TutorialLogic.knownInputKind(lastInputType) or previous
end

-- 端末の種類（§5.1）。引数は Enum の .Name（文字列）と boolean だけ。
-- previous = 前に表にある種類から決まった結果。表にない種類（Focus・None など）のときはそれをそのまま使う
-- （ゲームパッドで遊んでいて Alt+Tab すると PC 用に戻る、を防ぐ。監査 2026-11-12）。
-- previous が無い（まだ何も入力していない）ときだけ、端末の有無で決める
function TutorialLogic.inputKind(
	lastInputType: any,
	touchEnabled: boolean,
	keyboardEnabled: boolean,
	gamepadEnabled: boolean,
	previous: any?
): InputKind
	local known = TutorialLogic.knownInputKind(lastInputType)
	if known then
		return known
	end
	if previous == "Pc" or previous == "Touch" or previous == "Gamepad" then
		return previous
	end
	-- まだ何も入力していない
	if touchEnabled and not keyboardEnabled then
		return "Touch"
	end
	if gamepadEnabled and not keyboardEnabled then
		return "Gamepad"
	end
	return "Pc"
end

-- 「見た」（TutorialDone）を今送るか（監査 2026-11-12【中】）。送るなら stage、送らないなら nil。
--   localDone  = このセッションで見終わった一番大きい値（送ったあとも消さない）
--   attr       = 属性 TutorialDone（サーバーが反映した値。nil = データが使えない / まだ）
--   lastStage  = 最後に送った値（まだなら 0）/ lastSentAt = 最後に送った時刻 / now = 今
--   gap        = 送信の最小間隔（サーバーのレート制限より少し長く）/ retry = 届かなかったときに送り直す間隔
-- 属性が localDone に追いついたら終わり。新しい値は gap をあけてすぐ送る。同じ値は retry 秒ごとに送り直す
-- （レート制限で捨てられた・届かなかったとき）。属性が nil の間は送り直さない（サーバーは黙って捨てるだけ）。
-- あとで読み込みが終わって属性が付けば、そこから送り直す
function TutorialLogic.stageToSend(
	localDone: number,
	attr: any,
	lastStage: number,
	lastSentAt: number,
	now: number,
	gap: number,
	retry: number
): number?
	if localDone <= 0 then
		return nil
	end
	local hasAttr = type(attr) == "number" and attr == attr
	if hasAttr and attr >= localDone then
		return nil
	end
	local since = now - lastSentAt
	if since < gap then
		return nil
	end
	if lastStage < localDone then
		return localDone
	end
	if hasAttr and since >= retry then
		return localDone
	end
	return nil
end

---------------------------------------------------------------------------
-- 自動表示のセッション中の記録（§3.2）。保存しない
---------------------------------------------------------------------------

export type AutoState = {
	tries: { [string]: number }, -- まとまりごとに自動で出した回数
	resume: { [string]: number? }, -- 途中で閉じたカード（次はここから）
	finishedA: boolean, -- このセッションで前半を見終わった
	resultsAfterA: boolean, -- 前半を見終わったあと Results を見た
}

function TutorialLogic.newAuto(): AutoState
	return { tries = { A = 0, B = 0 }, resume = {}, finishedA = false, resultsAfterA = false }
end

-- 次の待ち時間に自動で出すもの。part は autoPart の結果。出すなら (part, 最初のカード番号)
function TutorialLogic.pickAuto(auto: AutoState, part: string?): (string?, number?)
	if part ~= "A" and part ~= "B" then
		return nil, nil
	end
	if (auto.tries[part] or 0) >= GameConfig.Tutorial.MaxAutoTries then
		return nil, nil -- しつこくしない（ボタンを光らせるだけ）
	end
	if part == "B" and auto.finishedA and not auto.resultsAfterA then
		return nil, nil -- 前半を見たセッションでは、1回 Results を見てから
	end
	return part, auto.resume[part] or TutorialLogic.Cards[part][1]
end

function TutorialLogic.noteAutoOpened(auto: AutoState, part: string)
	auto.tries[part] = (auto.tries[part] or 0) + 1
end

-- 途中（Countdown・ショップ）で閉じた。次はこのカードから。自動で出す回数を使い切ったら true（ボタンを光らせる）
function TutorialLogic.noteInterrupted(auto: AutoState, part: string, card: number): boolean
	auto.resume[part] = card
	return (auto.tries[part] or 0) >= GameConfig.Tutorial.MaxAutoTries
end

function TutorialLogic.noteFinished(auto: AutoState, part: string)
	auto.resume[part] = nil
	if part == "A" then
		auto.finishedA = true
		auto.resultsAfterA = false
	end
end

function TutorialLogic.noteResults(auto: AutoState)
	if auto.finishedA then
		auto.resultsAfterA = true
	end
end

return TutorialLogic
