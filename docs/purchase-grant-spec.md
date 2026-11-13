# ワイワイワイルド 購入の付与 仕様書（ZENIIパック・ネオンスキンセット・2倍パスの差額）

- 版: v0.1（初版）
- 作成日: 2026-11-11
- 書いた人: プランナー
- 対象: スクリプター（Luau）。この文書と、下の「読んだコード」だけで実装できることを目標にする
- 関連: [economy-and-shop.md](./economy-and-shop.md)（商品・価格 §3.1・§3.4、見た目のルール §1.2）、[game-spec.md](./game-spec.md)（保存の決まり §10.3、チート対策 §11）、[ui-spec.md](./ui-spec.md)（ショップ §2.6・§2.7、文言 §2.9、結果画面 §3.4、Remote §5）
- 読んだコード（2026-11-11 時点、コミット 72cf2f2）: `src/server/MonetizationService.luau`, `ShopService.luau`, `DataService.luau`, `SessionDataService.luau`, `RewardService.luau`, `Remotes.luau`、`src/shared/MonetizationLogic.luau`, `ProfileLogic.luau`（保存データ v4）, `DataLogic.luau`, `ShopCatalog.luau`, `ShopLogic.luau`, `RewardLogic.luau`, `GameConfig.luau`（`Monetization` / `Reward` / `Data` / `RateLimits`）、`src/client/ResultController.luau`、`tests/data_spec.luau`, `tests/shop_spec.luau`, `tests/pass_bonus_spec.luau`, `tests/harness.luau`
  - (C) は、スクリプターがこの文書と同時に 6afd624 で実装した（`pendingPassBonus`）。§5 はそのコードに合わせて書いた
  - 72cf2f2 で、保存は「印（dirty）を付けて `FlushInterval = 8` 秒ごとにまとめて書く」形になった（`DataService.markDirty`、`SaveQueueLogic`）。**`ProcessReceipt` だけは今までどおり `DataService.saveNow` ですぐ保存する**。この文書はその形を前提にする

### この文書の範囲

| 記号 | 対象 | 種類 | 価格（確定値の引用） |
|---|---|---|---|
| (A) | ZENIIパック 小 500 / 中 1,500 / 大 4,000 ZENII | Developer Product | 49 / 129 / 299 R$ |
| (B) | ネオンスキンセット（5種の物すべてにネオン系スキン、見た目のみ） | Game Pass | 199 R$ |
| (C) | 2倍パスを確かめられなかったラウンドの差額を、あとで足す仕組み（監査の「低」） | 仕組み（商品ではない）。**本体は 6afd624 で実装済み**。この文書で決まりとして固め、足りない所（結果画面・トースト）を足す | — |

- **価格はすべて economy-and-shop.md の確定値の引用。この文書で新しい価格は作らない。**
- 30分ブースト（Developer Product）と 2倍パス（Game Pass）の今の処理は【既存】。この文書では、それを (A)(B) にも使えるように広げる。

### この文書の記号

| 記号 | 意味 |
|---|---|
| 【既存】 | 今のコードにある。名前・形をそのまま使う |
| 【変更提案】 | 既存のコードを変える提案 |
| 【新規提案】 | コードにも他の仕様書にもない。この文書で新しく提案する |
| （仮） | プレイテスト・確認で直してよい値。**価格ではない** |

### 守る原則（全部の項目に共通）

| 原則 | この文書での具体的な形 |
|---|---|
| 強さ・点数に影響させない（economy-and-shop.md §1.1・§3.5） | ZENIIパックと差額は **ZENII の残高だけ** を増やす。点数・順位・コンボ・投げる性能・当たり判定のコードには一切つながない。ネオンスキンは `Color` / `Material` / 飾りパーツだけ（§4.6） |
| お金を受け取ったら、必ず渡す | Developer Product は **保存が成功してから** `PurchaseGranted`（game-spec.md §10.3）。渡せないときは `NotProcessedYet` にして、Roblox にあとでもう一度送ってもらう |
| 同じ購入で2回渡さない | Developer Product は `PurchaseId` を保存データに記録（【既存】v3）。Game Pass は「持っているか」を見るだけなので、そもそも回数がない |
| 値段・所持・倍率はサーバーだけで決める | クライアントから受け取るのは商品のキー・id だけ（ui-spec.md §2.7） |
| 仮 ID（0）のあいだは売らない・渡さない | 【既存】`MonetizationLogic.isRealId`。§6 |

---

## 目次

1. 用語と今のコードのまとめ
2. ProcessReceipt の流れ（ブースト・パック共通）
3. (A) ZENIIパック
4. (B) ネオンスキンセット
5. (C) 2倍パスの差額
6. 仮 ID（0）のあいだ
7. UI の文言
8. Remote・属性・設定の追加
9. 保存データ（v4 のまま）
10. 実装の分け方（Lune でテストできる形）
11. Lune テストのチェックリスト
12. 未決事項
13. 実装の順番（目安）

---

## 1. 用語と今のコードのまとめ

| 用語 | 意味 |
|---|---|
| レシート | Developer Product を買ったときに Roblox が `ProcessReceipt` に渡す表（`PlayerId`, `ProductId`, `PurchaseId` など） |
| `PurchaseId` | 1回の購入ごとに Roblox が付ける番号（文字列）。同じ購入が何度送られてきても同じ値 |
| `PurchaseGranted` | 「渡し終わりました」と Roblox に返す値。以後その購入は送られてこない |
| `NotProcessedYet` | 「まだ渡せていません」と返す値。Roblox があとでもう一度送ってくる（次にそのプレイヤーがゲームに入ったときなど。§12 #1） |
| 所持の3状態 | `Owned`（持っている）/ `NotOwned`（持っていない）/ `Unknown`（わからない。確認中・確認失敗）【既存】`MonetizationLogic.PassState` |

今のコードでできていること【既存】:

| 項目 | 今のコード |
|---|---|
| 2倍パスの所持 | 入室時に `UserOwnsGamePassAsync` を pcall。失敗したら 5 秒あけて最大 3 回（`CHECK_ATTEMPTS` / `CHECK_RETRY_DELAY`）。3回とも失敗したら、その人×パスの再確認を `PassCheckFailCooldown`（60）秒始めない（購入直後の確認は止めない）。失敗の warn はパスごとに `PassCheckWarnInterval`（60）秒に1回まで（監査 4852d50【中】）。`PromptGamePassPurchaseFinished` の `wasPurchased` だけでは `Owned` にせず、`UserOwnsGamePassAsync` を聞き直して true なら `Owned`（その間は `Unknown`、失敗・false は 5 秒あけて最大 5 回。`PassChecker.confirmPurchase`。監査 中2）。遅れて来た false で true を消さない（`mergePassCheck`） |
| 30分ブーストの ProcessReceipt | `receiptAction` で判定 → `applyBoostPurchase`（延長＋`PurchaseId` 記録）→ `DataService.saveNow` → 成功で `PurchaseGranted`、失敗で `undoBoostPurchase` して `NotProcessedYet` |
| `PurchaseId` の記録 | `profile.purchaseIds`（古い順、最大 `ProfileLogic.PurchaseIdsMax = 150` 件。超えたら古いものから捨てる。1件 128 文字まで） |
| 同じ人の購入を1つずつ | `receiptBusy[userId]` |
| パック・ネオンセット | `ShopCatalog.RobuxProducts` に載っているが `granted = false`（付与処理なし）なので、本物の ID を入れても購入画面を出さない |
| 2倍パスを確かめられなかったラウンド | 等倍で計算し、結果画面に `passUnknown = true` で「（2倍パスを確認できなかったため今回は倍率なし）」。d26a422 までは差額を **あとで足さなかった**（これが (C) の監査の指摘）。6afd624 で、差額を `profile.pendingPassBonus` に貯めて、確認できたら足すようになった（§5） |
| 保存のタイミング | 72cf2f2 から、報酬・ショップの購入・装備は `DataService.markDirty`（8 秒ごとのまとめ保存）。`ProcessReceipt` は `DataService.saveNow`（すぐ保存して結果を待つ） |

---

## 2. ProcessReceipt の流れ（ブースト・パック共通）

### 2.1 全体の流れ

```
Roblox が ProcessReceipt(receipt) を呼ぶ
  ① receipt.PurchaseId が正しい文字列か（1〜128 文字）        → ダメなら NotProcessedYet（ログ）
  ② receipt.ProductId がどの商品か（ブースト／パック小・中・大） → 知らない ID なら NotProcessedYet（ログ）
  ③ プレイヤーがこのサーバーにいるか                          → いないなら NotProcessedYet
  ④ データの読み込みを待つ（§2.3。最大 ReceiptDataWaitMax 秒）  → 待っても使えないなら NotProcessedYet
  ⑤ 同じ人の購入処理が終わるまで待つ（receiptBusy）
  ⑥ PurchaseId がもう記録されているか                         → あれば PurchaseGranted（渡さない）
  ⑦ 渡す（ブースト延長 or ZENII 加算）＋ PurchaseId を記録（同じ表に同時に書く）
  ⑧ DataService.saveNow(player)
       成功 → PurchaseGranted → 属性を更新、RobuxGranted を送る（§8）
       失敗 → ⑦ を取り消す → NotProcessedYet
  （途中でエラー → pcall で受けて NotProcessedYet）
```

- ①②⑥ の判定は【既存】`MonetizationLogic.receiptAction` を広げて使う【変更提案】（§10.1）。②で「どの商品か」を返すようにする。
- ⑦ と取り消しは、ブーストは【既存】`applyBoostPurchase` / `undoBoostPurchase`、パックは【新規提案】`applyPackPurchase` / `undoPackPurchase`（§3.3）。

### 2.2 状況ごとの返す値

| # | 状況 | 返す値 | 理由・補足 |
|---|---|---|---|
| 1 | `PurchaseId` がおかしい（文字列でない・空・129 文字以上） | `NotProcessedYet` | 記録できない番号では二重付与を防げない。ログを出す |
| 2 | `ProductId` が知らない ID（仮 ID 0 も含む） | `NotProcessedYet` | 何を渡すかわからない。ログを出す（§12 #2） |
| 3 | プレイヤーがこのサーバーにいない | `NotProcessedYet` | 入ったサーバーで処理される |
| 4 | データ読み込み中（`Loading`）・ロック待ち（`WaitingLock`） | **待つ**（§2.3）→ 読み込めたら #7 へ。時間切れなら `NotProcessedYet` | 入った直後は、たまっていたレシートがすぐ届く。そこで断ると、次に入るまで渡せない |
| 5 | データ読み込み失敗（`Failed`）・途中で保存できなくなった（`Lost`）・退出済み（`Released`） | `NotProcessedYet` | このサーバーでは保存できない。入り直したときに渡す |
| 6 | Studio のメモリだけ（`MemoryOnly`） | `NotProcessedYet` | 保存できないので `PurchaseGranted` を返せない【既存の動き】。購入画面も出さない（`not_for_sale`） |
| 7 | `PurchaseId` が記録済み | `PurchaseGranted`（何も渡さない） | もう渡して保存してある |
| 8 | 渡して保存が成功 | `PurchaseGranted` | — |
| 9 | 渡したが保存に失敗 | 取り消して `NotProcessedYet` | §2.6 |
| 10 | 処理の途中でエラー | `NotProcessedYet` | pcall で受ける【既存】 |
| 11 | 2倍パス所持者のブースト購入 | 断らずに渡す（#8） | 【既存】の決まりのまま（倍率は最大2倍なので効果はないが、お金を受け取って何もしないよりよい） |

### 2.3 データの読み込みを待つ【変更提案】

今のコードは、読み込み中なら **すぐ** `NotProcessedYet` を返す（`receiptAction` の `"not_loaded"`）。入った直後に届いたレシートが、次に入り直すまで渡せなくなるので、少し待つ。

| 項目 | 決めごと |
|---|---|
| 待つ条件 | `SessionDataService.status(player)` が `nil` / `Loading` / `WaitingLock` のあいだ |
| 待ち方 | 1 秒ごとに状態を見る（`task.wait(1)`）。`DataStatus` 属性の変化を待ってもよい |
| 待つ上限 | `GameConfig.Monetization.ReceiptDataWaitMax = 360` 秒（仮）。ロック待ちの上限 `LockWaitMax = 330` 秒より少し長くする |
| 待つのをやめる | プレイヤーが退出した・状態が `Failed` / `Lost` / `Released` / `MemoryOnly` になった・上限を過ぎた → `NotProcessedYet` |
| 待ち終わったら | `Loaded` なら ⑤ へ進む |
| 待つ場所 | ⑤ の `receiptBusy` を取る **前**（同じ人のほかのレシートの処理を止めないため。どれも同じ条件で待つだけ） |

- `ProcessReceipt` の中で待つ（yield する）ことは Roblox で許されている。Heartbeat の中ではないので、ほかの処理は止まらない。

### 2.4 同じ人の処理を1つずつ・ショップ購入との関係【変更提案】

| 項目 | 決めごと |
|---|---|
| 同じ人のレシート | 【既存】`receiptBusy[userId]` で1つずつ |
| ZENII 商品の購入（`ShopPurchase`）との関係 | **レシートの処理中（⑦〜⑧のあいだ）は、その人の `ShopPurchase` を `busy` で断る**【変更提案】。`MonetizationService.isGranting(player): boolean` を足し、`ShopService.onPurchase` の `busy[player]` の確認と一緒に見る |
| 理由 | パックの ZENII を足した直後、保存の結果を待つあいだにその ZENII で買い物をされると、保存失敗の取り消しで残高がマイナスになる（または買い物が無料になる）ため |
| ラウンド報酬との関係 | 止めない。取り消しは「足した分だけ引く」ので、途中で報酬が足されても正しい（§3.3） |
| 装備（`ShopEquip`） | 止めない（ZENII を使わない） |

### 2.5 PurchaseId の記録

| 項目 | 決めごと |
|---|---|
| 置き場所 | 【既存】`profile.purchaseIds`（ブースト・パック共通の1つの表） |
| 上限 | `ProfileLogic.PurchaseIdsMax = 150` 件（監査・低で 50 から増やした。版は v4 のまま。件数が多いデータを読み込みで失敗にはしない。新しい方から 150 件だけ残す） |
| 上限を超えたら | 【既存】古い順に捨てる（表の先頭から）。捨てたものは取り消し用に覚えておき、保存失敗のときは先頭に戻す |
| 150 件で足りる理由 | Roblox が同じ購入をもう一度送ってくるのは「渡したのに `PurchaseGranted` が Roblox に届かなかった」とき（保存の直後にサーバーが落ちた等）だけで、その購入は記録の中で一番新しい側にある。150 回の購入より前の番号がもう一度届くことは考えにくい（1件 128 文字までなので最大でも約 19KB） |
| 文字数 | 【既存】1件 128 文字まで（`PurchaseIdMaxLength`）。超えるものは #1 で断る |
| 同じ番号 | 記録する前に必ず ⑥ で調べるので、表に同じ番号は2つ入らない |

### 2.6 保存に失敗したとき

| 項目 | 決めごと |
|---|---|
| 取り消す中身 | 足した ZENII（または延長した秒数）を戻す・記録した `PurchaseId` を消す・捨てた古い番号を先頭に戻す |
| 属性 | パックの `Zenii` 属性・ブーストの `BoostExpiresAt` 属性は、**パックの分については** 保存が成功してから新しい値にする（失敗したら `onReverted` で戻す）【変更提案】。ただし、保存を待つあいだにラウンド報酬や差額の精算が `Zenii` 属性を書くと、パックの分も一時的に増えて見えることがある。これは見た目だけで、保存データは1回分しか増えないので許す（監査 B6）（今のブーストは先に属性を変えて、失敗したら戻している。パックは「増えて見えたのに減った」を避けるため後にする。ブーストもそろえる） |
| 返す値 | `NotProcessedYet` |
| 実は保存できていた場合（`UpdateAsync` がエラーを返したが書き込みは済んでいた） | 次の保存で `saveCount` が合わず `Lost` になり、このサーバーでは保存が止まる【既存】。入り直すと保存データに `PurchaseId` があるので ⑥ で `PurchaseGranted`。**二重にもならず、なくなりもしない** |
| まとめ保存・オートセーブが先に保存した場合 | ⑦ のあと `saveNow` の前に、まとめ保存（`markDirty` の分）やオートセーブが走って保存し、`saveNow` が失敗したとき: メモリは取り消し、保存データには付与と番号が残る。次の保存で取り消し後の形が書かれ、Roblox がもう一度送ってきたときに渡し直す。サーバーが落ちて次の保存がなければ、保存データの番号で ⑥ になる。どちらでも1回だけ |

---

## 3. (A) ZENIIパック

### 3.1 中身（確定値の引用）

| キー（【既存】ShopCatalog） | 名前 | 渡す ZENII | 価格 | 商品 ID（【既存】GameConfig.Monetization） |
|---|---|---|---|---|
| `pack_s` | ZENIIパック（小） | 500 | 49 R$ | `PackSmallProductId` = 3730814999（4852d50） |
| `pack_m` | ZENIIパック（中） | 1,500 | 129 R$ | `PackMediumProductId` = 3730815124（4852d50） |
| `pack_l` | ZENIIパック（大） | 4,000 | 299 R$ | `PackLargeProductId` = 3730815174（4852d50） |

- 渡す量は【既存】`ShopCatalog.RobuxProducts[*].zenii` だけを使う（コードに数字を2回書かない）。

### 3.2 渡し方の決まり

| 項目 | 決めごと | 理由 |
|---|---|---|
| 渡す量 | 表の量そのまま | — |
| 2倍パス・30分ブースト | **かけない** | 倍率はラウンド報酬だけ（economy-and-shop.md §3.4） |
| プライベートサーバーの ×0.5 | **かけない**（どのサーバーで買っても同じ量） | ×0.5 は「無料のサーバーで稼ぎすぎない」ための決まり。お金で買った分には関係ない |
| 初勝利・`recentRewards`・`roundsPlayed` | **変えない** | 「あと約Nラウンド」の平均（ui-spec.md §2.4.2）はラウンド報酬だけで計算する |
| ZENII の所持上限 | **なし**（economy-and-shop.md §1.3「ZENIIに上限は設けない」）。超えたときの処理も作らない | 4,000 ずつ買っても、数値（Luau の number は 2^53 まで正確）の限界には現実的に届かない |
| 買えるフェーズ | 購入画面はショップを開けるフェーズだけ【既存】`robuxPromptCode`。**レシートはどのフェーズでも受け取って渡す**（入った直後のたまっていたレシートなど） | ZENII が増えてもラウンドの強さは変わらない |
| 結果 | `profile.zenii += 量`、`PurchaseId` を記録 → 保存 → 成功で `Zenii` 属性を更新、`ProfileUpdated(reason="robux")`、`RobuxGranted`（§8） | — |

### 3.3 純関数（MonetizationLogic に足す）【新規提案】

```lua
-- パックの付与と PurchaseId の記録を同時に行う。新しい残高と取り消し用の情報を返す
function MonetizationLogic.applyPackPurchase(profile, purchaseId: string, amount: number): (number, PurchaseUndo)
-- 取り消し: zenii を amount だけ引く（0 未満にはしない。0 未満になりそうならログ）、PurchaseId を消し、捨てた番号を戻す
function MonetizationLogic.undoPackPurchase(profile, undo: PurchaseUndo)
```

- `PurchaseUndo` は【既存】`{ purchaseId, added, dropped }` をそのまま使い、`added` に「足した ZENII」を入れる（ブーストは「延びた秒数」）。どちらの取り消しかは呼ぶ側が商品の種類で決める。
- `amount` は 1 以上の整数だけ受け付ける（0・負・小数はエラー。設定ミスで変な量を渡さないため）。

---

## 4. (B) ネオンスキンセット

### 4.1 ネオンスキンの一覧【新規提案】

economy-and-shop.md には「5種すべての物に Robux 限定のネオン系スキン」としか書かれていない（id・名前なし。ui-spec.md §9 #5 で未決）。次の5つを提案する。**ZENII で買える「ネオンボール」（`skin_ball_neon`、水色 Neon、1,200 ZENII）とは別の商品** なので、名前と色を分けるためにシリーズ名「ネオンナイト」を付ける。

| id【新規提案】 | 対象（ThrowConfig.Items） | 名前【新規提案】 | 見た目【新規提案】（economy-and-shop.md §1.2 の範囲） |
|---|---|---|---|
| `skin_ball_neonnight` | Ball | ネオンナイト・ボール | マゼンタの Neon の球 ＋ 黄色の Neon の細い円柱を赤道に1本（本体の直径以内） |
| `skin_bouncer_neonnight` | Bouncer | ネオンナイト・はねっこ | 黄緑の Neon の球 ＋ 白い Neon の小さい球を表面に3つ（本体の中に収める） |
| `skin_beach_neonnight` | BeachBall | ネオンナイト・ビーチ | オレンジの Neon の球 ＋ 水色の Neon の細い円柱を縦に2本（本体の直径以内） |
| `skin_barrel_neonnight` | Barrel | ネオンナイト・タル | 紫の Neon ＋ ピンクの Neon の上下の帯（飾り。本体の外にはみ出さない） |
| `skin_crate_neonnight` | Crate | ネオンナイト・ボックス | 青の Neon ＋ 黄色の Neon の枠（飾り。本体の外にはみ出さない） |

- すべて `Transparency = 0`、`Reflectance` は使わない、飾りは `CanCollide=false / CanTouch=false / CanQuery=false / Massless=true`（economy-and-shop.md §1.2）。`Size` / `Shape` / `CustomPhysicalProperties` / 速度 / ノックバックは変えない。
- 色は「アリーナの床・空にまぎれない」ことを実機で確かめる（§11 の最後、§12 #6）。色の候補はオーナーが差し替えてよい（id は変えない）。
- 単品では売らない（セットだけ）。§4.7。

### 4.2 所持の判定

2倍パスと同じしくみ【既存】を、Game Pass のキーごとに使えるように広げる【変更提案】（`passCache[player]` を `passCache[player][key]` にする。キーは `"double_pass"` / `"neon_set"`、あとで単品限定スキンの id も入る）。

| いつ | 何をする | 結果 |
|---|---|---|
| 入室時 | `UserOwnsGamePassAsync(userId, NeonSetPassId)` を pcall（2倍パスとは別に呼ぶ） | true → `Owned`、false → `NotOwned`、失敗 → `Unknown` のまま |
| 確認に失敗したとき | 5 秒あけて最大 3 回やり直す【既存と同じ値】 | — |
| `Unknown` のまま必要になったとき（ショップの装備・購入画面・投げる見た目） | 裏で確認し直す（待たない）【既存の `refreshInBackground` と同じ】 | — |
| 購入したとき | `MarketplaceService.PromptGamePassPurchaseFinished(player, passId, wasPurchased)` で `wasPurchased == true` かつ `passId == NeonSetPassId`（本物の ID）なら `Owned` | — |
| 遅れて来た答え | 一度 `Owned` になったら、あとから来た false で消さない【既存 `mergePassCheck`】 | — |
| 状態が変わったら | 属性 `NeonSetState` を更新、`ProfileUpdated(reason="robux")`（`passes.neon_set`）を送る。購入で `Owned` になったときは `RobuxGranted` も送る（§8） | — |
| 退出時 | キャッシュを消す【既存】 | — |

| 状態 | ショップのカード（ネオンスキンセット） | スキンタブのネオンスキン5枚 | 装備 | 投げたときの見た目 |
|---|---|---|---|---|
| `Owned` | 「購入済み」＋ `icon_check` | 「所持」／「装備中」 | できる | ネオンスキン |
| `NotOwned`（本物の ID） | 「R$ 199 で買う」 | 「限定」（押すとセットの詳細へ） | できない（`not_owned`） | 元の見た目 |
| `Unknown` | 「確認中…」（ボタンなし） | 「確認中…」 | できない（`checking`。§4.5） | 元の見た目（保存した装備は消さない） |
| 仮 ID（0） | 「準備中」 | 「準備中」 | できない（`not_owned`） | 元の見た目 |

### 4.3 保存データに所持を記録しない

**決定: ネオンスキンセットを持っていることは、保存データに書かない。毎回 Roblox に聞く。**

| 理由 | 説明 |
|---|---|
| 正しい答えは Roblox だけが持っている | Game Pass の持ち主は Roblox が管理する。保存データに写すと「2つの答え」ができ、食い違ったときにどちらを信じるか決める必要が出る |
| 二重課金・二重付与の心配がない | Game Pass は1人1回しか買えず、「渡す回数」がない。記録しなくても失うものがない |
| 保存データの形を変えずにすむ | 所持を書くなら項目を足し、`validateProfile` / `mergeDefaults` / `copyProfile` も直す必要がある。項目は少ないほどよい |
| 2倍パスと同じ作りにそろう | 【既存】2倍パスも保存していない。同じコードで扱える |

| 記録しないことの弱点 | 対策 |
|---|---|
| Roblox の確認が失敗すると、持っている人も一時的に使えない | `Unknown` を「持っていない」と区別して「確認中…」と出す。裏で確認し直す。**保存してある装備（`equippedSkins`）は消さない** ので、確認できたら自動でネオンの見た目に戻る |

- 装備（`equippedSkins.Ball = "skin_ball_neonnight"` など）は【既存】v4 のとおり保存する。これは「何を付けているか」で、「持っているか」ではない。

### 4.4 カタログと判定の変更【変更提案】

ネオンスキンは `ShopCatalog.Entries` に `category = "Skin"` で入れ、**どの Game Pass で持てるか** を新しい項目 `pass` で表す。

```lua
export type ShopEntry = {
	-- （今の項目はそのまま）
	pass: string?, -- 【新規提案】この Game Pass のキー（"neon_set"）を持っていれば所持。ZENII では買えない
}
-- 例
{ id = "skin_ball_neonnight", category = "Skin", targetItemId = "Ball", displayName = "ネオンナイト・ボール",
  rarity = "Limited"【新規提案】, priceCoins = 0, pass = "neon_set", sortOrder = 99 }
```

**注意: 今のコードは `priceCoins <= 0` を「無料の標準品＝最初から所持」と読む。** そのままネオンスキンを入れると、**全員が無料で持っていることになる**。必ず次をまとめて直す。

| 場所 | 今 | 直したあと |
|---|---|---|
| `ShopLogic.isOwned(profile, entry)` | `priceCoins <= 0` なら所持 | `pass` があれば `passes[entry.pass] == true` のときだけ所持。引数に `passes: { [string]: boolean }?` を足す（nil なら持っていない扱い） |
| `ShopLogic.ownedIds` | 同上 | `passes` を受け取って同じ判定 |
| `ShopLogic.canPurchase`（ZENII 購入） | `priceCoins <= 0` は `not_found` | `pass` がある物も `not_found`（ZENII では買えない） |
| `ShopLogic.canEquip` | `isOwned` | `passes` を受け取り、§4.5 の表で判定 |
| `ShopLogic.equippedState` | 所持していない装備は返さない | `passes` を受け取る。**保存データの値は消さない**（返す表から外すだけ。今もそう） |
| `ShopLogic.nextTarget`（もうすぐ買える） | `priceCoins > 0` の物 | `pass` がある物は外す（今も `priceCoins > 0` で外れるが、明示する） |
| `ShopLogic.itemCardState` | `priceCoins <= 0` なら所持 | `pass` がある物は §4.2 の表の状態（新しい状態 `"Limited"` / `"Checking"` / `"Preparing"` を足す） |
| `ShopCatalog.list` | 値段の安い順 | `pass` がある物は同じ物の中で **最後**（economy-and-shop.md §4.1） |
| `ShopCatalog.RarityLabel` | — | `Limited = "限定"` を足す |
| `ShopService.passesOf` | `double_pass` だけ | `neon_set` も入れる（`Owned` のときだけ true） |
| `ShopCatalog.RobuxProducts` の `neon_set` | `granted = false` | 付与処理（§4.2）を入れたら `granted = true` |
| `ShopService.onPromptRobux` の `ownsPass` | いつも nil | ネオンセットの状態を渡す（`Owned` → true、`NotOwned` → false、`Unknown` → nil）。【既存】`robuxPromptCode` が `already_owned` / `checking` を返す |

### 4.5 装備のときのサーバーの確認

`ShopEquip(itemId, equip)` の【既存】確認（ui-spec.md §5.3）の #7「持っている」を、ネオンスキンでは次のようにする。

| 順 | 確認 | 失敗のとき返す code |
|---|---|---|
| 1〜6 | 【既存】レート制限・引数・フェーズ・データ・カタログ・カテゴリ | 【既存】 |
| 7a | `equip == false`（はずす） | 確認しない（持っていなくてもはずせる） |
| 7b | ネオンセットが `Owned` | — （装備する） |
| 7c | ネオンセットが `Unknown` | `checking`【新規提案。今は `ShopPromptRobux` だけが使う code】。裏で確認し直す |
| 7d | ネオンセットが `NotOwned`（仮 ID も） | `not_owned` |
| 8 | 【既存】装備を書き換え → 保存 → `ProfileUpdated(reason="equip")` | — |

- 所持の状態はサーバーのキャッシュだけを見る（`OnServerInvoke` の中で `UserOwnsGamePassAsync` を待たない。ui-spec.md §5.1）。

### 4.6 投げたときの見た目

- スキンを付ける処理（game-spec.md §10.3 の `CosmeticService`）は **まだコードにない**。ネオンスキンは、それができてから実際に見える。
- 付けるとき、サーバーは「装備している」かつ「その時点で `Owned`」を確かめる。`Unknown` / `NotOwned` なら元の見た目で投げる（装備の保存値は消さない）。
- 変えてよいのは `Color` / `Material` と飾りパーツだけ。**当たり判定・大きさ・重さ・速さ・ノックバックには触れない**。これを Lune で確かめる（§11 「見た目の定義」）。

### 4.7 単品限定スキンとの関係

| 項目 | 決めごと |
|---|---|
| 別の商品 | 単品限定スキン（75 R$、スキンごとに1つの Game Pass）はネオンセットに **入らない**。ネオンセットのスキンも単品では **売らない** |
| 同じスキンを2回買わせない | ネオンセットの5つの id は単品の id に使わない（id の決まり: 単品は `skin_<物>_<名前>`、`neonnight` は使わない）。Lune で「ネオンセットの id と単品の id が重ならない」を確かめる |
| 物ごとの装備 | 【既存】物ごとに1つだけ。ネオンを付けると、同じ物の ZENII スキン・単品限定スキンははずれる（入れ替え） |
| 値引き・まとめ買い | しない（MVP） |
| 単品限定スキンの所持判定 | ネオンセットと同じしくみ（§4.2 のキーに skinId を足すだけ）。中身は未決のまま（ui-spec.md §9 #5） |
| ZENII の「ネオンボール」 | ネオンセットを買ってももらえない（別の商品）。カードの名前で区別できるようにする（§4.1） |

### 4.8 購入画面

- 【既存】`ShopPromptRobux("neon_set")` → `robuxPromptCode` → `PromptGamePassPurchase`。
- `Unknown` のあいだは `checking` で購入画面を出さない（二重購入を防ぐ。2倍パスと同じ）。`Owned` なら `already_owned`。

---

## 5. (C) 2倍パスの差額

### 5.1 いつ起きるか

- 報酬を計算するとき（【既存】`RewardService.grant`）に 2倍パスが `Unknown` だと、待たずに「持っていない」として計算する（Heartbeat の中なので待てない。監査 2-2）。
- あとで `Owned` と確認できたら、本来もらえた量との差（差額）を足す。`NotOwned` と確認できたら、差額は捨てる。

### 5.2 差額の計算

ラウンドごとに、報酬を渡すときに計算する。【既存 6afd624】`RewardLogic.doublePassShortfall(breakdown): number`。

```
本来の倍率 = min(max(渡したときの倍率, 2倍パスの倍率 2), 上限 2)   ← ブースト中でも 2
本来の量   = floor(base × privateFactor × 本来の倍率)
差額       = max(0, 本来の量 − 渡した量 breakdown.total)
```

| 例 | base | プライベート | ブースト | 渡した量 | 本来の量 | 差額 |
|---|---|---|---|---|---|---|
| 通常 | 40 | なし | なし | 40 | 80 | 40 |
| ブースト中 | 40 | なし | あり（×1.5） | 60 | 80 | 20 |
| プライベートサーバー | 40 | ×0.5 | なし | 20 | 40 | 20 |
| 初勝利込み | 70（初勝利30を含む） | なし | なし | 70 | 140 | 70 |
| 0 ZENII（放置など） | 0 | — | — | 0 | 0 | 0（記録しない） |

- 倍率と同じく初勝利ボーナスにもかかる（economy-and-shop.md §3.4 の決定）。点数・順位には関係しない。
- 差額を計算するのは `passUnknown == true` のラウンドだけ。

### 5.3 記録する値

| 項目【既存 6afd624】 | 型 | 中身 |
|---|---|---|
| `profile.pendingPassBonus` | 整数（0 以上） | まだ渡していない差額の合計。0 = なし |

- ラウンドごとの一覧ではなく **合計だけ** を持つ（保存データを小さく、移行を簡単にするため）。記録した時刻も持たない（§5.4 の「期限なし」のため）。
- **保存データの版（`ProfileLogic.Version = 4`）は上げない**【既存の決定】。無い古いデータは 0 で補う。版を上げると、公開時の入れ替え中に古いサーバーがこのデータを `too_new` で読めなくなり、遊べなくなるため。古いサーバーは知らない項目を捨てるので、差額が消えるだけですむ（二重には渡らない）。
- 記録は報酬の加算と **同じ表に同時に** 書き、報酬と同じ保存（`DataService.markDirty` のまとめ保存）で保存する【既存】。

### 5.4 上限と期限

| 項目 | 値 | 理由 |
|---|---|---|
| 合計の上限 `GameConfig.Reward.PendingPassBonusMax`【既存】 | **1,500 ZENII**（仮） | 1ラウンドの差額は多くて 75 前後（参加10＋順位15＋スコア20＋初勝利30）。その 20 ラウンドぶん。平均（25）なら約60ラウンド。これより長く確認できないのは異常なので、それ以上はためない |
| 上限を超えた分 | 捨てる（ためない）【既存 `ProfileLogic.addPendingPassBonus`】。読み込み時に上限より多ければ上限に丸める【既存 `mergeDefaults`】 | — |
| 期限 | **なし**（決定。今のコードのまま） | 記録する項目を増やさずにすむ。差額が残るのは「確認がずっと失敗している」ときだけで、上限で量も限られる。次に入って確認できたときに精算される |
| 期限がないことの弱点 | 確認が失敗しているあいだに Roblox のサイトで 2倍パスを買い、入り直すと、買う前のラウンドの差額も受け取れてしまう（最大で上限の 1,500 ZENII） | 確認の失敗はプレイヤーが起こせるものではないので、MVP では受け入れる。気になるなら §12 #4 |
| 一度も読み込めずに退出したとき【決定 2026-11-12、受け入れ済み】 | 買ったときは差額を捨てる（7a2d3ab・1da0dff・ce8ddbe）。ただし、データが一度も読み込めないまま退出した人は保存できないので、前のセッションの差額が次のセッションで払われることがある（最大で上限の 1,500 ZENII）。**裏の保存（すぐ保存）が失敗した直後にサーバーが落ちた場合も、同じ扱い**（監査 ce8ddbe） | とてもまれで、上限もあるので、コードは直さずに受け入れる（プロデューサー決定。監査 1da0dff の案） |

### 5.5 いつ渡すか・捨てるか

今のコード【既存 6afd624】は、`MonetizationService.publish` のたびに精算する。`publish` は「入室時」「`DataStatus` が変わったとき（読み込めたとき）」「所持の確認ができたとき」「購入したとき」に呼ばれる。

| きっかけ | 2倍パスの状態 | データ | すること |
|---|---|---|---|
| 報酬を渡したとき、`passUnknown == true` | `Unknown` | 使える | 差額を貯める（`recordUnknownPassReward`）。その場で状態が決まっていれば精算【既存】 |
| `UserOwnsGamePassAsync` が true を返した（入室時・やり直し・裏の確認） | `Owned` になった | 使える（`Loaded` / `MemoryOnly`） | 差額を `zenii` に足して 0 に戻す → 保存 → `RobuxGranted(kind="pass_diff")`【新規提案】（§7 の文言） |
| 同上 | `Owned` | まだ読み込み中・ロック待ち | 何もしない（下の「データが読み込めたとき」で渡す）【既存】 |
| データが読み込めたとき（`DataStatus` が `Loaded` に変わった） | すでに `Owned` | `Loaded` | 渡す（同上） |
| データが読み込めたとき | `NotOwned` | `Loaded` | 差額を捨てる（0 に） |
| `UserOwnsGamePassAsync` が false を返した | `NotOwned` になった | 使える | 差額を捨てる（0 に） |
| `PromptGamePassPurchaseFinished`（このセッションで2倍パスを買った） | それまで `Owned` でなかった → `Owned` | 使える | **先に差額を捨ててから** `Owned` にする【既存】。買う前のラウンドは持っていなかったため |
| 確認が `Unknown` のまま | `Unknown` | — | 何もしない（貯めたまま。次の確認・次の入室で決まる） |
| 読み込めていない（`Failed` / `Lost` など） | どれでも | 使えない | 何もしない（報酬自体が出ないので、差額も貯まらない） |

- 渡すのはラウンドの途中でもよい（ZENII が増えても強さは変わらない）。トーストはクライアントがラウンド外まで待って出す（§7）。
- 精算したら保存する【既存】（`markDirty`）。

### 5.6 二重に渡さないしくみ

| しくみ | 説明 |
|---|---|
| 1つの表で「足す」と「0 に戻す」を同時に行う | 【既存】`MonetizationLogic.settlePendingPassBonus(profile, state)` が `zenii += pendingPassBonus; pendingPassBonus = 0` を一度に行う。保存はプロフィール全体を1回の `UpdateAsync` で書く【既存】ので、「足したのに 0 に戻っていない」状態は保存されない |
| もう一度呼んでも同じ | 2回目は `pendingPassBonus == 0` なので何もしない（`tests/pass_bonus_spec.luau` で確認済み） |
| パックの付与と混ざらない | どちらも同じプロフィールの表をその場で書き換えるだけで、途中で待たない（yield しない）。Luau は1つずつ動くので、書き換えの途中に割り込まれない。パックの「保存失敗の取り消し」は足した量だけ引くので、間に差額が足されても正しい |
| 保存に失敗したら | 取り消さない（Developer Product と違い、Roblox に返す値がない）。書けなければ次のまとめ保存でもう一度書く。ロックを失えば `Lost` になり、このサーバーでは以後保存しない【既存】。入り直したとき、保存データは「精算前」か「精算後」のどちらかなので、どちらでも1回だけになる |
| ほかのサーバーと | セッションロック【既存】で、同じ人のデータを2つのサーバーが同時に書かない |

### 5.7 ほかの決まりとの関係

- ui-spec.md §9 #3「データが使えない間の報酬は、もらえない（保留の仕組みは作らない）」は **そのまま**。(C) は「データは使えるが、2倍パスだけ確かめられない」ときの話で、別の場面。データが使えない人には、そもそも報酬も差額も記録しない。
- 30分ブーストは「持っているか」を自分の保存データで決める（`boostExpiresAt`）ので、確かめられないことがなく、差額は起きない。

---

## 6. 仮 ID（0）のあいだ

| 商品 | 仮 ID のあいだの動き |
|---|---|
| ZENIIパック | カードは「準備中」（【既存】`isRobuxForSale` が false）。`ShopPromptRobux` は `not_for_sale`。レシートが来ても（来ないはずだが）②で `NotProcessedYet` |
| ネオンスキンセット | カードは「準備中」。所持は `NotOwned`（【既存】`passState` が仮 ID なら `NotOwned`）。ネオンスキン5枚もスキンタブで「準備中」。装備は `not_owned` |
| 2倍パスの差額 | 2倍パスが仮 ID なら所持は `NotOwned` で `passUnknown` にならない。差額は起きない |
| `granted` | 付与処理を入れたら `granted = true` にする。**ID が 0 のあいだは `granted = true` でも売らない**（`isRobuxForSale` は両方を見る【既存】） |

- 本物の ID を入れるのは公開時（economy-and-shop.md §3.4）。入れる前に、同じ ID が2つの商品に入っていないことをテストで確かめる（§11）。

---

## 7. UI の文言

トーストは【既存】ui-spec.md §2.9 と同じ出し方（画面上部中央、2.5 秒、同時に1つ）。**Countdown / Playing 中に届いたものは、ラウンドが終わる（Results になる）まで出すのを待つ**【新規提案】（プレイの邪魔をしないため。入った直後のたまったレシートなど）。

| 場面 | 文言 | 色・アイコン |
|---|---|---|
| パックを受け取った | 「{パック名} を受け取りました！ +{量} ZENII」 | 紫の帯＋ `icon_coin` |
| ブーストを受け取った | 「30分ZENIIブーストを受け取りました！（残り {M:SS}）」 | 紫の帯＋ `icon_timer` |
| ネオンスキンセットを買った | 「ネオンスキンセットを購入しました！スキンタブで装備できます」 | 紫の帯＋ `icon_check` |
| 2倍パスの差額を受け取った | 「2倍パスを確認できました。前のラウンドの差額 +{量} ZENII を受け取りました」 | 紫の帯＋ `icon_coin` |
| Robux の反映が 10 秒（仮）来ない（パック・ブースト） | 「購入の反映に時間がかかっています。反映されないときは、入り直すと受け取れます」 | 白の帯 |
| Robux の反映が 10 秒（仮）来ない（ネオンセット） | 「購入の確認に時間がかかっています。しばらく待つか、入り直してください」 | 白の帯 |
| ネオンスキンを装備しようとして `checking` | 「購入済みか確認中です。少し待ってからもう一度ためしてください」 | 白の帯＋スピナー |
| ネオンスキンを装備しようとして `not_owned` | 【既存】「まだ持っていません」 | 白の帯 |
| `ShopPurchase` をパック付与中に押した（`busy`） | 【既存】「前の処理が終わるまで待ってください」 | 白の帯 |

結果画面（ui-spec.md §3.4）の【変更提案】:

| 場面 | 今の文言【既存】 | 新しい文言 |
|---|---|---|
| `passUnknown == true` で差額を貯めた（`passBonusPending > 0`） | 「（2倍パスを確認できなかったため今回は倍率なし）」 | 「（2倍パスを確認中のため、今回は倍率なしで計算しました。持っていると確認できたら、差額 +{passBonusPending} をあとで足します）」 |
| `passUnknown == true` で差額が 0、または上限で貯められなかった | 同上 | 「（2倍パスを確認できなかったため今回は倍率なし）」（今のまま） |
| 報酬を渡した直後に確認でき、その場で精算された（`passBonusSettled > 0`） | （なし） | 「（2倍パスを確認できました。差額 +{passBonusSettled} を足しました）」。このとき `balance` は精算後の値【既存】 |

カードの文言:

| カード | 状態 | 文言 |
|---|---|---|
| ネオンスキンセット | 準備中 | 「準備中」 |
| ネオンスキンセット | 確認中 | 「確認中…」 |
| ネオンスキンセット | 未所持 | 「R$ 199 で買う」。説明「5種すべての物に Robux 限定のネオン系スキン（見た目のみ）」【既存の説明文】 |
| ネオンスキンセット | 所持 | 「購入済み」 |
| ネオンスキン（スキンタブ） | 全部 | 説明に【既存】「見た目だけ変わります。性能は同じです」を必ず出す |
| ネオンスキン（未所持） | — | 「ネオンスキンセットに入っています」＋「セットを見る」ボタン（Robux商品タブのセットのカードへ） |
| ZENIIパック | 全部 | 【既存】説明「ZENII は見た目アイテムにだけ使えます」 |

- 文言に「強くなる」「有利」など、強さにつながる言葉を使わない（ui-spec.md の決まり）。

---

## 8. Remote・属性・設定の追加【新規提案】

### 8.1 Remote

| 名前 | 種類 | 向き | 中身 | 送るとき |
|---|---|---|---|---|
| `RobuxGranted`【新規提案】 | RemoteEvent | S→C | `{ kind: "pack" \| "boost" \| "pass" \| "pass_diff", key: string, zenii: number?, balance: number?, boostExpiresAt: number? }` | ブースト・パックは **保存が成功して `PurchaseGranted` を返す直前**。Game Pass は `PromptGamePassPurchaseFinished` で `Owned` にしたとき。差額は精算したとき |
| `ProfileUpdated`【既存】 | RemoteEvent | S→C | `passes.neon_set` を足す【変更提案】 | 【既存】と同じ。ネオンセットの状態が変わったときも `reason = "robux"` |
| `RoundResults`【既存】 | RemoteEvent | S→C | `reward.passBonusPending: number?`【変更提案】（このラウンドで貯めた差額。上限で切れたあとの実際に増えた量）、`reward.passBonusSettled: number?`【変更提案】（その場で精算された量）。0 / nil なら出さない | 【既存】 |
| `ShopEquip`【既存】 | RemoteFunction | C→S | 返す code に `checking` を足す【変更提案】 | — |

- `RobuxGranted` を足す理由: 今の UI は「`Zenii` 属性が変わった」ことで購入の反映を知る（ui-spec.md §2.7）が、ラウンド報酬や差額でも `Zenii` は変わるので、どの購入が届いたか区別できない。トーストの文言を正しく出すために、サーバーから「何を渡したか」をはっきり送る。
- クライアントからサーバーへの新しい Remote は **作らない**（レート制限の追加もいらない）。

### 8.2 Player 属性

| 属性 | 中身 | 書くところ |
|---|---|---|
| `NeonSetState`【新規提案】 | `"Owned"` / `"NotOwned"` / `"Unknown"`（2倍パスの `DoublePassState`【既存】と同じ形） | MonetizationService |
| `PendingPassBonus`【新規提案】 | まだ渡していない 2倍パスの差額（`profile.pendingPassBonus`。0 = なし。表示用。ショップの 2倍パスのカードに「確認できたら +N」を出すときに使う） | SessionDataService |
| `Zenii`【既存】 | パックは保存成功のあとで更新【変更提案 §2.6】 | SessionDataService |
| `BoostExpiresAt`【既存】 | 保存成功のあとで更新【変更提案 §2.6】 | SessionDataService |

### 8.3 GameConfig.Monetization に足す値（すべて（仮））

```lua
ReceiptDataWaitMax = 360, -- ProcessReceipt でデータの読み込みを待つ上限（秒）。§2.3
```

- ID（`PackSmallProductId` ほか、`NeonSetPassId`）は【既存】の項目をそのまま使う。
- 2倍パスの差額の上限は【既存】`GameConfig.Reward.PendingPassBonusMax = 1500`。期限の値は作らない（§5.4）。

---

## 9. 保存データ（v4 のまま）

この文書の範囲では、**保存データの版は上げない**。

| 対象 | 使う項目 | 版 |
|---|---|---|
| (A) ZENIIパック | 【既存】`zenii`、`purchaseIds` | v4 のまま |
| (B) ネオンスキンセット | 所持は保存しない（§4.3）。装備は【既存】`equippedSkins` | v4 のまま |
| (C) 2倍パスの差額 | 【既存 6afd624】`pendingPassBonus`（版を上げずに足した。理由は §5.3） | v4 のまま |

- 今後、版を上げずに項目を足すときは、`pendingPassBonus` と同じ条件を守る: 既定値で困らない／古いサーバーに捨てられても「なくなるだけで二重にならない」／`validateProfile`・`mergeDefaults`・`copyProfile` を全部直す。

---

## 10. 実装の分け方（Lune でテストできる形）

### 10.1 純関数にするもの（src/shared。Roblox API を使わない）

| 関数【新規提案 / 変更提案】 | 置き場所 | 中身 |
|---|---|---|
| `MonetizationLogic.receiptAction(productId, purchaseId, profile, canSave, products?)` 【変更提案】 | MonetizationLogic | 今のブーストだけの判定を、`products`（`{ [productId]: { kind: "boost" \| "pack", key, zenii? } }`。nil なら GameConfig と ShopCatalog から作る）で引くようにする。返り値に「どの商品か」を足す |
| `MonetizationLogic.productTable(config?)` 【新規提案】 | MonetizationLogic | `GameConfig.Monetization` と `ShopCatalog.RobuxProducts` から上の表を作る。仮 ID（0）は入れない。同じ ID が2つあったらエラー |
| `MonetizationLogic.applyPackPurchase` / `undoPackPurchase` 【新規提案】 | MonetizationLogic | §3.3 |
| `MonetizationLogic.receiptWaitDecision(status, waited, maxWait)` 【新規提案】 | MonetizationLogic | `"wait"` / `"go"` / `"give_up"`（§2.3 の表をそのまま関数に） |
| `MonetizationLogic.settlePendingPassBonus(profile, state)` 【既存 6afd624】 | MonetizationLogic | `Owned` なら渡して 0 に（渡した量を返す）、`NotOwned` なら捨てる、`Unknown` は何もしない |
| `ProfileLogic.addPendingPassBonus(profile, amount)` 【既存 6afd624】 | ProfileLogic | 上限で切って貯める。新しい合計を返す（結果画面の `passBonusPending` には「呼ぶ前と後の差」を使う） |
| `RewardLogic.doublePassShortfall(breakdown)` 【既存 6afd624】 | RewardLogic | §5.2 |
| `ShopLogic.isOwned(profile, entry, passes?)` ほか 【変更提案】 | ShopLogic | §4.4 の表 |
| `ShopLogic.passCardState(key, passState, dataStatus, productId?)` 【変更提案】 | ShopLogic | 今の `doublePassCardState` を Game Pass ならどれでも使えるようにする |

- ID は今の決まり【既存】どおり **引数で差し替えられる** ようにする（`boostProductId?` と同じ形）。テストでは `111` などの「本物らしい」ID を渡し、GameConfig の 0 のままでも試せるようにする。

### 10.2 ProcessReceipt の流れを、関数を注入して試せる形にする【新規提案】

`ProcessReceipt` の ①〜⑧ を、Roblox API を直接さわらない関数 `ReceiptFlow.process(receipt, deps)`（`src/shared/ReceiptFlow.luau`【新規提案】）に移し、MonetizationService は `deps` に本物を入れて呼ぶだけにする。

```lua
export type Deps = {
	findPlayer: (userId: number) -> any?, -- Players:GetPlayerByUserId
	isPresent: (player: any) -> boolean, -- player.Parent == Players
	status: (player: any) -> string?, -- SessionDataService.status
	profile: (player: any) -> ProfileLogic.Profile?, -- SessionDataService.get
	canSave: (player: any) -> boolean, -- DataService.canSave
	save: (player: any) -> boolean, -- DataService.saveNow（yield してよい）
	wait: (seconds: number) -> (), -- task.wait（テストでは時計を進めるだけ）
	clock: () -> number, -- os.clock
	now: () -> number, -- os.time
	lock: (userId: number) -> (), -- receiptBusy を取る（テストでは表で）
	unlock: (userId: number) -> (),
	products: { [number]: Product }, -- MonetizationLogic.productTable()
	onGranted: (player: any, info: { [string]: any }) -> (), -- 属性・ProfileUpdated・RobuxGranted
}
-- 返り値は文字列 "Granted" / "NotYet"（Lune には Enum が無いので、MonetizationService が Enum に直す）
function ReceiptFlow.process(receipt: { [string]: any }, deps: Deps): ("Granted" | "NotYet", string?)
```

- 2倍パス・ネオンセットの確認も同じ考え方で、`ownsAsync: (userId, passId) -> (boolean, boolean)`（成功したか、持っているか）を注入できる形（【新規提案】`PassChecker`）にすると、失敗・やり直し・遅れて来た false を Lune で試せる。

---

## 11. Lune テストのチェックリスト

すべて仮 ID のままで試せる（ID は引数で `111` / `222` などを渡す）。`tests/data_spec.luau` / `tests/shop_spec.luau` に足すか、`tests/purchase_spec.luau`【新規提案】を作る。

### ProcessReceipt（`ReceiptFlow.process` に偽の deps を入れる）

- [ ] 正しいレシート・`Loaded` → パックの量だけ `zenii` が増え、`PurchaseId` が記録され、`save` が1回呼ばれ、`"Granted"`
- [ ] 同じレシートを2回 → 2回目は `zenii` が増えず、`save` も呼ばれず `"Granted"`
- [ ] `save` が false → `zenii`・`purchaseIds` が元どおり、`"NotYet"`、`onGranted` は呼ばれない
- [ ] `save` が false のあと同じレシートをもう一度（`save` が true）→ 1回だけ増えて `"Granted"`
- [ ] `PurchaseId` が nil / 数値 / 空文字 / 129 文字 → `"NotYet"`、何も変わらない
- [ ] 知らない `ProductId`・`0` → `"NotYet"`
- [ ] プレイヤーがいない → `"NotYet"`
- [ ] `Loading` から 5 秒後に `Loaded` → 待ってから `"Granted"`
- [ ] `WaitingLock` のまま `ReceiptDataWaitMax` 秒 → `"NotYet"`
- [ ] 待っているあいだに退出 → `"NotYet"`
- [ ] `Failed` / `Lost` / `Released` / `MemoryOnly` → 待たずに `"NotYet"`
- [ ] `profile` の取得でエラー（deps が error を投げる）→ `"NotYet"`
- [ ] 同じ人のレシート2つ（`lock` が順番になる）→ どちらも1回ずつ増える
- [ ] `purchaseIds` が 50 件のときにパック → 一番古い番号が捨てられ 50 件のまま。`save` 失敗なら捨てた番号が先頭に戻る
- [ ] ブーストのレシートも同じ流れで今までどおり動く（延長・二重なし・取り消し）
- [ ] 2倍パス所持者のブーストも `"Granted"`（【既存】の決まり）

### パックの量・倍率

- [ ] 小 500 / 中 1,500 / 大 4,000 が `ShopCatalog` の値と同じ（economy-and-shop.md §3.4 の確定値）
- [ ] パックには 2倍パス・ブースト・プライベート係数がかからない
- [ ] パックで `recentRewards` / `roundsPlayed` / `lastFirstWinDay` が変わらない
- [ ] `applyPackPurchase` に 0・負・小数を渡すとエラー
- [ ] `undoPackPurchase` で `zenii` が 0 未満にならない
- [ ] `productTable` で、2つの商品に同じ本物の ID を入れるとエラー。仮 ID（0）は表に入らない

### ネオンスキンセット

- [ ] ネオンスキン5つが `ShopCatalog` にあり、`targetItemId` が `ThrowConfig.Items` の5つのキー（Ball / Bouncer / BeachBall / Barrel / Crate）を1つずつ持つ
- [ ] 5つの id がほかの商品（ZENII 商品・単品限定スキン）と重ならない。`skin_ball_neon`（ZENII）と別
- [ ] **`passes` を渡さない・`neon_set = false` のとき、ネオンスキンは所持にならない**（`isOwned` / `ownedIds` / `equippedState` / `itemCardState`）
- [ ] `neon_set = true` で5つとも所持・装備できる
- [ ] `canPurchase`（ZENII）でネオンスキンは `not_found`
- [ ] `canEquip`: `Owned` → ok、`Unknown` → `checking`、`NotOwned` → `not_owned`、`equip = false` は状態に関係なく ok
- [ ] `Unknown` のとき `equippedState` はネオンを返さないが、プロフィールの `equippedSkins` の値は消えていない
- [ ] `nextTarget`（もうすぐ買える）にネオンスキンが出ない
- [ ] `ShopCatalog.list("Skin", "Ball")` でネオンが最後
- [ ] `robuxPromptCode("neon_set")`: 仮 ID → `not_for_sale`、`ownsPass = true` → `already_owned`、nil → `checking`、false → `ok`
- [ ] `passCardState("neon_set", ...)` が §4.2 の表どおり
- [ ] 所持の確認（`PassChecker` に偽の `ownsAsync`）: 失敗 → `Unknown`、3回失敗でも `Unknown`、`Owned` のあと遅れて来た false で `NotOwned` にならない
- [ ] 見た目の定義（`CosmeticDefs`、economy-and-shop.md §6）: ネオンスキンの本体・飾りとも透明度 0、`Reflectance` なし、飾りは本体の大きさ以内、`Size` / `Shape` / 物理の値を持たない

### 2倍パスの差額

すでに `tests/pass_bonus_spec.luau`（6afd624）にあるもの（✅）と、足すもの（[ ]）:

- ✅ `doublePassShortfall`: 等倍・ブースト・プライベートの組み合わせで「渡した量＋差額＝2倍パスでの量」
- ✅ `addPendingPassBonus`: 上限 `PendingPassBonusMax` で切れる
- ✅ `settlePendingPassBonus`: `Owned` → 足して 0、もう一度呼んでも二重にならない／`NotOwned` → 捨てる／`Unknown` → 何もしない／差額 0 なら「書き換えなし」
- ✅ 保存の失敗をはさんでも1回だけ精算される
- ✅ `pendingPassBonus` の検証・読み込み（版は上げない。無いデータは 0、上限より多ければ丸める）
- [ ] §5.2 の表の5つの例（通常・ブースト中・プライベート・初勝利込み・0）がそのまま合う
- [ ] `addPendingPassBonus` に 0・負・NaN・小数を渡しても壊れない（0 以下は何もしない、小数は切り捨て）
- [ ] 差額を貯めても・精算しても、`recentRewards` / `roundsPlayed` / `lastFirstWinDay` が変わらない
- [ ] `RewardLogic.compute` の点数・順位にかかわる値は、`hasDoublePass` があってもなくても同じ（倍率は ZENII だけ）
- [ ] 結果画面用の `passBonusPending`（上限で切れたあとの実際の増加）と `passBonusSettled` の計算（純関数にして試す）
- [ ] パックの付与（§3）と差額の精算を同じプロフィールに続けて行い、パックの保存失敗で取り消しても、差額の分が残る

### 保存データ（v4 のまま）

- [ ] パック・ネオンセットを入れても `ProfileLogic.Version` が 4 のまま、項目が増えていない（ネオンの所持を保存していない）
- [ ] `pendingPassBonus` を含む全項目が `copyProfile` / `mergeDefaults` で写る（72cf2f2 の「schema field coverage test」が全項目を見ているなら、それで足りる）

### 実機で確かめること（Lune ではできない）

- [ ] Studio のテスト購入で、パック・ネオンセットのトーストが出る
- [ ] ネオンスキンがアリーナの床・空にまぎれない（スマホでも）
- [ ] 入った直後にたまっていたレシートが、読み込み後に渡される

---

## 12. 未決事項

| # | 項目 | この文書の案 | 決める人 |
|---|---|---|---|
| 1 | `NotProcessedYet` を返したレシートを Roblox がいつ送り直すか（次の入室だけか、同じセッション中にも送るか） | 「次の入室で送られる」前提で作った（§2.3 で入室直後に待つのはそのため）。公開前に Roblox の最新ドキュメントで確かめる | 開発 |
| 2 | 知らない `ProductId` のレシート（設定ミスで ID を消した等）がずっと `NotProcessedYet` になる | ログを出して `NotProcessedYet` のまま。見つけたら設定を直す。返金・手動付与の手順は economy-and-shop.md §8.2 #11（管理者コマンド・ログ必須）にまとめる | オーナー／開発 |
| 3 | ネオンスキン5つの id・名前・色（§4.1） | 【新規提案】のとおり。名前・色は差し替えてよい（id は変えない） | オーナー |
| 4 | 2倍パスの差額の上限 1,500 ZENII（【既存】仮）と、期限なし（§5.4） | 今のコードのまま。「確認できないあいだに、サイトで 2倍パスを買ってから入り直す」と買う前のラウンドの差額まで受け取れる抜け道がある（最大 1,500 ZENII）。小さくしたいなら、上限を 300 に下げる、または記録した時刻を足して期限（例: 72 時間）を付ける（どちらも版は上げずにできる） | オーナー |
| 5 | 差額を保存するか、セッション中だけにするか | 保存する（今のコードのまま）。Roblox の不調がセッション中ずっと続いても、入り直せば受け取れるため | オーナー |
| 6 | ネオンスキンの見た目の確認（背景にまぎれないか） | 実機で確認。まぎれる色は差し替える | テスト後 |
| 7 | ラウンド中に届いた購入トーストを Results まで待たせるか | 待たせる（§7） | プロデューサー |
| 8 | `CosmeticService`（スキンを実際に付ける処理）がまだない | ネオンスキンは、これができるまで「装備できるが見た目は変わらない」。ネオンセットを本物の ID で売るのは、`CosmeticService` ができてから | プロデューサー／開発 |
| 9 | ブースト中に 2倍パスを買った人のブースト残り時間（ui-spec.md §9 #6） | この文書では変えない | オーナー |
| 10 | Studio のメモリだけ（`MemoryOnly`）でのパックのテスト | 今の決まりどおり購入画面を出さない。Studio で試すときは API アクセスを有効にして `_studio` の DataStore で試す【既存】 | 開発 |
| 11 | ZENIIパックが返金されたときの扱い（監査指摘・中） | 【決定（プロデューサー）】購入の記録だけ残して、ZENIIは引かない。返金をくり返す悪用が見つかったときだけ、本人がオンラインのときに管理者が手で引く（0 が下限）。保存データは v4 のまま。売り始める前にタイラさんに確認する | 済（売る前にオーナー確認） |


### 12.1 返金の扱い（案。#11）

**なぜ要るか:** Game Pass（2倍パス、ネオンセット）は、返金されると `UserOwnsGamePassAsync` が false になるので、次の確認で自動的に使えなくなる。ZENIIパックは渡したZENIIが残るので、別に決めておく必要がある。なお、Developer Product が返金されても、Roblox からゲームのサーバーには何も届かない。返金は、オーナーが Creator Dashboard の売上・返金の記録を見て気づく前提にする。

**購入の記録（【新規提案】`PurchaseLog`）**
- パックとブーストの `ProcessReceipt` で、プロファイルの保存が成功したあとに、別の DataStore `PurchaseLog` に1件書く。
- 書く中身は、ユーザーID、PurchaseId、商品（`pack_s` / `pack_m` / `pack_l` / `boost_30m`）、渡した量（ZENIIなら枚数、ブーストなら秒数）、時刻（`os.time()`）、渡す前と後の残高。
- キーは PurchaseId にする。同じ購入が送り直されても、同じキーへの上書きなので記録は増えない。
- この記録の書き込みに失敗しても、購入は取り消さない（`PurchaseGranted` のまま）。警告ログを出して、3回まで間をあけて書き直す。プレイヤーにとって大事なのは ZENII が届くことで、記録はあとで調べるためのものだから。
- Studio では `PurchaseLog_studio` に書く（本番の記録を汚さない）。

**返金されたとき（【決定】プロデューサー 2026-11-11。売り始める前にタイラさんに確認する）**
- ふだんは **ZENII を引かない**。記録（`PurchaseLog`）が残っていればよい。Roblox は返金された Robux を開発者から差し引くので、お金の面では損がない。
- 返金をくり返すような悪用が見つかったときだけ、管理者コマンド（economy-and-shop.md §8.2 #11。ログ必須）で、**本人がオンラインのときに**サーバーのプロファイルから引く。
  - **残高は 0 を下限にする。0 未満には絶対にしない。** 足りない分（すでに使った分）は追わない。買った物や装備も取り上げない。
  - 理由: ZENII がマイナスになると、`DataLogic.validateProfile` がそのデータを「壊れている」と判断し、その人がずっと遊べなくなるため。
  - DataStore を直接書き換えない（セッションのロックとぶつかるため）。オフラインの人には何もしない。
- 引いたときは `PurchaseLog` に1件足す（`kind = "refund"`、引いた量、引けなかった量、時刻、操作した管理者）。元の記録には `refunded = true` を付け、付いていたら2回は引かない。
- 保存データは **v4 のまま**にする（オフライン用の「引く予定の量」は足さない。データが壊れる危険を増やさないため）。

---

## 13. 実装の順番（目安）

1. `MonetizationLogic.productTable` / `receiptAction` の広げ・`applyPackPurchase` / `undoPackPurchase` / `receiptWaitDecision`、`ReceiptFlow.process`（Lune テストを先に書く）
2. MonetizationService を `ReceiptFlow.process` に置き換え、`isGranting` を足し、ShopService の `ShopPurchase` で見る。`RobuxGranted` を足す。`pack_s` / `pack_m` / `pack_l` を `granted = true`
3. `ShopCatalog` にネオンスキン5つと `pass` 項目、`ShopLogic` の `passes` 対応（§4.4 の表をまとめて）。Lune テスト
4. MonetizationService の所持キャッシュをキーごとに（`neon_set`）、`NeonSetState` 属性、`ShopEquip` の `checking`、`neon_set` を `granted = true`
5. (C) の残り（本体は 6afd624 で済み）: `RoundResults.reward.passBonusPending` / `passBonusSettled`、精算したときの `RobuxGranted(kind="pass_diff")`、`PendingPassBonus` 属性、§11 の足りないテスト
6. クライアント: `RobuxGranted` のトースト（ラウンド中は待つ）、結果画面の文言、ネオンのカード
7. 公開前: 本物の ID を入れる、`CosmeticService` でネオンの見た目、実機確認（§11 の最後）
