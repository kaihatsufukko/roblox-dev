# ワイワイワイルド 公開前チェックリスト

- 作成日: 2026-11-12
- 対象: 『ワイワイワイルド』（ゲームメーカー名: ナンダイバヨメ、通貨: ZENII）の最初の公開（MVP）
- 読んだもの（コミット 70c36c2 の時点）: `docs/` の全仕様書（game-spec.md、economy-and-shop.md、ui-spec.md、purchase-grant-spec.md、tutorial-spec.md）、`src/`、`assets/ui/`、`tests/`、`default.project.json`、`.github/workflows/test.yml`、`README.md`、`rokit.toml`
- 関連: game-spec.md §13 にも短い「公開前のチェックリスト」（5項目、どれも「未」）があります。この文書はそれを広げたものです

## この文書の読み方

- 1行が「公開までにやること」1つです。
- **担当**: オーナー（タイラさん）／プロデューサー／プランナー／スクリプター／監査／テスト
- **状態**:
  - **済** … もう終わっている（根拠のファイルで確かめた）
  - **作業中** … 一部できている
  - **未** … まだ手を付けていない
  - **要確認** … このリポジトリだけでは分からない。推測で書かず、だれかが確かめる
- **根拠**: そう判断したファイルと場所です。
- 「Creator Dashboard（クリエイターダッシュボード）」は、Roblox のサイトでゲームの設定や商品を作る管理画面のことです。
- 2026-11-12 04:58（日本時間）、`70c36c2` で `lune run tests/run` は1403件すべて通過、`rojo build` も成功（プランナーが確認）。Actions と Studio のテストプレイはテスト＆デプロイが確認する。

---

## 1. 画像（アセット）

`assets/ui/` には、ゲームで使う PNG 画像が **35枚** あります（ほかに `assets/ui/src/` に元絵が26枚ありますが、これはアップロードしません）。
35枚は 2026-11-16/17 に Roblox へアップロード済みです（日本時間 2026-11-17 04:32〜04:33。UTC では 11-16 夜）。`src/shared/UiAssets.luau` には本物の画像ID（種類1）が入っています。最初の b910f09 ではデカールIDが入っていましたが、038de1e で画像IDに差し替えました。種類の確認は `lune run tools/check_asset_types`（8ed3d38、2993281）です。仮の番号（`rbxassetid://0`）のときは、今までどおり文字の代用表示になります。

**35枚の名前**

| 種類 | ファイル名（assets/ui/ の中） |
|---|---|
| ボタン（4） | btn_emote, btn_help, btn_shop, btn_throw |
| チャージの表示（2） | bar_charge, ring_charge_half |
| 枠（2） | frame_card_9slice, frame_panel_9slice |
| 新着の札（1） | badge_new |
| アイコン（16） | icon_check, icon_close, icon_coin, icon_combo_burst, icon_crown_bronze, icon_crown_gold, icon_crown_silver, icon_gimmick_pad, icon_gimmick_target, icon_hint, icon_lock, icon_mouse_left, icon_reticle, icon_ringout, icon_timer, icon_touch_hold |
| 枠（1） | frame_panel_9slice |
| 投げる物（5） | item_ball, item_barrel, item_beachball, item_bouncer, item_crate |
| ショップのタブ（5） | tab_emote, tab_featured, tab_landing, tab_other, tab_skin |

| # | やること | 担当 | 状態 | 根拠 |
|---|---|---|---|---|
| A1 | 35枚の画像を Roblox にアップロードする（Creator Dashboard か Studio の Asset Manager から） | オーナー | 済（2026-11-16/17 に35枚をアップロード。番号は b910f09 で入れ、038de1e で画像IDに差し替え） | `src/shared/UiAssets.luau` の Ids（35か所とも本物の番号。作成時刻は日本時間 2026-11-17 04:32〜04:33） |
| A2 | Roblox の **画像の審査（モデレーション）** が通るのを待つ。通るまでは画像が表示されない。落ちた画像は直して出し直す | オーナー | 済（35枚とも審査 Completed。種類はすべて Image（1）、持ち主 Urusa_T。2026-11-19 にサムネイルAPIで確認。種類チェックは 8ed3d38 / 2993281 の `lune run tools/check_asset_types`） | 同上 |
| A3 | アップロードでもらえた番号（アセットID）を一覧にして、スクリプターに渡す | オーナー | 済（番号は UiAssets.luau に入っている。b910f09、差し替え 038de1e） | `src/shared/UiAssets.luau` |
| A4 | `src/shared/UiAssets.luau` の `rbxassetid://0` を、本物の番号（`rbxassetid://123456…`）に35か所差し替える | スクリプター | 済（b910f09 で35か所を差し替え。最初はデカールIDだったため白い四角になった。038de1e で画像IDに直し） | `src/shared/UiAssets.luau` の Ids |
| A5 | **A4 と同時に、テストも直す。** 今のテストは「全部が仮の番号であること」を確かめているので、本物の番号を入れると **テストが落ちる**（`every png has a key, all placeholders` と `placeholder detected`） | スクリプター | 済（b910f09。テストは「全部が0でない本物の番号」を確かめるように変更済み。038de1e のあとでも通過） | `tests/shop_spec.luau:373-395`（`every png has a key, all ids real (non-zero)`）、`tests/ui_assets_spec.luau` |
| A6 | 今コードが実際に使っている画像は8枚だけ（icon_coin, icon_lock, icon_check, icon_close, icon_crown_gold/silver/bronze, btn_shop）。残り27枚（投げる物・タブ・照準・投げるボタン など）は、画面の側がまだ画像を使うようになっていない。公開までに画面につなぐか、文字のままで出すかを決める **【決定 2026-11-12】27枚は画面につなぐ。遊び方表示の次にスクリプターが作る** | プロデューサー | ほぼ済（8f99b69 で24枚をつないだ。tab_featured・badge_new・btn_emote は使う場所がなく、理由は `UiAssets.Unused`） | `src/client/` の `UiUtil.icon(...)` の呼び出し（ShopController・ResultController・DataStatusController・UiUtil だけ） |
| A7 | UiAssets のコメントにある `tests/ui_spec.luau` は存在しない（実際の確認は `tests/shop_spec.luau` にある）。コメントを直す（小さい） | スクリプター | 済（8f99b69。コメントは `tests/shop_spec.luau` と `tests/ui_assets_spec.luau`。`tests/ui_spec.luau` への言及はなし。`tests/ui_assets_spec.luau` の A7 項目でも確認） | `src/shared/UiAssets.luau:5-6` |

---

## 2. Robux の商品

### 2.1 どの商品を、いつ売るか（今のコードと仕様のまとめ）

価格はすべてオーナー承認済み（2026-11-10）の確定値です（economy-and-shop.md §3）。

| 商品 | 種類 | 価格 | 仕様での扱い | コードの今 |
|---|---|---|---|---|
| ネオンスキンセット | Game Pass | 199 R$ | MVPで売る | 付与の仕組みはあるが **`granted = false`（売らない設定）**。スキンを実際に付ける処理（CosmeticService）ができるまで売らない（`src/shared/ShopCatalog.luau:240-254`） |
| 単品限定スキン（例: ゴールデンボール） | Game Pass（スキンごとに1つ） | 75 R$ | MVPで売る | **コードに商品が無い**。中身（何種類・どの物・名前）が決まっていない（ui-spec.md §9 #5）。設定の入れ物 `LimitedSkinPassIds` だけある（`src/shared/GameConfig.luau:265`） |
| ZENII 2倍パス | Game Pass | 199 R$ | MVPで売る（確定） | 処理あり、`granted = true`（`ShopCatalog.luau:176-188`） |
| 30分ZENIIブースト | Developer Product | 25 R$ | MVPで売る（確定）。2倍パスを持っている人には出さない | 処理あり、`granted = true` |
| ZENIIパック 小 / 中 / 大 | Developer Product | 49 / 129 / 299 R$（500 / 1,500 / 4,000 ZENII） | MVPで売る（確定） | 処理あり、`granted = true`（`ShopCatalog.luau:201-239`） |
| 限定エモートパック ほか | — | — | **MVPでは作らない**（保留。economy-and-shop.md §3.2） | コードに無い（正しい） |

- 番号（ID）が 0 のあいだは、どの商品も「準備中」と出て買えません（`MonetizationLogic.isRealId`、purchase-grant-spec.md §6）。
- **商品の番号【2026-11-13、4852d50 で GameConfig に入った。Roblox 側はまだ全部「非売品」】**

| 商品 | 種類 | 番号 |
|---|---|---|
| ZENII 2倍パス | Game Pass | 2088548380 |
| ゴールデンボール（`skin_ball_golden`） | Game Pass | 2088236381 |
| ネオンスキンセット | Game Pass | 2089460368 |
| 30分1.5倍ブースト | 開発者製品 | 3730814861 |
| ZENIIパック小（500） | 開発者製品 | 3730814999 |
| ZENIIパック中（1500） | 開発者製品 | 3730815124 |
| ZENIIパック大（4000） | 開発者製品 | 3730815174 |
- `granted = false` の商品は、本物の ID を入れても買えません（お金を受け取って何も渡さない事故を防ぐため）。

### 2.2 やること

| # | やること | 担当 | 状態 | 根拠 |
|---|---|---|---|---|
| P1 | Creator Dashboard で **Game Pass** を作る: ZENII 2倍パス（199 R$）、ネオンスキンセット（199 R$）。商品の画像と説明文も付ける | オーナー | 済（2026-11-13。番号は §2 の表。画像と説明文は未） | `GameConfig.luau:257, 264`（ID が 0） |
| P2 | Creator Dashboard で **Developer Product** を作る: 30分ZENIIブースト（25 R$）、ZENIIパック 小（49 R$）・中（129 R$）・大（299 R$） | オーナー | 済（2026-11-13。画像と説明文は未） | `GameConfig.luau:258, 261-263` |
| P3 | 単品限定スキンの **中身を決める**（何種類、どの物、名前、色）。決まるまで Game Pass は作れない **【決定 2026-11-12】ゴールデンボール（`skin_ball_golden`、金色 Foil＋白い星4つ）1種。中身は cosmetic-spec.md §4.3.1** | オーナー | 済み | ui-spec.md §9 #5、purchase-grant-spec.md §4.7 |
| P4 | 単品限定スキンを売る処理を作る（カタログ・所持の確認・装備） | スクリプター | 済（cf46ed9） | `MonetizationService.luau:53-61`（確認するのは `double_pass` と `neon_set` だけ） |
| P5 | 作った商品の番号を `src/shared/GameConfig.luau` の `GameConfig.Monetization`（`DoublePassId`, `BoostProductId`, `PackSmallProductId`, `PackMediumProductId`, `PackLargeProductId`, `NeonSetPassId`, `LimitedSkinPassIds`）に入れる | スクリプター（番号はオーナーから） | 済（4852d50） | `GameConfig.luau:256-274` |
| P6 | 番号を入れたら、同じ番号が2つの商品に入っていないことを確かめる（コードは同じ番号があるとエラーにする） | スクリプター／テスト | 済（監査 4852d50 で照合） | purchase-grant-spec.md §6・§10.1（`productTable`） |
| P7 | **テストが全部終わるまで「売らない」**。番号を入れるのはテスト用の購入（§6 の T8）が終わってから。ネオンスキンセットは CosmeticService（§3 の I1）ができてから `granted = true` にする | プロデューサー | 未 | `ShopCatalog.luau:247-250`、purchase-grant-spec.md §12 #8 |
| P8 | 返金の扱い（ZENIIパックが返金されても ZENII は引かず、記録だけ残す）を **売り始める前にタイラさんが確認する** **【決定 2026-11-12】タイラさんが「記録だけ残して引かない」で承認** | オーナー | 済 | purchase-grant-spec.md §12 #11・§12.1 |
| P9 | 購入の記録（PurchaseLog）が本番で書かれるか確かめる（Studio では `PurchaseLog_studio` に書く） | テスト | 未（コードは済） | `MonetizationService.luau:219-229`、`src/shared/PurchaseLog.luau` |
| P10 | 返金をくり返す悪用があったときに使う「管理者コマンド」はまだ無い（仕様では「見つかったときだけ手で引く」）。公開に必要かを決める | プロデューサー | 要確認 | purchase-grant-spec.md §12.1、economy-and-shop.md §8.2 #11（`src/` に管理者コマンドは無い） |
| P11 | **ゲーム内で売っていない Game Pass は、Creator Dashboard で Off Sale のままにする。** ネオンスキンセット（2089460368）は `neon_set.granted = true` まで、ゴールデンボール（2088236381）は `EffectReady.Skin = true` まで。On Sale にすると、ゲームページの Store から買えてしまい、払っても使えない（監査 4852d50【中・設定】）。2倍パス・ブースト・パックは、公開するときに On Sale にする | オーナー | 要確認（今は全部非売品） | `/workspace/audits/audit-2026-11-13-4852d50.md` |

---

## 3. まだ無い実装（公開に関わるもの）

| # | やること | 担当 | 状態 | 根拠 |
|---|---|---|---|---|
| I1 | **CosmeticService（スキンを実際に付ける処理）を作る。** 今はショップでスキンを買って「装備」しても、投げた物の見た目は変わらない。ZENII で買うスキン11種もネオンスキンも同じ | スクリプター | 未 | game-spec.md §10.3、purchase-grant-spec.md §4.6（`src/server/` に CosmeticService が無い。`ThrowService.luau` に装備の読み取りが無い） |
| I2 | スキンの見た目の決まり（透明にしない、Reflectance を使わない、飾りは本体からはみ出さない）を確かめるテスト（`CosmeticDefs`）を作る | スクリプター／監査 | 未 | economy-and-shop.md §6、game-spec.md §13 #4 |
| I3 | **着地エフェクトを実際に出す処理が無い。** ショップでは 500〜1,500 ZENII で売っているが、買っても何も出ない | スクリプター | 未 | `src/client/EffectsController.luau`（装備を読む処理が無い） |
| I4 | **エモートが無い**（ボタン・ホイール・`PlayEmote`）。ショップでは 400〜1,000 ZENII で売っていて、買うと「所持（エモートで使えます）」と出るが、使う方法が無い。アニメーションも未制作 | スクリプター／オーナー（アニメーション） | 未 | `src/client/ShopController.luau:772-773`、tutorial-spec.md §1、economy-and-shop.md §8.2 #9 |
| I5 | I1・I3・I4 ができるまで、**それらをショップで売ったまま公開するか**、ショップから隠すかを決める（ZENII を払ったのに何も起きない、という状態になるため） **【決定 2026-11-12】効果がまだない物は、効果ができるまでショップから隠す。スキンを付ける処理（CosmeticService）は公開前に必ず作る。順番は遊び方表示→画像をつなぐ→スキンを付ける処理** | プロデューサー／オーナー | 済（8f99b69、`GameConfig.Shop.EffectReady`。効果ができたら true にして並べ直す） | 上の3行 |
| I6 | **遊び方表示（TutorialService ほか）を作る。** カード5枚、プレイ中のヒント、「あそびかた」ボタン。画像4枚（btn_help ほか）はもうある | スクリプター | 済（8c01787。監査の【中】1件・【低】3件が残り） | tutorial-spec.md §12・§15（`src/` に Tutorial の付くファイルが無い） |
| I7 | I6 で保存データに `tutorialDone` を足すと、今あるテストが2つ落ちる。一緒に直す（`tests/purchase_spec.luau:747`、`tests/save_queue_spec.luau` の SAMPLE）。保存データの版は 4 のまま | スクリプター | 済（8c01787） | tutorial-spec.md §13.1 |
| I8 | 効果音・BGM が無い（コードに音の処理が無い）。自作か、Roblox で使ってよい音源かを決める | オーナー | 未 | game-spec.md §12 #14 |
| I9 | ZENIIパックを買った人が入った直後に、たまっていたレシートが正しく渡されるか（Roblox がいつ送り直すか）を、Roblox の最新の説明で確かめる | スクリプター | 要確認 | purchase-grant-spec.md §12 #1 |
| I10 | 公開前に、遊び方カード5の「ショップで スキンや エフェクトが 買えるよ。」と、ショップの中身（I5 で隠している物が出ているか）が合っているか確かめる | プランナー／テスト | 要確認（不一致。2026-11-19 にコードを確認。修正案は下の注記。コードは変えていない） | `src/shared/TutorialText.luau` のカード5、`GameConfig.Shop.EffectReady`、`ShopCatalog.isCategoryListed` |

**I10 の確認メモ（2026-11-19）**

- カード5の本文は「ラウンドが 終わると ZENII が もらえるよ。」「ショップで スキンや エフェクトが 買えるよ。」（小さく「見た目だけ かわるよ。強さは おなじだよ。」）。
- 今の `GameConfig.Shop.EffectReady` は Skin = false、Landing = false、Emote = false、Title = true。効果がまだないカテゴリはショップに出さず、ZENII でも買えない（I5、`ShopCatalog.isCategoryListed`）。
- そのため、今ショップに出ているのは **称号** と **Robux商品**（ZENII 2倍パス、30分ブースト、ZENIIパック小／中／大）だけ。スキン・着地エフェクト・エモート、ネオンスキンセット、ゴールデンボールは出ていない。
- 文言はショップの中身と **合っていない**。
- **直し方の案（チェックリストのみ。コードも tutorial-spec.md も、ここでは変えていない）**: カード5の2行目を「ショップで 称号が 買えるよ。」にする。見出し「ZENII で 見た目を かえよう」と小さい行はそのままでも意味は通る（称号も見た目の一種）。Skin / Landing / Emote を出せるようになったら、元の「ショップで スキンや エフェクトが 買えるよ。」に戻してよい。

---

## 4. 設定（Roblox 側・コード側）

| # | やること | 担当 | 状態 | 根拠 |
|---|---|---|---|---|
| S1 | Studio の Game Settings →「Security」で **「Enable Studio Access to API Services」をオン** にする。これで Studio でも保存（DataStore）と購入の記録を試せる（本番用とは別の `PlayerData_v1_studio` に書くので、本番のデータは汚れない） | オーナー | 要確認 | `src/server/DataService.luau:18, 72-73, 92-95`、purchase-grant-spec.md §12 #10 |
| S2 | 公開したゲームで保存（DataStore）が使えることを確かめる（入る → ZENII をもらう → 抜ける → 入り直して ZENII が残っている） | テスト | 未 | game-spec.md §10.3、§13 #2 |
| S3 | **Studio 用の「ZENII を 5000 まで足す」機能が本番で効かないことを確かめる。** コードは「Studio で、しかも Studio 用の保存先のときだけ」効く作りになっていて、テストもある。公開版で入って ZENII が 5000 になっていないことを目で確かめる | テスト | 作業中（コードとテストは済、本番の確認は未） | `src/shared/DataLogic.luau:248-270`、`DataService.luau:75-80`、`tests/studio_zenii_spec.luau` |
| S4 | プライベートサーバーを **無料（0 R$）** にする（Creator Dashboard の「Access」/ Places の設定）。無料のサーバーでは報酬が半分・初勝利ボーナスなし（コードは済） | オーナー | 未 | economy-and-shop.md §3.3、`src/server/RewardService.luau:34-37` |
| S5 | 1サーバーの最大人数を **8人** にする（Roblox の設定の「Server Size」）。8人で決めてよいかは game-spec.md §12 #4 でオーナーの判断が残っている | オーナー | 未 | game-spec.md §3.2・§12 #4、`GameConfig.luau:13` |
| S6 | 開始人数 `MinPlayers` が **2** のままで公開する（Studio で1人で試すために 1 にしたら、戻す） | スクリプター | 済（今は 2） | `GameConfig.luau:12` |
| S7 | Mac mini の `rojo serve` から Studio に最新のコードが入っていることを確かめてから公開する（Rojo が入れるのはスクリプトだけ。アリーナなどのパーツはプレイスのファイルにある） | スクリプター | 要確認 | `README.md:69-73`、`default.project.json` |

---

## 5. ゲームのページ（Roblox のサイトに出る所）

説明文の下書きは `docs/store-listing.md` にあります（G2、確認はオーナー）。アイコンとサムネイルの画像はまだありません（G3・G4）。

| # | やること | 担当 | 状態 | 根拠 |
|---|---|---|---|---|
| G1 | タイトルを『ワイワイワイルド』にする（ゲームメーカー名『ナンダイバヨメ』） | オーナー | 未（名前は決定済み） | game-spec.md §12 #15 |
| G2 | 説明文を書く（遊び方、「お金で強くならない」ことなど）。「強くなる」「有利」のような言葉は使わない | プランナー（確認はオーナー） | 作業中（下書きは `docs/store-listing.md`。確認はオーナー） | economy-and-shop.md §1.1、ui-spec.md §8.6 #52、`docs/store-listing.md` |
| G3 | ゲームのアイコン（**512×512**）を作ってアップロード | オーナー（作る人は要確認） | 未 | `assets/` に無い |
| G4 | サムネイル（ゲーム画面の画像や動画）を作ってアップロード | オーナー（作る人は要確認） | 未 | `assets/` に無い |
| G5 | **年齢区分の質問票（Maturity & Compliance の質問、Experience Guidelines）に答える。** 内容を変えたら答え直す | オーナー | 未 | game-spec.md §13 #1 |
| G6 | ジャンルを選ぶ（例: パーティ／アクション。どれにするかは要確認） | オーナー | 要確認 | — |
| G7 | 対応端末を選ぶ: PC・スマホ・タブレットは対応の予定。ゲームパッドの操作もある。**家庭用ゲーム機（Xbox など）で出すかは決まっていない** | オーナー | 要確認 | game-spec.md §2.1・§4.2 |

---

## 6. テスト

| # | やること | 担当 | 状態 | 根拠 |
|---|---|---|---|---|
| T1 | Lune のテスト（`lune run tests/run`）が全部通る。テストは17ファイル（throw_extra, score, combo, reward, rank, round, spawn, knockback, config, arena, data, pass_bonus, shop, purchase, movement, studio_zenii, save_queue） | テスト | 済（70c36c2、1403件通過）。push のたびに確かめ直す | `tests/run.luau:220-236` |
| T2 | `rojo build -o game.rbxl` が通る（GitHub Actions ではやっていないので手で） | スクリプター | 済（70c36c2）。push のたびに確かめ直す | `README.md:36-38`、`.github/workflows/test.yml`（Lune のテストだけ） |
| T3 | GitHub Actions（`Test`）が main で緑になっている | スクリプター | 要確認（仕組みは済） | `.github/workflows/test.yml` |
| T4 | Studio のテストプレイ（1人、ローカルサーバーで2〜8人）。ラウンドの流れ、点数、報酬、ショップ、結果画面 | テスト | 未 | ui-spec.md §8、tutorial-spec.md §14 |
| T5 | 実機で遊ぶ: **スマホ**（投げるボタン、照準の高さ、ジャンプボタンの位置が (0,0) になって投げるボタンが画面の外に出ないか（`MobileControls.luau:125-130`、監査）、通信が不安定なときに引き戻されすぎないか）、**PC**、**ゲームパッド**（R2 で投げる、ショップの操作） | テスト | 未 | game-spec.md §4.1・§13 #5、ui-spec.md §8.1 |
| T6 | 本番のサーバーで **複数人テスト**（4〜8人）。ノックバックの遅れ、場外、途中参加・途中退出 | テスト | 未 | game-spec.md §3.3・§3.4・§12 #6 |
| T7 | 保存のテスト: サーバーが閉じるときに全員分保存される、読み込みに失敗した人のデータで上書きしない、ロック待ち | テスト | 未 | game-spec.md §13 #2、ui-spec.md §8.5 |
| T8 | **テスト用の購入**: Studio のテスト購入（お金はかからない）で、2倍パス・ブースト・パック・ネオンセットを試す。二重に渡らない、保存に失敗したら取り消す、トーストが出る | テスト | 未 | purchase-grant-spec.md §11（最後の「実機で確かめること」）、game-spec.md §13 #3 |
| T9 | ネオンスキンの色がアリーナの床や空にまぎれないか（スマホでも）。I1 のあと | テスト | 未 | purchase-grant-spec.md §12 #6 |
| T10 | 画面の文字にお金で強くなるような言葉が無いか、全画面を確かめる | 監査 | 未 | ui-spec.md §8.6 #52 |
| T11 | 公開前の最後の **監査**（コードと仕様の見直し） | 監査 | 要確認 | — |

---

## 7. 決まっていないこと（公開に関わるもの）

| # | 決めること | 今の案 | 担当 | 根拠 |
|---|---|---|---|---|
| D1 | 最大人数 | 8人 | オーナー | game-spec.md §12 #4 |
| D2 | ギミック「まと」を入れるか | コードでは入っている（`Target.Enabled = true`） | オーナー | game-spec.md §12 #11、`GameConfig.luau:193-194` |
| D3 | 1日のリセット時刻 | UTC 0:00（日本の朝9時） | オーナー | game-spec.md §12 #12 |
| D4 | フリープレイ中もふっとぶか | ふっとぶ（点数なし） | オーナー | game-spec.md §12 #10 |
| D5 | ショップのタブの形 | 5タブ（スキン・着地・エモート・称号・Robux商品） | プロデューサー／オーナー | ui-spec.md §9 #2 |
| D6 | 2倍パスの差額の上限（1,500 ZENII）と期限なし | 今のコードのまま | オーナー | purchase-grant-spec.md §12 #4 |
| D7 | ブースト中に2倍パスを買った人のブースト | 期限は進み続ける | オーナー | ui-spec.md §9 #6 |
| D8 | 着地エフェクトの粒の画像、エモートのアニメーション | 未定 | オーナー | economy-and-shop.md §8.2 #9・#10 |
| D9 | ラウンドの長さ・数値の調整 | 75秒ほか（テストのあと） | テスト後 | game-spec.md §12 #3 ほか |

---

## 8. 公開の判断

| # | やること | 担当 | 状態 | 根拠 |
|---|---|---|---|---|
| R1 | 上の「未」と「要確認」が全部片づいたか、プロデューサーが確かめてタイラさんに報告する | プロデューサー | 未 | この文書 |
| R2 | **タイラさんの承認なしに公開しない。** 公開（だれでも遊べる「Public」にする）はタイラさんが決めて行う | オーナー | 未 | — |
| R3 | 公開してすぐ、ログ（保存の失敗、購入の失敗、`RemoteGuard` の拒否のまとめ）を見て、おかしなことがないか確かめる | スクリプター | 未 | `src/server/RemoteGuard.luau`、`DataService.luau` |

---

## タイラさんにしかできないこと

Roblox のアカウントでの操作と、お金・公開にかかわる決定です。

1. **画像35枚のアップロードと審査、番号の受け渡し（A1〜A3）は済み**（2026-11-16/17 にアップロード、審査 Completed、番号は UiAssets に入り済み）
2. **Creator Dashboard で商品を作る**: Game Pass（2倍パス 199 R$、ネオンスキンセット 199 R$）、Developer Product（ブースト 25 R$、パック 49 / 129 / 299 R$）。番号をスクリプターに渡す（P1・P2）
3. **単品限定スキン（75 R$）の中身を決める**（P3）
4. **返金の扱い（ZENII は引かず記録だけ）を確認する**（P8）
4b. **ネオンスキンセットとゴールデンボールの Game Pass は、ゲーム内で売り始めるまで Off Sale のまま**にする。ほかの商品は公開のときに On Sale にする（P11）
5. Studio の **「Enable Studio Access to API Services」をオン**にする（S1）
6. **プライベートサーバーを無料**にする、**サーバーの人数を8人**にする（S4・S5）
7. **ゲームのページ**: タイトル、説明文の確認、アイコン（512×512）、サムネイル、ジャンル、対応端末（G1〜G7）
8. **年齢区分の質問票に答える**（G5）
9. まだ決まっていないことを決める: 効果音・BGM、エモートのアニメーション、着地エフェクトの画像、最大人数、まと、リセット時刻など（I8、D1〜D8）
10. **スキン・着地エフェクト・エモートがまだ動かないまま売るか、隠すか**を決める（I5）
11. **最後に公開を承認して、公開する**（R2）
