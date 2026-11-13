# ワイワイワイルド スキンを付ける処理（CosmeticService）仕様書

- 版: v0.1（初版）
- 作成日: 2026-11-12
- 書いた人: プランナー
- 対象: スクリプター（Luau）。この文書と、下の「読んだコード」だけで実装できることを目標にする
- 関連: [economy-and-shop.md](./economy-and-shop.md)（見た目のルール §1.2、スキンの一覧 §2.2、Robux 商品 §3.1、実装メモ §6）、[purchase-grant-spec.md](./purchase-grant-spec.md)（ネオンスキンセット §4、未決 #8）、[ui-spec.md](./ui-spec.md)（装備 §2.8、ShopEquip §5.3、未決 #5）、[tutorial-spec.md](./tutorial-spec.md)（カード5 §4.2）、[release-checklist.md](./release-checklist.md)（I1〜I5・I10・T9・P3・P4）、[game-spec.md](./game-spec.md)（モジュール §10.3）
- 読んだコード（2026-11-12 時点、コミット 7fdf2e6）: `src/shared/ShopCatalog.luau`, `ShopLogic.luau`, `ProfileLogic.luau`, `ThrowConfig.luau`, `GameConfig.luau`（`Shop.EffectReady` / `Monetization`）, `TutorialText.luau`、`src/server/ShopService.luau`, `MonetizationService.luau`, `ItemFactory.luau`, `ItemSpawnService.luau`, `ThrowService.luau`, `HitService.luau`, `RagdollService.luau`, `SessionDataService.luau`, `ArenaService.luau`, `CollisionGroups.luau`, `init.server.luau`、`src/client/ShopController.luau`、`tests/harness.luau`, `tests/shop_listing_spec.luau`, `tests/purchase_spec.luau`

### この文書の範囲

| 対象 | 中身 | この文書で |
|---|---|---|
| ZENII のスキン 11種 | economy-and-shop.md §2.2（`skin_ball_melon` ほか） | 付ける処理と、見た目の数値を決める |
| ネオンナイト 5種 | purchase-grant-spec.md §4.1（`skin_*_neonnight`。Game Pass `neon_set`） | 同上。所持の確認のしかたを決める |
| 単品限定スキン | Game Pass（スキンごとに1つ、75 R$）。**【決定 2026-11-12】ゴールデンボール 1種**（release-checklist.md P3） | ゴールデンボールの見た目と入れ方（§4.3.1）。ほかの2案は今は作らない |
| 投げる物 5種 | ボール・はねっこ・ビーチボール・タル・木箱（`ThrowConfig.ItemOrder`） | スキンを付ける相手 |
| **範囲外** | **着地エフェクト（release-checklist.md I3）とエモート（I4）は、別の仕様書で決める。** game-spec.md §10.3 は CosmeticService に着地エフェクトも入れているが、この文書ではスキンだけを扱う。称号も範囲外 | — |

- **価格はすべて economy-and-shop.md の確定値のまま。この文書で新しい価格は作らない。**

### この文書の記号

| 記号 | 意味 |
|---|---|
| 【既存】 | 今のコードにある。名前・形をそのまま使う |
| 【変更提案】 | 既存のコード・文書を変える提案 |
| 【新規提案】 | コードにも他の仕様書にもない。この文書で新しく提案する |
| （仮） | プレイテスト・確認で直してよい値。**価格ではない** |

### 守る原則（全部の項目に共通）

| 原則 | この文書での具体的な形 |
|---|---|
| 強さを絶対に変えない（economy-and-shop.md §1.1・§1.2） | 本体の `Size`・`Shape`・`CustomPhysicalProperties`・`CollisionGroup`・速さ・ノックバック・クールダウン・当たり判定には**さわらない**。変えるのは本体の `Color`・`Material`、テクスチャ/デカール、飾りパーツだけ |
| 見えにくくしない | `Transparency` は本体も飾りも **0**。`Reflectance` は使わない。飾りは本体の大きさからはみ出さない（§3.3）。背景にまぎれる色はやめる（実機で確かめる。§10） |
| サーバーが決めて、全員に同じ見た目 | 付けるのはサーバーだけ。クライアントは何もしない（§7.1） |
| 所持はサーバーで確かめる | 装備するとき【既存】と、付けるとき【新規提案】の2回。クライアントの言うことは聞かない |
| データで決める | 見た目の数値は `ShopCatalog` の表に書く（§3）。コードに色や大きさを直接書かない |

---

## 目次

1. 今のコードのまとめ
2. いつ・だれのスキンを付けるか
3. 見た目の作り方（ルールと表の形）
4. スキンごとの見た目（数値）
5. 所持の確認
6. EffectReady との関係（ショップに出す手順）・カード5の文言
7. モジュールの分け方
8. 性能（パーツ数・使い回し・ストリーミング）
9. Remote・属性・設定・保存データ
10. テスト（Lune・手で確かめること）
11. 実装の順番
12. 未決事項

---

## 1. 今のコードのまとめ

| 項目 | 今のコード【既存】 |
|---|---|
| 投げる物の作り方 | `ItemFactory.makeProjectile(item, cframe)` が本体の Part を1つ作り、物ごとの**決まった飾り**（`addDecorations`。はねっこの中の白い球、ビーチボールの白い帯2本、タルの両端、木箱の枠12本）を `Weld` で付ける。飾りは `CanCollide/CanTouch/CanQuery=false`、`Massless=true`、`CastShadow=false` |
| 本体の物理 | `makeBody` が `CustomPhysicalProperties = PhysicalProperties.new(density, friction, elasticity)`（`ThrowConfig.Items`）を**必ず**入れている。このため `Material` を変えても重さ・はね方は変わらない（大事。§3.1） |
| 投げるとき | `ThrowService.onRelease` → `makeProjectile` → `CollisionGroup = Projectiles`、属性 `OwnerUserId` / `ItemId` → `Parent = Projectiles フォルダ` → `SetNetworkOwner(nil)`（物理はサーバー）→ `HitService.track` → `Debris`（`ProjectileLifetime = 8` 秒） |
| 当たり判定 | `HitService` は**本体の `part.Size`** で Spherecast / Blockcast と重なり判定をする。相手のキャラだけを `Include` で見るので、飾りは判定に入らない |
| 床の拾える物 | `ItemSpawnService` が `ItemFactory.makePickup` で作る（だれの物でもない）。拾うとモデルは**消え**、サーバーの `heldItemId` / `heldUses` が変わるだけ（手に持つモデルは無い）。投げるたびに**新しい Part** を作る |
| 装備の保存 | `profile.equippedSkins: { [物の id]: スキンの id }`（v4）。無い物は元の見た目 |
| 装備のときの確認 | `ShopService.onEquip` → `ShopLogic.canEquip`（フェーズ・データ・カタログ・所持。Game Pass の物は、売る前（`ShopCatalog.isListed` か `ShopLogic.isRobuxForSale` が false）→ `not_for_sale`（監査 4852d50【低】）、`Owned` → ok、`Unknown` → `checking`、`NotOwned` → `not_owned`） |
| 今の装備（所持していない物を外した表） | `ShopLogic.equippedState(profile, passes).skins`。保存データの値は消さない |
| Game Pass の所持 | `MonetizationService.passStates(player)`（キャッシュだけ。待たない。`Unknown` なら裏で確かめ直す）。今のキーは `double_pass` と `neon_set` |
| ショップに出すか | `GameConfig.Shop.EffectReady.Skin = false`（8f99b69）。スキンとネオンスキンセットのカードは出ない。ZENII の購入も `not_for_sale` |
| ネオンスキンセット | `ShopCatalog.RobuxProducts.neon_set.granted = false`（CosmeticService ができるまで売らない） |
| ショップのプレビュー | 3D のプレビュー（ViewportFrame）は**まだ無い**。物の絵と名前の文字だけ（`ShopController` の `preview`） |
| CosmeticService | **無い**（release-checklist.md I1） |

### 1.1 今のコードで、見た目のルールに合っていない所

スキンを付ける処理を作る前に知っておくこと（どちらも「元の見た目」の話で、スキンではない）。

| 場所 | 今 | ルール（economy-and-shop.md §1.2） | この文書の扱い |
|---|---|---|---|
| はねっこの本体 | `Transparency = 0.25`（中の白い球を見せるため） | 透明度は 0 | スキンを付けたときは 0 にする（§3.1）。元の見た目をどうするかは §12 #2 |
| 元の飾りの大きさ | ビーチボールの帯は直径の 101%、タルの両端は 102%、木箱の枠は一辺＋0.04 studs | 本体の 100% 以内 | 面とぴったり重なると色がちらつく（Z ファイティング）ので、わざと少しだけ大きくしている。§3.3 と §12 #1 |

---

## 2. いつ・だれのスキンを付けるか

### 2.1 投げる物は「だれの物」か（今のコードから）

- 床の物は、**だれの物でもない**（`makePickup`。持ち主の属性なし）。
- 拾うと床の物は**消える**。手に持つモデルは無く、サーバーが「この人は木箱をあと2回」と覚えるだけ。
- 投げたときにはじめて、**投げた人の物として新しい Part** ができる（属性 `OwnerUserId`）。

つまり「スキンを付ける場所」は、**投げた瞬間に作る Part** しかない。

### 2.2 選択肢

| 案 | 中身 | よい所 | よくない所 | 判定 |
|---|---|---|---|---|
| **A** | **投げた瞬間に、投げた人の装備で付ける。床の物はいつも元の見た目** | 「自分のスキンが飛んでいく」が分かりやすい。今のコードの流れ（投げるたびに Part を作る）にそのまま入る。床の物を見れば何が拾えるかすぐ分かる | 床の物ではスキンが見えない | **採用（推奨）** |
| B | 床の物に、出たときにスキンを決めて固定する（ランダム・だれかの装備） | 床でもいろいろな見た目が見える | 持っていない人が他人の限定スキンを投げられる＝買った人の価値が下がる。床で「何の物か」が読みにくくなる。拾うと床の物は消えるので、投げた物に見た目を引きつぐ処理が別にいる | 不採用 |
| C | 拾った人の装備で、床の物の見た目を変える | — | 拾った瞬間に床の物は消えるので、変えても見えない。意味がない | 不採用 |
| D | 床の物を、見る人ごとに（クライアントで）その人のスキンにする | 自分のスキンを床で見られる | 「全員に同じ見た目」でなくなる。クライアントの処理がいる。相手が何を拾ったか分かりにくい | 不採用 |

**決定（案）: A。** economy-and-shop.md §2.2 の「その物を投げたときだけ見た目が変わる。全プレイヤーに見える」とも合う。

### 2.3 案 A の細かい決まり

| 項目 | 決めごと | 理由 |
|---|---|---|
| いつ決めるか | **投げるたび**に、サーバーがその時点の装備と所持を見て決める（§5.2）。待たない（yield しない） | ラウンド中に所持の確認が `Unknown` → `Owned` になったら、次に投げた物から付く。表を1回引くだけなので軽い |
| ラウンド中の装備変更 | 起きない（`ShopEquip` は Countdown / Playing 中は `phase` で断る【既存】） | — |
| もう飛んでいる物 | 付けた見た目のまま（あとから変えない） | 長くても 8 秒で消える |
| どのフェーズでも | 投げられるとき（フリープレイ・Waiting の試し投げも）は付ける | 見た目だけなので、点数のある・ないに関係ない。ショップで装備 → すぐ試し投げで確かめられる |
| データが使えない人（読み込み中・失敗） | 元の見た目 | `SessionDataService.get` が nil。装備が分からない |
| 投げた人がすぐ抜けた | そのまま（もう作ってある） | — |
| 床の物 | いつも元の見た目（`makePickup` は変えない） | だれの物でもない |
| 付ける場所 | `makeProjectile` のあと、**`Parent` に入れる前**（§7.3） | 入れたあとに付けると、ほかの人の画面で一瞬元の見た目が見えたり、飾りが別々に届いたりする |

---

## 3. 見た目の作り方（ルールと表の形）

### 3.1 使ってよいもの・だめなもの

| 種類 | 使ってよい | 使ってはだめ |
|---|---|---|
| 本体 | `Color`、`Material`（下の「使ってよい素材」だけ）、`Transparency = 0` に**そろえる**（はねっこの 0.25 も 0 に） | `Size`、`Shape`、`CustomPhysicalProperties`、`Massless`、`CanCollide`/`CanTouch`/`CanQuery`、`CollisionGroup`、`Reflectance`、`Anchored`、属性 `OwnerUserId`/`ItemId` の書きかえ、速度 |
| 飾りパーツ | `Part`（`Ball` / `Block` / `Cylinder`）。`Color`、`Material`。本体に `Weld` で付ける | `MeshPart`・`UnionOperation`（形が自由になりすぎて、はみ出しの確認がむずかしい。MVP では使わない）、`ParticleEmitter`・`Trail`・`Beam`・`Light`（見えにくくなる・重くなる。着地エフェクトの仕様で別に決める） |
| テクスチャ/デカール | `Decal` / `Texture` を本体の**平らな面**だけ（木箱の6面、タルの両端）。1スキン2つまで（§8） | 球（ボール・はねっこ・ビーチボール）には貼らない（絵がゆがむ・一部しか出ない）。`Transparency` は 0 |

**使ってよい素材（`Enum.Material` の名前）**: `SmoothPlastic`, `Plastic`, `Neon`, `Metal`, `Foil`, `Wood`, `WoodPlanks`, `Fabric`, `Slate`, `Marble`, `Granite`, `Brick`, `Concrete`, `DiamondPlate`, `Ice`。

- だめな素材: `Glass`・`ForceField`（すけて見える）。リストに無いものは、テストで落とす（§10.1）。
- **`Material` を変えても重さが変わらないのは、`makeBody` が `CustomPhysicalProperties` を必ず入れているから【既存】。** スキンの処理は、`CustomPhysicalProperties` を入れたあとで色・素材を変えるだけにし、入れ直したり nil にしたりしない。手で確かめる（§10.2 #3）。

### 3.2 飾りパーツの決まり（全部の飾りに同じ）

| プロパティ | 値 |
|---|---|
| `CanCollide` / `CanTouch` / `CanQuery` | false |
| `Massless` | true |
| `Transparency` | 0 |
| `Reflectance` | 0（さわらない） |
| `CastShadow` | false（【既存】と同じ。影の計算を減らす） |
| `Anchored` | false |
| つなぎ方 | 本体に `Weld`（`Part0 = 本体`、`C0 = 位置`）【既存 `makeDecoration` と同じ】 |
| 名前 | `"Decoration"`【既存】 |
| 属性 | 付けない（`OwnerUserId` は本体だけ。`GimmickService` は本体の属性で投げた物を見分けている） |

### 3.3 「本体の 100% 以内」の測り方【新規提案】

**決め方: 飾りを回したあとの外形（外接する箱）が、本体の `Size` の箱から、どの向きにも はみ出さない。ただし、ちらつき防止のため、片側 `GameConfig.Cosmetic.DecorationMargin = 0.03` studs（仮）まではよい。**

- 本体が球でも、箱で測る（本体の `Size` は箱。当たり判定も `Size` を使う）。
- **なぜ少しの余白がいるか:** 球の中に「直径100%の帯」を入れると、球の中にかくれて見えない。木箱の面と同じ位置に枠を置くと、面と枠がちらつく。今の元の見た目も、片側 0.02〜0.025 studs はみ出している（§1.1）。0.03 studs は、一番小さいはねっこ（1.5 studs）でも片側 2% で、輪郭は変わって見えない。
- **この余白は economy-and-shop.md §1.2 の「100% 以内」の読み方を変えるので、オーナーの決定が要る（§12 #1）。** 決まるまでは設定の値で切りかえられるようにしておく。余白 0 に決まったら、§4 で「帯」と書いたスキンは作り直す（帯はやめて、斜めの小さい球などにする）。
- 球の本体で、余白なしでも見える飾りの置き方: **立方体の角の向き（斜め）に、小さい球を表面に半分うめる。** 例: 直径 0.28（本体比）の球の中心を、本体の中心から斜め 8 方向の表面（半径 0.5）に置くと、外形は各軸 0.289 + 0.14 = 0.429 で 0.5 の中に入り、球の外に半分出て見える。

- **【決定 2026-11-12】球や円柱の飾りは、本体の表面から少し出て見えてよい。** はみ出しは本体の外枠の箱（`Size`）を基準に、片側 0.03 studs までで測る。球や円柱の本体では、箱の角のあたりに置いた飾りが表面から出て見える（例: ゴールデンボールの星は球の表面から約 0.24 studs 出ている）。飾りには当たり判定も重さもないので、遊びには影響しない（監査 ba18b77【低】、プロデューサー）。

### 3.4 見た目の表の形（ShopCatalog に足す）【変更提案】

`src/shared/ShopCatalog.luau` に、スキンの見た目の表 `ShopCatalog.SkinLooks` を足す（economy-and-shop.md §6 の `CosmeticDefs` にあたる。純Luau。`Color3` や `Enum` は使わず、数と文字だけで書く。Lune でテストできるように）。

```lua
export type Rgb = { number } -- { r, g, b }（0〜255 の整数）
export type DecoShape = "Ball" | "Block" | "Cylinder"

export type DecoDef = {
	shape: DecoShape,
	size: { number }, -- { x, y, z }。本体の Size に対する比（1 = 本体と同じ）。Ball は3つとも同じ値
	offset: { number }?, -- { x, y, z }。本体の中心からの位置（本体の Size に対する比）。nil = 中心
	rotation: { number }?, -- { rx, ry, rz }（度）。CFrame.Angles(math.rad(rx), math.rad(ry), math.rad(rz)) と同じ意味
	color: Rgb,
	material: string, -- §3.1 の「使ってよい素材」の名前
}

export type TextureDef = {
	kind: "Decal" | "Texture",
	image: string, -- UiAssets と同じく "rbxassetid://..."（未アップロードは "rbxassetid://0" で、そのときは貼らない）
	faces: { string }, -- "Front" / "Back" / "Top" / "Bottom" / "Left" / "Right"
	studsPerTile: number?, -- Texture のときだけ
}

export type SkinLook = {
	body: { color: Rgb, material: string },
	decorations: { DecoDef }, -- 元の見た目の飾りは使わない（置きかえる。§3.5）
	textures: { TextureDef }?,
}

ShopCatalog.SkinLooks = {
	skin_ball_neon = {
		body = { color = { 80, 220, 255 }, material = "Neon" },
		decorations = {},
	},
	skin_beach_dot = {
		body = { color = { 245, 245, 245 }, material = "SmoothPlastic" },
		decorations = {
			-- 立方体の角の向き 8 か所。中心は表面（半径 0.5）。0.5 / √3 ≒ 0.2887
			{ shape = "Ball", size = { 0.28, 0.28, 0.28 }, offset = { 0.2887, 0.2887, 0.2887 }, color = { 230, 60, 60 }, material = "SmoothPlastic" },
			-- …残り 7 つ（符号を変える）
		},
	},
	-- …
} :: { [string]: SkinLook }
```

- **表に書いてよい項目はこれだけ。** `transparency` / `reflectance` / `size`（本体の）/ `shape`（本体の）/ `density` などの物理の項目は、**型にも無いし、書いてあったらテストで落とす**（§10.1）。
- キーはスキンの id（`ShopCatalog.Entries` の `category = "Skin"` の id）。カタログのスキン全部に見た目があり、見た目の表のキーは全部カタログにある（テストで確かめる）。
- 大きさ・位置を「本体比」にするのは、`ThrowConfig.Items[*].size` を調整しても、スキンの表を直さなくてよいようにするため。studs になおすのはサーバーの組み立て（§7.3）だけ。

### 3.5 元の見た目の飾りとの関係

| 決めごと | 理由 |
|---|---|
| スキンを付けたら、元の見た目の飾り（`addDecorations`）は**付けない**（置きかえ） | 足すとパーツが増えるうえに、色がまざって見た目がくずれる。パーツ数の最大が今と同じになる（§8） |
| スキンを付けた本体は `Transparency = 0` | §1.2。はねっこの元の 0.25 も、スキンのときは 0 |
| 元の見た目（スキンなし）は、今の `ItemFactory` のまま | 今回の範囲は「スキンを付ける」こと。元の見た目を直すかは §12 #2 |

---

## 4. スキンごとの見た目（数値）【新規提案】

- 数値はすべて本体比（§3.4）。色は RGB。
- 「帯」と書いた物は §3.3 の余白（片側 0.03 studs）を使う（本体比で 1.01〜1.02）。余白 0 に決まったら作り直す（§12 #1）。
- 円柱（`Cylinder`）は X が長さの向き【Roblox の決まり】。「縦の帯」は、うすい円柱（長さ 0.04 くらい）を、中心を通る面に置いたもの。
- 色・素材はオーナーが差しかえてよい（**id は変えない**）。差しかえたらテスト（§10.1）を通して、実機で見え方を確かめる（§10.2）。

### 4.1 ZENII のスキン 11種（economy-and-shop.md §2.2 の見た目の説明を数値にしたもの）

| id | 物 | 本体の色・素材 | 飾り（数） | 帯 |
|---|---|---|---|---|
| `skin_ball_melon` スイカボール | ボール | (60,170,70) `SmoothPlastic` | 濃い緑 (20,90,35) の縦の帯 3本。うすい円柱 size {0.04, 1.01, 1.01}、Y で 0°・60°・120° 回す（3） | ○ |
| `skin_ball_neon` ネオンボール | ボール | (80,220,255) `Neon` | なし（0） | — |
| `skin_ball_planet` わくせい | ボール | (130,70,200) `SmoothPlastic` | 黄土色 (230,190,110) の赤道の帯 1本 size {0.04, 1.01, 1.01}（Z で 90°）、うす紫 (190,160,240) の帯 2本を上下 offset y = ±0.2、size {0.04, 0.926, 0.926}（その高さの球の太さ×1.01）。上下の帯も Z で 90° 回して水平にする（3）。**輪は本体からはみ出せないので、「土星の輪」ではなく「しま模様」に見える** | ○ |
| `skin_bouncer_candy` キャンディ | はねっこ | (255,120,180) `SmoothPlastic` | 白 (250,250,250) の棒 1本: 円柱 size {0.42, 0.12, 0.12}、斜め下（立方体の角の向き）、中心は本体の中心から 0.55。棒の長さは、外形が本体から §3.3 の余白をこえないように、テスト（§10.1）で合わせる（1）＋白い縦の帯 2本（うず。size {0.04, 1.01, 1.01}）（2）。計 3 | ○ |
| `skin_bouncer_mirror` ミラーボール | はねっこ | (200,205,215) `Foil`（`Reflectance` は使わない） | なし（0） | — |
| `skin_beach_dot` 水玉 | ビーチボール | (245,245,245) `SmoothPlastic` | 小さい球 直径 0.28 を斜め 8 か所（§3.3 の置き方）。色は赤 (230,60,60)・青 (50,110,230)・黄 (250,200,40)・緑 (60,180,80) を2つずつ（8） | — |
| `skin_beach_moon` おつきさま | ビーチボール | (250,235,150) `SmoothPlastic` | 灰色 (150,150,150) `Slate` のクレーター: うすい円柱 直径 0.2・厚さ 0.05 を、斜めの表面 4 か所に表面の向きで置く（4） | — |
| `skin_barrel_drum` ドラム缶 | タル | (120,125,130) `Metal` | 濃い灰 (70,72,75) `Metal` の帯 2本: 円柱 size {0.06, 1.02, 1.02}、offset x = ±0.3（2） | ○ |
| `skin_barrel_cake` ロールケーキ | タル | (150,95,50) `Fabric` | 白 (250,245,235) の円 2枚: 円柱 size {0.02, 0.85, 0.85}、offset x = ±0.5（端の面から 0.025 studs だけ出す）（2） | ○ |
| `skin_crate_gift` プレゼント箱 | 木箱 | (210,40,50) `SmoothPlastic` | 黄色 (255,210,40) のリボン 2本: 箱 size {1.02, 1.02, 0.12} と {0.12, 1.02, 1.02}（4つの面をぐるっと回る）（2） | ○ |
| `skin_crate_treasure` たからばこ | 木箱 | (110,70,35) `WoodPlanks` | 金色 (230,180,40) `Foil` の枠 12本（元の枠と同じ位置・太さ 0.07）（12） | ○ |

### 4.2 ネオンナイト 5種（purchase-grant-spec.md §4.1 を数値にしたもの）

| id | 物 | 本体の色・素材 | 飾り（数） | 帯 |
|---|---|---|---|---|
| `skin_ball_neonnight` | ボール | マゼンタ (255,40,200) `Neon` | 黄 (255,230,40) `Neon` の赤道の帯 1本 size {0.04, 1.01, 1.01}（1） | ○ |
| `skin_bouncer_neonnight` | はねっこ | 黄緑 (150,255,60) `Neon` | 白 (255,255,255) `Neon` の小さい球 直径 0.28 を斜め 3 か所（表面）（3） | — |
| `skin_beach_neonnight` | ビーチボール | オレンジ (255,140,30) `Neon` | 水色 (60,220,255) `Neon` の縦の帯 2本（Y で 0°・90°）（2） | ○ |
| `skin_barrel_neonnight` | タル | 紫 (140,50,255) `Neon` | ピンク (255,80,180) `Neon` の帯 2本 size {0.06, 1.02, 1.02}、x = ±0.3（2） | ○ |
| `skin_crate_neonnight` | 木箱 | 青 (40,90,255) `Neon` | 黄 (255,230,40) `Neon` の枠 12本（12） | ○ |

- 【変更提案】purchase-grant-spec.md §4.1 のはねっこは「白い Neon の小さい球を表面に3つ（本体の中に収める）」とある。**本体の中に入れると見えない**ので、§3.3 の「斜めの表面に半分うめる」置き方にする（外形は本体の箱の中）。
- ZENII の「ネオンボール」（水色 Neon、飾りなし）と、ネオンナイト・ボール（マゼンタ＋黄の帯）は、色と帯で見分けられるようにした。

### 4.3 単品限定スキン（案。オーナーが選ぶ）

中身は未定（ui-spec.md §9 #5、release-checklist.md P3）。下の3つは**案**で、どれを売るか・いくつ売るかはオーナーが決める（§12 #4）。

| id（案） | 物 | 名前（案） | 本体の色・素材 | 飾り（数） |
|---|---|---|---|---|
| `skin_ball_golden` | ボール | ゴールデンボール | 金色 (255,195,40) `Foil` | 白 (255,255,255) `Neon` の小さい球（星）直径 0.24 を斜め 4 か所（4） |
| `skin_barrel_dragon` | タル | ドラゴンバレル | 深緑 (30,110,60) `Slate` | 赤 (220,40,30) `Metal` の帯 2本（x = ±0.3、size {0.06, 1.02, 1.02}）＋ 金 (230,180,40) `Foil` の小さい球（うろこの鋲）直径 0.2 を、円柱の外・箱の内側（YZ の斜め 4 か所）（6） |
| `skin_crate_<未定>` | 木箱 | たからばこクレート | 濃い赤 (130,20,30) `Fabric` ＋ 前の面に鍵穴のデカール（画像が要る。§12 #8） | 金 (230,180,40) `Foil` の枠 12本（12） |

#### 4.3.1 決まったスキン: ゴールデンボール【決定 2026-11-12】

オーナーが案1の「ゴールデンボール」に決めた（タイラさんがプロデューサーに任せ、プロデューサーが決定）。これ1種だけを売る。

| 項目 | 値 | メモ |
|---|---|---|
| id | `skin_ball_golden` | Game Pass のキーも同じ id。`neonnight` は入っていない。ZENII のスキンの id と重ならない |
| 物 | ボール | |
| 名前 | ゴールデンボール | ショップの表示名 |
| 本体の色・素材 | 金色 (255,195,40) `Foil` | |
| 飾り | 白 (255,255,255) `Neon` の小さい球（星）直径 0.24 を、斜め 4 か所（本体比。§3.3 の余白の中）（4） | `CanCollide` / `CanQuery` / `CanTouch` は false、`Massless`（§3） |
| Game Pass の id | `GameConfig.Monetization.LimitedSkinPassIds["skin_ball_golden"] = 2088236381`（4852d50） | タイラさんが Creator Dashboard で作った（まだ非売品）。ショップに出るかは `EffectReady.Skin` で決まる（今は false） |
| 値段 | 75 R$ | |
| ショップの説明文 | 「ボールに Robux 限定の金色のスキン（見た目のみ）」 | cf46ed9 で実装 |
| 星の並べ方 | 球の上に均等に散らす（正四面体の向き）。はみ出しは本体の箱（外枠）を基準に測るので、球の表面から出ていてよい（§3.3） | cf46ed9 で実装 |

- Game Pass の id が 0 のあいだは**ショップに出さない**（「準備中」）。テストでは、所持あり・なし・返金の3つの状態で付く・付かないを確かめる（§5.3、§10.1）。
- 名前・色・飾りは `ShopCatalog.SkinLooks`・`ShopCatalog.Entries`・`ShopCatalog.RobuxProducts`・`GameConfig.Monetization.LimitedSkinPassIds` の4か所だけに書く（コードに id を直接書かない）。
- ドラゴンバレルとたからばこクレートは今は作らない。あとで売るなら、同じ形の行を足す。

- **注意（名前と見た目の重なり）:** ZENII のスキンに、すでに「たからばこ」（`skin_crate_treasure`、茶色＋金の枠、1,200 ZENII）がある。75 R$ の「たからばこクレート」と名前も見た目も近いと、どちらかを買った人が損をした気持ちになる。**名前か見た目を大きく変えるか、別の案にするかをオーナーが決める**（§12 #4）。id は `skin_crate_treasure` と別にする（例: `skin_crate_royal`）。
- id の決まり【既存 purchase-grant-spec.md §4.7】: `skin_<物>_<名前>`。`neonnight` は使わない。
- 入れ方（release-checklist.md P4 の中身）: `ShopCatalog.Entries` に `limited(id, 物, 名前, id)`（Game Pass のキー = スキンの id）、`ShopCatalog.RobuxProducts` に1つずつ（`kind = "GamePass"`, `group = "Limited"`, `priceRobux = 75`）、`GameConfig.Monetization.LimitedSkinPassIds[id]`、`MonetizationService` の `PASS_IDS` / `PASS_KEYS` にキーを足す。所持の確認・装備・付けるときの確認は、ネオンスキンセットと**同じしくみ**（§5）。

---

## 5. 所持の確認

### 5.1 2回確かめる

| いつ | どこで | 何を見る | 持っていなければ |
|---|---|---|---|
| 装備するとき【既存】 | `ShopService.onEquip` → `ShopLogic.canEquip` | ZENII のスキン: `profile.owned`。Game Pass のスキン: その Game Pass の3状態 | `not_owned` / `checking`（装備しない） |
| **付けるとき（投げるたび）【新規提案】** | `CosmeticService.skinFor(player, itemId)`（§7） | 下の §5.2 | 元の見た目で投げる（**保存した装備は消さない**） |

- 付けるときにもう一度見る理由: ① Game Pass は返金で持たなくなることがある、② `Unknown` のあいだに装備の値だけ残っていることがある、③ 保存データがおかしくても（`equippedSkins` に別の物の id など）変な見た目にしない。

### 5.2 付けるときの判定（純関数 `CosmeticLogic.resolveSkin`）

上から順に見て、どれかに当てはまったら**元の見た目**（nil）。

| 順 | 条件 | 結果 |
|---|---|---|
| 1 | `GameConfig.Cosmetic.ApplySkins == false`（緊急停止。§9.3） | 元の見た目 |
| 2 | プロフィールが使えない（`SessionDataService.get` が nil。読み込み中・失敗） | 元の見た目 |
| 3 | `profile.equippedSkins[itemId]` が無い | 元の見た目 |
| 4 | その id がカタログに無い・`category ~= "Skin"`・`targetItemId ~= itemId` | 元の見た目 |
| 5 | 持っていない（`ShopLogic.isOwned(profile, entry, passes)` が false） | 元の見た目 |
| 6 | `ShopCatalog.SkinLooks[id]` が無い | 元の見た目（警告ログを1回） |
| 7 | 上のどれでもない | そのスキンの id |

- 3〜5 は【既存】`ShopLogic.equippedState(profile, passes).skins[itemId]` と同じ判定なので、それを使う（判定を2か所に書かない）。
- `passes` は【既存】`ShopLogic.passesFromStates(MonetizationService.passStates(player))`（`Owned` のときだけ true）。**`Unknown` と `NotOwned` はどちらも「持っていない」になり、元の見た目。** `passStates` は待たない（`Unknown` なら裏で確認を始めるだけ）ので、投げる処理の中で呼んでよい。
- `EffectReady.Skin` は**見ない**。`EffectReady` は「ショップで売るか」の印で、付けるかどうかは `ApplySkins` で決める（§6.1）。

### 5.3 ネオンスキンセット・単品限定スキン（Game Pass）の状態ごと

| 状態 | 装備【既存】 | 投げた物の見た目 | 保存した装備 |
|---|---|---|---|
| `Owned` | できる | そのスキン | そのまま |
| `Unknown`（確認中・確認失敗） | `checking` | **元の見た目** | 消さない（確認できたら次に投げた物から付く） |
| `NotOwned`（持っていない・仮 ID） | `not_owned` | 元の見た目 | 消さない |

### 5.4 返金で Game Pass を失ったとき

| 項目 | 決めごと |
|---|---|
| 分かるのはいつ | 次に入ったとき（入室時の `UserOwnsGamePassAsync` が false → `NotOwned`）。同じセッションのあいだは、一度 `Owned` になったら遅れて来た false で消さない【既存 `mergePassCheck`】ので、そのセッションの終わりまでは見た目が残る。**【決定 2026-11-12】監査（ba18b77【低】）で指摘されたが、このままでよい。入り直すまでネオンが付いたままでも直さない**（プロデューサー） |
| 見た目 | `NotOwned` になったら、§5.2 の 5 で**元の見た目**に戻る |
| 保存した装備 | **消さない**（案）。消さなくても付けるときに確かめるので見た目は戻る。もう一度買ったら、装備し直さなくても元に戻る。ショップのカードも【既存】`equippedState` が外して出す（§12 #10） |
| ZENII のスキン | 返金という仕組みが無い（ZENII で買った物は `owned` に残る）。何もしない |
| ZENII パックの返金 | スキンには関係しない（purchase-grant-spec.md §12.1。買った物も取り上げない） |

---

## 6. EffectReady との関係（ショップに出す手順）・カード5の文言

### 6.1 2つの印の役わり

| 印 | 役わり | 今 | CosmeticService ができたら |
|---|---|---|---|
| `GameConfig.Shop.EffectReady.Skin`【既存】 | スキンとネオンスキンセットを**ショップに出す・ZENII で売る** | false | true |
| `GameConfig.Cosmetic.ApplySkins`【新規提案】 | 投げた物に**スキンを付ける** | （無い） | true。何か問題が出たときに false にすると、全員元の見た目にもどる（緊急停止） |
| `ShopCatalog.RobuxProducts.neon_set.granted`【既存】 | ネオンスキンセットの購入画面を出してよいか（本物の ID も要る） | false | true（ID が 0 のあいだは「準備中」のまま） |

- `EffectReady.Skin = false` のときも、スキンは付ける（`ApplySkins = true` なら）。8f99b69 より前にスキンを買った人は、隠しているあいだも自分のスキンが見える。

### 6.2 ショップに出す手順

| 順 | やること | 確かめること |
|---|---|---|
| 1 | §7 の実装（`ApplySkins = true`、`EffectReady.Skin = false` のまま）。Lune テスト（§10.1）が通る | `lune run tests/run` が全部通る |
| 2 | Studio で手の確認（§10.2）。ZENII のスキンを試すときは、Studio の中だけ `EffectReady.Skin = true` にして買う（**コミットしない**）。`EffectReady.Skin = false` だと `ShopPurchase` が `not_for_sale` で買えないため | §10.2 が全部よい |
| 3 | `EffectReady.Skin = true` にする（スキンだけ。`Landing` / `Emote` は false のまま） | **同じコミットでテストを直す:** `tests/shop_listing_spec.luau` の「I5: 今の設定」は `HIDDEN = { "Skin", "Landing", "Emote" }` が全部 false であることを確かめているので、`Skin` を外して「Skin は true」を足す |
| 4 | `neon_set.granted = true` | **同じコミットでテストを直す:** `tests/purchase_spec.luau:841` が `neon.granted == false` を確かめている。ID が 0 のあいだは「準備中」で売られないことを確かめる形に変える |
| 5 | カード5の文言を合わせる（§6.3、release-checklist.md I10） | ショップの中身と文言が合っている |
| 6 | ネオンスキンセットの本物の ID を入れる（release-checklist.md P1・P5・P7。テスト購入 T8 のあと） | Studio のテスト購入で、買う → `Owned` → 装備 → 投げた物がネオン |
| 7 | 単品限定スキン（オーナーが選んだあと。P3・P4） | §4.3 |
| 8 | 実機で見え方（release-checklist.md T9 を全スキンに広げる） | §10.2 #10 |

- 手順 3 で変わること【既存のコードの動き】: スキンタブが出る、ネオンスキンセットのカードが出る（ID 0 なので「準備中」）、結果画面の「もうすぐ買える」（`ShopLogic.nextTarget`）にスキンが出るようになる。

### 6.3 カード5の文言（release-checklist.md I10）

今のカード5（`TutorialText`、tutorial-spec.md §4.2）は「ショップで スキンや エフェクトが 買えるよ。」。手順 3 のあとも着地エフェクト（I3）はまだ隠れているので、**「エフェクト」の部分がショップの中身と合わない。**

| ショップに出ている物（`EffectReady`） | カード5の2行目【変更提案】 |
|---|---|
| Skin だけ true（この文書のあと） | 「ショップで スキンが 買えるよ。」 |
| Skin と Landing が true（I3 のあと） | 「ショップで スキンや エフェクトが 買えるよ。」（今の文言） |
| Skin が false（今） | 今のまま（I10 の未解決。この文書の範囲外。手順 5 までに上の形にする） |

- 作り方の案: `TutorialText` がカード5の2行目を `GameConfig.Shop.EffectReady` から選ぶ（文言の表に3つ持つ）。設定を変えれば文言も自動で合う。数字を Config から作る tutorial-spec.md §4.1 の考え方と同じ。
- 「見た目だけ かわるよ。強さは おなじだよ。」（小さい文字）は**そのまま**。
- 文言の変更は tutorial-spec.md §4.2 も直す必要がある（この文書では直さない。§12 #6）。

---

## 7. モジュールの分け方

### 7.1 クライアント

**MVP では、クライアントのコードは要らない。** サーバーが作った Part と飾りは、Roblox が全員に同じ形で送る（複製）。

- ショップの 3D プレビュー（ViewportFrame）を作るなら、クライアントでも同じ見た目を組み立てる必要がある。そのときは §7.3 の「組み立て」を `src/shared` に移せば同じコードを使える。作るかどうかは §12 #5。

### 7.2 純Luau（src/shared。Roblox API を使わない。Lune でテスト）

| モジュール・関数 | 種類 | 中身 |
|---|---|---|
| `ShopCatalog.SkinLooks` | 【変更提案】データ | §3.4 の表（§4 の数値） |
| `ShopCatalog.AllowedMaterials` | 【変更提案】データ | §3.1 の素材の名前の一覧 |
| `CosmeticLogic.resolveSkin(profile, itemId, passes, applySkins?) -> string?` | 【新規提案】 | §5.2。`applySkins` は省略で `GameConfig.Cosmetic.ApplySkins` |
| `CosmeticLogic.lookFor(skinId) -> SkinLook?` | 【新規提案】 | 表を引くだけ |
| `CosmeticLogic.decorationExtent(deco) -> { number }` | 【新規提案】 | 回したあとの外形の半分の大きさ（本体比）。`|offset_i| + Σ_j |R_ij| × size_j / 2`（R は `CFrame.Angles` と同じ回転） |
| `CosmeticLogic.validateLook(look, item, config?) -> (boolean, { string })` | 【新規提案】 | 項目が許可したものだけ、素材がリストにある、色が 0〜255 の整数、Ball の飾りは3つ同じ大きさ、飾りが §3.3 の範囲（`item.size` で studs になおして余白を見る）、飾りの数・テクスチャの数が上限以下、テクスチャは球に貼らない。だめな理由を全部返す |
| `CosmeticLogic.templateKey(itemId, skinId?) -> string` | 【新規提案】 | 使い回しの型のキー（`"Ball|skin_ball_neon"`、スキンなしは `"Ball|"`） |

### 7.3 サーバー（src/server）

| モジュール | 種類 | 中身 |
|---|---|---|
| `CosmeticService.luau` | 【新規提案】 | `start()`: 全スキンを `validateLook` で確かめる（だめなスキンは警告して「付けない」に入れる。Studio ではエラーで止める）。`skinFor(player, itemId) -> string?`: §5.2（`SessionDataService.get`、`MonetizationService.passStates`）。`makeProjectile(item, cframe, skinId?) -> Part`: 型（§8.2）を `Clone` して位置を合わせて返す。`buildFor(player, item, cframe) -> Part`: ThrowService に渡す関数。`skinFor` で付けるスキンを決め（`GameConfig.Cosmetic.ApplySkins` が false なら nil）、`makeProjectile` を呼ぶ。下の流れの図の入口。**どれも待たない（yield しない）** |
| `ItemFactory.luau` | 【変更提案】 | 本体を作る `makeBody` と、元の飾り `addDecorations` を外から呼べるようにする（`ItemFactory.makeBody` / `ItemFactory.addDefaultDecorations`）。`makeDecoration` に色・素材を渡せるのは今のまま。`makePickup` は変えない |
| `ThrowService.luau` | 【変更提案】 | `ItemFactory.makeProjectile(item, cf)` の所を、`projectileBuilder(player, item, cf)` に変える。`ThrowService.setProjectileBuilder(fn)` で外から入れる（今の `setGate` と同じ形。入っていなければ今の `ItemFactory.makeProjectile`）。そのあとの `CollisionGroup`・属性・`Parent`・`SetNetworkOwner`・速度・`HitService.track` は**今のまま**（スキンの処理の外） |
| `init.server.luau` | 【変更提案】 | `MonetizationService.start()` のあとに `CosmeticService.start()`、`ThrowService.setProjectileBuilder(CosmeticService.buildFor)` |

- ThrowService が CosmeticService を直接 require しないのは、投げる処理を保存データ・Game Pass のコードから切りはなしておくため（`RewardService.setMultiplierProvider` と同じ考え方）。
- 組み立ての流れ（サーバー）:

```
ThrowService.onRelease（今の確認はぜんぶ今のまま）
  → skinId = CosmeticService.skinFor(player, item.id)        -- 表を引くだけ。待たない
  → part = CosmeticService.makeProjectile(item, cframe, skinId)
        型 = cache[templateKey] or 作る（makeBody → 色・素材・Transparency=0 → 飾り・テクスチャ）
        part = 型:Clone(); part:PivotTo(cframe)              -- 飾りもいっしょに動く
  → part:SetAttribute("SkinId", skinId or "")                -- §9.2
  → （ここから今のまま）CollisionGroup / OwnerUserId / ItemId / Parent / SetNetworkOwner / 速度 / HitService.track / Debris
```

- 本体の `Size`・`Shape`・`CustomPhysicalProperties` は `makeBody` が `ThrowConfig` から入れた値のまま。**CosmeticService は書きかえない。** 組み立てたあと、Studio では `Size` と `CustomPhysicalProperties` が元の見た目と同じか `assert` で確かめる（本番では確かめない）。

---

## 8. 性能（パーツ数・使い回し・ストリーミング）

### 8.1 上限

| 項目 | 上限（仮） | 理由 |
|---|---|---|
| 1スキンの飾りパーツ | **12**（`GameConfig.Cosmetic.MaxDecorations`）。できれば 6 以下 | 今の元の見た目の木箱が 12本。スキンは元の飾りを**置きかえる**（§3.5）ので、1つの投げた物のパーツ数の最大は今と同じ（本体1＋飾り12） |
| 1スキンのテクスチャ/デカール | **2**（`MaxTextures`） | 画像の読み込みを増やしすぎない |
| サーバー全体 | 8人 × 同時5個（`MaxProjectilesPerPlayer`）× 13 = 520 パーツが最大。今と同じ | 増えない |

### 8.2 使い回し

| 方法 | 決めごと |
|---|---|
| 型（テンプレート）を使い回す | 物とスキンの組み合わせごとに、最初に投げたときに1つ作って `cache[templateKey]` に覚える（`Parent = nil`）。2回目からは `Clone` だけ。`Instance.new` を飾りの数だけくり返すより軽い。組み合わせは最大でも 5物 × (スキン数＋1) ≒ 25 くらい |
| 投げた物そのものは使い回さない（プールしない） | 今のコードは `Debris` で消し、`Destroying` で同時数（`releaseProjectile`）と `HitService` の追跡を外している。使い回すとこれを全部変えることになり、バグのもとになる |
| 見た目の確かめ（`validateLook`） | `start()` で1回だけ。投げるたびにはしない |

### 8.3 ストリーミング

| 項目 | 決めごと |
|---|---|
| 今の設定 | `Workspace.StreamingEnabled` はプレイスのファイルの設定で、リポジトリには無い（**要確認**。§12 #7） |
| オンでも困らない作りにする | 見た目はサーバーが決めて、クライアントは飾りを読まない。飾りが少し遅れて届いても、当たり判定・点数には関係ない（どれもサーバーの本体だけで決める） |
| 届かない心配 | アリーナは約 140 studs 四方で、ストリーミングの標準の範囲（数百 studs）より小さいので、アリーナの中の投げた物はふつう全部届く。投げた物は 8 秒で消える |
| 飾りの届き方 | 飾りは本体の子で、`Weld` でつながっているので本体といっしょに届く想定。オンにする場合は、遠くから投げた物の飾りが欠けないかを手で確かめる（§10.2 #9） |

---

## 9. Remote・属性・設定・保存データ

### 9.1 Remote

**新しい Remote は作らない。** レート制限の追加もいらない。

- 装備は【既存】`ShopEquip`、装備の結果は【既存】`ProfileUpdated(reason="equip")`。
- 見た目は Part の複製で全員に届く。

### 9.2 属性

| 属性 | どこ | 中身 | 使い方 |
|---|---|---|---|
| `SkinId`【新規提案】 | 投げた物の本体 | 付けたスキンの id。元の見た目は `""` | 表示・判定には**使わない**。調べるとき（Studio のエクスプローラーで見る）用。あとで命中のエフェクトの色をスキンに合わせるときにも使える |

- Player の属性は足さない（装備は `ProfileUpdated` で届いている）。

### 9.3 GameConfig に足す値【新規提案】（すべて（仮））

```lua
GameConfig.Cosmetic = {
	ApplySkins = true, -- false にすると全員元の見た目（緊急停止）。ショップに出すかは Shop.EffectReady.Skin
	DecorationMargin = 0.03, -- 飾りが本体の箱から、片側にはみ出してよい studs（ちらつき防止。§3.3。オーナー決定待ち §12 #1）
	MaxDecorations = 12, -- 1スキンの飾りパーツの上限（§8.1）
	MaxTextures = 2, -- 1スキンのテクスチャ/デカールの上限
}
```

### 9.4 保存データ

**保存データは変えない。版も 4 のまま。**

| 使う項目 | 中身 |
|---|---|
| `equippedSkins`【既存 v4】 | 物ごとの装備。読むだけ |
| `owned`【既存 v4】 | ZENII で買ったスキン。読むだけ |
| Game Pass の所持 | 保存しない【既存の決定 purchase-grant-spec.md §4.3】 |

- スキンを付けた記録・付けた回数などは保存しない。

---

## 10. テスト

### 10.1 Lune テスト（`tests/cosmetic_spec.luau`【新規提案】、`tests/run.luau` に足す）

**見た目の表（economy-and-shop.md §6、release-checklist.md I2）**
- [ ] `ShopCatalog.Entries` の `category = "Skin"` の id 全部に `SkinLooks` がある。`SkinLooks` のキーは全部カタログのスキン
- [ ] `SkinLooks` の項目が許可したものだけ（本体: `color` / `material`、飾り: `shape` / `size` / `offset` / `rotation` / `color` / `material`、テクスチャ: `kind` / `image` / `faces` / `studsPerTile`）。`transparency` / `reflectance` / 本体の `size` / `shape` / `density` / `friction` / `elasticity` などがあると落ちる
- [ ] 素材が `AllowedMaterials` の中だけ（`Glass` / `ForceField` は入っていない）
- [ ] 色が 0〜255 の整数3つ
- [ ] Ball の飾りは `size` の3つが同じ。`shape` は `Ball` / `Block` / `Cylinder` だけ
- [ ] 全スキンの全部の飾りで、`decorationExtent × item.size` が `item.size / 2 + DecorationMargin` 以下（物ごとに `ThrowConfig.Items` の大きさで）
- [ ] `DecorationMargin = 0` のときに落ちるスキンの一覧が、§4 で「帯 ○」の物と同じ（余白 0 に決まったときに直す物がすぐ分かる）
- [ ] `decorationExtent`: 回していない箱、Y で 90° 回した円柱、斜めの球（§3.3 の例 0.2887 + 0.14）の値が手計算と合う
- [ ] 飾りの数が `MaxDecorations` 以下、テクスチャが `MaxTextures` 以下。球の物（Ball / Bouncer / BeachBall）にテクスチャが無い
- [ ] わざと悪い見た目（透明度あり・はみ出し・知らない素材・飾り 13 個）を `validateLook` に渡すと false で、理由が全部返る

**付けるときの判定（`resolveSkin`）**
- [ ] プロフィールが nil → nil
- [ ] 装備なし → nil
- [ ] ZENII のスキンを持っていて装備 → その id
- [ ] 装備の値はあるが `owned` に無い（データがおかしい）→ nil
- [ ] 装備の値が別の物のスキン（`equippedSkins.Ball = "skin_crate_gift"`）・知らない id・着地エフェクトの id → nil
- [ ] ネオンスキン: `passes.neon_set = true` → id、`false` → nil、キーなし（`Unknown` を `passesFromStates` に通したもの）→ nil
- [ ] 返金: `neon_set` が true → false になったら nil。**そのあとも `profile.equippedSkins` の値は消えていない**
- [ ] `applySkins = false` → いつも nil
- [ ] `EffectReady.Skin` が true でも false でも結果が同じ（`Harness.withEffectReady` で両方）
- [ ] `resolveSkin` が `ShopLogic.equippedState(...).skins[itemId]` と同じ答え（全スキン × 持っている/持っていない で総当たり）

**ほかとの関係**
- [ ] ネオンの5つの id と単品限定スキンの id が重ならない。単品の id に `neonnight` が入っていない。単品の id が ZENII のスキンの id（`skin_crate_treasure` など）と重ならない
- [ ] `templateKey` が物とスキンの組み合わせごとにちがう
- [ ] `ProfileLogic.Version` が 4 のまま、`ProfileLogic.new()` の項目が増えていない
- [ ] `ThrowConfig.Items` と `GameConfig.ItemRules` の値が変わっていない（スキンの表から強さが変わらない。今の値を書いておいて比べる）
- [ ] §6.2 手順 3・4 で直すテスト（`shop_listing_spec` の「I5: 今の設定」、`purchase_spec.luau:841`）を、新しい設定に合わせて直したあとも全部通る

### 10.2 手で確かめること（Studio・実機。Lune ではできない）

| # | 確かめること | どこで |
|---|---|---|
| 1 | 5つの物 × 全スキンを装備して投げ、§4 の見た目になる。飾りがちらつかない | Studio |
| 2 | スキンを付けた物と元の物で、本体の `Size`・`Shape`・`CustomPhysicalProperties`・`AssemblyMass`・`CollisionGroup` が同じ（コマンドバーで2つ並べて表示） | Studio |
| 3 | `Material` を `Neon` / `Foil` / `Metal` にしても、はね方・ころがり方・飛ぶ距離が元の物と同じ（同じ方向・同じ長押しで10回ずつ投げて比べる） | Studio |
| 4 | 当てたときのふっとび方・点数が元の物と同じ。飾りに当たっても当たり判定にならない（飾りだけがかすった位置に人を立たせる） | Studio（ローカルサーバー2人） |
| 5 | 2人目・3人目の画面でも、投げた人のスキンが同じに見える。床の物はいつも元の見た目 | ローカルサーバー3人 |
| 6 | ネオンスキン: テスト購入で `Owned` → 装備 → 投げるとネオン。`NeonSetPassId` を持っていない Game Pass の番号にして入り直す（返金のかわり）→ 元の見た目、ショップでも装備が外れて見える。もう一度持っている番号に戻すと、装備し直さなくてもネオンに戻る | Studio |
| 7 | データの読み込み中・失敗中に投げると元の見た目 | Studio（読み込みを止める） |
| 8 | 8人 × 5個 × 木箱のスキン（飾り 12）を一気に投げても、サーバーの Heartbeat・クライアントのフレームが元の見た目のときと同じくらい（MicroProfiler） | ローカルサーバー8人 |
| 9 | （ストリーミングがオンなら）アリーナの端から端へ投げても飾りが欠けない | 実機 |
| 10 | **全スキンが、アリーナの床・空・壁にまぎれない（スマホでも）**。release-checklist.md T9 はネオンスキンだけだが、全スキンに広げる | 実機（スマホ・PC） |
| 11 | `ApplySkins = false` にすると、次に投げた物から全員元の見た目 | Studio |
| 12 | ショップのスキンの説明に「見た目だけ変わります。性能は同じです」が出る【既存 ui-spec.md §8 #18】 | Studio |

---

## 11. 実装の順番

1. §12 #1（余白）を決める。決まるまでは `DecorationMargin = 0.03` で作る
2. `GameConfig.Cosmetic`、`ShopCatalog.SkinLooks` / `AllowedMaterials`、`CosmeticLogic`。**Lune テスト（§10.1）を先に書く**
3. `ItemFactory` の分け方、`CosmeticService`（型の使い回しつき）、`ThrowService.setProjectileBuilder`、`init.server.luau`
4. Studio で §10.2 #1〜#8・#11（`EffectReady.Skin` は Studio の中だけ true にして試す。コミットしない）
5. `EffectReady.Skin = true` ＋ `shop_listing_spec` を直す（§6.2 手順 3）
6. `neon_set.granted = true` ＋ `purchase_spec.luau:841` を直す（手順 4）
7. カード5の文言（§6.3、I10）
8. 単品限定スキン（オーナーが選んだあと。§4.3、P3・P4）
9. 公開前: 本物の ID（P1・P5）、テスト購入（T8）、実機の見え方（§10.2 #9・#10、T9）

---

## 12. 未決事項

| # | 項目 | この文書の案 | 決める人 |
|---|---|---|---|
| 1 | 「飾りは本体の 100% 以内」の測り方 | **【決定 2026-11-12】片側 0.03 studs まで認める（`DecorationMargin = 0.03`）。「100% 以内」はこの余白込みで読む。** 本体の箱から片側 0.03 studs まではよい（ちらつき防止）。余白 0 だと、帯・輪・枠（§4.1・§4.2 の「帯 ○」の 11 種と、§4.3 の案 2 つ）は作れない（球の中にかくれる・面とちらつく）。economy-and-shop.md §1.2 の読み方が変わるので、オーナーの決定が要る | オーナー |
| 2 | 元の見た目のはねっこの `Transparency = 0.25` と、元の飾りの 101〜102% | **【決定 2026-11-12】元のはねっこは 0.25 のまま。スキンを付けたときだけ 0。そろえるかは公開後に実機で見て決める。** スキンの範囲外なので今は変えない。スキンを付けたはねっこは 0 になり、元より見えやすくなる（投げた人が有利になる向きではない）。そろえるなら、元のはねっこを不透明にして、中の白い球を斜めの白い小さい球に変える | プロデューサー |
| 3 | §4 のスキンの色・素材の数値 | 案のとおり。差しかえてよい（id は変えない）。差しかえたら §10.1 と §10.2 #10 をやり直す | オーナー |
| 4 | 単品限定スキンの中身（ゴールデンボール／ドラゴンバレル／たからばこクレートから選ぶ・数） | **【決定 2026-11-12】ゴールデンボール 1種（§4.3.1）。** §4.3 の案。**「たからばこクレート」は ZENII の「たからばこ」と名前・見た目が近い**ので、変えるか別の案にする | オーナー |
| 5 | ショップの 3D プレビュー（ViewportFrame）を MVP で作るか | 今は物の絵と名前だけで、3,000 ZENII の「わくせい」も見ないで買うことになる。作るなら組み立てを `src/shared` に移す（§7.1）。作らない場合は、装備 → Waiting で試し投げして確かめられる | プロデューサー |
| 6 | カード5の2行目（Skin だけ出たとき「ショップで スキンが 買えるよ。」） | §6.3。tutorial-spec.md §4.2 も直す | プランナー案／プロデューサー |
| 7 | `Workspace.StreamingEnabled` がオンかオフか | リポジトリでは分からない。Studio で確かめて、オンなら §10.2 #9 をやる | スクリプター（要確認） |
| 8 | テクスチャ/デカール（画像）を使うか | MVP のスキンは画像なしで作れる（§4.1・§4.2）。たからばこクレートの鍵穴だけ画像が要る。使うならアップロードと審査が要る（release-checklist.md A1・A2 と同じ） | オーナー |
| 9 | 緊急停止の `ApplySkins` を置くか | 置く（コード1行で全員元に戻せる） | 開発 |
| 10 | 返金で Game Pass を失ったとき、保存した装備を消すか | 消さない（§5.4）。付けるときに確かめるので見た目は戻る | プロデューサー |
| 11 | 命中・場外のエフェクトの色をスキンに合わせるか | MVP ではしない（`SkinId` 属性だけ用意しておく。§9.2） | プロデューサー |
