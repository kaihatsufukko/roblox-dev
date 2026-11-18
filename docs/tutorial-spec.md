# ワイワイワイルド 遊び方表示 仕様書（はじめての人向け）

- 版: v0.1（初版・たたき台）
- 作成日: 2026-11-11
- 対象: MVP。スクリプター（Luau）がこの文書だけで「遊び方カード」と「プレイ中のヒント」を組めることを目標にする
- 関連: [game-spec.md](./game-spec.md)（フェーズ §3.1、操作 §4.2、場外 §5.4、点数 §6、物 §7、チート対策 §11）、[ui-spec.md](./ui-spec.md)（共通ルール §1、Remote の書き方 §5、ワイヤーフレーム §6）、[economy-and-shop.md](./economy-and-shop.md)（HUD §5.1・§5.2、アイコン §5.5）
- 読んだコード（2026-11-11 時点、コミット 02e0f31）: `src/client/init.client.luau`, `HudController.luau`, `ThrowController.luau`, `MobileControls.luau`, `UiUtil.luau`, `DataStatusController.luau`, `ShopController.luau`（HUD 部分）, `ShopState.luau`, `EffectsController.luau`、`src/shared/ProfileLogic.luau`, `DataLogic.luau`（validate / mergeDefaults / copyProfile）, `GameConfig.luau`, `ThrowConfig.luau`, `ArenaLogic.luau`, `UiAssets.luau`, `UiFormat.luau`, `ShopLogic.luau`（`isShopPhase` / `isDataUsable`）、`src/server/ScoreService.luau`, `RagdollService.luau`, `ThrowService.luau`, `ItemSpawnService.luau`（属性と Remote の送り先だけ）、`tests/run.luau`

### この文書の記号（ui-spec.md と同じ）

| 記号 | 意味 |
|---|---|
| 【既存】 | 今のコードにある。名前・形をそのまま使う |
| 【新規提案】 | spec にもコードにもない。この文書で新しく提案する |
| 【変更提案】 | 既存のコードを少し変える提案 |
| （仮） | 秒数・回数・寸法など、プレイテストで調整する値 |

### 方針（3行）

1. **カードは待ち時間だけ**（Waiting / Intermission）。Playing 中は画面をふさがず、短いヒントを1行だけ出す。
2. **ほぼクライアントだけ**で作る。サーバーに頼るのは「見たかどうか」を保存する1か所（【新規提案】`TutorialDone`）だけ。
3. **ゲームの結果に一切影響しない**。遊び方を見ても見なくても、点数・ZENII・強さは変わらない（§10）。

---

## 目次

1. 今の実装のまとめ（前提）
2. 誰に出すか（初回判定・保存データ・読み込めないとき）
3. いつ出すか（フェーズごとの出し方）
4. カードの中身（5枚）と文言
5. 端末ごとの操作説明の出し分け
6. スキップ・もう一度見る
7. Playing 中の状況ヒント（条件と回数上限）
8. ワイヤーフレーム
9. アイコン
10. サーバーとチート上の影響
11. Remote・属性・設定の追加【新規提案】
12. モジュールの分け方
13. Lune テストで確かめる項目
14. 手で確かめる項目（Studio・実機）
15. 実装の順番
16. 未決事項

---

## 1. 今の実装のまとめ（前提）

| 項目 | 今のコード | この文書での使い方 |
|---|---|---|
| フェーズ | 【既存】`Shared` の属性 `RoundPhase`（Waiting / Intermission / Countdown / Playing / Results）、`PhaseEndsAt`（`GetServerTimeNow()` 基準）、`LastSpurt` | カードを出してよいか・残り時間で決める（§3） |
| 時間 | 【既存】`GameConfig.Round`: Intermission 12秒（8人で残り5秒に短縮）、Countdown 3秒、Playing 75秒、Results 8秒 | カード5枚を一度に読むには Intermission が短いので、前半・後半に分ける（§3.2） |
| 投げる操作 | 【既存】`ThrowController`: PC 左クリック、スマホ「投げる」ボタン（`ContextActionService`）、ゲームパッド R2。押す→`ThrowChargeStart`、離す→`ThrowRelease(方向)`。`getChargeAlpha()` / `isCharging()` は表示用 | 操作説明（§5）。ヒントの「チャージしていない」判定に `getChargeAlpha()` を使う（§7） |
| 投げた事実 | 【既存】サーバーが投げるたびに Player 属性 `CooldownEndsAt` / `CooldownDuration` を書く（`ThrowService`） | **「本当に投げられた」の合図**に使う（押しただけでは数えない）。クライアントのコード変更は不要 |
| 持ち物 | 【既存】Player 属性 `HeldItemId` / `HeldUses`（-1 = ボール・無制限） | 拾った物の特徴ヒント（§7 H5） |
| 拾った | 【既存】`GameFx` `{ kind = "Pickup", itemId }`（本人にだけ届く） | 同上 |
| 点数の出来事 | 【既存】`ScoreEvent` `{ kind = "Hit" / "Distance" / "RingOut" / "Pad" / "Target" / "SelfFall", ... }`（**投げた本人** にだけ届く） | 自分で落ちたヒント（§7 H4） |
| ふっとばされた | 【既存】Player 属性 `Ragdolled`（`RagdollService`）、`Invulnerable` | 場外にされたヒント（§7 H3） |
| 場外 | 【既存】サーバーの `ArenaLogic.isRingOut`（`KillY = -20.8`、床の端から水平 40 stud 以上）。**場外にされた本人には Remote が来ない**（`ScoreService.onRingOut` は当てた人に `RingOut`、自爆のときだけ本人に `SelfFall`） | クライアントでも同じ純関数 `ArenaLogic.isRingOut(ArenaLogic.defaultBounds(), 自分の位置)` で判定する（§7 H3） |
| 参加 | 【既存】Player 属性 `RoundParticipant`（参加中だけ true）、`RoundSpectator`（残り30秒未満の途中参加で観戦） | ヒントは参加中だけ |
| データの状態 | 【既存】Player 属性 `DataStatus`（Loading / WaitingLock / Loaded / MemoryOnly / Failed / Lost） | 初回判定（§2.4） |
| 保存データ | 【既存】`ProfileLogic.Version = 4`。`roundsPlayed` あり。遊び方を見たかどうかの項目は **ない** | 【新規提案】`tutorialDone` を足す（§2.2） |
| 端末判定 | 【既存】`UiUtil.isTouch()`（`TouchEnabled and not KeyboardEnabled`）、`UiUtil.layoutClass()`（短い辺 500 未満で Compact）、`UiUtil.scaledRoot` / `autoScale`（UIScale 0.86〜1.25） | §5・§8 |
| HUD 左中央 | 【既存】`ShopController` が `Hud` に `ShopHud`（ZENII 44 高＋ショップボタン 72×72、`Position = (0,12, 0.5,0)`）を置く。表示は `ShopLogic.isShopPhase`（Waiting / Intermission / Results / nil） | 「あそびかた」ボタンをショップボタンの下に足す（§6.2） |
| エモート | **未実装**（`btn_emote` の画像名だけ `UiAssets` にある。ボタン・ホイール・`PlayEmote` はない） | カードと操作説明に **エモートは書かない**（実装されたら足す。§16 #9） |
| ショップを開く | 【既存】`ShopController.open()` / `isOpen()` / `close()` | カード5の「ショップを見る」ボタン（§4） |
| ScreenGui の重なり | 【既存】Reticle 4 / Hud 5 / DataLoading 6 / Results 10 / Shop 20 / ShopDialog 30 / Toast 40 / DataStatusBg 50 / DataStatus 51 | §8.1 で `TutorialHint` 7・`Tutorial` 25 を足す |

---

## 2. 誰に出すか

### 2.1 考え方

| 方法 | 長所 | 短所 | 採用 |
|---|---|---|---|
| A. クライアントだけで覚える | サーバー変更なし | **Roblox のクライアントには保存場所がない**（入り直すと忘れる）。毎回出てしまう | ✕ |
| B. `roundsPlayed == 0` で判定（保存データの既存項目） | 保存データを変えない | 1ラウンド遊ぶと二度と出ない。「スキップした」「後半をまだ見ていない」を覚えられない。報酬を受け取らなかったラウンド（データ失敗など）は数えない | ✕（移行のときの目安にだけ使う） |
| C. 保存データに `tutorialDone` を足す【新規提案】 | 前半・後半の進み具合を覚えられる。スキップも覚える | サーバーの小さい変更が要る | **◯ 採用案** |

### 2.2 保存データの追加【新規提案】

`ProfileLogic.Profile` に1つ足す。

| 項目 | 型 | 既定 | 意味 |
|---|---|---|---|
| `tutorialDone` | number（整数 0〜`GameConfig.Tutorial.Parts`） | 0 | 0 = まだ見ていない / 1 = 前半（カード1〜3）を見た / 2 = 全部見た（またはスキップした） |

- **数字にする理由**: カードを前半・後半に分けて出すため（§3.2）。true/false だと「前半だけ見た」を覚えられない。
- **減らさない**: サーバーは今の値より大きい値だけ受け付ける（`math.max`）。もう一度見ても 2 のまま。
- **ZENII などの報酬は付けない**（§10。付けるとサブアカウントで稼ぐ理由になる）。

#### 版（`ProfileLogic.Version`）の扱い

| 案 | 内容 | 判断 |
|---|---|---|
| 版を 5 に上げる | ProfileLogic の先頭コメントの決まりどおり | ✕ 入れ替え中の古いサーバーが新しいデータを `too_new` で読めなくなり、**その人がしばらく遊べなくなる**（`DataLogic.validateProfile`） |
| **版は 4 のまま足す** | `pendingPassBonus` と同じ例外の扱い（ProfileLogic の型の注記） | **◯ 採用案**。古いサーバーは知らない項目を捨てる（`mergeDefaults` は知らない項目を捨てる）ので、最悪でも「遊び方がもう一度出る」だけ。ZENII や所持品には影響しない |

- `ProfileLogic.Profile` の型に注記を書く（「版を上げずに足した。理由は pendingPassBonus と同じ」）。
- 直すところ（ProfileLogic の先頭コメントの決まり）:

| 関数 | 変更 |
|---|---|
| `ProfileLogic.new()` | `tutorialDone = 0` |
| `DataLogic.validateProfile` | `tutorialDone` は nil か 0 以上の整数（`nonNegInt` と同じ確かめ方）。`Parts` を超える値は **壊れたデータにしない**（将来カードを増やしたサーバーが書いた値かもしれないため）→ `mergeDefaults` で丸める |
| `DataLogic.mergeDefaults` | 下の「移行」の式。`Parts` を超えたら `Parts` に丸める |
| `DataLogic.copyProfile` | `tutorialDone = profile.tutorialDone` |

#### 移行（今いるプレイヤー）

`tutorialDone` が無いデータ（今のすべてのデータ）を読み込んだとき:

```lua
-- DataLogic.mergeDefaults の中（純関数。Lune でテストする）
if raw.tutorialDone ~= nil then
	p.tutorialDone = math.min(raw.tutorialDone, GameConfig.Tutorial.Parts)
elseif p.roundsPlayed >= GameConfig.Tutorial.VeteranRounds then -- 3（仮）
	p.tutorialDone = GameConfig.Tutorial.Parts -- もう慣れている人には自動で出さない
else
	p.tutorialDone = 0
end
```

- **順番の決まり**: `tutorialDone` を決める処理は、`roundsPlayed` を写した（移行した）**あと**に置く。前に置くと `roundsPlayed` がまだ 0 のままなので、何回も遊んだ人にも毎回遊び方が出てしまう（T30 で確かめる）。
- 古いサーバーが項目を捨てて保存したあとも、次に読んだときこの式で元に戻る（3ラウンド以上遊んだ人は 2）。
- 3ラウンド未満の人は、もう一度最初から出る（害は小さい）。

### 2.3 クライアントへの渡し方【新規提案】

- Player 属性 `TutorialDone`（number）。書くのは、新しいサーバーモジュール `src/server/TutorialService`【新規提案】。`SessionDataService` には置かない（置くと `DataService` と require が輪になるため）。
- `TutorialService` は【既存】属性 `DataStatus` の変化を見て、データが使える状態になったとき `SessionDataService.get(player)` の `tutorialDone` を属性に書く。そのあと `TutorialDone` Remote で値が変わったときにも書く。
- 読み込み前・失敗中は **属性なし（nil）**。
- データを読めなくなったとき（読み込み失敗・データが使えない状態になったとき）は、`TutorialService` が属性 `TutorialDone` を消す（nil にする）。古い値が残って、自動表示の判定（§2.4）を間違えないようにするため。
- `ProfileUpdated` には入れない（ui-spec.md §5.2 の「値の出どころを1つに」と同じ）。

### 2.4 自動で出すかどうか（読み込めないときを含む）

純関数 `TutorialLogic.autoPart(dataStatus, tutorialDone)` で決める【新規提案】。

| `DataStatus` | `TutorialDone` | 自動で出すもの | 理由 |
|---|---|---|---|
| 属性なし / `Loading` | — | **まだ決めない（待つ）**。決まるまでカードは出さない。状況ヒント（§7）は「不明」扱いで出す | 読めたら数秒で決まる |
| `Loaded` / `MemoryOnly` | 0 | 前半（カード1〜3） | はじめての人 |
| `Loaded` / `MemoryOnly` | 1 | 後半（カード4〜5） | 前半だけ見た人 |
| `Loaded` / `MemoryOnly` | 2 | 出さない | 見た（スキップした）人 |
| `WaitingLock` | — | 出さない。「あそびかた」ボタンを1回だけ光らせる | 前のサーバーのロックが残っている＝前に遊んだことがある人 |
| `Failed` / `Lost` | — | 出さない。データの全画面案内を閉じたあと、トーストを1回: 「はじめての人は ？ボタンで 遊び方を 見られます」 | 新しい人か分からない。全画面の案内の直後に重ねない |

- `MemoryOnly`（Studio）は `Loaded` と同じ。Studio では保存されないので毎回出る（テストに便利）。開発用に `GameConfig.Tutorial.StudioAutoShow = true`（false で Studio では出さない）。
- 状況ヒント（§7）を出す人: 自動で前半を出した人（`TutorialDone == 0` だった人）と、「不明」（Loading が続く・Failed・Lost）の人。`TutorialDone >= 1` の人と `WaitingLock` の人には出さない（ヒントの「設定」でオンにはできる。§6.3）。
- 判定はセッションの最初に1回だけ。セッション中に `TutorialDone` が変わっても（自分で見終わったとき）出すヒントの対象は変えない。

---

## 3. いつ出すか

### 3.1 フェーズごとの出し方

| フェーズ | カード（遊び方） | 状況ヒント（§7） | 「あそびかた」ボタン |
|---|---|---|---|
| Waiting（人数待ち、無期限） | **自動で出す**（読み込み後、キャラが出て 2秒（仮）たったら） | 出さない | 表示 |
| Intermission（12秒、8人で5秒） | **残りが `MinOpenSeconds = 6`（仮）秒以上のときだけ自動で出す** | 出さない | 表示 |
| Countdown（3秒） | 出さない。**開いていたら自動で閉じる**（続きは次の待ち時間に。§3.3） | 出さない | 非表示 |
| Playing（75秒） | 出さない（手動でも開けない） | **出す**（1行、4秒で消える） | 非表示 |
| Results（8秒） | 出さない（結果画面と重ねない）。手動で「あそびかた」を押したときだけ開く | 出さない | 表示（結果画面より下。§8.1） |

- 「あそびかた」ボタンを出すフェーズはショップボタンと同じ（`ShopLogic.isShopPhase`）。
- 自動で出さない条件（どれか1つで出さない）: ショップが開いている（`ShopController.isOpen()`）、データの全画面案内が出ている（`DataStatus` が Failed / Lost になってから「このまま遊ぶ」を押すまで）、`RoundSpectator == true`（観戦中は次の待ち時間まで待つ）。
- 手で開いたときは残り時間の条件を見ない（Intermission の残り 2秒でも開ける。Countdown で閉じる）。

### 3.2 前半と後半に分ける

カード5枚を1回で読むと 20秒くらいかかり、Intermission（12秒）に入らない。また ZENII とショップは、1ラウンド遊んで ZENII をもらったあとの方が分かりやすい。

| まとまり | カード | 自動で出すとき | 見終わったら |
|---|---|---|---|
| 前半「あそびかた」 | 1 拾って投げる / 2 チャージ / 3 ふっとばして場外 | はじめての待ち時間（Waiting か Intermission） | `TutorialDone(1)` を送る |
| 後半「もっと知ろう」 | 4 物ごとの特徴 / 5 ZENII とショップ | 前半のあと、**1回 Results を見たあと** の Intermission / Waiting（同じセッション）。前半だけ見て退出した人は、次に入ったときの最初の待ち時間 | `TutorialDone(2)` を送る |

- 「見終わった」= 最後のカードの「OK」を押した、または「スキップ」を押した（§6.1）。
- 途中で Countdown に入って閉じたときは送らない。続きは次の待ち時間に、**閉じたカードから** 出し直す（セッション中だけ覚える）。
- 同じセッションで自動で出すのは前半・後半それぞれ最大2回（仮）まで。2回とも途中で閉じたら、それ以上は自動で出さず「あそびかた」ボタンを光らせるだけ（しつこくしない）。

### 3.3 カードの表示中に起きること

| 出来事 | 動き |
|---|---|
| Countdown になった | 0.2秒でフェードアウトして閉じる。トーストは出さない（GO の邪魔をしない） |
| ショップボタンを押した | カードを閉じてショップを開く（続きは次の待ち時間） |
| 結果画面が出た（手動で開いていた） | カードは結果画面より **上**（DisplayOrder 25）なので見える。結果画面の演出は裏で進む |
| データの全画面案内（Failed / Lost）が出た | 全画面案内（DisplayOrder 50）の下になる。案内を閉じたらカードはそのまま |
| キャラが動く・投げる | **止めない**。カードは画面の一部だけで、暗幕は付けない（Waiting / Intermission はフリープレイなので、読みながら試せる） |

---

## 4. カードの中身（5枚）と文言

### 4.1 文言のきまり

- やさしい日本語。1文は短く（目安 20文字以内）。1枚の本文は **2行まで**＋操作の行。
- 漢字は小学校低学年で習うものを中心に。むずかしい言葉は使わない（「クールダウン」→「少し待つ」、「ノックバック」→「ふっとぶ」）。
- 数字は Config から作る（文言に直接書かない。値を変えたらカードも変わる）: 場外 `GameConfig.Score.RingOut`（75）、自分で落ちる `GameConfig.Score.SelfFall`（-20）、満タンの秒 `ThrowConfig.MaxChargeTime`（1.5）、拾った物の回数 `GameConfig.ItemRules[id].usesPerPickup`。
- 「強くなる」「有利」など、お金で強くなると読める言葉は書かない（ui-spec.md §8.6 #52 と同じ）。

### 4.2 カード一覧

| # | 見出し | 本文（2行まで） | 操作の行（§5） | 絵（§9） |
|---|---|---|---|---|
| 1 | **ひろって なげよう** | ボールは いつでも 投げられるよ。<br>光る円の 上の物に 近づくと 拾えるよ。 | 「投げる」の操作 | `item_ball` ＋ `item_crate`（拾える物の例）＋ 光る円の簡単な絵（UI の Frame で描く。空に見えないよう、円の中央に `item_crate` を円の6割の大きさで重ねる） |
| 2 | **ながおしで パワーをためる** | 長く おすほど 遠くまで 強く とぶよ。<br>{1.5}秒で まんタン。すぐ はなすと 弱いよ。 | 「長押し → はなす」の操作 | チャージゲージ（HUD と同じ見た目の `UiUtil.bar` を 0→1 に動かす） |
| 3 | **ふっとばして 場外へ** | 当てると 相手が ふっとぶ。遠いほど 点が 高いよ。<br>場外に 落とすと +{75}点！ 自分で 落ちると {-20}点。 | なし | `icon_ringout`、`icon_gimmick_pad`（小さく「ボヨンパッドで はねさせても 点が入るよ」） |
| 4 | **物に よって ちがう** | 拾った物は {n}回 投げられるよ。<br>（下に5つの物の表） | なし | `item_*` 5つ（下の表） |
| 5 | **ZENII で 見た目を かえよう** | ラウンドが 終わると ZENII が もらえるよ。<br>ショップで スキンや エフェクトが 買えるよ。<br>（小さく）見た目だけ かわるよ。強さは おなじだよ。 | ボタン「ショップを見る」（§4.4） | `icon_coin`、`btn_shop` |

- 3枚目の「遠いほど 点が 高いよ」の下に、小さく段階表の言葉を並べる: 「ナイス! → グッド! → グレート! → ホームラン!」（`GameConfig.Score.DistanceTiers` の `label` を小さい順に）。
- 4枚目の「{n}回」は物によって違うので、本文では「拾った物は 何回か 投げられるよ（物で ちがう）」とし、回数は表の各行に出す。

### 4.3 カード4の表（物ごとの特徴）

`ThrowConfig.ItemOrder` の順。名前は `ThrowConfig.Items[id].displayName`、回数は `GameConfig.ItemRules[id].usesPerPickup`（nil は「いつでも」）。説明は game-spec.md §7.3 を短くしたもの。

| 絵 | 名前 | ひとこと（14文字以内） | 回数 |
|---|---|---|---|
| `item_ball` | ボール | 速くて 遠くまで とぶ | いつでも |
| `item_bouncer` | はねっこ | よく はねて 2人に 当たる | 3回 |
| `item_beachball` | ビーチボール | 大きくて 当てやすい | 3回 |
| `item_barrel` | タル | ころがって 3人に 当たる | 2回 |
| `item_crate` | 木箱 | いちばん ふっとぶ | 2回 |

- 「2人」「3人」は `GameConfig.ItemRules[id].maxVictims` から作る（2以上のときだけ「{n}人に 当たる」を付ける）。ひとことの残りは `TutorialText.ItemLines`（文言の表。§12）に置く。
- 表の下に1行: 「べつの物を 拾うと 入れかわるよ」（game-spec.md §4.3）。

### 4.4 カード5の「ショップを見る」ボタン

| 状態 | ボタン |
|---|---|
| ショップを開けるフェーズ（`ShopLogic.isShopPhase`）かつ データが使える（`ShopLogic.isDataUsable`） | 「ショップを見る」（`C.Buy` 色）。押すと `TutorialDone(2)` を送ってカードを閉じ、`ShopController.open()` |
| データが使えない | 出さない（ショップ側でトーストが出るだけになるため） |

- 最後のカードのメインボタンは「OK」。「ショップを見る」はその左に置く（どちらも 56 以上の高さ、間は 24 以上）。

### 4.5 前半を見終わったときのひとこと

前半の「OK」を押したら、トースト（【既存】`UiUtil.toast`、`"info"`）: 「じゅんびOK！ ラウンドが 始まるまで 投げて れんしゅうしよう」。Waiting（人数待ち）のときは「ひとりでも 投げて れんしゅうできるよ」。

---

## 5. 端末ごとの操作説明の出し分け

### 5.1 判定

純関数 `TutorialLogic.inputKind(lastInputType, touchEnabled, keyboardEnabled, gamepadEnabled): "Pc" | "Touch" | "Gamepad"`【新規提案】。引数は文字列と boolean だけ（Lune でテストできるように `Enum` を渡さず `.Name` を渡す）。

| 順 | 条件 | 結果 |
|---|---|---|
| 1 | `lastInputType` が `Gamepad1`〜`Gamepad8` | Gamepad |
| 2 | `lastInputType == "Touch"` | Touch |
| 3 | `lastInputType` が `MouseButton*` / `MouseMovement` / `MouseWheel` / `Keyboard` | Pc |
| 4 | （まだ何も入力していない）`touchEnabled and not keyboardEnabled`（【既存】`UiUtil.isTouch()` と同じ） | Touch |
| 5 | （同上）`gamepadEnabled and not keyboardEnabled`（コンソール） | Gamepad |
| 6 | それ以外 | Pc |

- `UserInputService.LastInputTypeChanged` で判定し直し、**開いているカードの操作の行だけ** 書き換える（キーボード付きタブレットでタッチ→キーボードに替えたときなど）。
- 1秒以内に何度も変わるとき（マウスとタッチを交互に使う端末）は、最後の変化から 0.5秒（仮）待ってから書き換える（ちらつき防止）。

### 5.2 操作の行の中身

game-spec.md §4.2 と今のコード（`ThrowController` / `MobileControls`）に合わせる。

| カード | Pc | Touch | Gamepad |
|---|---|---|---|
| 1 投げる | `[icon_mouse_left]` 左クリックで 投げる | `[投げるボタンの絵]` 右下の「投げる」を タップ | `[R2 の絵]` R2 で 投げる |
| 1 動く（小さく） | WASD で 動く・Space で ジャンプ | 左下の スティックで 動く | 左スティックで 動く・A で ジャンプ |
| 2 チャージ | 左クリックを 長押し → はなす | 「投げる」を 長押し → はなす | R2 を 長押し → はなす |
| 2 ねらう（小さく） | マウスの 先に とぶよ | 画面の ＋ に とぶよ（右半分を ドラッグで むきを かえる） | 画面の ＋ に とぶよ（右スティックで むきを かえる） |

- Gamepad のボタンの絵は Roblox の標準画像を使う: `UserInputService:GetImageForKeyCode(Enum.KeyCode.ButtonR2)`（`ButtonA` / `Thumbstick1` も同じ）。**自作の画像は作らない**（ゲーム機ごとに見た目が違うため。Xbox と PlayStation で正しい絵になる）。空文字が返ったら「R2」の文字で代用。
- Touch の「投げるボタンの絵」は画像を使わず、`MobileControls` のボタンと同じ見た目（赤い丸＋白い縁＋「投げる」）を小さく（設計 56×56）描く。押す場所を覚えやすくするため。
- Touch のときだけ、カード1を開いている間、**本物の投げるボタンのまわりに光る輪**（`UIStroke` 4、`C.Accent`、0.8秒で明るさを往復）を付ける。ボタンは `ContextActionService:GetButton(ThrowController.ActionName)`【既存】で探す。見つからなければ付けない。カードを閉じたら消す。
- PC のときだけ、カード2の「長押し」の横に小さいゲージを動かす（`UiUtil.bar`。1.5秒で満ちて、0.5秒止まって、くり返す）。

### 5.3 カードを読む操作

| 操作 | Pc | Touch | Gamepad |
|---|---|---|---|
| つぎへ | 「つぎへ」ボタンをクリック（矢印キーは使わない: Roblox の標準でカメラを回すキーのため） | 「つぎへ」をタップ / 左右にスワイプ | A（選んでいるボタン）/ 十字キー右 |
| もどる | 「もどる」ボタン | 「もどる」/ スワイプ | 十字キー左 |
| スキップ | 「スキップ」/ Esc は使わない（Roblox のメニューと重なるため） | 「スキップ」 | B |

- ゲームパッドは開いたとき `GuiService.SelectedObject` を「つぎへ」にする（ui-spec.md §1.2.5）。B は `ContextActionService:BindActionAtPriority`（開いている間だけ、`High`）。
- **R2（投げる）・スティック（動く）は奪わない**。カードを開いていても投げられる。
- PC の左クリックはカードの上だけ GUI が受け取る（`gameProcessed = true` で投げない。【既存】`ThrowController` のとおり）。カードの外のクリックは投げる。

---

## 6. スキップ・もう一度見る

### 6.1 スキップ

| 項目 | 内容 |
|---|---|
| 場所 | カードの右上。文字「スキップ」（設計 120×56。×アイコンにしない: 「閉じる＝あとで出る」と区別するため） |
| 押したとき | 確認は出さない。`TutorialDone(Parts)`（=2、全部済み）を送る。トースト「遊び方は ？ボタンで いつでも 見られるよ」 |
| 状況ヒント | スキップした人にも、そのセッションの状況ヒントは出す（自動で前半を出された人なら）。設定でオフにできる（§6.3） |

### 6.2 「あそびかた」ボタン（もう一度見る）【変更提案: ShopController の ShopHud に足す】

| 項目 | 内容 |
|---|---|
| 位置 | 左中央の `ShopHud` の中、ショップボタンの **下**（ショップボタンの下端から 10 あける）。`ShopHud` の高さを 130 → 212 に広げる。エモートボタンができたらその下 |
| 大きさ | 設計 72×72（ショップボタンと同じ。実寸 48 以上） |
| 中身 | `btn_help.png`（新規。§9）＋下に「あそびかた」の文字。仮画像の間は大きい「？」の文字 |
| 表示 | ショップボタンと同じフェーズ（Waiting / Intermission / Results）。Countdown / Playing は非表示 |
| 押したとき | **目次** を開く（下の表）。データの状態に関係なく開ける（ショップと違い、保存データを使わないため） |
| 光らせる | §2.4 の「光らせる」ときと、§3.2 の自動表示をあきらめたとき。外側の輪（`UIStroke` 3、`C.Accent`）を 3回だけ往復させて止める。押したら消す |
| ゲームパッド | ショップボタンと同じく `ButtonSelect` で HUD のボタン列に移って選ぶ（ui-spec.md §9 #11 と同じ扱い） |

目次（カードと同じパネルに出す）:

| ボタン | 動き |
|---|---|
| あそびかた（1〜3） | カード1から |
| もっと知ろう（4〜5） | カード4から |
| ヒントを出す: オン / オフ | §6.3 |
| とじる | 閉じる |

- 手で見終わったときも `TutorialDone` を送る（今の値より小さければサーバーが無視する）。

### 6.3 ヒントのオン・オフ

- 目次の「ヒントを出す」で切り替える。**セッション中だけ** 覚える（保存しない。保存するかは §16 #4）。
- オンにすると、`TutorialDone == 2` の人にも状況ヒントが出る（回数上限は §7 のとおり）。

---

## 7. Playing 中の状況ヒント

### 7.1 共通のきまり

| 項目 | 値 |
|---|---|
| 出す人 | §2.4 で「ヒントを出す」になった人、または §6.3 でオンにした人 |
| 出すフェーズ | **Playing だけ**。かつ `RoundParticipant == true`、`RoundSpectator ~= true` |
| 出す期間 | そのセッションで参加したラウンドの **最初の5ラウンド**（`GameConfig.Tutorial.HintRounds = 5`（仮））まで。数えるのはクライアント（Playing→Results になったとき `RoundParticipant` だった回数） |
| 1つの表示 | 1行（長いときだけ2行）、**4秒**（仮）で消える。入るとき 0.15秒で下から 12 上がる。点滅しない |
| 同時に出す数 | 1つだけ。出ている間に次の条件を満たしたら捨てる（ためない） |
| ヒントとヒントの間 | **15秒**（仮）以上あける |
| 1ラウンドで出す数 | **最大3つ**（仮） |
| 出さないとき | 残り10秒（`LastSpurt == true`）、ラグドール中（`Ragdolled == true`）、チャージ中（`ThrowController.isCharging()`）、GO から2秒以内 |
| 入力 | ヒントは押せない（`Active = false`、`Interactable = false`）。**タップ・クリックを吸わない**。カメラ操作も邪魔しない |
| 判定する場所 | すべてクライアント（`TutorialHintController`）。数えた回数はセッション中だけ覚える（保存しない） |

### 7.2 ヒントの一覧（条件と回数上限）

| # | きっかけ（クライアントで分かること） | 文言（端末で変わる所は §5.2 と同じ言い方） | 回数上限（セッション） | 出したあと止める条件 |
|---|---|---|---|---|
| H1 | **何もしないで10秒**: GO（Playing 開始）か、最後に投げてから 10秒（仮）、`CooldownEndsAt` が変わらない（=サーバーが投げを受け付けていない） | Pc「左クリックで 投げよう！」/ Touch「右下の 投げるを タップ！」/ Gamepad「R2 で 投げよう！」 | 2回 | このセッションで 5回 投げたら、以後出さない |
| H2 | **チャージしていない**: 投げを 4回 受け付けたが、離したときの `getChargeAlpha()` が 4回とも 0.25 未満 | 「長く おすと 遠くまで 強く とぶよ」 | 1回 | 1回でも 0.6 以上で投げたら出さない |
| H3 | **はじめて場外にされた**: 自分の HumanoidRootPart の位置が `ArenaLogic.isRingOut(ArenaLogic.defaultBounds(), pos)` で false→true になり、その前 6秒（`GameConfig.Hit.RingOutCreditWindow`）以内に `Ragdolled` が true になっていた | 「場外！ ふちから はなれよう。2秒で もどるよ」 | 1回 | — |
| H4 | **はじめて自分で落ちた**: `ScoreEvent` の `kind == "SelfFall"`（本人に届く） | 「自分で 落ちると {-20}点。ふちに 気をつけて」 | 1回 | — |
| H5 | **はじめて物を拾った**（物ごと）: `GameFx` の `kind == "Pickup"` | 「{名前}: {ひとこと}（{n}回）」例「木箱: いちばん ふっとぶ（2回）」 | 物ごとに1回（最大4回） | — |
| H6 | **拾っていない**: Playing が 20秒（仮）たっても1回も `Pickup` がなく、`Workspace.RuntimeItems` に物が1つ以上ある | 「光る 円の 上の物に 近づくと 拾えるよ」 | 1回 | 1回でも拾ったら出さない |
| H7 | **はじめて場外にした**: `ScoreEvent` の `kind == "RingOut"` | 「ナイス場外！ +{75}点」 | 1回 | — |

- H3 の判定は 0.2秒ごと（毎フレームでなくてよい）。サーバーは場外のあと 2秒その場で止めるので（`RagdollService.onRingOut` で Anchored）、クライアントの位置でも確実に「外」に出る。`Workspace.Arena` があるプレイスではサーバーの範囲と少しずれるが、ヒントだけなので問題ない（§16 #6）。
- H1 で `CooldownEndsAt` を使う理由: 押しただけ（Countdown 中に押した、壁で止められた など）では数えず、**本当に投げられた** ときだけ「投げた」とするため。
- H2 の「離したときの `getChargeAlpha()`」: 【変更提案: ThrowController】`releaseCharge` の中で、消す前の値を `ThrowController.lastReleaseAlpha` に入れる（1行。表示用。サーバーには送らない）。`CooldownEndsAt` が変わったら、その値を1回分として数える。
- 優先順（同じ瞬間に2つ満たしたら）: H3 > H4 > H7 > H5 > H1 > H6 > H2。
- 優先度の高い H3・H4 は「ヒントとヒントの間 15秒」を無視して出してよい（ただし同時に1つ。出ているものは入れ替え）。

### 7.3 表示位置

| 端末 | 位置 |
|---|---|
| Regular（PC・タブレット） | 画面の中央下: `AnchorPoint = (0.5, 1)`, `Position = (0.5, 0, 1, -120)`。持ち物パネル（右下）と通知フィード（左下）の間 |
| Compact（スマホ横） | `Position = (0.5, 0, 0.78, 0)`。左下のスティックと右下の投げるボタンの **間**。照準（縦 40%）・チャージゲージ（中央＋60）・コンボ（中央−120）と重ならない |

- 見た目: HUD と同じ暗い半透明パネル（`UiUtil.panel`、`C.Panel` 0.35）＋白文字 22（Compact でも 22。UIScale は使わない HUD と同じ扱いで最小 18 を守る）。左に小さい「💡」の代わりに `icon_hint.png`（新規。§9）、仮の間は「！」の文字。
- 横幅は文字に合わせる（`AutomaticSize = X`）、最大 `UISizeConstraint` 560。

---

## 8. ワイヤーフレーム

### 8.1 ScreenGui

| ScreenGui 名 | DisplayOrder | 作るモジュール | 内容 |
|---|---|---|---|
| `TutorialHint` | 7 | TutorialHintController【新規提案】 | Playing 中のヒント1行。CoreUISafeInsets |
| `Tutorial` | 25 | TutorialController【新規提案】 | カードと目次。CoreUISafeInsets、`UiUtil.scaledRoot` で UIScale |

- Shop（20）より上、ShopDialog（30）・Toast（40）・データの案内（50/51）より下。カードとショップは同時に開かない（§3.3）。
- 暗幕は付けない（§3.3）。後ろのボタン（ショップ・あそびかた）は押せる。

### 8.2 カード（Regular: PC・タブレット）

```
┌──────────────────────────────────────────────────────────────────────┐
│ 240点        次のラウンドまで 0:09                        [ランキング] │
│                                                                      │
│ [coin]1,175    ┌──────────────────────────────────────────────┐      │
│ ┌──────┐       │ あそびかた  ● ○ ○                   [スキップ] │ ← 高さ 64 │
│ │ショップ│       │ ┌──────────┐                                 │      │
│ └──────┘       │ │          │  ひろって なげよう                  │ ← 見出し 30 │
│ ┌──────┐       │ │  絵       │  ボールは いつでも 投げられるよ。     │ ← 本文 24 │
│ │  ？   │       │ │ (item_*) │  光る円の 上の物に 近づくと 拾えるよ。 │      │
│ │あそびかた│     │ └──────────┘                                 │      │
│ └──────┘       │ ┌──────────────────────────────────────────┐ │      │
│                │ │ [🖱] 左クリックで 投げる                     │ │ ← 操作の行 │
│                │ │      WASD で 動く・Space で ジャンプ（小）   │ │   （端末で変わる）│
│                │ └──────────────────────────────────────────┘ │      │
│                │  [ もどる ]                       [ つぎへ ▶ ] │ ← 200×64 │
│                └──────────────────────────────────────────────┘      │
│                                                     [ボール ∞]       │
└──────────────────────────────────────────────────────────────────────┘
  パネル: AnchorPoint (0.5,0.5)、Position (0.5, 0.48)、幅 Scale 0.56、高さ AutomaticSize Y
          UISizeConstraint MaxSize 720×。背景 PanelLight、角丸 16、UIStroke 2 Outline
  絵: 設計 160×160（UIAspectRatioConstraint 1）
  ページの点: ●（今）○（ほか）。色だけでなく塗り／中抜きで区別（ui-spec.md §7）。前半は3つ、後半は2つ
```

### 8.3 カード（Compact: スマホ横持ち）

```
┌────────────────────────────────────────────────────────────┐
│ 240点 3位/6        0:09                    [ランキング ▼]  │
│ [Z]1,175  ┌─────────────────────────────────────┐           │
│ [ショップ] │ ●○○ ながおしで パワーをためる [スキップ]│           │
│ [ ？ ]    │ ┌──────┐ 長く おすほど 遠くまで       │           │
│           │ │ゲージ│ 強く とぶよ。1.5秒で まんタン。│           │
│           │ └──────┘                              │  ╭─────╮  │
│           │ [投げる] を 長押し → はなす             │  │投げる│← 光る輪
│  ╭───╮    │ [もどる]                  [つぎへ ▶]  │  ╰─────╯  │
│  │ ◎ │    └─────────────────────────────────────┘    ╭───╮  │
│  ╰───╯ ← スティック（ふさがない）                         │ジャンプ│ │
└────────────────────────────────────────────────────────────┘
  パネル: Position (0.47, 0.46)、幅 Scale 0.6（左右にショップ列・投げるボタンが見える幅）
          高さは画面の 0.8 以下（はみ出すときは本文を ScrollingFrame に）
  絵は 設計 112×112、本文 22、見出し 26、ボタン 160×56
```

- 画面が縦長（`ViewportSize.Y > ViewportSize.X`）のときは、パネルを上半分（Position (0.5, 0.3)、幅 0.92）に置き、下半分（スティック・ボタン）を空ける。

### 8.4 カード4（物ごとの特徴）

```
┌──────────────────────────────────────────────────────┐
│ もっと知ろう  ● ○                          [スキップ] │
│ 物に よって ちがう                                     │
│ 拾った物は 何回か 投げられるよ（物で ちがう）            │
│ ┌────┐ ボール        速くて 遠くまで とぶ      いつでも │ ← 1行 設計 56 高
│ ┌────┐ はねっこ      よく はねて 2人に 当たる    3回   │
│ ┌────┐ ビーチボール   大きくて 当てやすい        3回   │
│ ┌────┐ タル          ころがって 3人に 当たる     2回   │
│ ┌────┐ 木箱          いちばん ふっとぶ          2回   │
│ べつの物を 拾うと 入れかわるよ                          │
│  [ もどる ]                              [ つぎへ ▶ ] │
└──────────────────────────────────────────────────────┘
  Compact は「ひとこと」の列を2行目に折り返す（名前の下）。行の高さ 64
```

### 8.5 カード5（ZENII とショップ）

```
┌──────────────────────────────────────────────────────┐
│ もっと知ろう  ○ ●                          [スキップ] │
│ ┌──────┐  ZENII で 見た目を かえよう                    │
│ │[coin]│  ラウンドが 終わると ZENII が もらえるよ。       │
│ │[shop]│  ショップで スキンや エフェクトが 買えるよ。      │
│ └──────┘  見た目だけ かわるよ。強さは おなじだよ。（小・InkSub）│
│  [ もどる ]        [ ショップを見る ]        [ OK ]      │
└──────────────────────────────────────────────────────┘
  「ショップを見る」は §4.4 の条件のときだけ。ないときは [もどる] と [OK] だけ
```

### 8.6 Playing 中のヒント

```
┌────────────────────────────────────────────────────────────┐
│ 0点 4位/4             0:68                   [ランキング ▼]  │
│                                                            │
│                         ＋  ← 照準（縦 40%）                 │
│                                                            │
│                                                            │
│ +10 命中!                                    [ボール ∞]     │
│               ┌──────────────────────────┐   ╭─────╮       │
│               │ ！ 右下の 投げるを タップ！  │   │投げる│       │ ← Compact は縦 78%
│  ╭───╮        └──────────────────────────┘   ╰─────╯       │
│  │ ◎ │                                          ╭───╮      │
│  ╰───╯                                          │ジャンプ│   │
└────────────────────────────────────────────────────────────┘
```

### 8.7 「あそびかた」ボタンと目次

```
 [coin] 1,175          ┌──────────────────────────────┐
 ┌──────┐              │ あそびかた                [×] │
 │[shop]│              │ ┌──────────────────────────┐ │
 │ショップ│              │ │ ▶ あそびかた（1〜3）       │ │ ← 設計 360×64
 └──────┘              │ └──────────────────────────┘ │
 ┌──────┐              │ ┌──────────────────────────┐ │
 │  ？  │ ← 72×72       │ │ ▶ もっと知ろう（4〜5）      │ │
 │あそびかた│             │ └──────────────────────────┘ │
 └──────┘              │ ヒントを出す   [ オン | オフ ]  │ ← 選んでいる方は下線＋太字
                       └──────────────────────────────┘
```

---

## 9. アイコン

### 9.1 既存のものを使う（assets/ui/、`UiAssets.Ids` にある）

| ファイル | 使う所 | 仮の間の代用 |
|---|---|---|
| `icon_ringout.png` | カード3 | 「場外」の文字 |
| `icon_gimmick_pad.png` | カード3（小） | 「ボヨン」の文字 |
| `icon_coin.png` | カード5 | 【既存】黄色い丸に「Z」 |
| `btn_shop.png` | カード5 | 「ショップ」の文字 |
| `icon_close.png` | 目次の閉じる | 【既存】「×」 |
| `icon_check.png` | 目次で「見た」の印（見終わった項目の右） | 【既存】「✔」 |

### 9.2 仕様はあるが、まだ画像がないもの（economy-and-shop.md §5.5）

| ファイル | サイズ | 使う所 | 仮の間の代用 |
|---|---|---|---|
| `item_ball.png` / `item_bouncer.png` / `item_beachball.png` / `item_barrel.png` / `item_crate.png` | 256×256 | カード1・4、ヒント H5 | 物の色の丸／四角（`ThrowConfig.Items[id].color` の `BrickColor` で Frame を塗る。ボール・はねっこ・ビーチボールは角丸 50%、タル・木箱は角丸 8）＋名前の文字 |

- ショップの小見出し（ui-spec.md §1.5）と同じ画像なので、先に作ると両方に効く。
- 作ったら `UiAssets.Ids` にも同じ名前で足す（UiAssets の先頭コメントの決まり）。

### 9.3 新しく作るもの【新規提案】

| ファイル | サイズ(px) | 使う所 | 仮の間の代用（`UiAssets.Fallback` に足す） |
|---|---|---|---|
| `btn_help.png` | 128×128 | HUD の「あそびかた」ボタン（ショップボタンとそろえた丸角の絵に「？」） | 「？」 |
| `icon_mouse_left.png` | 128×128 | 操作の行（PC）。左ボタンだけ色が付いたマウス | 「🖱」は端末で出ないことがあるので「左クリック」の文字だけ（代用なし） |
| `icon_touch_hold.png` | 128×128 | 操作の行（Touch）。指で丸いボタンを押している絵 | 代用なし（投げるボタンの小さい絵 §5.2 を出すので不要） |
| `icon_hint.png` | 64×64 | Playing 中のヒントの先頭 | 「！」 |

- 形式・置き場所は economy-and-shop.md §5.5 と同じ（PNG・背景透過・`assets/ui/`、元絵は `assets/ui/src/<name>_src.png`）。
- ゲームパッドのボタンの絵は作らない（§5.2 の `GetImageForKeyCode`）。Robux 記号と同じく、Roblox の標準を使う。
- 照準・チャージゲージは HUD と同じ部品（Frame）を描くので、画像は要らない。

---

## 10. サーバーとチート上の影響

### 10.1 クライアントだけで済むもの

| 機能 | 使う物 | サーバー変更 |
|---|---|---|
| カードの表示・ページ送り・端末の出し分け | `RoundPhase` / `PhaseEndsAt`、`UserInputService` | なし |
| 自動で出すかの判定 | Player 属性 `DataStatus`【既存】・`TutorialDone`【新規提案】 | 属性を1つ書くだけ |
| 状況ヒント H1〜H7 | `CooldownEndsAt`・`Ragdolled`・`RoundParticipant`・`LastSpurt`【既存属性】、`ScoreEvent`・`GameFx`【既存 Remote】、`ArenaLogic.isRingOut`【既存の純関数】、自分のキャラの位置 | なし |
| ヒントの回数・オンオフ | クライアントのメモリ（セッション中だけ） | なし |
| 光る輪・練習の案内 | 見た目だけ | なし |

### 10.2 サーバーが受け付けるもの（1つだけ）

| Remote | 受け付けたときにすること | 影響 |
|---|---|---|
| `TutorialDone(stage)` | `profile.tutorialDone = max(今の値, stage)` にして保存の印（dirty）を付ける。属性 `TutorialDone` を更新（受け口は `TutorialService`） | **遊び方を自動で出すかどうかだけ**。点数・コンボ・順位・ZENII・所持品・投げる性能・当たり判定・移動のどれにも使わない |

### 10.3 チート上の影響がない理由

| 心配 | 答え |
|---|---|
| 偽の `TutorialDone` を送る（受け口は `TutorialService`） | 自分の遊び方が出なくなる／出るだけ。ほかの人にも報酬にも影響しない。値は整数 1〜`Parts` だけ受け付け、減らせない |
| 何度も送って保存を増やす | レート制限 毎秒1回（`GameConfig.RateLimits.TutorialDone = 1`（仮））。値が変わらないときは dirty にしない（保存しない）。保存は【既存】8秒ごとのまとめ保存（`GameConfig.Data.FlushInterval`）に乗る |
| 遊び方を見たら ZENII がもらえる？ | **もらえない**（付けない。付けるとサブアカウントで稼ぐ理由になる） |
| ヒントの判定をクライアントでいじる | 表示が変わるだけ。ヒントは何もサーバーに送らない |
| カードを開いたまま無敵・安全になる？ | ならない。カードは見た目だけで、キャラの状態・当たり判定・放置判定（サーバーの `ScoreService.updateIdle`）は変わらない。カードは Playing では出ない |
| 遊び方中にほかの人を邪魔できる？ | できない。カードは本人の画面だけ |
| データが読めないときに送られた | 何もしない（`TutorialService` が `SessionDataService.get(player) == nil` を見て捨てる。返事もしない） |

---

## 11. Remote・属性・設定の追加【新規提案】

### 11.1 Remote（ui-spec.md §5.2 の書き方）

| 名前 | 種類 | 向き | 引数 / 中身 | 状態 |
|---|---|---|---|---|
| `TutorialDone` | RemoteEvent | C→S | `stage: number`（1 = 前半を見た / 2 = 全部見た・スキップ） | 【新規提案】 |

- RemoteFunction にしない（返事が要らない。結果は属性 `TutorialDone` で分かる）。
- 作り方: 【既存】`Remotes.event("TutorialDone")`、受け取りは【既存】`RemoteGuard.connect(remote, GameConfig.RateLimits.TutorialDone, handler)`（超えたら黙って捨てる）。

サーバー側の確認（受け口は新しい `src/server/TutorialService`。`SessionDataService` には置かない。理由は §2.3）:

| 順 | 確認 | 失敗のとき |
|---|---|---|
| 1 | レート制限（毎秒1回（仮）） | 黙って捨てる |
| 2 | `type(stage) == "number"`、整数、`1 <= stage <= GameConfig.Tutorial.Parts`（NaN・小数・範囲外は不可） | `RemoteGuard.reject(player, "TutorialDone", "bad_stage")` |
| 3 | データが使える（`TutorialService` が `SessionDataService.get(player) ~= nil` を確かめる） | 黙って捨てる（Loading 中に見終わった人は、読めたあとも 0 のまま → 次のセッションでもう一度出る。害は小さい） |
| 4 | `TutorialLogic.applyDone(profile.tutorialDone, stage)` が今より大きい値を返す | 何もしない |
| 5 | `profile.tutorialDone` を更新 → 属性 `TutorialDone` → 保存の印（【既存】まとめ保存） | — |

- フェーズは見ない（Results 中に手で見終わることもある）。

### 11.2 Player 属性

| 属性 | 中身 | 書くところ | 状態 |
|---|---|---|---|
| `TutorialDone` | number（0〜Parts）。nil = データ未読み込み・失敗・使えない状態 | TutorialService | 【新規提案】 |

- データを読めなくなったとき（読み込み失敗・使えない状態）は、`TutorialService` が属性 `TutorialDone` を nil にする（§2.3）。

### 11.3 設定（`GameConfig.Tutorial`）【新規提案】

```lua
GameConfig.Tutorial = {
	Parts = 2, -- 前半（カード1〜3）・後半（カード4〜5）
	VeteranRounds = 3, -- （仮）tutorialDone が無い古いデータで、この回数以上遊んでいたら「全部見た」にする
	StudioAutoShow = true, -- Studio（MemoryOnly）でも自動で出すか
	ShowDelay = 2, -- （仮）Waiting でキャラが出てから出すまでの秒
	MinOpenSeconds = 6, -- （仮）Intermission の残りがこれ以上のときだけ自動で出す
	MaxAutoTries = 2, -- （仮）前半・後半それぞれ、同じセッションで自動で出す回数
	HintRounds = 5, -- （仮）ヒントを出すのは参加した最初の何ラウンドまで
	HintSeconds = 4, -- （仮）1つのヒントを出しておく秒
	HintGap = 15, -- （仮）ヒントとヒントの間の秒
	HintMaxPerRound = 3, -- （仮）
	IdleHintSeconds = 10, -- （仮）H1: 投げないでこの秒数
	IdleHintStopThrows = 5, -- （仮）H1: このセッションでこの回数投げたら出さない
	PickupHintSeconds = 20, -- （仮）H6
	WeakChargeAlpha = 0.25, -- （仮）H2: これ未満のチャージを「弱い」とする
	WeakChargeCount = 4, -- （仮）H2
	GoodChargeAlpha = 0.6, -- （仮）H2: これ以上で1回でも投げたら出さない
	GoQuietSeconds = 2, -- （仮）GO からこの秒数はヒントを出さない
}

GameConfig.RateLimits.TutorialDone = 1 -- （仮）
```

---

## 12. モジュールの分け方

| モジュール | 場所 | 種類 | 内容 |
|---|---|---|---|
| `TutorialLogic.luau` | `src/shared` | 純関数【新規提案】 | `autoPart(status, done)`、`inputKind(...)`、`canAutoOpen(phase, remaining, shopOpen, blocked, spectator)`、`applyDone(current, stage) -> number?`、`validStage(stage)` |
| `TutorialHintLogic.luau` | `src/shared` | 純関数【新規提案】 | ヒントの状態（回数・最後に出した時刻・ラウンド内の数）と、`decide(state, facts, now) -> hintId?`。`facts` は「Playing か」「参加中か」「ラグドールか」「最後に投げた時刻」など、クライアントが集めた値の表。乱数・Roblox API なし |
| `TutorialText.luau` | `src/shared` | 文言の表【新規提案】 | カードの見出し・本文・操作の行（端末ごと）・ヒントの文言・物のひとこと。数字は Config から埋める関数 `TutorialText.card(n, inputKind)` / `TutorialText.hint(id, inputKind, args)` |
| `TutorialController.luau` | `src/client` | 画面【新規提案】 | カード・目次・「あそびかた」ボタン（`ShopController` の `ShopHud` に足す）、自動表示、`TutorialDone` の送信 |
| `TutorialHintController.luau` | `src/client` | 画面【新規提案】 | 属性・Remote を見て `facts` を集め、`TutorialHintLogic.decide` で出す |
| `ThrowController.luau` | `src/client` | 【変更提案】 | `lastReleaseAlpha` を残す（1行） |
| `ShopController.luau` | `src/client` | 【変更提案】 | `ShopHud` を 212 高に。「あそびかた」ボタンを置ける場所を返す `ShopController.getHudFrame()` |
| `ProfileLogic` / `DataLogic` | `src/shared` | 【変更提案】 | §2.2 |
| `TutorialService.luau` | `src/server` | 【新規提案】 | `TutorialDone` Remote の受け取りと確認（§11.1）、属性 `TutorialDone` の書き込みと消去（§2.3）。`SessionDataService` を require して `get(player)` を読む（逆向きの require はしない） |
| `SessionDataService` | `src/server` | 【変更提案（最小）】 | 属性の初期値を書く入口だけ。`TutorialDone` の属性も Remote も持たない（`get(player)` の profile に `tutorialDone` が入るだけ） |
| `init.client.luau` | `src/client` | 【変更提案】 | `ShopController.start()` の後に `TutorialController.start()`、`TutorialHintController.start()` |

- 文言を `TutorialText` に集めるのは、Lune で「数字が Config と一致するか」「ダメな言葉が入っていないか」を調べるため（§13）。

---

## 13. Lune テストで確かめる項目

`tests/tutorial_spec.luau`【新規提案】を作り、`tests/run.luau` の最後に `require("./tutorial_spec")()` を足す。

### 13.1 保存データ（`data_spec.luau` に足す）

| # | 確かめること |
|---|---|
| T1 | `ProfileLogic.new().tutorialDone == 0`、`ProfileLogic.Version` は **4 のまま** |
| T2 | `tutorialDone` が無い v4 データ: `roundsPlayed = 0` → 0、`roundsPlayed = 2` → 0、`roundsPlayed = 3` → `Parts`（2） |
| T3 | v1〜v3 の古いデータも T2 と同じ（版の移行と一緒に動く） |
| T4 | `tutorialDone = 1` はそのまま 1（`roundsPlayed` が多くても上書きしない） |
| T5 | `tutorialDone = 7`（将来の値）→ 壊れたデータにせず `Parts` に丸める |
| T6 | `tutorialDone = -1` / `1.5` / `"2"` / NaN → `validateProfile` が false |
| T7 | `copyProfile` で `tutorialDone` が写る。元を変えてもコピーは変わらない |
| T8 | `version = 5` のデータは今までどおり `too_new`（この変更で版の決まりが崩れていない） |
| T30 | 移行の順番: `tutorialDone` が無く `roundsPlayed = 5` のデータを `mergeDefaults` に通すと `Parts`（2）になる。`roundsPlayed` を写す前に決めると 0 になってしまうので、順番が守られているか確かめる |

**既存テストへの影響**: 項目を足すと既存テストが2つ落ちるので、この2つにも `tutorialDone` を足す。
- `tests/purchase_spec.luau:747` のキー一覧
- `tests/save_queue_spec.luau` の `SAMPLE`（2か所）

### 13.2 TutorialLogic

| # | 確かめること |
|---|---|
| T9 | `autoPart`: §2.4 の表の全行（nil / Loading → "wait"、Loaded+0 → "A"、Loaded+1 → "B"、Loaded+2 → nil、MemoryOnly は Loaded と同じ、WaitingLock / Failed / Lost → nil） |
| T10 | `applyDone`: 0→1、0→2、1→2 は新しい値。2→1、1→1 は nil（変えない）。0・3・-1・1.5・NaN・inf・文字列・nil は nil（`validStage` false） |
| T11 | `inputKind`: §5.1 の表の全行。`Gamepad1`〜`Gamepad8` すべて Gamepad。未入力のタッチ端末は Touch、キーボード付きタブレットでキーを押したら Pc |
| T12 | `canAutoOpen`: Waiting はいつも可、Intermission は残り 6.0 で可・5.99 で不可、Countdown / Playing / Results は不可、ショップを開いている・データの全画面中・観戦中は不可 |

### 13.3 TutorialHintLogic

| # | 確かめること |
|---|---|
| T13 | Playing 以外・参加していない・観戦中・`LastSpurt`・ラグドール中・チャージ中・GO から 2秒以内は、何も出さない |
| T14 | H1: GO から 9.9秒は出ない、10秒で出る。投げると（最後に投げた時刻が更新）また 10秒数え直す。2回出したら出ない。5回投げたら出ない |
| T15 | H2: 弱いチャージ 4回で出る。3回では出ない。途中で 0.6 以上が1回あれば出ない |
| T16 | H3: 場外になる 6.0秒前にラグドール → 出る。6.1秒前 → 出ない（そのときは H4 が来るのを待つ）。2回目の場外では出ない |
| T17 | H5: 同じ物を2回拾っても1回だけ。違う物なら出る |
| T18 | ヒントとヒントの間 15秒、1ラウンド3つまで、同時に1つ（出ている間の次の条件は捨てる・ためない） |
| T19 | H3・H4 は 15秒の間隔を無視するが、1ラウンド3つの上限は守る |
| T20 | 参加したラウンドが `HintRounds` を超えたら、オンでも出ない。オフにしたら何も出ない |
| T21 | 優先順（H3 > H4 > H7 > H5 > H1 > H6 > H2）。同じ時刻に条件がそろったら上の方 |

### 13.4 TutorialText

| # | 確かめること |
|---|---|
| T22 | カード2の秒数が `ThrowConfig.MaxChargeTime`、カード3の点が `GameConfig.Score.RingOut` / `SelfFall`、カード4の回数が `GameConfig.ItemRules[id].usesPerPickup`（nil は「いつでも」）、人数が `maxVictims` と一致 |
| T23 | カード4の行が `ThrowConfig.ItemOrder` の全部の物を同じ順で含む（物を足したら表が足りないことに気づける） |
| T24 | 3つの端末（Pc / Touch / Gamepad）すべてに、カード1・2の操作の行がある（空文字なし） |
| T25 | どの文言にも「強くなる」「有利」「勝てる」が入っていない。カード5に「見た目だけ」が入っている |
| T26 | 見出しは 16文字以内、本文の1文は 24文字以内、ヒントは 26文字以内（スペースを除く。仮。スマホで2行に収まる目安） |
| T27 | 文言に「保留」「あとで受け取れます」が入っていない（ui-spec.md §4.4 の決まりと同じ） |

### 13.5 そのほか

| # | 確かめること |
|---|---|
| T28 | `GameConfig.Tutorial` の値の形（`config_spec` に足す）: 正の数、`MinOpenSeconds < Round.IntermissionTime`、`HintMaxPerRound >= 1` |
| T29 | `UiAssets.Ids` に `btn_help` / `icon_hint` / `icon_mouse_left` / `icon_touch_hold` があり、`UiAssets.Fallback` に `btn_help`「？」と `icon_hint`「！」がある（画像を足したとき） |

---

## 14. 手で確かめる項目（Studio・実機）

| # | 観点 | 状態 |
|---|---|---|
| M1 | Studio（MemoryOnly）で1人で入る: Waiting でキャラが出て 2秒後に前半のカードが出る。読みながら動ける・投げられる | 未 |
| M2 | 2人（Studio の Local Server）: Intermission の残り 6秒未満で入ったら出ない。次の待ち時間に出る | 未 |
| M3 | カード表示中に Countdown になると閉じる。次の待ち時間に、閉じたカードから出る | 未 |
| M4 | 前半を見終わる → 1ラウンド遊ぶ → 次の Intermission で後半が出る。後半の「ショップを見る」でショップが開く | 未 |
| M5 | スキップで閉じる → トースト。入り直しても（本番の DataStore で）出ない | 未 |
| M6 | 3ラウンド以上遊んだ今のアカウントで入る: 自動で出ない。「あそびかた」から見られる | 未 |
| M7 | Device Emulator（スマホ横 844×390・667×375、iPad、PC 1366×768）: カードがスティック・投げるボタンをふさがない。ボタンは実寸 48 以上、文字は実寸 18 以上 | 未 |
| M8 | タッチ ⇔ キーボード ⇔ ゲームパッドを切り替えると、開いているカードの操作の行が替わる。ゲームパッドのボタンの絵が出る | 未 |
| M9 | ゲームパッドだけで: カードを読む（A・十字キー）、スキップ（B）、R2 で投げられる | 未 |
| M10 | Playing で何もしない → 10秒でヒント。その後投げると出ない | 未 |
| M11 | Playing で場外にされる → ヒント H3。自分で落ちる → H4 | 未 |
| M12 | ヒントがタップを吸わない（ヒントの上をドラッグしてもカメラが回る） | 未 |
| M13 | ロック待ち（ui-spec.md §8.5 #43 の方法）で入る: カードが出ない、「あそびかた」ボタンが光る | 未 |
| M14 | Failed: 全画面の案内を閉じたあとにトースト「はじめての人は ？ボタンで…」が1回だけ | 未 |
| M15 | `TutorialDone` に 0・3・"2"・1.5 を送る（Studio のコマンド）: 値が変わらない、ログにまとめて出る。毎秒10回送っても保存の回数が増えない | 未 |
| M16 | スクリーンショットを白黒にしても、ページの点（●○）、オン／オフ、目次の「見た」印が区別できる | 未 |

---

## 15. 実装の順番

| 順 | 内容 | 依存 |
|---|---|---|
| 1 | `TutorialText` と `TutorialLogic`（純関数）＋ Lune テスト T9〜T12・T22〜T27 | なし |
| 2 | 保存データ `tutorialDone`（`ProfileLogic` / `DataLogic`）＋ T1〜T8。版は 4 のまま | なし |
| 3 | `GameConfig.Tutorial`・`RateLimits.TutorialDone`、`TutorialService`（新規。属性と `TutorialDone` Remote、§11）＋ T28 | 2 |
| 4 | `TutorialController`: カード（Regular → Compact → 縦長）、端末の出し分け、スキップ・目次、`ShopHud` に「あそびかた」ボタン | 1・3 |
| 5 | 自動表示（§3。前半・後半、Countdown で閉じる、読み込めないとき） | 4 |
| 6 | `TutorialHintLogic` ＋ T13〜T21、`TutorialHintController`、`ThrowController.lastReleaseAlpha` | 1 |
| 7 | 画像（`btn_help` ほか §9.3、`item_*` §9.2）のアップロードと `UiAssets` の差し替え ＋ T29 | 4 |
| 8 | §14 の手での確認、スマホ実機、文言の読み合わせ（プロデューサー） | 全部 |

- 1〜3 は画面なしで先に進められる。6 は 4・5 と並行できる。
- 画像がなくても仮の代用表示で全部動く（§9）。

---

## 16. 未決事項

| # | 項目 | この文書の案 | 決める人 |
|---|---|---|---|
| 1 | 保存データの版を上げずに `tutorialDone` を足すか | 上げない（`pendingPassBonus` と同じ例外。古いサーバーが `too_new` で読めなくなるのを避ける。最悪でも遊び方がもう一度出るだけ） | 開発／プロデューサー |
| 2 | 古いデータの「もう慣れている人」の線（`VeteranRounds`） | 3ラウンド以上で「全部見た」扱い | プロデューサー |
| 3 | カードを前半・後半に分けるか、1回で5枚出すか | 分ける（Intermission 12秒に入らない。ZENII はもらったあとの方が分かる） | プロデューサー |
| 4 | ヒントのオン・オフを保存するか | MVP は保存しない（セッション中だけ）。要望があれば `tutorialDone` と同じやり方で足す | プロデューサー |
| 5 | 秒数・回数（`GameConfig.Tutorial` の（仮）の値すべて） | 表のとおり。テストプレイで調整 | テスト後 |
| 6 | 場外にされたヒント（H3）をサーバーから知らせるか | MVP はクライアントの `ArenaLogic.isRingOut` で判定（サーバー変更なし）。`Workspace.Arena` のあるプレイスでずれるなら、`GameFx` に本人向け `{ kind = "RingOut" }` を足す | 開発 |
| 7 | Waiting（ひとり）で「やってみよう」（投げたら次のカードへ進む）を入れるか | MVP は入れない（ページ送りだけ）。入れるなら `CooldownEndsAt` の変化で進める（クライアントだけで作れる） | テスト後 |
| 8 | PC のキー（例: H で「あそびかた」） | MVP はなし（ショップのキーと一緒に決める。ui-spec.md §9 #11） | テスト後 |
| 9 | エモートの説明 | エモートが未実装なので書かない。実装されたらカード5か目次に1行足す | オーナー |
| 10 | 文言の最終確認（ひらがなの量、語尾「〜よ」の多さ） | この文書の案。プロデューサーの読み合わせで直す | プロデューサー |
| 11 | ボヨンパッド・まとの説明をカードにするか | カード3の小さい1行だけ（まとは MVP に入るか未定。game-spec.md §12 #11） | オーナー |
| 12 | カードの見た目のテストを Lune でどこまでやるか | 文言・数字・判定だけ Lune。レイアウトは手で確認（§14） | 開発 |

---

## 17. 実装での変更（`8c01787`。プランナーが了承）

実装のときに仕様から変えた点。どれも理由があり、この形を正とする。

| # | 変えたところ | 実装の形 | 理由 |
|---|---|---|---|
| 1 | §7 H3（はじめて場外にされた）・H4（はじめて自分で落ちた） | ラグドール中・チャージ中でも出す。ほかの止める条件（Playing 以外、不参加、観戦、残り10秒、GO 直後、1ラウンドの上限）はそのまま効く | 場外の瞬間は `Ragdolled` 属性がまだ true のことがあり、止めると H3 が出なくなるため（`TutorialHintLogic.luau` 冒頭） |
| 2 | §2.4 自動で出すかどうか | セッションの最初に1回だけ決める。`WaitingLock` のあと読めても、そのセッションでは自動で出さない | `WaitingLock` になる人は前に遊んだことがある人なので（`TutorialController.luau` 冒頭） |
| 3 | §3.3 Countdown で閉じるとき | 画面全体の暗転ではなく、パネルを0.2秒で小さくして消す | 画面全体に CanvasGroup を置かないため |
| 4 | §2.4 自動で出すかどうか | `Loaded` でも `TutorialDone` 属性がまだ届いていなければ「待つ」 | 属性の届く順番がずれることがあるため |
| 5 | §12 モジュールの分け方 | `SessionDataService` は変えない。属性は `TutorialService` が書く | 「入口だけ足す」は要らなかった |
| 6 | §7 GO 直後の止める条件 | Playing の途中で入った人は、入った時刻を GO として数える | 途中から入った人にもヒントを出すため |

メモ: 仮の画像のあいだ、`btn_help` は「？」、`icon_hint` は「！」の文字で代わりに出す（仕様からの変更ではなく、仮の表示）。`icon_mouse_left`・`icon_touch_hold` は代用なし。

