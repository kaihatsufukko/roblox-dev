# ワイワイワイルド UI 仕様書（ショップ・結果画面・データ読み込み）

- 版: v0.1（初版）
- 作成日: 2026-11-11
- 対象: MVP。スクリプター（Luau）がこの文書だけで ScreenGui を組めることを目標にする
- 関連: [game-spec.md](./game-spec.md)（ラウンド・報酬の式・Remote 一覧案 §10.5・チート対策 §11）、[economy-and-shop.md](./economy-and-shop.md)（商品と価格 §2・§3、ショップの並び §4、UI 案 §5、アイコン一覧 §5.5）
- 読んだコード（2026-11-11 時点、コミット a117162）: `src/server/Remotes.luau`, `RewardService.luau`, `DataService.luau`, `SessionDataService.luau`, `MonetizationService.luau`, `RemoteGuard.luau`, `RoundService.luau`, `ScoreService.luau`、`src/shared/RewardLogic.luau`, `MonetizationLogic.luau`, `DataLogic.luau`, `ProfileLogic.luau`, `RoundLogic.luau`, `GameConfig.luau`、`src/client/UiUtil.luau`, `HudController.luau`, `ResultController.luau`

### この文書の記号

| 記号 | 意味 |
|---|---|
| 【既存】 | 今のコードにある。名前・形をそのまま使う |
| 【spec案】 | game-spec.md §10.5 に名前だけある（コードはまだない）。名前は spec に合わせる |
| 【新規提案】 | spec にもコードにもない。この文書で新しく提案する |
| 【変更提案】 | 既存のコードを少し変える提案 |
| 【採用】 | 提案を採用すると決まったもの（コードはまだ変わっていない。実装する） |
| （仮） | 画面の寸法・レート制限など、プレイテストで調整する値。**価格ではない** |

- **価格はすべて economy-and-shop.md の確定値の引用。この文書で新しい価格は作らない。**
- **強さ・点数・当たり判定・投げる性能に影響する商品は出さない**（economy-and-shop.md §1.1・§3.5）。ショップの UI にも、そう読める文言（「強くなる」「有利」など）を書かない。

---

## 目次

1. 共通ルール（端末対応・色・フォント・ZENII 表示・アイコン）
2. ショップ
3. 結果画面（8秒）
4. データの読み込み待ち・読み込み失敗
5. Remote 一覧（名前・向き・引数・サーバーの確認）
6. ワイヤーフレーム（画面ごと）
7. 色だけで区別しない工夫
8. テスト観点のチェックリスト
9. 未決事項

---

## 1. 共通ルール

### 1.1 ScreenGui の作り方と重なり順

ScreenGui はすべて `src/client` のスクリプトがコードで作る（Rojo 管理。Studio で手置きしない）。作るときは【既存】`UiUtil.screenGui(name, displayOrder, ignoreInset?)` を使う（`ResetOnSpawn=false`、`ZIndexBehavior=Sibling`、`ScreenInsets=CoreUISafeInsets` が入る）。

| ScreenGui 名 | DisplayOrder | 作るモジュール | 状態 |
|---|---|---|---|
| `Reticle` | 4 | HudController | 【既存】（IgnoreGuiInset=true。照準の位置を ThrowController と合わせるため） |
| `Hud` | 5 | HudController | 【既存】ここにショップボタン・ZENII 表示を足す【変更提案】 |
| `Results` | 10 | ResultController | 【既存】§3 の内容に作り直す【変更提案】 |
| `Shop` | 20 | ShopController | 【新規提案】 |
| `ShopDialog` | 30 | ShopController | 【新規提案】購入確認ダイアログ |
| `Toast` | 40 | UiUtil（`UiUtil.toast`） | 【新規提案】短いお知らせ（エラー文言など） |
| `DataStatusBg` | 50 | DataStatusController | 【新規提案】全画面の暗い背景だけ（IgnoreGuiInset=true、ScreenInsets=None） |
| `DataStatus` | 51 | DataStatusController | 【新規提案】読み込み中・失敗の案内本体（CoreUISafeInsets） |

- 全画面の暗幕は「背景だけ IgnoreGuiInset の ScreenGui」「中身はセーフエリア内の ScreenGui」の2枚に分ける。1枚で作ると、ノッチやRobloxのトップバーの下に文字が入る。
- 新しいクライアントモジュール【新規提案】: `ShopController.luau`、`DataStatusController.luau`。`init.client.luau` では `HudController.start()` の後に `DataStatusController.start()`、`ShopController.start()` を呼ぶ。
- 新しい共有モジュール: `src/shared/ShopCatalog.luau`（【spec案】game-spec.md §10.2、economy-and-shop.md §6）、`src/shared/UiAssets.luau`（【spec案】economy-and-shop.md §5.5）。

### 1.2 PC／スマホ／タブレット対応

#### 1.2.1 レイアウトの種類

入力の種類（タッチかどうか）と画面の広さは別に考える。キーボード付きタブレットもあるため。

| 種類 | 判定（`workspace.CurrentCamera.ViewportSize` の短い辺） | 主な端末 | 設計の基準解像度 |
|---|---|---|---|
| `Compact` | 500 未満 | スマホ（横持ち） | 844×390 |
| `Regular` | 500 以上 | タブレット・PC | 1280×720 |

- 【新規提案】`UiUtil.layoutClass(): "Compact" | "Regular"` を足す。`ViewportSize` が変わったら（画面回転・ウィンドウの大きさ変更）`Camera:GetPropertyChangedSignal("ViewportSize")` で作り直すか、位置と UIScale を更新する。
- タップ操作の有無（ボタンの大きさ・ホバー表示の有無）は【既存】`UiUtil.isTouch()` と `UserInputService.LastInputTypeChanged` で決める。

#### 1.2.2 Scale ベース＋UIScale

| 対象 | 決め方 |
|---|---|
| 画面の区画（パネル、一覧、プレビュー欄、ダイアログの外枠） | **Scale**（`UDim2.fromScale`）。配置は **AnchorPoint** を使う（例: 中央なら `AnchorPoint=(0.5,0.5)`, `Position=fromScale(0.5,0.5)`） |
| 区画の中の部品（ボタン、カードの高さ、文字、アイコン） | 基準解像度での **Offset** で設計し、各 ScreenGui の一番上のフレームに付けた **UIScale** でまとめて拡大縮小する |
| 縦横比を守りたい物（カード、アイコン、ViewportFrame） | `UIAspectRatioConstraint` |
| 大きくなりすぎる物（PC の大画面でのダイアログ） | `UISizeConstraint`（MaxSize） |

UIScale の値（仮）:

```lua
-- base = Compact なら Vector2.new(844, 390)、Regular なら Vector2.new(1280, 720)
local v = workspace.CurrentCamera.ViewportSize
local s = math.min(v.X / base.X, v.Y / base.Y)
uiScale.Scale = math.clamp(s, 0.86, 1.25)
```

- 下限 0.86 は、タップ領域と文字の最小サイズを守るための値（下の表）。
- カードの一覧は `UIGridLayout`。列数は Compact 3列・Regular 4列（economy-and-shop.md §5.4）。`CellSize = UDim2.new(1/列数, -8, 0, 0)` にして、`UIGridLayout` の子に `UIAspectRatioConstraint`（AspectRatio 0.78（仮）＝ 幅:高さ）を置いてセルの形を固定する。

#### 1.2.3 最小サイズ

| 項目 | 実際の画面での最小 | 設計値（UIScale 前）の最小 |
|---|---|---|
| タップ領域（ボタン・タブ・カード全体・閉じる） | **48×48 px**（依頼の「44px 相当」と economy-and-shop.md §5 の 48px のうち、厳しい方を採用） | **56×56**（56 × 0.86 ≒ 48） |
| 文字（スマホ） | **18 px**（economy-and-shop.md §5、【既存】`UiUtil.MinTextSize = 18`） | **21**（21 × 0.86 ≒ 18） |
| 隣のボタンとのすき間 | 8 px | 10 |

- 【変更提案】`UiUtil.MinTextSize` は「UIScale をかける前の値」として使われているので、UIScale を入れる画面では最小を 21 にする（`UiUtil.label` の `math.max(textSize, UiUtil.MinTextSize)` の基準を 21 に）。HUD など UIScale を使わない既存の画面は 18 のまま。
- 見た目の小さいアイコン（例: 閉じる ×、`icon_close.png` 64×64 を 32 で表示）でも、透明な当たり枠（`TextButton`, `BackgroundTransparency=1`）を 56×56 にする。
- ボタンが近すぎて押し間違えやすい組み合わせ（「やめる」と「買う」）は 24（設計値）以上離す。

#### 1.2.4 セーフエリア

- 普通の画面は【既存】`ScreenInsets = CoreUISafeInsets`（`UiUtil.screenGui` の既定）。ノッチ・角丸・Roblox のトップバー・左上のメニューボタンと重ならない。
- 全画面の暗幕だけ `IgnoreGuiInset=true` / `ScreenInsets=None`（§1.1）。
- 画面下の固定ボタン（スマホのショップの「買う」）は、セーフエリアの下端から 12（設計値）上げる。
- スマホの右下は投げるボタン・ジャンプボタンがあるので、ショップ・結果画面は **開いている間それらの上に重なってよい**（ラウンド外なので投げる操作は不要）。ただし HUD のショップボタンは左中央に置き、投げるボタンと離す（economy-and-shop.md §5.2）。

#### 1.2.5 ゲームパッド

- ショップと結果画面を開いたら `GuiService.SelectedObject` に最初のボタン（ショップは今のタブの先頭カード、ダイアログは「やめる」）を入れる。
- B ボタンでダイアログ → ショップ → 閉じる の順に戻る（`ContextActionService:BindActionAtPriority` で開いている間だけ）。
- 選べる部品は `Selectable=true`、飾り（アイコン・ラベル）は `Selectable=false`。`NextSelectionLeft/Right/Up/Down` は UIGridLayout の自動に任せ、タブ列とカード一覧の間だけ明示する。

### 1.3 色とフォント（明るくポップなトーン）

#### 1.3.1 色

HUD（3D の上に常に出る）は【既存】の暗い半透明パネル（`UiUtil.Colors.Panel`）のまま。**ショップ・結果画面・ダイアログ・案内は明るいパネル** にする。

【変更提案】`UiUtil.Colors` に次を足す（既存のキーは消さない）。

| キー | RGB | 用途 | 組み合わせる文字色とコントラスト（目安） |
|---|---|---|---|
| `PanelLight` | (255, 248, 235) | ショップ・結果のパネル背景（クリーム色） | `Ink` で約 15:1 |
| `Ink` | (31, 35, 64) | 明るいパネルの上の文字（紺） | — |
| `InkSub` | (88, 94, 120) | 補足の文字 | `PanelLight` 上で約 6:1 |
| `CardBg` | (255, 255, 255) | カードの背景 | — |
| `Buy` | (30, 158, 90) | 「買う」ボタン（緑）。白文字 | 白で約 3.5:1（太字 21 以上で使う） |
| `Equip` | (47, 111, 219) | 「装備する」ボタン（青）。白文字 | 白で約 4.7:1 |
| `Short` | (198, 40, 40) | ZENII 不足の値段（赤） | `CardBg` 上で約 5.5:1 |
| `Limited` | (123, 63, 228) | 限定・Robux の帯（紫）。白文字 | 白で約 5.7:1 |
| `Disabled` | (184, 188, 200) | 押せないボタン | 文字は `Ink` |
| `MeRow` | (255, 224, 138) | 結果画面の自分の行（薄い黄色）。文字は `Ink` | 約 11:1 |
| `Outline` | (31, 35, 64) | カード・ボタンの縁取り（`UIStroke`） | — |

- 既存の `Gold` / `Silver` / `Bronze` / `Accent` / `Danger` / `Good` / `Me` はそのまま使ってよい。
- 文字は、背景とのコントラスト **4.5:1 以上**（太字 21 以上は 3:1 以上）を守る。
- 明るい背景の上の白文字ボタンは `UIStroke`（`ApplyStrokeMode=Contextual`, Thickness 1.5, `Outline` 色, Transparency 0.4）で縁取りして読みやすくする。
- 角丸: パネル 16、カード 12、ボタン 12（`UiUtil.corner`）。ポップに見せるため、押したとき `UIScale` 0.94 → 1.0 に 0.12 秒で戻す（ボタン共通）。

#### 1.3.2 フォント

Roblox 標準フォントだけを使う（外部フォントは使わない）。

| 用途 | フォント | 備考 |
|---|---|---|
| 本文・ボタン・見出し（日本語を含む文字列） | `Enum.Font.GothamBold`（【既存】`UiUtil.Font`） | 日本語は端末の日本語フォントで表示される。混ざっても違和感が少ない |
| 数字だけのラベル（値段、所持 ZENII、順位の数字、残り時間、カウント） | `Enum.Font.FredokaOne`【新規提案】`UiUtil.NumberFont` | 丸くてポップ。**日本語を含む文字列には使わない**（日本語だけ別のフォントになって見た目がばらつくため） |

文字の大きさ（設計値。UIScale 前）:

| 用途 | Regular | Compact |
|---|---|---|
| 画面タイトル（「ショップ」「ラウンド結果」） | 34 | 28 |
| タブ・ボタン | 24 | 22 |
| カードの名前 | 22 | 21 |
| 値段・ZENII | 26 | 24 |
| 補足（「あと約3ラウンド」） | 21 | 21 |

- 文字は `TextScaled` を使わず、上の固定サイズ＋UIScale で大きさをそろえる（`TextScaled` だと同じ画面で文字の大きさがばらつく）。はみ出す可能性のある名前は `TextTruncate=AtEnd`、説明文は `TextWrapped=true` ＋ `AutomaticSize=Y`。

### 1.4 ZENII の表示

- 形: `[icon_coin] 1,175`。アイコンは左、数字は右。アイコンの大きさは数字の文字サイズ × 1.1。
- 数字は **3桁ごとのカンマ区切り**。上限なし（economy-and-shop.md §1.3）なので、ラベルは `AutomaticSize=X` にして桁が増えても切れないようにする。
- 文の中で書くときは「1,200 ZENII」（UI の狭い所では game-spec.md §9.1 のとおり「Z」と略してよい）。
- 増減はアニメーションする: 増えたら 0.6 秒でカウントアップ＋アイコンが1回跳ねる。減ったら（購入）すぐ新しい値にして、「-1,200」を赤で0.8秒だけ上に浮かせて消す。
- 値の出どころ: 【既存】Player 属性 `Zenii`（`SessionDataService` が書く）。`nil`（読み込み中）のときは「—」を表示する。

【新規提案】`UiUtil.formatNumber`:

```lua
-- 1175 -> "1,175"、-1200 -> "-1,200"
function UiUtil.formatNumber(n: number): string
	local s = tostring(math.floor(math.abs(n)))
	local parts = {}
	while #s > 3 do
		table.insert(parts, 1, string.sub(s, -3))
		s = string.sub(s, 1, -4)
	end
	table.insert(parts, 1, s)
	return (if n < 0 then "-" else "") .. table.concat(parts, ",")
end
```

- Robux の値段は economy-and-shop.md §5.5 のとおり、フォントの Robux 記号 `utf8.char(0xE002)` を使う（自作画像は作らない）。例: `utf8.char(0xE002) .. " 199"`。
- **この文書の図や文言の「R$」は、画面では Robux 記号 `utf8.char(0xE002)` に置き換えて表示する**（例: 「R$ 25 で買う」は `utf8.char(0xE002) .. " 25 で買う"`）。

### 1.5 アイコン（UiAssets）

- ファイル名は economy-and-shop.md §5.5 の一覧に合わせる。この文書で新しい画像ファイルは増やさない。
- `src/shared/UiAssets.luau`【spec案】に `rbxassetid` を書く。**今は全部仮（`rbxassetid://0`）**。アップロード後に差し替える。
- 画像が仮の間（`rbxassetid://0`）は、ImageLabel の代わりに文字の代用表示を出す（下の表の「仮の間の代用」）。画像が読めなくても意味が伝わるようにするため。

```lua
-- src/shared/UiAssets.luau（仮。アップロード後に本物の ID に差し替える）
local UiAssets = {
	icon_coin = "rbxassetid://0",
	icon_timer = "rbxassetid://0",
	icon_crown_gold = "rbxassetid://0",
	icon_crown_silver = "rbxassetid://0",
	icon_crown_bronze = "rbxassetid://0",
	icon_lock = "rbxassetid://0",
	icon_check = "rbxassetid://0",
	icon_close = "rbxassetid://0",
	badge_new = "rbxassetid://0",
	tab_featured = "rbxassetid://0",
	tab_skin = "rbxassetid://0",
	tab_landing = "rbxassetid://0",
	tab_emote = "rbxassetid://0",
	tab_other = "rbxassetid://0",
	btn_shop = "rbxassetid://0",
	btn_emote = "rbxassetid://0",
	item_ball = "rbxassetid://0",
	item_bouncer = "rbxassetid://0",
	item_beachball = "rbxassetid://0",
	item_barrel = "rbxassetid://0",
	item_crate = "rbxassetid://0",
	frame_card_9slice = "rbxassetid://0", -- SliceCenter = Rect.new(32, 32, 64, 64)
	frame_panel_9slice = "rbxassetid://0",
	-- HUD 用（icon_reticle, btn_throw, ring_charge_half, bar_charge, icon_combo_burst,
	-- icon_ringout, icon_gimmick_pad, icon_gimmick_target）は §5.5 の一覧どおり。この文書の画面では使わない
}

function UiAssets.isPlaceholder(id: string): boolean
	return id == "rbxassetid://0"
end

return UiAssets
```

この文書の画面で使うアイコン:

| ファイル名（assets/ui/） | 使う場所 | 仮の間の代用 |
|---|---|---|
| icon_coin.png | ZENII の表示すべて、読み込み中のスピナー（§4.2） | 黄色い丸に「Z」 |
| icon_timer.png | ブーストの残り時間 | 「残り」の文字 |
| icon_crown_gold / silver / bronze.png | 結果画面の 1〜3位 | 「1位」「2位」「3位」の文字はいつも出すので、代用なしでよい |
| icon_lock.png | 未所持（ZENII 不足）のカード | 「不足」の文字 |
| icon_check.png | 装備中のカード | 「装備中」の文字（いつも出す） |
| icon_close.png | ショップの閉じる | 「×」の文字 |
| badge_new.png | 新着（アップデート後） | 「NEW」の文字 |
| tab_skin / tab_landing / tab_emote / tab_other.png | ショップのタブ（§2.2） | タブ名の文字はいつも出す |
| btn_shop.png | HUD のショップボタン | 「ショップ」の文字はいつも出す |
| item_ball / bouncer / beachball / barrel / crate.png | スキンタブの小見出し | 物の名前 |
| frame_card_9slice.png / frame_panel_9slice.png | カード枠・パネル枠 | 仮の間は `UICorner`＋`UIStroke` で代用 |

- 商品ごとのサムネイルは MVP では **ViewportFrame で代用**（economy-and-shop.md §5.5）。
- 「Robux商品」タブのアイコンは画像を作らず、Robux 記号 `utf8.char(0xE002)` を大きく表示する（新しい画像を増やさないため）。

---

## 2. ショップ

### 2.1 開ける条件

| フェーズ（`Shared` の属性 `RoundPhase`【既存】） | ショップボタン | ショップ画面 |
|---|---|---|
| Waiting（人数待ち＝ロビー） | 表示 | 開ける |
| Intermission（次のラウンド待ち＝ロビー） | 表示 | 開ける |
| Results（結果発表） | 表示（結果画面の「ショップを見る」からも開ける） | 開ける |
| Countdown | **非表示** | **開けない。開いていたら自動で閉じる** |
| Playing（ラウンド中） | **非表示** | **開けない。開いていたら自動で閉じる** |

- 根拠: economy-and-shop.md §5.4「Waiting / Intermission / Results のみ。Playing 開始時に自動で閉じる」、§5.1「待機中・結果発表中だけ表示」。Countdown も「ラウンド外」ではないので閉じる（解釈は §9 未決 #1）。
- 自動で閉じるのは `Shared:GetAttributeChangedSignal("RoundPhase")` で Countdown / Playing を見たとき。確認ダイアログも一緒に閉じる（購入は送らない）。
- すでにサーバーへ送った購入・装備の返事は、閉じた後でもトースト（§2.9）で結果を出す。
- サーバーも同じフェーズ条件で購入・装備を断る（§5.3。UI だけの制限にしない）。
- データが使えないとき（§4）は、ショップボタンは表示するが押すとトーストだけ出して開かない。

#### HUD のショップボタン【変更提案: HudController】

| 項目 | 内容 |
|---|---|
| 位置 | 画面左の中央（`AnchorPoint=(0,0.5)`, `Position=UDim2.new(0, 12, 0.5, 0)`）。エモートボタンはその下（economy-and-shop.md §5.1・§5.2） |
| 大きさ | 設計 72×72（Compact も同じ。UIScale 後でも 48 以上） |
| 中身 | `btn_shop.png` ＋ 下に「ショップ」の文字 |
| 状態 | 通常 / 読み込み中（右上に小さいスピナー、押すとトースト「データを読み込み中です」） / 使えない（`icon_lock` を重ねる、押すとトースト「データを読み込めなかったため、ショップは使えません」） |
| PC のキー | なし（MVP。§9 未決 #11） |
| ゲームパッド | game-spec.md §4.2「メニュー → ショップ」。MVP では `ButtonSelect` で HUD のボタン列にフォーカスを移して選ぶ（§9 未決 #11） |

HUD の ZENII 表示【変更提案: HudController】: ショップボタンの上に `[icon_coin] 1,175` の小さい丸角パネル（設計 160×44）。ショップボタンと同じフェーズだけ表示する。2倍パス所持なら右に「×2」、ブースト中なら「×1.5 12:34」の小さい札を付ける（§2.6）。

### 2.2 タブ

依頼の5タブ（左から）。economy-and-shop.md §4.1（おすすめ・その他）との違いは §9 未決 #2。

| 順 | タブ名 | アイコン | 中身と並び順 |
|---|---|---|---|
| 1 | **スキン**（最初に開くタブ） | tab_skin.png | 物ごとの小見出し（ボール → はねっこ → ビーチボール → タル → 木箱。小見出しに `item_*.png`）。見出しの中は値段の安い順。各見出しの最後にその物の **単品限定スキン（Robux）**。タブの一番最後に **ネオンスキンセット（Robux）** のカード（economy-and-shop.md §4.1「Robux 限定は最後」） |
| 2 | 着地エフェクト | tab_landing.png | 安い順。先頭は標準の「土けむり」（無料） |
| 3 | エモート | tab_emote.png | 安い順。先頭は標準の「手をふる」（無料） |
| 4 | 称号 | tab_other.png | 安い順。先頭は「ルーキー」（最初から） |
| 5 | Robux商品 | Robux 記号（画像なし） | §2.6 の並び |

- タブの見た目: 選んでいるタブは `PanelLight` より濃い白＋下線 4 px（`Equip` 色）＋文字を太く。**色だけでなく下線と位置で分かる** ようにする（§7）。
- Compact ではタブ列を横スクロール（`ScrollingFrame`, `ScrollingDirection=X`, `AutomaticCanvasSize=X`）。1タブは設計 140×56 以上。
- 所持済みになっても並び順は変えない（economy-and-shop.md §4.1。場所を覚えやすくするため）。
- 一覧は縦スクロール（`ScrollingFrame`, `AutomaticCanvasSize=Y`, `ScrollBarThickness=8`）。タブを切り替えたら先頭に戻す。前回開いていたタブはセッション中だけ覚える。

### 2.3 商品（確定値の引用）

ShopCatalog（【spec案】`src/shared/ShopCatalog.luau`、economy-and-shop.md §6 の型）に入れる中身。**価格はすべて economy-and-shop.md §2・§3 の確定値**。

#### ZENII で買う物（economy-and-shop.md §2.2）

| タブ | id | 名前 | レア度 | 価格（ZENII） |
|---|---|---|---|---|
| スキン（ボール） | skin_ball_melon | スイカボール | スターター | 150 |
| スキン（ボール） | skin_ball_neon | ネオンボール | レア | 1,200 |
| スキン（ボール） | skin_ball_planet | わくせい | スペシャル | 3,000 |
| スキン（はねっこ） | skin_bouncer_candy | キャンディ | ノーマル | 300 |
| スキン（はねっこ） | skin_bouncer_mirror | ミラーボール | レア | 1,200 |
| スキン（ビーチボール） | skin_beach_dot | 水玉 | ノーマル | 300 |
| スキン（ビーチボール） | skin_beach_moon | おつきさま | レア | 1,200 |
| スキン（タル） | skin_barrel_drum | ドラム缶 | ノーマル | 300 |
| スキン（タル） | skin_barrel_cake | ロールケーキ | レア | 1,200 |
| スキン（木箱） | skin_crate_gift | プレゼント箱 | ノーマル | 300 |
| スキン（木箱） | skin_crate_treasure | たからばこ | レア | 1,200 |
| 着地エフェクト | land_dust | 土けむり | 標準 | 0（無料・最初から所持） |
| 着地エフェクト | land_confetti | 紙ふぶき | ノーマル | 500 |
| 着地エフェクト | land_stars | 星くず | ノーマル | 500 |
| 着地エフェクト | land_hearts | ハート | ノーマル | 500 |
| 着地エフェクト | land_rainbow | にじ | レア | 1,500 |
| 着地エフェクト | land_firework | はなび | レア | 1,500 |
| エモート | emote_wave | 手をふる | 標準 | 0（無料・最初から所持） |
| エモート | emote_fistpump | ガッツポーズ | ノーマル | 400 |
| エモート | emote_bow | おじぎ | ノーマル | 400 |
| エモート | emote_spin | くるくる | レア | 1,000 |
| エモート | emote_dance | ふっとびダンス | レア | 1,000 |
| 称号 | title_rookie | ルーキー | 標準 | 0（最初から所持） |
| 称号 | title_slugger | スラッガー | — | 800 |
| 称号 | title_bouncer | ボヨンマスター | — | 800 |

- economy-and-shop.md §6 の `rarity` の型に「スターター」が無い。【新規提案】`"Starter"` を足す（表示は「スターター」）。称号はレア度を表示しない。
- 値段 0 の物（標準）は「買う」ボタンを出さず、最初から「所持」扱い。

#### Robux で買う物（economy-and-shop.md §3.1・§3.4）

| 区分 | 名前 | 種類 | 中身 | 価格 |
|---|---|---|---|---|
| ZENII をふやす | ZENII 2倍パス | Game Pass | ラウンド報酬の ZENII が 2倍。点数・順位には影響しない | 199 R$ |
| ZENII をふやす | 30分ZENIIブースト | Developer Product | 30分間、ラウンド報酬の ZENII が 1.5倍。2倍パスと重ねても最大2倍 | 25 R$ |
| ZENII パック | ZENIIパック小 | Developer Product | 500 ZENII | 49 R$ |
| ZENII パック | ZENIIパック中 | Developer Product | 1,500 ZENII | 129 R$ |
| ZENII パック | ZENIIパック大 | Developer Product | 4,000 ZENII | 299 R$ |
| 限定スキン | ネオンスキンセット | Game Pass | 5種すべての物に Robux 限定のネオン系スキン（見た目のみ） | 199 R$ |
| 限定スキン | 単品限定スキン（例: ゴールデンボール） | Game Pass（スキンごとに1つ） | Robux 限定スキン1個。永久所持 | 75 R$ |

- **【2026-11-13】本物の ID は 4852d50 で入った（一覧は release-checklist.md の「商品の番号」）。** 以下は入る前の記録: ID はすべて仮（`0`）。今のコードには `GameConfig.Monetization.DoublePassId` と `BoostProductId` だけある【既存】。【新規提案】残り（`PackSmallProductId`, `PackMediumProductId`, `PackLargeProductId`, `NeonSetPassId`, 単品限定スキンごとの `LimitedSkinPassIds = { [skinId] = 0 }`）を同じ表に足す。
- 仮 ID（`MonetizationLogic.isRealId` が false）の商品は「準備中」と表示して押せなくする（§2.4 の状態「準備中」）。今のコードも仮 ID の間は「所持なし・売らない」扱い【既存】。
- 単品限定スキンの中身（何種類・どの物か）とネオンスキンセットのスキン id は未定（§9 未決 #5）。
- MVP 後に検討（保留）の商品（限定エモートパックなど、economy-and-shop.md §3.2）は出さない。

### 2.4 カード

#### 2.4.1 レイアウト（設計値。Regular の1枚＝約 168×216、縦横比 0.78）

```
┌──────────────────────┐ ← UICorner 12 / UIStroke 2（状態で変わる §2.4.2）
│[レア]           [NEW]│ ← 左上: レア度の札（文字）。右上: 新着（アップデート後のみ）
│   ┌──────────────┐   │
│   │ ViewportFrame│   │ ← 商品の見た目（ゆっくり回転）。高さ = カードの 55%
│   │  （回転）     │   │
│   └──────────────┘   │
│ ネオンボール          │ ← 名前（1行、TextTruncate=AtEnd）
│ [coin] 1,200         │ ← 値段（ZENII なら icon_coin、Robux なら Robux 記号）
│ [状態の札]            │ ← 例「装備中」「所持」「不足 あと約3ラウンド」「購入済み」
└──────────────────────┘
```

- カード全体が1つのボタン（`ImageButton` か `TextButton`）。押すと右側（Compact も右側。§6.4）の **詳細パネル** にその商品を出す。カードを押しただけでは買わない。
- 詳細パネル: 大きいプレビュー（ViewportFrame。エモートはアバターの小さいプレビュー、着地エフェクトは床の上で再生。economy-and-shop.md §5.4）、名前、レア度、説明、値段、メインボタン。
- **全スキンの説明に「見た目だけ変わります。性能は同じです」を必ず出す**（economy-and-shop.md §5.4）。着地エフェクト・エモート・称号にも「見た目だけです。点数や強さは変わりません」を出す。
- ViewportFrame は、表示中のタブのカードだけ作る（タブを切り替えたら前のタブの中身を Destroy）。スマホの負荷対策。回転は表示中のものだけ `RenderStepped` で回す。

#### 2.4.2 状態

| 状態 | 条件（クライアントの判定） | カードの見た目 | 詳細パネルのメインボタン |
|---|---|---|---|
| **買える** | ZENII 商品・未所持・`Zenii ≥ 価格` | 縁取り `Outline`。値段は `Ink` | 緑「買う」（`Buy`） |
| **ZENII 不足** | ZENII 商品・未所持・`Zenii < 価格` | 値段を赤（`Short`）＋ `icon_lock` ＋「不足」の文字。下に「あと約Nラウンド」 | 灰色「ZENII が足りません」（押せない）＋「あと 350 ZENII（約14ラウンド）」 |
| **所持** | 所持済み・装備していない | 右上に「所持」の札（白地に紺の文字、点線の縁 `UIStroke` 2） | 青「装備する」（`Equip`） |
| **装備中** | 所持済み・装備中 | `icon_check` ＋「装備中」の札。縁取りを太く（4）＋ `Equip` 色 | 灰色「装備中」（押せない）。スキンだけ下に小さく「はずす」ボタン（§2.8） |
| **限定**（Robux・未所持） | Robux 商品・未所持・本物の ID | 紫の帯（`Limited`）に「限定」の文字。値段は Robux 記号＋数字 | 紫「R$ 199 で買う」→ Roblox 標準の購入画面（§2.7） |
| **購入済み**（Game Pass 所持） | Game Pass を持っている | 「購入済み」の札 ＋ `icon_check` | 限定スキン: 「装備する」/「装備中」。2倍パス: 「購入済み（ずっと有効）」（押せない） |
| **2倍パスで適用中** | 30分ブーストのカード・2倍パス所持 | 「2倍パスで適用中」の札 | **購入ボタンを出さない**（§2.6） |
| **準備中** | Robux 商品・仮 ID（0） | 灰色の札「準備中」 | 灰色「準備中」（押せない） |
| **処理中** | 購入・装備の返事待ち | カードの上に小さいスピナー（§4.2 と同じ部品） | ボタンの文字を「…」にして押せない。**全カードの購入・装備ボタンを押せなくする**（二重送信防止） |
| **使えない** | データが読み込み中・失敗（§4） | 全カードの値段の横に `icon_lock` | 灰色「使えません」（押せない）＋理由の1行 |

- 「あと約Nラウンド」の計算（economy-and-shop.md §4.1）: `N = ceil(不足分 / 平均)`。`平均 = 25`（暫定基準）。**5ラウンド以上遊んだら** 直近10回の通常報酬（初勝利を除く）の平均を使い、平均が 25 より小さい・取れないときは 25 を使う（`平均 = max(25, 直近の平均)`）。
  - 今のコードでは `roundsPlayed` と `recentRewards` はサーバーのプロフィールにしかない【既存: ProfileLogic】。クライアントに送るため、`ProfileUpdated` に `rewardAverage`（サーバーで上の式を計算した値）を入れる【新規提案 §5.2】。
  - 表示は「あと約Nラウンド」。N が 100 を超えたら「あと約100ラウンド以上」。
- 状態の優先順位（上ほど強い）: 使えない ＞ 処理中 ＞ 装備中 ＞ 購入済み／所持 ＞ 2倍パスで適用中 ＞ 準備中 ＞ 限定 ＞ 買える／ZENII 不足。

### 2.5 購入確認ダイアログ（ZENII 商品）

- 出す条件: **価格 1,000 ZENII 以上の ZENII 商品だけ**（economy-and-shop.md §5.4）。1,000 未満は「買う」を押したらすぐ送る（変える場合は §9 未決 #4）。
- Robux 商品はこのダイアログを出さず、Roblox 標準の購入画面だけ（economy-and-shop.md §5.4）。

```
┌───────────────────────────────────────────┐
│  これを買いますか？                          │
│  ┌────────┐  ネオンボール（レア）             │
│  │ 回転   │  見た目だけ変わります。性能は同じです │
│  └────────┘                                 │
│  ねだん      [coin] 1,200                    │
│  いまの ZENII [coin] 1,875  →  買ったあと [coin] 675 │
│                                             │
│   ┌──────────┐            ┌──────────┐      │
│   │  やめる   │            │   買う    │      │
│   └──────────┘            └──────────┘      │
└───────────────────────────────────────────┘
```

| 項目 | 内容 |
|---|---|
| ScreenGui | `ShopDialog`（DisplayOrder 30）。後ろを半透明の黒（Transparency 0.5）で覆い、後ろのボタンを押せなくする（暗幕を `TextButton`, `AutoButtonColor=false`, `Text=""` にして入力を吸う） |
| 大きさ | 幅 Scale 0.5（Compact 0.8）、`UISizeConstraint` MaxSize 560×（設計値）。中央 |
| ボタン | 「やめる」左（白地・紺の縁）、「買う」右（`Buy`）。どちらも設計 200×64。間は 24 以上 |
| 既定の選択 | ゲームパッドは「やめる」を選んだ状態で開く（押し間違い防止） |
| 閉じ方 | 「やめる」、暗幕を押す、B ボタン、Esc。フェーズが Countdown/Playing になったら自動で閉じる（何も送らない） |
| 「買う」を押した後 | ダイアログをすぐ閉じ、カードを「処理中」にして `ShopPurchase` を呼ぶ（§5.2） |
| 残高の再確認 | ダイアログを開いている間に `Zenii` 属性が変わり、価格に足りなくなったら「買う」を灰色にして「ZENII が足りません」に変える |

### 2.6 Robux商品タブ

並び（上から）:

1. 見出し「ZENII をふやす」: ZENII 2倍パス、30分ZENIIブースト
2. 見出し「ZENII パック」: 小 → 中 → 大
3. 見出し「限定スキン」: ネオンスキンセット、単品限定スキン（物の順: ボール → はねっこ → ビーチボール → タル → 木箱）
4. 一番下に案内の行（カードではない）: 「プライベートサーバー（無料）: 報酬50%・初勝利ボーナスなし」（economy-and-shop.md §3.3。置き場所は §9 未決 #2）

タブの一番上に、いつも次の1行を出す: 「ZENII は見た目アイテムにだけ使えます。強さや点数は変わりません」（economy-and-shop.md §3.4 の方針）。

#### 2.6.1 ZENII 2倍パスのカード

| 状態 | 判定（【既存】Player 属性） | 表示 |
|---|---|---|
| 持っていない（`NotOwned`）・本物の ID | `DoublePassState == "NotOwned"`（確認済み） | 「R$ 199 で買う」。説明「ラウンド報酬の ZENII が2倍（初勝利ボーナスも2倍）。点数・順位は変わりません」 |
| 持っている（`Owned`） | `DoublePassState == "Owned"`（`HasDoublePass == true` と同じ） | 「購入済み」＋ `icon_check`。ボタンは出さない |
| わからない（`Unknown`） | `DoublePassState == "Unknown"`（確認中。下の注） | ボタンは出さず「確認中…」（所持かどうか決まるまで。二重購入を防ぐ） |
| 仮 ID | `GameConfig.Monetization.DoublePassId` が 0 | 「準備中」 |

2倍パスの所持は、サーバー側（`MonetizationLogic.PassState`）で `Owned`（持っている）/ `NotOwned`（持っていない）/ `Unknown`（わからない）の3状態。参加時の確認（`UserOwnsGamePassAsync`）が失敗・未完了のあいだは `Unknown` で、裏で5秒おきに最大3回、確認し直す（報酬の計算・購入画面の判定のたびにも確認し直す）。仮 ID（0）の間は `NotOwned` 扱い。

【既存】の Player 属性は `HasDoublePass`（`Owned` のときだけ true）と `CanBuyBoost` の2つで、**`Unknown` と `NotOwned` はどちらも `HasDoublePass == false`**。属性だけでは区別できないので、次を使う:
- 【採用: MonetizationService】属性 `DoublePassState`（`"Owned"` / `"NotOwned"` / `"Unknown"`）を `publish` で足す（プロデューサー決定 2026-11-11）。UI はこれで3状態を出し分ける。`HasDoublePass` / `CanBuyBoost` は今のまま残す。

#### 2.6.2 30分ZENIIブーストのカード

| 状態 | 判定 | 表示 |
|---|---|---|
| **2倍パス所持** | `HasDoublePass == true` | **購入ボタンを出さない**。札「2倍パスで適用中」。説明「2倍パスを持っているので、ブーストは必要ありません（倍率は最大2倍）」（economy-and-shop.md §3.4） |
| 買える・ブーストなし | `CanBuyBoost == true` かつ 残り 0 | 「R$ 25 で買う」。説明「30分間、ラウンド報酬の ZENII が1.5倍。2倍パスと重ねても最大2倍」 |
| 買える・ブースト中 | `CanBuyBoost == true` かつ 残り > 0 | 上に `icon_timer`「残り 12:34」。ボタン「R$ 25 で30分のばす」（重ねると延長【既存: MonetizationLogic.extendBoost】） |
| 2倍パスの所持を確認中（`Unknown`） | `DoublePassState == "Unknown"`（本物の ID・データ読み込み済み） | **購入ボタンを出さない**。「確認中…」。確認できたら自動で上のどれかに切り替わる（2倍パス所持者にブーストを売らないため。監査指摘） |
| 買えない（仮 ID・データ未読み込み） | 上以外で `CanBuyBoost ~= true` かつ `DoublePassState ~= "Owned"` | データ未読み込み（`Loading` / `WaitingLock` / `Failed` / `Lost`）なら「使えません」、それ以外は「準備中」 |

- 残り時間: `残り = BoostExpiresAt − workspace:GetServerTimeNow()`。`BoostExpiresAt` は【既存】Player 属性（サーバーの `os.time()` の秒）。`GetServerTimeNow()` も Unix 秒なので引き算できる。
- 表示形式: 1時間未満は `M:SS`（【既存】`UiUtil.formatTime`）、1時間以上（重ねて延長したとき）は `H:MM:SS`。1秒ごとに更新（`task.wait(1)` のループ、ショップを開いている間だけ）。0 になったら「ブーストなし」の状態に戻す。
- 2倍パスを買った瞬間（`HasDoublePass` が true になった）に、ブーストのカードを「2倍パスで適用中」に切り替える（`player:GetAttributeChangedSignal("HasDoublePass")`）。
- ブースト中に 2倍パスを買った人: ブーストの期限は進み続ける（倍率は2倍が使われる）。カードは「2倍パスで適用中」だけ出し、残り時間は出さない（§9 未決 #6）。
- サーバーも購入画面を出す前に 2倍パスの所持を確かめる（【既存】`MonetizationService.canPromptBoost`。§5.3）。`NotOwned` と確認できたときだけ true で、`Unknown` では false（ボタンも購入画面も出ない）。
- 報酬の倍率は `Unknown` のあいだ「持っていない」扱いで計算する（待たない）。このとき結果画面に `passUnknown` で知らせる【既存: ResultController】。

#### 2.6.3 ZENII パック

- カード: 「ZENIIパック小」、大きく `[coin] 500`、値段「R$ 49」。中・大も同じ形（1,500 / 129、4,000 / 299）。スマホ（Compact）では名前が隠れないよう「Zパック小／中／大」と短く出す（PCは「ZENIIパック小」のまま）。
- 割安度の表示（「お得」など）は MVP では出さない（新しい表現・数字を作らないため。必要なら economy-and-shop.md §3.4 の「1 R$ あたり」を使って別途決める）。
- 説明: 「ZENII は見た目アイテムにだけ使えます」。

#### 2.6.4 限定スキン（Game Pass）

- 未所持: 「限定」状態（§2.4.2）。所持: 「購入済み」＋「装備する／装備中」。
- スキンタブにも同じカードを出す（§2.2）。どちらで買っても同じ処理。

### 2.7 購入・装備の流れ（サーバーが確定する）

**クライアントは商品 ID だけを送る。価格・残高・所持・倍率は送らない。** サーバーはサーバー側の ShopCatalog と保存データだけを見て決める（game-spec.md §11「ショップ」）。

#### ZENII 商品を買う

```
[買う] 押す
  → (1,000 以上) 確認ダイアログ → [買う]
  → カードを「処理中」、全購入ボタンを無効
  → ShopPurchase:InvokeServer(itemId)            ← 送るのは itemId だけ
  ← { ok, code, balance?, itemId }               ← サーバーが確定した結果
  → ok: トースト「ネオンボール を買いました！」、カードを「所持」に、ZENII の減るアニメ
     ng: トースト（§2.9 の文言）、カードを元の状態に
  → 処理中を解除
```

- `Zenii` 属性と `ProfileUpdated`（§5.2）でも同じ結果が届く。**画面の最終的な状態は属性と ProfileUpdated で決める**（返り値はトーストを出すためだけに使う）。返り値と属性の順番が前後しても表示が崩れないようにする。
- 返事が 10 秒（仮）来ないとき: 処理中を解除してトースト「通信に失敗しました。もう一度ためしてください」。（後から購入が成功していた場合は ProfileUpdated で「所持」に変わる）

#### Robux 商品を買う

```
[R$ 25 で買う] 押す
  → カードを「処理中」
  → ShopPromptRobux:InvokeServer(productKey)     ← "double_pass" / "boost_30m" / "pack_s" など
  ← { ok, code }                                 ← ok ならサーバーが MarketplaceService の購入画面を出した
  → ng: トースト（§2.9）、処理中を解除
  → ok: Roblox 標準の購入画面が出る。処理中は購入画面が閉じるまで続ける
      MarketplaceService.PromptProductPurchaseFinished / PromptGamePassPurchaseFinished（クライアント側）で閉じたのを知る
      - 買わなかった: 何も出さずに処理中を解除
      - 買った: 「反映中…」を出して待つ。ProfileUpdated（reason = "robux"）か属性（Zenii / BoostExpiresAt / HasDoublePass）が変わったら
        トースト「購入しました！」を出して処理中を解除
      - 10 秒（仮）待っても反映されない: トースト「購入の反映に時間がかかっています。しばらくしても反映されないときは、入り直してください」
```

- 購入画面（`PromptProductPurchase` / `PromptGamePassPurchase`）は **サーバーが出す**（サーバーで所持・2倍パス・データの状態を確かめてから出すため。economy-and-shop.md §3.4「購入画面を出す前に、サーバーでも UserOwnsGamePassAsync で所持を確かめ」）。
- Developer Product（ブースト・パック）の付与は `ProcessReceipt` で行い、**保存が成功してから** `PurchaseGranted` を返す（game-spec.md §10.3）。保存できなければ `NotProcessedYet`（Roblox が再試行する）。UI はこの待ちの間「反映中…」を出すだけで、付与したと表示しない。

### 2.8 装備の切り替え

| カテゴリ | 装備の単位 | 切り替え方 |
|---|---|---|
| スキン | 物ごとに1つ（ボール用、はねっこ用…）。何も装備しない＝元の見た目 | 「装備する」で同じ物の前のスキンと入れ替え。装備中のスキンの詳細パネルに「はずす」（元の見た目に戻す） |
| 着地エフェクト | 1つ。最初は「土けむり」 | 「装備する」で入れ替え。「はずす」はなし（何か1つは必ず装備） |
| 称号 | 1つ。最初は「ルーキー」 | 同上 |
| エモート | 装備しない。所持しているものはエモートホイールに全部出る | カードは「所持（エモートで使えます）」と出す。装備ボタンはなし（§9 未決 #8） |
| 限定スキン（Game Pass） | スキンと同じ | スキンと同じ |

```
[装備する] 押す
  → カードを「処理中」
  → ShopEquip:InvokeServer(itemId, true)         ← はずすときは (itemId, false)
  ← { ok, code, equipped }
  → ok: 前に装備していたカードを「所持」、今のカードを「装備中」に（最終状態は ProfileUpdated で決める）
     ng: トースト（§2.9）
```

- 装備の変更はラウンド外だけ（ショップが開ける時と同じ）。サーバーも Countdown / Playing 中は断る（§5.3）。
- スキンの見た目は投げた時にサーバーが付ける（game-spec.md §10.3 `CosmeticService`）。ショップは装備を記録するだけ。

### 2.9 エラーなどの文言

サーバーの返り値の `code` → トーストの文言。トーストは画面上部中央（タイマーの下。Compact は上から 18%）に 2.5 秒、同時に1つ（新しいものが来たら前のものと入れ替え）。

| code | 文言 | 色・アイコン |
|---|---|---|
| `ok`（ZENII 購入） | 「{名前} を買いました！」 | 緑の帯＋ `icon_check` |
| `ok`（装備） | 「{名前} を装備しました」 | 青の帯＋ `icon_check` |
| `ok`（はずす） | 「{名前} をはずしました」 | 青の帯 |
| （Robux 反映） | 「購入しました！」 | 紫の帯＋ `icon_check` |
| `insufficient` | 「ZENII が足りません（あと {不足分} ZENII）」 | 赤の帯＋ `icon_lock` |
| `already_owned` | 「もう持っています」 | 白の帯 |
| `not_owned` | 「まだ持っていません」 | 白の帯 |
| `not_equippable` | 「これは装備するものではありません」 | 白の帯 |
| `not_found` | 「この商品は今は買えません」 | 白の帯 |
| `not_for_sale` | 「準備中です」 | 白の帯 |
| `has_double_pass` | 「2倍パスで適用中なので、ブーストは必要ありません」 | 白の帯 |
| `phase` | 「ラウンド中はショップを使えません」 | 白の帯 |
| `data_loading` | 「データを読み込み中です。少し待ってからもう一度ためしてください」 | 白の帯＋スピナー |
| `data_failed` | 「データを読み込めなかったため、ショップは使えません」 | 赤の帯＋ `icon_lock` |
| `busy` | 「前の処理が終わるまで待ってください」 | 白の帯 |
| `rate_limited` | 「少し待ってからもう一度ためしてください」 | 白の帯 |
| `bad_request` | 「この商品は今は買えません」（不正な引数。細かい理由は出さない） | 白の帯 |
| （クライアント: 10秒返事なし・`InvokeServer` のエラー） | 「通信に失敗しました。もう一度ためしてください」 | 白の帯 |
| （Robux: 10秒反映なし） | 「購入の反映に時間がかかっています。しばらくしても反映されないときは、入り直してください」 | 白の帯 |

- 帯の色だけでなく、先頭のアイコンと文言で意味が分かるようにする（§7）。
- 文言の `{名前}` は ShopCatalog の `displayName`、`{不足分}` は `価格 − Zenii`（カンマ区切り）。

---

## 3. 結果画面（8秒）

【既存】`ResultController` が `RoundResults` を受けて Results フェーズの間だけ出している。これを下の内容に作り直す【変更提案】。

### 3.1 受け取るデータ（RoundResults）

【既存】`RewardService.grant` が全員に `FireClient` で送る形:

```lua
{
	voided = boolean, -- 不成立ラウンド（参加報酬のみ）
	entries = { -- 順位の順（同順位あり。RankLogic）
		{ userId = number, name = string, rank = number, score = number, ringOuts = number, hits = number },
	},
	longest = { name = string, distance = number }?, -- 最長ふっとばし
	maxCombo = { name = string, count = number }?, -- 最大コンボ（2以上のとき）
	reward = -- 受け取る本人の分だけ。参加していない人は nil
		{ participation, rank, score, firstWin, base, multiplier, privateServer: boolean, total, balance, myRank }
		-- データ読み込み中・失敗の人は下の形（付与していない）
		or { unavailable = true, myRank = number },
}
```

【新規提案】足す項目（理由つき）:

| 項目 | 形 | 理由 |
|---|---|---|
| `privateServer` | boolean（一番上の階層） | 参加していない人（`reward = nil`）にもプライベートサーバーの表示を出すため。今は `reward.privateServer` にしかない |
| `entries[i].title` | string?（称号の id） | 結果画面で名前の下に称号を出す（economy-and-shop.md §2.2「結果画面の名前の下に表示」）。称号の装備を保存するようになってから |
| `myScore` | `{ hit, distance, ringOut, gimmick, selfFall }`（各 number） | 自分のスコア内訳。ScoreService で `ScoreEvent` の kind（Hit / Distance / RingOut / Pad＋Target / SelfFall）ごとに点を足しておき、本人にだけ送る。合計は `entries` の自分の `score` と一致させる |
| `reward.activityMet` | boolean | 順位報酬・初勝利が 0 になった理由（有効命中3回以上またはギミック2回以上が必要。game-spec.md §9.2）を出すため。`RewardLogic.meetsActivity` の結果 |

### 3.2 画面の中身

| 区画 | 内容 |
|---|---|
| タイトル | 「ラウンド結果」。不成立なら下に「人数が足りなくなったのでラウンド不成立（参加報酬のみ）」【既存の文言】 |
| プライベートサーバーの帯 | `privateServer` のとき、タイトルのすぐ下に **「プライベートサーバー: 報酬50%・初勝利ボーナスなし」** を必ず出す（紫の帯＋白文字、鍵などの記号は付けない） |
| 順位表 | 最大8人（`GameConfig.Round.MaxPlayers`）。1行 = 順位（王冠アイコン＋「1位」の文字）、名前（＋称号）、点数、場外、命中。**自分の行を強調**（§3.3） |
| ハイライト | 「最長ふっとばし: {名前} {距離} studs」「最大コンボ: {名前} {数}」【既存の文言】 |
| 自分のスコア内訳 | `myScore` があれば: 命中 +{hit}、ふっとばし +{distance}、場外 +{ringOut}、ギミック +{gimmick}、自分で落ちた {selfFall}（0 の項目は出さない）、合計 {score}点 |
| 獲得 ZENII の内訳 | §3.4 |
| もうすぐ買える | 所持していない ZENII 商品のうち、`価格 − 所持` が一番小さい物を1つ: 「もうすぐ買える: {名前} あと約Nラウンド」（economy-and-shop.md §5.3。N は §2.4.2 の式）。もう買える物があれば「{名前} が買えます！」 |
| 下の段 | 左「ショップを見る」ボタン（§2.1。Results 中は開ける）、右「次のラウンドまで N」（§3.6） |

### 3.3 自分の行の強調

- 背景を `MeRow`（薄い黄色）、縁取り 3（`Equip` 色）。
- 行の左端に「▶」、名前の後ろに「（あなた）」【既存の文言】。
- 0.0〜0.6 秒で1回だけ `UIScale` 1.0 → 1.05 → 1.0 に跳ねる。
- 1位〜3位の行は `icon_crown_gold / silver / bronze` と「1位」「2位」「3位」の文字。同順位は同じ王冠（例: 1位, 1位, 3位）。
- Compact は **上位4人＋自分**（4位より下のときは5行目に自分）【既存の動き】。Regular は8人全員。

### 3.4 獲得 ZENII の内訳

`reward` の値をそのまま並べる（クライアントで計算し直さない）。

```
┌──────────── あなたの獲得 ZENII ────────────┐
│ 参加            +10                       │
│ 順位（1位）      +15                       │
│ スコア（355点）  +17                       │
│ 初勝利ボーナス   +30   ← firstWin > 0 のときだけ │
│ ─────────────────────                     │
│ 小計             72    ← base              │
│ （プライベートサーバー ×0.5 ← privateServer のときだけ。このとき初勝利の行は出ない） │
│ 2倍パス          ×2    ← multiplier = 2     │
│ （30分ブースト   ×1.5  ← multiplier = 1.5 のとき） │
│ ─────────────────────                     │
│ 合計  [coin] +144   所持 [coin] 1,319      │ ← total, balance（例: 所持 1,175 から）
└───────────────────────────────────────────┘
```

| 行 | 出す条件 | 値 |
|---|---|---|
| 参加 | いつも | `+participation` |
| 順位 | いつも | `+rank`（括弧に `myRank` 位）。`rank = 0` で `activityMet == false` なら下に小さく「順位報酬は 命中3回以上 か ギミック2回以上 で もらえます」 |
| スコア | いつも | `+score`（括弧に自分の点数） |
| 初勝利ボーナス | `firstWin > 0` | `+firstWin`（倍率前の値。プライベートサーバーでは出ない） |
| 小計 | 倍率か係数があるとき | `base` |
| プライベートサーバー ×0.5 | `privateServer == true` | 文字だけ |
| ZENII 倍率 | `multiplier > 1` | `multiplier == 2` → 「2倍パス ×2」、`multiplier == 1.5` → 「30分ブースト ×1.5」（倍率の値から名前を決める。2倍パス所持者にはブーストは使われないので、2 なら必ず2倍パス【既存: MonetizationService.multiplierFlags】） |
| 合計 | いつも | `+total`。カウントアップ（§3.5）。倍率で端数が出たときは下に小さく「（端数は切り捨て）」（`base × 係数 × 倍率` が整数でないとき） |
| 所持 | いつも | `balance`（カンマ区切り） |

- 倍率は **初勝利ボーナスにもかかる**（economy-and-shop.md §3.4。例: 2倍パスなら初勝利 +30 は +60）。この画面では倍率前の「+30」を内訳に出し、倍率は合計にまとめてかける（サーバーの計算 `floor(base × 係数 × 倍率)` と同じ並び）。
- 倍率の札は数字だけでなく名前（「2倍パス」「30分ブースト」）を必ず付ける（§7）。
- 倍率は ZENII だけにかかる。点数・順位の欄には倍率を一切出さない。

特別なとき:

| 状況 | 獲得 ZENII 欄の表示 |
|---|---|
| `reward == nil`（参加していない・途中参加で次のラウンドから） | 「次のラウンドから参加できます」【既存の文言】 |
| `reward.unavailable == true` | 「データを読み込めませんでした。少し待ってから入り直してください」＋2行目「このラウンドの ZENII はもらえませんでした」（§4.4）。このとき `DataStatus == "Loading"` / `"WaitingLock"` なら2行目を「データを読み込み中のため、このラウンドの ZENII はもらえませんでした」にする（読み込めても、この分は後から付かない。決定済み §9 #3） |
| `voided == true` | 内訳は参加だけになる（サーバーの値どおり）。タイトル下の不成立の文言で理由が分かる |
| `total == 0`（放置・15秒未満） | 内訳をそのまま出す（全部 +0）。追加の説明は出さない |

### 3.5 0〜8秒の演出タイミング

0 秒 = `RoundResults` を受け取った時刻（Results フェーズの開始とほぼ同じ）。全体の長さは `GameConfig.Round.ResultsTime`（8秒）。

| 時刻（秒） | 演出 |
|---|---|
| 0.0〜0.3 | 暗幕（Transparency 1 → 0.4）、パネルが下から 40 px 上がりながら表示（`Back` イージング）。タイトル |
| 0.2 | プライベートサーバーの帯・不成立の文言（該当時） |
| 0.3〜1.5 | 順位表の行を **下位から上位へ** 0.12 秒ずつ順に出す（8人なら 0.3〜1.26）。各行は左から 20 px スライド＋フェード |
| 1.5〜2.1 | 自分の行の強調（§3.3 の跳ね）。王冠アイコンが 1.3 → 1.0 に縮む |
| 2.1〜2.7 | ハイライト（Compact は 1 行ずつ 2 秒ごとに切り替え。economy-and-shop.md §5.3） |
| 2.7〜3.3 | 自分のスコア内訳（1行ずつ 0.1 秒間隔） |
| 3.3〜4.5 | 獲得 ZENII の内訳を 1 行ずつ 0.2 秒間隔（参加 → 順位 → スコア → 初勝利 → 小計 → 係数 → 倍率）。倍率の札はスタンプのように 1.4 → 1.0 |
| 4.5〜5.3 | 合計をカウントアップ（0.8 秒。【既存】`countUp` は 20 段 × 0.04 秒）。終わりに `icon_coin` が跳ねる |
| 5.3〜5.6 | 所持 ZENII を新しい値に（カウントアップ 0.3 秒） |
| 5.6〜6.0 | 「もうすぐ買える」をフェードイン |
| 0.0〜8.0 | 下の段「次のラウンドまで N」を最初からずっと出す（§3.6）。パネル下端に、残り時間の細いバー（8秒で 1 → 0） |
| 8.0（フェーズが変わる） | パネルを 0.2 秒でフェードアウトして `Enabled=false` |

- `RoundResults` が遅れて届いたとき（Results の残りが 8 秒より短い）: 残り時間 `r = PhaseEndsAt − GetServerTimeNow()` が 5 秒未満なら、0.3〜6.0 の演出を **全部一度に表示**（スライドなし、カウントアップなし）にする。
- 【既存】の「結果の Remote がフェーズ属性より先に届くことがあるので、表示直後 1 秒は閉じない」は残す。
- ショップを開いたとき（「ショップを見る」）は結果画面を隠さずショップを上に重ねる（ショップの DisplayOrder 20 ＞ 結果 10）。ショップを閉じたら結果画面に戻る。
- 演出中でも、画面のどこかを押せば残りの演出を飛ばして全部表示する（タップ・クリック・A ボタン）。

### 3.6 次のラウンドまでのカウント

Results の後は、人数が `GameConfig.Round.MinPlayers` 以上なら Intermission、足りなければ Waiting に戻る【既存: RoundLogic.step】。結果画面では **次のラウンド（Countdown）が始まるまで** の目安を出す。

```lua
local r = GameConfig.Round
local resultsLeft = math.max(0, PhaseEndsAt - workspace:GetServerTimeNow())
local n = #Players:GetPlayers()
if n >= r.MinPlayers then
	local inter = if n >= r.MaxPlayers then r.IntermissionFullTime else r.IntermissionTime
	label.Text = `次のラウンドまで {math.ceil(resultsLeft + inter)}`
else
	label.Text = `人数待ち（あと{r.MinPlayers - n}人）`
end
```

- 【変更提案】今のコードは Results の残り秒数だけを「次のラウンドまで」と出している。Intermission の HUD の「次のラウンドまで」（Intermission の残り）と数字がつながるよう、上の式に変える。
- 人数が変わるとずれるので毎フレーム計算し直す（目安の表示）。
- Intermission 中に8人そろうと残りが短くなる【既存】ので、結果画面の数字が途中で減ることがある。これは正しい動き。

---

## 4. データの読み込み待ち・読み込み失敗

### 4.1 コードの挙動（DataService / SessionDataService）

【既存】Player 属性 `DataStatus`（`SessionDataService` が書く）:

| `DataStatus` | 意味（DataLogic.Status） | 報酬 | 購入・装備 | 保存 |
|---|---|---|---|---|
| （属性なし） | 参加直後、まだ属性が届いていない | — | — | — |
| `Loading` | 読み込み中 | **付与しない** | 不可 | しない |
| `WaitingLock` | 前のサーバーのロックが残っていて、裏で自動に読み直している最中（下の「自動で読み直す」）。画面は「前のサーバーのデータを待っています」＋小さく「このあいだのZENIIはもらえません」（§4.2） | **付与しない（もらえない）** | 不可 | しない |
| `Loaded` | 読み込み成功 | 付与 | 可 | する |
| `MemoryOnly` | Studio など DataStore が使えない。メモリだけで遊べる | 付与（メモリだけ） | 可 | しない |
| `Failed` | 読み込み失敗（ロック待ちが5分半で終わったときも）。**このセッション中ずっと** 保存しない | **付与しない** | 不可 | しない |
| `Lost` | 途中でロックを失った／ほかのサーバーが書いた。以後保存しない | **付与しない** | 不可 | しない |
| `Released` | 退出時の保存が終わった | — | — | — |

- 読み込みはセッションロックつき。前のサーバーのロック（`session.lockedAt`）が `GameConfig.Data.SessionLockTimeout = 300` 秒（5分）より新しいと「locked」で失敗する。前のサーバーが正しく終われずロックを外せなかったとき、**最大5分読めない**。
- 失敗したら待ってリトライする: 最大 `MaxAttempts = 5` 回、待ちは 1, 2, 4, 8 秒（`RetryBaseDelay = 1`、上限 `RetryMaxDelay = 8`）。つまり **普通は数秒で Loaded**。5回やってもほかのサーバーのロックが残っていたら（約15秒＋通信時間）、すぐ Failed にせず `WaitingLock` に入る（下）。壊れたデータ（`corrupt`）・新しすぎるデータ（`too_new`）はリトライせずすぐ Failed。
- **自動で読み直す（ロック待ち）**: 5回とも「locked」だったら `DataStatus = "WaitingLock"` にして、裏で `LockWaitInterval = 15` 秒ごとに読み直す。取れたら `Loaded`。`LockWaitMax = 330` 秒（5分半。`SessionLockTimeout` の5分＋余裕。ロックが自然に古くなるまで待てる長さ）たっても取れなければ `Failed`。この間は報酬・購入・装備・保存すべて止まる（`Loading` と同じ扱い）。
- `Failed` になったあとは、自動で `Loaded` に戻ることはない（もう読み直さない）。入り直すしかない。
- 報酬: `RewardService.grant` は `SessionDataService.get(player)` が nil（Loading / Failed / Lost）の人に **付与せず**、`reward = { unavailable = true, myRank }` を送る。**付与しなかった分を後で付ける仕組み（保留して後で渡す）は作らない**（プロデューサー決定 2026-11-11。§4.4、§9 未決 #3）。
- ブースト購入ボタン: 【既存】`CanBuyBoost` はデータ未読み込み中は false。
- 今の HUD【既存】は、`WaitingLock` のとき「前のサーバーのデータを待っています（自動で読み込みます）。読み込めるまで報酬は出ません」（この文言は §4.2 のとおり1行目＋小さい2行目「このあいだのZENIIはもらえません」に変える【変更提案】）、Failed のとき「データを読み込めませんでした。少し待ってから入り直してください」、Lost のとき「データを保存できなくなりました。少し待ってから入り直してください」をタイマーの下に出している（`dataNotice`。読めたら消える）。結果画面【既存】も `Loading` / `WaitingLock` を同じ「読み込み中」扱いにしている。この文書の §4.3 の全画面案内はこれに **足す** もの。

### 4.2 読み込み中の表示

| 項目 | 内容 |
|---|---|
| 出す条件 | `DataStatus` が `Loading` か属性なし（`WaitingLock` は下の「長いとき」） |
| 出し方 | 参加から **0.5 秒たっても** `Loading` のときだけ出す（すぐ読めたときにちらつかないように） |
| 形 | **全画面にしない**（フリープレイは遊べるため）。画面上部中央（HUD のタイマーの下、`dataNotice` の位置）に丸角パネル（設計 320×56）: スピナー＋「データを読み込み中…」 |
| スピナー | `icon_coin.png` を 1 秒で1回転（`Rotation` を `RenderStepped` で回す）。新しい画像は作らない。仮の間は「…」の点が増える文字アニメ |
| ほかの表示 | HUD の ZENII は「—」。ショップボタンの右上に小さいスピナー（§2.1） |
| 長いとき（ロック待ち） | `DataStatus == "WaitingLock"` になったら（5回の読み込みのあと、約15秒）、パネルを2行にする（プロデューサー決定 2026-11-11）。1行目: **「前のサーバーのデータを待っています（自動で読み込みます）」**。2行目（小さい文字。設計 21。暗いパネル上で読める白系の色）: **「このあいだのZENIIはもらえません」**。パネルの高さは 2行ぶんに広げる（設計 320×84）。**入り直さなくてよい**（15秒ごとに自動で読み直す）。最長 330 秒（5分半）続く。【変更提案: HudController】【既存】`dataNotice` の文言は「読み込めるまで報酬は出ません」をやめ、1行目と同じ文にする（2行目と意味が重なるため） |
| 消す | `Loaded` / `MemoryOnly` になったら 0.3 秒でフェードアウト（ロック待ちから読めたときも同じ）。`Failed` / `Lost` になったら §4.3 へ |

### 4.3 読み込み失敗の全画面案内

`DataStatus` が `Failed` になったら出す。ロック待ち（`WaitingLock`）の間は出さない（自動で読み直している途中のため）。5分半（`LockWaitMax = 330` 秒）たっても読めずに `Failed` になったとき、はじめて出る。

| 項目 | 内容 |
|---|---|
| 背景 | `DataStatusBg`（IgnoreGuiInset、黒 Transparency 0.35）で全画面を覆う |
| パネル | `DataStatus`（セーフエリア内）、中央、幅 Scale 0.6（Compact 0.9）、`UISizeConstraint` MaxSize 720×、背景 `PanelLight` |
| 見出し（太字・大） | **「データを読み込めませんでした。少し待ってから入り直してください」**（プロデューサー決定の文言。変えない） |
| 2行目（小さい文字） | 「このあいだのZENIIはもらえません」（見出しの直下。ロック待ちの2行目と同じ文。上部の `dataNotice` の Failed も同様） |
| 説明 | 「前のサーバーの終了処理が終わるまで、5分ほどかかることがあります。」（自動で5分半読み直したあとの案内） |
| 使えないものの一覧 | 「このままでも遊べますが、次のものは使えません」<br>・ZENII の獲得（この間のラウンドの ZENII はもらえません）<br>・ショップでの購入と装備<br>・Robux 商品の購入 |
| ボタン | 「このまま遊ぶ」（設計 260×64、`Equip` 色）。押すと全画面を閉じて、上部の小さい案内（【既存】`dataNotice`）だけ残す |
| もう一度出す | 出さない（1セッション1回）。上部の案内は消さない |
| ゲームパッド | 開いたら「このまま遊ぶ」を選んだ状態 |

`Lost`（途中で保存できなくなった）も同じ全画面を出す。見出しは【既存】の文言「データを保存できなくなりました。少し待ってから入り直してください」（プロデューサー決定の文言ではないので §9 未決 #9）。使えないものの一覧は Failed と同じ。

失敗中のほかの画面:

| 画面 | 表示 |
|---|---|
| HUD の ZENII | Failed: 「—」（属性が無い）。Lost: 最後の値を灰色にして `icon_lock`（最後の値は保存されていない可能性があるため） |
| HUD のショップボタン | `icon_lock` を重ねる。押すとトースト「データを読み込めなかったため、ショップは使えません」 |
| ショップ（開いていた場合） | 全カードを「使えない」状態（§2.4.2）。購入・装備ボタンは押せない |
| Robux 商品 | 押せない。サーバーも購入画面を出さない（§5.3） |
| 結果画面 | §3.4 の「`reward.unavailable`」の表示 |

`MemoryOnly`（Studio のみ）: 全画面は出さない。HUD の左下に小さく「Studio: 保存しません」と出す（開発用。本番では出ない）。

### 4.4 報酬の扱い（文言の注意）

- **プロデューサー決定 2026-11-11: データが読めない間の ZENII は「もらえない」で確定。保留の仕組みは作らない。** 付与しない（後から付ける記録も残さない。`RewardService.grant` の `unavailable` の分岐のまま）。
- UI には「保留」「あとで受け取れます」とは **書かない**。ロック待ち中は「このあいだのZENIIはもらえません」（§4.2）、失敗の全画面は「この間のラウンドの ZENII はもらえません」（§4.3）、結果画面は「このラウンドの ZENII はもらえませんでした」（§3.4）と書く。
- 読み込めたあとも、読めなかった間のラウンドの分は付かない。この文言を「あとで受け取れます」に変える予定もない。

---

## 5. Remote 一覧

### 5.1 置き場所と作り方

- Remote は【既存】`Remotes.event(name)` で `ReplicatedStorage.Shared` の下に実行時に作る（RemoteEvent）。
- RemoteFunction を作る関数がまだない。【新規提案】`Remotes.func(name): RemoteFunction`（`Remotes.event` と同じく、名前ごとに1回だけ作り、前回の同名を作り直す）。
- クライアントは `Shared:WaitForChild(name)` で受け取る【既存のやり方】。
- RemoteFunction は **クライアント → サーバー（InvokeServer）だけ** 使う。サーバー → クライアント（InvokeClient）は使わない（クライアントが返さないとサーバーが止まるため）。
- サーバーの `OnServerInvoke` の中では長く待たない（DataStore を待たない）。保存は `task.spawn(DataService.saveNow, player)` で後ろで行う（【既存】`RewardService` と同じ）。
- レート制限: RemoteEvent は【既存】`RemoteGuard.connect(remote, perSecond, handler)`。RemoteFunction は `OnServerInvoke` の最初で【既存】`RemoteGuard.allow(player, key, perSecond)` を呼び、false なら `{ ok = false, code = "rate_limited" }` を返す（RemoteFunction は何か返さないといけないので、黙って捨てない）。値は `GameConfig.RateLimits` に足す。

### 5.2 一覧

| 名前 | 種類 | 向き | 引数 / 中身 | 状態 |
|---|---|---|---|---|
| `RoundResults` | RemoteEvent | S→C | §3.1 の表 | 【既存】。§3.1 の項目追加は【新規提案】 |
| `ScoreEvent` | RemoteEvent | S→C | `{ kind, points, combo, multiplier, total, comboRemaining, victim?, distance?, label?, damped? }` | 【既存】（HUD 用。この文書では使わない） |
| `GameFx` | RemoteEvent | S→C | `{ kind, ... }` | 【既存】（この文書では使わない） |
| `ThrowChargeStart` / `ThrowRelease` | RemoteEvent | C→S | — | 【既存】（この文書では使わない） |
| `ShopPurchase` | **RemoteFunction** | C→S | 引数: `itemId: string`<br>返り値: `{ ok: boolean, code: string, itemId: string?, balance: number? }` | 【spec案】（game-spec.md §10.5） |
| `ShopEquip` | **RemoteFunction** | C→S | 引数: `itemId: string, equip: boolean?`（省略 = true。false ははずす）<br>返り値: `{ ok: boolean, code: string, equipped: EquippedState? }` | 【spec案】（`equip` 引数は【新規提案】） |
| `ShopPromptRobux` | **RemoteFunction** | C→S | 引数: `productKey: string`（`"double_pass"`, `"boost_30m"`, `"pack_s"`, `"pack_m"`, `"pack_l"`, `"neon_set"`, 単品限定スキンの skinId）<br>返り値: `{ ok: boolean, code: string }`。ok ならサーバーが購入画面を出した | 【新規提案】 |
| `ShopGetState` | **RemoteFunction** | C→S | 引数: なし<br>返り値: `ProfileUpdated` と同じ形（データが使えないときは `nil`） | 【新規提案】（ShopController の起動時と、`DataStatus` が `Loaded` に変わったときに呼ぶ。`ProfileUpdated` を取りこぼしても最新を取れるように） |
| `ProfileUpdated` | RemoteEvent | S→C | 下の形 | 【spec案】（中身は【新規提案】） |
| `PlayEmote` | RemoteEvent | C→S | `emoteId: string` | 【spec案】（エモートホイール用。この文書の範囲外。所持チェックは `ShopEquip` と同じ） |

`ProfileUpdated` の中身【新規提案】:

```lua
{
	reason = "load" | "purchase" | "equip" | "robux" | "reward",
	owned = { string }, -- ZENII で買った物＋最初から持っている物（land_dust, emote_wave, title_rookie）の id
	passes = { [string]: boolean }, -- Game Pass の所持（"double_pass", "neon_set", 単品限定スキンの skinId）
	equipped = {
		skins = { [string]: string }, -- 物の id（"Ball" など、ThrowConfig.Items のキー）-> スキンの id
		landing = string, -- 例 "land_dust"
		title = string, -- 例 "title_rookie"
	},
	rewardAverage = number, -- 「あと約Nラウンド」の平均（§2.4.2。max(25, 直近の平均)。5ラウンド未満は 25）
}
```

- ZENII・ブースト期限・2倍パス・ブースト購入可否・データの状態は、【既存】Player 属性で配る（`ProfileUpdated` には入れない。値の出どころを1つにするため）:

| Player 属性 | 中身 | 書くところ |
|---|---|---|
| `DataStatus` | §4.1 | SessionDataService【既存】 |
| `Zenii` | 所持 ZENII | SessionDataService【既存】 |
| `BoostExpiresAt` | ブーストの期限（os.time の秒。0 = なし） | SessionDataService【既存】 |
| `HasDoublePass` | 2倍パスを持っているか | MonetizationService【既存】 |
| `CanBuyBoost` | ブーストの購入ボタンを出してよいか | MonetizationService【既存】 |
| `DoublePassState` | 2倍パスの所持の3状態（`"Owned"` / `"NotOwned"` / `"Unknown"`） | MonetizationService【採用】 |

- フェーズは【既存】`Shared` の属性 `RoundPhase` / `PhaseEndsAt`（`GetServerTimeNow()` 基準）/ `LastSpurt`。

**保存データの追加【新規提案】**: 今の `ProfileLogic.Profile`（v3、`937bbdb` で購入番号の記録を追加済み）には所持品・装備がない。`owned: { string }`、`equippedSkins: { [string]: string }`、`equippedLanding: string`、`equippedTitle: string` を足して `ProfileLogic.Version = 4` にし、`DataLogic.validateProfile` / `mergeDefaults` / `copyProfile` も直す（ProfileLogic の先頭のコメントどおり）。Developer Product の二重付与を防ぐ PurchaseId の記録は v3 で入っている（game-spec.md §10.3）。

### 5.3 サーバー側の確認

すべての Remote で、引数の型を最初に確かめる（game-spec.md §11「Remote 全般」）。不正な引数は `RemoteGuard.reject(player, key, reason)`【既存】でログをまとめる。

#### ShopPurchase（`ShopService`【spec案】）

| 順 | 確認 | 失敗のとき返す code |
|---|---|---|
| 1 | `RemoteGuard.allow(player, "ShopPurchase", GameConfig.RateLimits.ShopPurchase)`（毎秒2回まで。game-spec.md §11） | `rate_limited` |
| 2 | `type(itemId) == "string"` かつ 長さ 1〜64 | `bad_request` |
| 3 | `RoundPhase` が Waiting / Intermission / Results | `phase` |
| 4 | `SessionDataService.get(player) ~= nil`（Loaded / MemoryOnly）。nil なら `SessionDataService.status(player)` が `Loading` → `data_loading`、それ以外 → `data_failed` | `data_loading` / `data_failed` |
| 5 | この人の購入・装備を処理中でない（プレイヤーごとの処理中フラグ） | `busy` |
| 6 | サーバー側の ShopCatalog に `itemId` がある | `not_found` |
| 7 | ZENII 商品である（`priceCoins` があって 0 より大きい。Robux 商品はここでは買えない） | `not_found` |
| 8 | まだ持っていない | `already_owned` |
| 9 | `profile.zenii >= priceCoins`（**価格はサーバーの ShopCatalog の値**。クライアントからは受け取らない） | `insufficient` |
| 10 | ZENII を引いて所持に足す → `Zenii` 属性を更新 → `ProfileUpdated(reason="purchase")` → `task.spawn(DataService.saveNow, player)` → `{ ok = true, code = "ok", itemId, balance }` | — |

- 判定は純関数 `ShopLogic.canPurchase(profile, entry)`（economy-and-shop.md §6）にして Lune でテストする。

#### ShopEquip

| 順 | 確認 | code |
|---|---|---|
| 1 | レート制限（`GameConfig.RateLimits.ShopEquip`。値は（仮）で §9 未決 #10） | `rate_limited` |
| 2 | `type(itemId) == "string"`、`equip` は nil か boolean | `bad_request` |
| 3 | フェーズ（ShopPurchase と同じ） | `phase` |
| 4 | データが使える（ShopPurchase と同じ） | `data_loading` / `data_failed` |
| 5 | ShopCatalog にある | `not_found` |
| 6 | 装備できるカテゴリ（スキン・着地エフェクト・称号）。エモートは不可。`equip == false` はスキンだけ | `not_equippable` |
| 7 | 持っている: ZENII 商品は `owned` にある、標準品は常に OK、限定スキンは Game Pass の所持（`UserOwnsGamePassAsync` を pcall、キャッシュ。【既存】`MonetizationService.ownsDoublePass` と同じやり方） | `not_owned` |
| 8 | 装備を書き換え → `ProfileUpdated(reason="equip")` → `{ ok = true, code = "ok", equipped }` | — |

#### ShopPromptRobux

| 順 | 確認 | code |
|---|---|---|
| 1 | レート制限（（仮）。§9 未決 #10） | `rate_limited` |
| 2 | `productKey` が決まった名前のどれか（`GameConfig.Monetization` の表で引く） | `bad_request` |
| 3 | フェーズ（ShopPurchase と同じ） | `phase` |
| 4 | データが使える（Developer Product は `ProcessReceipt` で保存が必要なため。Game Pass も同じ扱いにそろえる） | `data_loading` / `data_failed` |
| 5 | 本物の ID（`MonetizationLogic.isRealId`） | `not_for_sale` |
| 6 | Game Pass なら、まだ持っていない（`UserOwnsGamePassAsync`） | `already_owned` |
| 7 | `boost_30m` なら【既存】`MonetizationService.canPromptBoost(player)` が true（`NotOwned` と確認できたときだけ true。`Owned` も `Unknown` も false） | `has_double_pass`（データ未読み込みは 4 で先に返る）。`Unknown` 用の専用 code は今のコードにない。UI は事前に「確認中…」で押せなくする |
| （付与） | ブーストの `ProcessReceipt` は `PurchaseId` をプロフィールに記録し、記録済みなら付与せず `PurchaseGranted` を返す（二重処理しない）。保存できなければ延長を戻して `NotProcessedYet` | — |
| 8 | `MarketplaceService:PromptGamePassPurchase(player, id)` か `PromptProductPurchase(player, id)` を呼ぶ → `{ ok = true, code = "ok" }` | — |

付与（UI の範囲外。参考）:
- Game Pass: 【既存】`PromptGamePassPurchaseFinished` で所持キャッシュを更新し、属性・`ProfileUpdated(reason="robux")` を送る。
- ブースト: `ProcessReceipt` → 【既存】`MonetizationService.processReceipt`（`PurchaseId` 記録済みなら `PurchaseGranted` だけ返す。データ未読み込み・保存不可は `NotProcessedYet`。2倍パス所持者の購入も断らず付与する）→ 保存成功後に `PurchaseGranted` → `ProfileUpdated(reason="robux")`。拒否のときの扱い（返金できない）は §9 未決 #7。
- ZENII パック: `ProcessReceipt` → ZENII を足す → 保存成功後に `PurchaseGranted`。

#### ShopGetState

| 確認 | 返り値 |
|---|---|
| レート制限（（仮）） | nil |
| データが使えない | nil |
| それ以外 | `ProfileUpdated` と同じ形（`reason = "load"`） |

---

## 6. ワイヤーフレーム

### 6.1 HUD（ラウンド外。ショップボタンと ZENII）

```
┌────────────────────────────────────────────────────────────────────┐
│ 240点 3位/6        次のラウンドまで 0:09                 [ランキング] │
│                ┌────────────────────────────┐                      │
│                │ ◌ データを読み込み中…        │ ← §4.2（読み込み中だけ） │
│                └────────────────────────────┘                      │
│   ロック待ち（WaitingLock）のときは2行になる（§4.2）:                  │
│                ┌────────────────────────────────────┐              │
│                │ ◌ 前のサーバーのデータを待っています   │              │
│                │   （自動で読み込みます）              │              │
│                │   このあいだのZENIIはもらえません ← 小さい2行目      │
│                └────────────────────────────────────┘              │
│ ┌──────────────┐                                                   │
│ │[coin] 1,175 ×2│ ← ZENII（2倍パスなら ×2 の札。ブースト中は ×1.5 12:34）│
│ └──────────────┘                                                   │
│ ┌──────┐                                                           │
│ │[shop]│ ← ショップボタン 72×72（Waiting/Intermission/Results のみ）  │
│ │ショップ│                                                           │
│ └──────┘                                                           │
│ ┌──────┐                                                           │
│ │エモート│                                                           │
│ └──────┘                                                           │
└────────────────────────────────────────────────────────────────────┘
```

### 6.2 ショップ（Regular: PC・タブレット）

```
┌──────────────────────────────────────────────────────────────────────────┐
│ ショップ                                       [coin] 1,175        [ × ] │ ← 高さ 64。× は 56×56
│ ┌────────┬──────────────┬──────────┬────────┬─────────────┐              │
│ │■スキン │ 着地エフェクト│ エモート  │ 称号   │  Robux商品  │ ← 選択中は下線 │
│ └▔▔▔▔▔▔▔▔┴──────────────┴──────────┴────────┴─────────────┘              │
│ ┌──────────────────────────────────────────┐ ┌─────────────────────────┐ │
│ │ [ball] ボール                             │ │  ┌───────────────────┐  │ │
│ │ ┌──────┐ ┌──────┐ ┌──────┐ ┌──────┐       │ │  │                   │  │ │
│ │ │スター │ │レア   │ │スペシャル│ │限定  │       │ │  │  ViewportFrame    │  │ │
│ │ │ (3D) │ │ (3D) │ │ (3D) │ │ (3D) │       │ │  │   （回転）         │  │ │
│ │ │スイカ │ │ネオン │ │わくせい│ │ゴールデン│      │ │  └───────────────────┘  │ │
│ │ │[c]150│ │[c]1,200│ │[c]3,000│ │R$ 75│      │ │  ネオンボール  [レア]     │ │
│ │ │✔装備中│ │所持   │ │🔒不足 │ │限定   │       │ │  見た目だけ変わります。   │ │
│ │ └──────┘ └──────┘ │約73R  │ └──────┘       │ │  性能は同じです          │ │
│ │                   └──────┘                │ │                         │ │
│ │ [bouncer] はねっこ                         │ │  [coin] 1,200            │ │
│ │ ┌──────┐ ┌──────┐ ┌──────┐                │ │  ┌───────────────────┐  │ │
│ │ │ ...  │ │ ...  │ │ ...  │   (縦スクロール) │ │  │     装備する        │  │ │ ← 64 高
│ │ └──────┘ └──────┘ └──────┘                │ │  └───────────────────┘  │ │
│ └──────────────────────────────────────────┘ └─────────────────────────┘ │
└──────────────────────────────────────────────────────────────────────────┘
  一覧: 幅 Scale 0.62、4列 ／ 詳細: 幅 Scale 0.36 ／ パネル全体: Scale 0.9×0.86、中央
```

### 6.3 カードの状態（並べた図）

```
 買える        ZENII不足      所持          装備中        限定          購入済み       準備中
┌──────┐    ┌──────┐    ┌──────┐    ┏━━━━━━┓    ┌▓限定▓▓┐    ┌──────┐    ┌──────┐
│ (3D) │    │ (3D) │    │ (3D) │    ┃ (3D) ┃    │ (3D) │    │ (3D) │    │ (3D) │
│名前   │    │名前   │    │名前   │    ┃名前   ┃    │名前   │    │名前   │    │名前   │
│[c]300│    │[c]1,200│  │[c]300│    ┃[c]300┃    │R$ 75│    │R$ 75│    │R$ 25│
│      │    │🔒不足 │    │[所持] │    ┃✔装備中┃    │      │    │✔購入済み│   │[準備中]│
│      │    │約14R  │    │      │    ┃      ┃    │      │    │      │    │      │
└──────┘    └──────┘    └┄┄┄┄┄┄┘    ┗━━━━━━┛    └──────┘    └──────┘    └──────┘
 縁 2 実線    値段 赤＋文字  縁 2 点線     縁 4 太線     紫の帯＋文字   札＋✔         灰色＋文字
```

### 6.4 ショップ（Compact: スマホ横持ち）

```
┌────────────────────────────────────────────────────────────┐
│ ショップ                         [coin] 1,175         [ × ]│
│ ◀ スキン | 着地エフェクト | エモート | 称号 | Robux商品 ▶     │ ← 横スクロール
│ ┌──────────────────────────────┐ ┌───────────────────────┐ │
│ │ ボール                        │ │ ┌───────┐ ネオンボール  │ │
│ │ ┌─────┐ ┌─────┐ ┌─────┐       │ │ │ (3D)  │ [レア]       │ │
│ │ │     │ │     │ │     │       │ │ └───────┘              │ │
│ │ │スイカ│ │ネオン│ │わくせい│      │ │ 見た目だけ変わります。  │ │
│ │ │ 150 │ │1,200│ │3,000│       │ │ 性能は同じです         │ │
│ │ └─────┘ └─────┘ └─────┘       │ │ [coin] 1,200           │ │
│ │   (縦スクロール、3列)          │ │ ┌───────────────────┐ │ │
│ │                              │ │ │      買う           │ │ │ ← 下に固定、64 高
│ └──────────────────────────────┘ └─┴───────────────────┴─┘ │
└────────────────────────────────────────────────────────────┘
  一覧: 幅 Scale 0.6、3列 ／ 詳細: 幅 Scale 0.38
```

- economy-and-shop.md §5.4 は「スマホはプレビューを一覧の上に重ねる縦長レイアウト」としているが、Roblox のスマホは横持ちが基本で高さが足りないため、横に並べる形を提案する（§9 未決 #12）。画面が縦長（`ViewportSize.Y > ViewportSize.X`）のときだけ、§5.4 の縦長レイアウト（上に詳細 35%、下に一覧、ボタンは画面下に固定）にする。

### 6.5 Robux商品タブ

```
┌──────────────────────────────────────────────────────────────────────┐
│ ZENII は見た目アイテムにだけ使えます。強さや点数は変わりません            │
│ ZENII をふやす                                                        │
│ ┌──────────────────────────┐ ┌──────────────────────────────────┐    │
│ │ ZENII 2倍パス              │ │ 30分ZENIIブースト                  │    │
│ │ ラウンド報酬の ZENII が2倍   │ │ 30分間 ZENII が1.5倍（最大2倍）     │    │
│ │ R$ 199                   │ │ (A) 2倍パス所持: [2倍パスで適用中]   │    │
│ │ [R$ 199 で買う] / ✔購入済み│ │      ※購入ボタンなし                │    │
│ └──────────────────────────┘ │ (B) ブースト中: [timer] 残り 12:34   │    │
│                              │      [R$ 25 で30分のばす]          │    │
│                              │ (C) なし: [R$ 25 で買う]           │    │
│                              └──────────────────────────────────┘    │
│ ZENII パック                                                          │
│ ┌──────────┐ ┌──────────┐ ┌──────────┐                                │
│ │ 小        │ │ 中        │ │ 大        │                                │
│ │[coin] 500 │ │[coin]1,500│ │[coin]4,000│                                │
│ │ R$ 49    │ │ R$ 129   │ │ R$ 299   │                                │
│ └──────────┘ └──────────┘ └──────────┘                                │
│ 限定スキン                                                             │
│ ┌──────────┐ ┌──────────┐                                             │
│ │ネオンスキン│ │ゴールデン │ ...                                          │
│ │セットR$199│ │ボールR$75│                                             │
│ └──────────┘ └──────────┘                                             │
│ プライベートサーバー（無料）: 報酬50%・初勝利ボーナスなし                   │
└──────────────────────────────────────────────────────────────────────┘
```

### 6.6 購入確認ダイアログ

§2.5 の図。

### 6.7 結果画面（Regular）

```
┌──────────────────────────────────────────────────────────────────┐
│                          ラウンド結果                               │
│        ┌────────────────────────────────────────────────┐         │
│        │ プライベートサーバー: 報酬50%・初勝利ボーナスなし   │ ← 該当時   │
│        └────────────────────────────────────────────────┘         │
│ ┌──────────────────────────────────────────────────────────────┐ │
│ │ [王冠金] 1位  Aさん            スラッガー     410点  場外2 命中9  │ │
│ │▶[王冠銀] 2位  あなた（あなた） ルーキー       355点  場外1 命中11 │ │ ← MeRow＋太枠
│ │ [王冠銅] 3位  Bさん                          275点  場外1 命中7  │ │
│ │          4位  Cさん                          180点  場外0 命中6  │ │
│ │          ...（最大8行）                                         │ │
│ └──────────────────────────────────────────────────────────────┘ │
│ ┌── ハイライト ───────────────┐ ┌── あなたの獲得 ZENII ──────────┐ │
│ │ 最長ふっとばし: Aさん 58 studs │ │ 参加 +10   順位（2位）+10       │ │
│ │ 最大コンボ: あなた 5          │ │ スコア（355点）+17               │ │
│ ├── あなたのスコア ──────────┤ │ 小計 37   2倍パス ×2             │ │
│ │ 命中 +110  ふっとばし +140    │ │ 合計 [coin] +74  所持 [coin]1,249│ │
│ │ 場外 +85  ギミック +20 = 355点 │ │ もうすぐ買える: ネオンボール 約1R │ │
│ └─────────────────────────────┘ └──────────────────────────────────┘ │
│   [ ショップを見る ]                          次のラウンドまで 17       │
│ ▓▓▓▓▓▓▓▓▓▓▓▓▓▓▓▓▓▓▓▓▓▓▓▓░░░░░░░░░░░░ ← 結果発表の残り（8秒）         │
└──────────────────────────────────────────────────────────────────┘
  パネル: Scale 0.7×0.9（UISizeConstraint MaxSize 1100×）、中央、背景 PanelLight
```

### 6.8 結果画面（Compact）

```
┌────────────────────────────────────────────────────────────┐
│ ラウンド結果     [プライベートサーバー: 報酬50%・初勝利ボーナスなし]│
│ ┌──────────────────────────────┐ ┌───────────────────────┐ │
│ │ [金] 1位 Aさん        410点   │ │ あなたの獲得 ZENII      │ │
│ │▶[銀] 2位 あなた       355点   │ │ 参加+10 順位+10 スコア+17│ │
│ │ [銅] 3位 Bさん        275点   │ │ ×2（2倍パス）            │ │
│ │      4位 Cさん        180点   │ │ 合計 [coin] +74         │ │
│ │ (自分が5位以下なら5行目に自分) │ │ 所持 [coin] 1,249       │ │
│ └──────────────────────────────┘ └───────────────────────┘ │
│ 最長ふっとばし: Aさん 58 studs   ← 1行ずつ2秒で切り替え        │
│ [ショップを見る]                         次のラウンドまで 17  │
└────────────────────────────────────────────────────────────┘
  場外・命中の列とスコア内訳は Compact では省く（詳細は「あなたのスコア」を内訳欄の下に1行: 命中+110 ふっ+140 場外+85 ギ+20）
```

### 6.9 読み込み中

§6.1 の上部のパネル（全画面にしない）。

### 6.10 読み込み失敗（全画面）

```
┌────────────────────────────────────────────────────────────────┐
│░░░░░░░░░░░░░░░░░░░░░░░ 暗幕（IgnoreGuiInset） ░░░░░░░░░░░░░░░░░░│
│░░░┌──────────────────────────────────────────────────────┐░░░░│
│░░░│  データを読み込めませんでした。                           │░░░░│
│░░░│  少し待ってから入り直してください                          │░░░░│
│░░░│                                                        │░░░░│
│░░░│  前のサーバーの終了処理が終わるまで、最大5分ほど             │░░░░│
│░░░│  かかることがあります。                                   │░░░░│
│░░░│                                                        │░░░░│
│░░░│  このままでも遊べますが、次のものは使えません              │░░░░│
│░░░│   🔒 ZENII の獲得（この間のラウンドの ZENII はもらえません） │░░░░│
│░░░│   🔒 ショップでの購入と装備                               │░░░░│
│░░░│   🔒 Robux 商品の購入                                    │░░░░│
│░░░│                                                        │░░░░│
│░░░│               ┌──────────────────┐                     │░░░░│
│░░░│               │   このまま遊ぶ     │                     │░░░░│
│░░░│               └──────────────────┘                     │░░░░│
│░░░└──────────────────────────────────────────────────────┘░░░░│
└────────────────────────────────────────────────────────────────┘
「このまま遊ぶ」の後: HUD 上部に【既存】dataNotice の1行だけ残る
```

---

## 7. 色だけで区別しない工夫

色が見分けにくい人、明るい屋外のスマホ、白黒に近い画面でも分かるように、**色の違いには必ず「文字」か「形」を一緒に付ける**。

| 区別するもの | 色 | 色以外の手がかり |
|---|---|---|
| ZENII 不足 | 値段が赤 | `icon_lock` ＋「不足」の文字＋「あと約Nラウンド」。ボタンの文字も「ZENII が足りません」 |
| 所持 | — | 「所持」の札、縁が **点線** |
| 装備中 | 青 | `icon_check` ＋「装備中」の文字、縁が **太線（4）** |
| 限定（Robux） | 紫 | 「限定」の文字の帯、値段に Robux 記号 |
| 購入済み | — | 「購入済み」の文字＋ `icon_check` |
| 準備中・使えない | 灰色 | 「準備中」「使えません」の文字 |
| レア度 | （色を付ける場合も） | 「ノーマル」「レア」「スペシャル」の文字の札 |
| 選んでいるタブ | 背景 | 下線 4 px ＋太字 |
| 結果画面の自分の行 | 薄い黄色 | 「▶」＋「（あなた）」＋太い縁取り |
| 1〜3位 | 金・銀・銅 | 王冠の形＋「1位」「2位」「3位」の文字 |
| ZENII 倍率 | — | 「2倍パス ×2」「30分ブースト ×1.5」と名前つき |
| トーストの種類 | 帯の色 | 先頭のアイコン（✔ / 🔒）と文言 |
| 押せるボタン／押せないボタン | 色／灰色 | 押せないボタンは文字が「…できません」「装備中」などに変わり、`AutoButtonColor=false`、押しても反応しない |

- 確認方法: Studio のスクリーンショットを白黒にして、上の全部が区別できるか見る（§8）。
- 点滅・素早い色の変化は使わない（跳ねるアニメは 1 回だけ）。

---

## 8. テスト観点のチェックリスト

### 8.1 端末・レイアウト

| # | 観点 | 状態 |
|---|---|---|
| 1 | Studio の Device Emulator で PC 1920×1080 / 1366×768、タブレット（iPad 1024×768 相当・1180×820 相当）、スマホ横（844×390 相当・667×375 相当・ノッチあり）で、ショップ・結果・失敗案内が画面からはみ出さない | 未 |
| 2 | UIScale が 0.86〜1.25 に収まり、一番小さい端末でもボタン・タブ・カード・閉じるの当たり枠が実寸 48×48 以上 | 未 |
| 3 | 一番小さい端末で文字が実寸 18 px 以上（`TextBounds` か目視） | 未 |
| 4 | ノッチ・トップバー・左上の Roblox メニューと、ショップの閉じる・タイトル・ZENII 表示が重ならない | 未 |
| 5 | 全画面の暗幕が画面の端まで覆い、中の文字はセーフエリアの内側にある | 未 |
| 6 | ウィンドウの大きさを変える／画面を回すと、レイアウト（Compact ↔ Regular）と UIScale が変わる | 未 |
| 7 | ゲームパッドだけでショップを開く・タブ切替・購入・装備・閉じる、ダイアログで「やめる」が最初に選ばれている | 未 |
| 8 | 日本語の長い名前（ボヨンマスター など）・長い表示名のプレイヤーが「…」で切れて、ほかの欄に重ならない | 未 |
| 9 | ZENII が 1,234,567 のような大きい値でも、カンマ区切りで切れずに表示される | 未 |

### 8.2 ショップ

| # | 観点 | 状態 |
|---|---|---|
| 10 | Waiting / Intermission / Results ではショップボタンが出て開ける。Countdown / Playing ではボタンが消え、開いていたショップとダイアログが自動で閉じる | 未 |
| 11 | 5つのタブの並び・中身・並び順が §2.2、価格が §2.3（economy-and-shop.md の確定値）と一致する | 未 |
| 12 | カードの状態（買える／不足／所持／装備中／限定／購入済み／準備中／処理中／使えない）がそれぞれ正しく出る | 未 |
| 13 | 「あと約Nラウンド」: 5ラウンド未満は 25 で計算、5ラウンド以上は `rewardAverage` で計算、平均が 25 未満でも 25 を使う | 未 |
| 14 | 1,000 ZENII 以上だけ確認ダイアログが出る。ダイアログ中に ZENII が足りなくなると「買う」が押せなくなる | 未 |
| 15 | 「買う」を連打しても1回しか送られない（処理中で全ボタン無効）。サーバーも `busy` で断る | 未 |
| 16 | 買った後: ZENII が減る、カードが「所持」、退出して入り直しても所持が残る（保存） | 未 |
| 17 | 装備の切り替え: 同じ物の別スキンに替えると前のカードが「所持」に戻る。スキンの「はずす」で元の見た目。着地・称号ははずせない | 未 |
| 18 | 全スキンの詳細に「見た目だけ変わります。性能は同じです」が出る | 未 |
| 19 | 2倍パス所持者: ブーストのカードに購入ボタンがなく「2倍パスで適用中」。所持していない人: ブーストを買える | 未 |
| 20 | ブースト中: 残り時間が 1 秒ごとに減り、1時間以上は `H:MM:SS`、0 で「なし」に戻る。重ねて買うと延びる | 未 |
| 21 | 2倍パス・限定スキンを持っていると「購入済み」 | 未 |
| 22 | 仮 ID（0）の Robux 商品はすべて「準備中」で押せない | 未 |
| 23 | Robux の購入画面でキャンセルしても何も出ない。購入後は「購入しました！」が出て反映される | 未 |
| 24 | §2.9 の各エラーの文言が出る（サーバーの返り値を Studio のコマンドで作って確認） | 未 |

### 8.3 サーバーの確認（不正な送信）

| # | 観点 | 状態 |
|---|---|---|
| 25 | `ShopPurchase` に価格や余計な引数を足して送っても、サーバーは ShopCatalog の価格を使う | 未 |
| 26 | 存在しない id・数値・テーブル・長すぎる文字列 → `bad_request` / `not_found`、ZENII は変わらない | 未 |
| 27 | Playing 中に `ShopPurchase` / `ShopEquip` / `ShopPromptRobux` を直接送る → `phase` | 未 |
| 28 | ZENII 不足で送る → `insufficient`、所持済みを送る → `already_owned`、持っていない物の装備 → `not_owned` | 未 |
| 29 | 1秒に3回以上の `ShopPurchase` → `rate_limited`（毎秒2回まで） | 未 |
| 30 | 2倍パス所持者が `ShopPromptRobux("boost_30m")` を直接送る → `has_double_pass`、購入画面が出ない | 未 |
| 31 | データ読み込み中・失敗中の購入・装備・Robux → `data_loading` / `data_failed` | 未 |

### 8.4 結果画面

| # | 観点 | 状態 |
|---|---|---|
| 32 | 8人で全員の行が出る（Regular）。Compact は上位4人＋自分（自分が8位のとき5行目に出る） | 未 |
| 33 | 自分の行が「▶」「（あなた）」「太枠」「薄い黄色」で分かる | 未 |
| 34 | 同点で 1位, 1位, 3位 のとき王冠と順位の表示が正しい | 未 |
| 35 | 獲得 ZENII の内訳が `reward` の値と一致する。初勝利があるときだけ初勝利の行が出る | 未 |
| 36 | 2倍パス: 「2倍パス ×2」、初勝利 +30 を含めた小計に ×2（例: 小計 71 → 合計 142）。ブースト: 「30分ブースト ×1.5」、端数切り捨ての注記 | 未 |
| 37 | プライベートサーバー: 「プライベートサーバー: 報酬50%・初勝利ボーナスなし」が出る（参加していない人にも）。3人以上で1位でも初勝利の行が出ない | 未 |
| 38 | 不成立ラウンド・放置（0）・途中参加（`reward = nil`）・データ失敗（`unavailable`）の表示 | 未 |
| 39 | 0〜8秒の演出が §3.5 のとおり。タップで演出を飛ばせる。`RoundResults` が遅れて届いたら一度に表示 | 未 |
| 40 | 「次のラウンドまで N」が、Intermission に入った後の HUD の数字とつながる。人数が足りないと「人数待ち」 | 未 |
| 41 | 結果画面から「ショップを見る」→ ショップが上に開き、閉じると結果画面に戻る。Results が終わると両方閉じる | 未 |

### 8.5 データの読み込み

| # | 観点 | 状態 |
|---|---|---|
| 42 | 普通の参加: 0.5 秒以内に読めたらスピナーが出ない。遅いときはスピナー →消える | 未 |
| 43 | セッションロック: 同じユーザーのレコードに、別の jobId で新しい `session.lockedAt` を手で書いてから参加 → 約15秒スピナー → ロック待ちの2行（「前のサーバーのデータを待っています」＋小さく「このあいだのZENIIはもらえません」）→ 5分半後に全画面の失敗案内 | 未 |
| 44 | 失敗案内の見出しが「データを読み込めませんでした。少し待ってから入り直してください」と一字一句同じ | 未 |
| 45 | 「このまま遊ぶ」で閉じ、上部の1行が残る。もう一度は出ない | 未 |
| 46 | 失敗中: ショップボタンに鍵、押すとトースト。結果画面は「このラウンドの ZENII はもらえませんでした」。ZENII が増えていない | 未 |
| 47 | 失敗中・ロック待ち中に「保留」「あとで受け取れます」と書いた文言がどこにもない。ロック待ちのあとに読めても、読めなかった間のラウンドの ZENII が付いていない | 未 |
| 48 | `Lost` にしたとき（テスト用に DataStore のレコードの `saveCount` を手で変える）同じ全画面が出て、ZENII 表示が灰色＋鍵 | 未 |
| 49 | Studio（DataStore なし）: `MemoryOnly`。失敗案内は出ず、ショップは使える、「Studio: 保存しません」が出る | 未 |

### 8.6 見た目の区別

| # | 観点 | 状態 |
|---|---|---|
| 50 | スクリーンショットを白黒にしても、§7 の表の区別が全部つく | 未 |
| 51 | 文字と背景のコントラストが §1.3.1 の基準（4.5:1、太字 21 以上は 3:1）を満たす | 未 |
| 52 | 強さ・点数が上がると読める文言（「強くなる」「有利」など）がどこにもない | 未 |

---

## 9. 未決事項

| # | 項目 | この文書の案 | 決める人 |
|---|---|---|---|
| 1 | ショップを開けるフェーズ。依頼の「ロビーと結果画面以外のラウンド外のみ」は、「ロビーと結果画面（＝ラウンド外）だけ」の意味か、「ロビーと結果画面を除くラウンド外」の意味かが読み取れない | economy-and-shop.md §5.4 に合わせ **Waiting / Intermission / Results で開ける、Countdown / Playing では開けない** にした。後者の意味なら、Results を外して結果画面の「ショップを見る」ボタンも消す | プロデューサー |
| 2 | タブ構成。依頼の5タブ（スキン・着地エフェクト・エモート・称号・Robux商品）と economy-and-shop.md §4.1（おすすめ・スキン・着地エフェクト・エモート・その他）が違う | 依頼の5タブにした。「おすすめ」枠（日替わり3・もうすぐ買える1・Robux 注目1）は MVP のショップでは出さず、「もうすぐ買える」だけ結果画面に出す。プライベートサーバーの案内は Robux商品タブの一番下。限定スキンはスキンタブと Robux商品タブの両方に出す | プロデューサー／オーナー |
| 3 | データが使えない間の報酬 | **決定済み（プロデューサー 2026-11-11）**: 「もらえない」で確定。保留の仕組みは作らない。UI は「もらえません」と書く（ロック待ち中の画面にも小さい2行目で添える §4.2） | 決定済み |
| 4 | ZENII 商品の確認ダイアログを出す範囲 | economy-and-shop.md §5.4 のとおり 1,000 ZENII 以上だけ。スマホの押し間違いが多ければ全部に出す | テスト後 |
| 5 | 単品限定スキン（例: ゴールデンボール）の種類・id・名前、ネオンスキンセットに入る5つのスキンの id・名前 | 仮のカードで作り、決まったら ShopCatalog に足す | オーナー |
| 6 | ブースト中に 2倍パスを買った人の、ブーストの残り時間 | 期限は進み続ける（今のコードの動き）。カードは「2倍パスで適用中」だけ出す。残り時間を止める・案内を出すかは未定 | オーナー |
| 7 | ブーストの購入が通ったのに `tryApplyBoost` が拒否したとき（購入画面を出した後に 2倍パスを買った等）の扱い | `ProcessReceipt` でどう返すか（付与なしで `PurchaseGranted` にするか、ZENII に換えるか）を決める必要あり。UI は「反映に時間がかかっています」が出るだけになる | オーナー／開発 |
| 8 | エモートの装備（ホイールの枠の数） | 装備なし。所持しているものを全部ホイールに出す | オーナー |
| 9 | `Lost`（途中で保存できなくなった）の文言 | 今のコードの「データを保存できなくなりました。少し待ってから入り直してください」をそのまま使う（プロデューサー決定の文言ではない） | プロデューサー |
| 10 | 新しい Remote のレート制限（`ShopEquip` / `ShopPromptRobux` / `ShopGetState`） | `ShopPurchase` は game-spec.md §11 の毎秒2回。残りは未定（`ShopPurchase` と同じ毎秒2回を仮に入れておく案） | 開発 |
| 11 | PC のショップのキー、ゲームパッドでショップを開く方法 | MVP は PC キーなし。ゲームパッドは `ButtonSelect` で HUD のボタンにフォーカスを移す | テスト後 |
| 12 | スマホのショップのレイアウト | 横持ちは一覧と詳細を横に並べる（economy-and-shop.md §5.4 の縦長レイアウトは縦持ちのときだけ） | プロデューサー |
| 13 | UIScale の範囲（0.86〜1.25）、カードの縦横比 0.78、パネルの Scale、トーストの秒数、返事待ち 10 秒、スピナーを出すまで 0.5 秒・長いときの 5 秒 | 仮の値。スマホ実機で調整 | テスト後 |
| 14 | 失敗案内に「入り直す」ボタンを付けるか | 付けない（すぐ入り直してもロックが残っていて、また失敗しやすいため）。`TeleportService` で少し待ってから入り直すボタンは MVP 後に検討 | プロデューサー |
| 15 | アイコン画像の制作（economy-and-shop.md §8.2 #15） | 仮の間は文字の代用表示（§1.5） | オーナー |
| 16 | 結果画面で称号を出すための保存データ（v4）と `entries[i].title` | §5.2 の【新規提案】。称号の装備を保存するまでは称号の欄を出さない | 開発 |

---

## 付録: 実装の順番（目安）

1. `UiUtil` に色・`formatNumber`・`layoutClass`・`toast`・UIScale を足す【変更提案】
2. `DataStatusController`（§4）— 今のコードだけで作れる（`DataStatus` 属性は既存）
3. `ResultController` の作り直し（§3）— 既存の `RoundResults` で作れる部分から。`myScore` / `activityMet` / `privateServer`（一番上）はサーバー側を足してから
4. 保存データ v4（所持・装備）、`ShopCatalog`、`ShopLogic`（Lune テスト）、`Remotes.func`
5. `ShopService`（`ShopPurchase` / `ShopEquip` / `ShopGetState` / `ProfileUpdated`）と `ShopController`（ZENII 商品のタブ）
6. Robux商品タブと `ShopPromptRobux`、`ProcessReceipt`（パック・ブースト）
