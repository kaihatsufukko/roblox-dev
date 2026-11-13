--!strict
-- ゲーム全体の数値（docs/game-spec.md §10.2）。純Luau（Roblox API不使用）。
-- サーバー・クライアントで同じ値を読む。クライアントは表示用にだけ使う。
-- 値は spec の「初期値（要プレイテスト調整）」。「未決」と書いた項目は仮の値。

local GameConfig = {}

export type Phase = "Waiting" | "Intermission" | "Countdown" | "Playing" | "Results"

-- §3 ラウンド進行
GameConfig.Round = {
	MinPlayers = 2, -- Studio で1人テストするときは 1 にする
	MaxPlayers = 8, -- 未決 §12 #4（現在の案 8）
	IntermissionTime = 12,
	IntermissionFullTime = 5, -- MaxPlayers そろったら残りをこの秒数に短縮
	CountdownTime = 3,
	RoundTime = 75, -- 未決 §12 #3（60〜90 で調整）
	ResultsTime = 8,
	LastSpurtTime = 10,
	LateJoinMinRemaining = 30, -- Playing の残りがこれ以上なら即参戦
}

-- §5.4 / §5.5 アリーナ（確定値。スクリプターが Studio で実測、プロデューサー承認）
-- このプレイスに Workspace.Arena は無く、床は地形（平らな広場、X -540〜-265 / Z -100〜210）。
-- 既定は下の確定値。Workspace に WorkspaceName のインスタンス（Model か BasePart）があるときだけ、
-- その外形（GetBoundingBox）から中心・大きさ・床の高さを読む（読み取りのみ）。
GameConfig.Arena = {
	WorkspaceName = "Arena", -- 存在すれば使う（このプレイスには無い）
	Center = { x = -363, y = 9.2, z = 73 }, -- 中央台 OB_BallPlatform_a の位置（台の上面 Y=12.0）
	HalfSize = 70, -- 一辺 140 stud の正方形（Center ± 70、水平）
	FloorY = 9.2,
	KillYOffset = -30, -- KillY = FloorY + KillYOffset = -20.8
	OutOfBoundsMargin = 40, -- 床の端（Center ± HalfSize）から水平に 40 stud 以上外で場外
	-- 投げるときのキャラ（HumanoidRootPart）の高さの許容範囲（§11 投げる位置のチェック）
	ThrowMinYBelowFloor = 5, -- FloorY − 5 より下では投げられない
	ThrowMaxYAboveFloor = 25, -- FloorY + 25 より上では投げられない（ジャンプ・歩きボヨン（約9 stud）は十分下）
	-- 出現位置は「中心からの相対座標」を、アリーナの半分の大きさ（HalfSize）に対する割合（-1..1）で書く。
	-- HalfSize=70 なら 0.7 = 49 stud。すべて Center ± HalfSize の内側（tests/config_spec で確認）。
	-- プレイヤーの出現位置（Countdown のテレポート、場外後のリスポーン）
	SpawnPoints = {
		{ x = 0.7, z = 0 },
		{ x = 0.5, z = 0.5 },
		{ x = 0, z = 0.7 },
		{ x = -0.5, z = 0.5 },
		{ x = -0.7, z = 0 },
		{ x = -0.5, z = -0.5 },
		{ x = 0, z = -0.7 },
		{ x = 0.5, z = -0.5 },
	},
	-- アイテムの出現ポイント（§4.4: 8か所）
	ItemSpawnPoints = {
		{ x = 0.3, z = 0 },
		{ x = 0, z = 0.3 },
		{ x = -0.3, z = 0 },
		{ x = 0, z = -0.3 },
		{ x = 0.6, z = 0.6 },
		{ x = -0.6, z = 0.6 },
		{ x = -0.6, z = -0.6 },
		{ x = 0.6, z = -0.6 },
	},
	SpawnHeight = 3, -- 床面からこの高さに出す
}

-- §5 ふっとばし
GameConfig.Hit = {
	RagdollInvulnAfter = 1.0, -- 起き上がり後の無敵
	SpawnProtection = 2.0, -- リスポーン・途中参加の出現保護（自分が投げたら解除）
	DistanceMeasureTimeout = 3.0, -- 被弾からこの秒数で距離計測を打ち切る
	RingOutCreditWindow = 6.0, -- 被弾からこの秒数以内の場外は当てた人のもの
	RespawnDelay = 2.0, -- 場外からテレポートまで
	MinKnockbackFactor = 0.3,
}

export type ItemRule = {
	knockback: number, -- 水平 (studs/s)
	upward: number, -- 上向き (studs/s)
	ragdollTime: number, -- 秒
	maxVictims: number, -- 1つの投射物で当てられる人数
	usesPerPickup: number?, -- 拾ったときの回数（nil = 常備・無制限）
	spawnWeight: number, -- 出現の重み（0 = 出現しない）
	castShape: "Sphere" | "Block", -- 命中判定の形（§5.1）
}

-- §7.2（ItemDef 以外のパラメータ）
GameConfig.ItemRules = {
	Ball = {
		knockback = 55,
		upward = 30,
		ragdollTime = 1.2,
		maxVictims = 1,
		usesPerPickup = nil,
		spawnWeight = 0,
		castShape = "Sphere",
	},
	Bouncer = {
		knockback = 35,
		upward = 25,
		ragdollTime = 0.8,
		maxVictims = 2,
		usesPerPickup = 3,
		spawnWeight = 30,
		castShape = "Sphere",
	},
	BeachBall = {
		knockback = 30,
		upward = 45,
		ragdollTime = 1.0,
		maxVictims = 1,
		usesPerPickup = 3,
		spawnWeight = 30,
		castShape = "Sphere",
	},
	Barrel = {
		knockback = 60,
		upward = 20,
		ragdollTime = 1.4,
		maxVictims = 3,
		usesPerPickup = 2,
		spawnWeight = 20,
		castShape = "Block",
	},
	Crate = {
		knockback = 90,
		upward = 40,
		ragdollTime = 1.8,
		maxVictims = 1,
		usesPerPickup = 2,
		spawnWeight = 20,
		castShape = "Block",
	},
} :: { [string]: ItemRule }

-- §4.4 アイテムの出現
GameConfig.ItemSpawn = {
	PointCount = 8,
	InitialCount = 3,
	-- 人数 -> 通常間隔（途中は線形補間、0.5秒単位に丸め）
	IntervalByPlayers = {
		{ players = 2, interval = 8 },
		{ players = 4, interval = 6 },
		{ players = 8, interval = 4 },
	},
	IntervalRounding = 0.5,
	LastSpurtFactor = 0.5,
	MaxOnField = 5,
	Lifetime = 20,
	PickupRadius = 6,
}

-- §6 点数
GameConfig.Score = {
	Hit = 10,
	-- 下限が大きい順。distance >= min なら points
	DistanceTiers = {
		{ min = 50, points = 50, label = "ホームラン!" },
		{ min = 35, points = 35, label = "グレート!" },
		{ min = 20, points = 20, label = "グッド!" },
		{ min = 10, points = 10, label = "ナイス!" },
	},
	RingOut = 75,
	SelfFall = -20,
	SameTargetWindow = 10,
	SameTargetFactors = { 1.0, 0.5, 0.25 }, -- 1回目, 2回目, 3回目以降
	-- 2人戦だけ（§6.3 / §6.5 確定）: 窓 5秒、2回目以降 ×0.75（以後下げない）
	TwoPlayerSameTargetWindow = 5,
	TwoPlayerSameTargetFactors = { 1.0, 0.75 },
	IdleTime = 20,
	IdleMoveThreshold = 0.5, -- この距離 (studs) 以上動いたら「入力あり」とみなす（サーバー観測）
}

-- §6.3 コンボ
GameConfig.Combo = {
	Window = 3.0,
	Multipliers = { 1.0, 1.2, 1.4, 1.7, 2.0 }, -- 5以上は最後の値
	-- 2人戦だけ（確定 §12 #17）: 減衰したヒットもコンボに数え、倍率の上限は ×1.5（窓は 3.0秒のまま）
	TwoPlayerCount = 2, -- 参加者がちょうどこの人数のときだけ 2人戦ルール
	TwoPlayerMaxMultiplier = 1.5,
}

-- §8 ギミック
GameConfig.Gimmick = {
	BouncePad = {
		Count = 4,
		RadiusFraction = 0.5, -- アリーナ半径の 50% の位置に 90° ずつ
		Diameter = 8,
		Thickness = 1,
		Launch = 120,
		WalkLaunch = 60,
		ProjectileBoost = 30, -- 投射物が当たったとき足す上向き速度
		Points = 20,
		PointCooldown = 3, -- 打ち上げのクールダウン（パッドごと）
	},
	Target = {
		Enabled = true,
		Points = 30,
		FirstDelay = 5, -- Playing 開始からの秒数
		Respawn = 8,
		MinHeight = 8,
		MaxHeight = 15,
		AreaFraction = 0.7, -- アリーナ半径のこの割合の内側に出す
		Diameter = 6,
	},
}

-- §9 報酬（ZENII）
GameConfig.Reward = {
	Participation = 10,
	ParticipationMin = 3,
	ParticipationMinSeconds = 15,
	-- 開始時の人数 -> 順位ごとの報酬（表にない順位は 0）
	RankByPlayers = {
		{ minPlayers = 2, maxPlayers = 2, rewards = { 8, 0 } },
		{ minPlayers = 3, maxPlayers = 3, rewards = { 12, 6, 0 } },
		{ minPlayers = 4, maxPlayers = 8, rewards = { 15, 10, 5 } },
	},
	ScoreDivisor = 20,
	ScoreCap = 20,
	DailyFirstWin = 30,
	DailyFirstWinMinPlayers = 3,
	-- ZENII 倍率（economy-and-shop.md §3.4）。ラウンド報酬の合計（初勝利を含む）に最後にかける。
	-- 点数・順位・コンボには絶対にかけない。
	DoublePassMultiplier = 2, -- ZENII 2倍パス（Game Pass）
	BoostMultiplier = 1.5, -- 30分ZENIIブースト
	MaxZeniiMultiplier = 2, -- 重ねても最大 ×2（大きい方を使う。足し算・掛け算はしない）
	PrivateServerFactor = 0.5, -- プライベートサーバーは報酬半分・初勝利なし（ZENII 倍率はこの後にかける）
	-- 2倍パスの所持が「わからない」まま渡したラウンドの差額を貯めておく上限（Profile.pendingPassBonus）。
	-- 1ラウンドの差額は最大 75 程度（参加10＋順位15＋スコア20＋初勝利30）なので、20ラウンドぶん
	PendingPassBonusMax = 1500,
	RankRewardMinHits = 3,
	RankRewardMinGimmick = 2,
	DayLengthSeconds = 86400, -- 未決 §12 #12: 1日のリセットは UTC 0:00
}

-- §10.3 保存（DataService）。純粋な判定は DataLogic
GameConfig.Data = {
	StoreName = "PlayerData_v1", -- DataStore の名前
	KeyPrefix = "player_", -- キー = KeyPrefix .. UserId
	MaxAttempts = 5, -- 読み込み・書き込みの最大試行回数
	RetryBaseDelay = 1, -- 1回目の失敗後の待ち（秒）。以後 2倍ずつ
	RetryMaxDelay = 8, -- 待ちの上限（秒）
	AutoSaveInterval = 120, -- 定期オートセーブ（秒）。変わっていなくても書く（ロックの時刻を更新するため）
	-- 購入・装備・報酬などでデータが変わったら印（dirty）を付けるだけにして、FlushInterval 秒に1回まとめて保存する
	-- （1人あたり FlushInterval 秒に1回まで）。Robux の購入（ProcessReceipt）だけはすぐ保存する
	FlushInterval = 8,
	SaveWorkers = 4, -- 順番待ちの保存を同時に何人分まで行うか（退出時の保存は順番待ちの先頭に入る）
	SessionLockTimeout = 300, -- 他サーバーのロックがこの秒数更新されていなければ古いとみなして引き継ぐ
	-- MaxAttempts 回やってもほかのサーバーのロックが残っていたら、裏で LockWaitInterval 秒ごとに読み込みを続ける
	-- （その間 DataStatus = "WaitingLock"。報酬・購入は止める）。LockWaitMax 秒たっても取れなければ Failed
	LockWaitInterval = 15,
	LockWaitMax = 330, -- SessionLockTimeout + 余裕（ロックが自然に古くなるまで待てるように）
	CloseTimeout = 25, -- BindToClose で全員の保存を待つ上限（Roblox の猶予は 30 秒）
}

-- economy-and-shop.md §3.4 ZENII 系の商品。実際の ID は公開時に作るので仮 ID（0 = 未作成）。
-- 0 や空の ID は「所持なし」「売らない」扱い（MonetizationLogic.isRealId）。
GameConfig.Monetization = {
	DoublePassId = 2088548380, -- ZENII 2倍パス（Game Pass 199 R$）
	BoostProductId = 3730814861, -- 30分ZENIIブースト（Developer Product 25 R$）
	BoostDurationSeconds = 30 * 60, -- 1回の購入で延びる秒数（重ねると延長）
	-- ui-spec.md §2.3 の残りの Robux 商品（売るかどうかは ShopCatalog の granted で決まる）
	PackSmallProductId = 3730814999, -- ZENIIパック（小）500 ZENII（Developer Product 49 R$）
	PackMediumProductId = 3730815124, -- ZENIIパック（中）1,500 ZENII（Developer Product 129 R$）
	PackLargeProductId = 3730815174, -- ZENIIパック（大）4,000 ZENII（Developer Product 299 R$）
	NeonSetPassId = 2089460368, -- ネオンスキンセット（Game Pass 199 R$）
	-- 単品限定スキン（Game Pass 75 R$）。skinId -> ID（docs/cosmetic-spec.md §4.3.1。【決定 2026-11-12】ゴールデンボール 1種）。
	-- キー = スキンの id = Game Pass のキー（ShopCatalog.Entries の pass・RobuxProducts の key と同じ）。
	-- ID が 0 のあいだはショップに出さない・所持なし（出すかどうかは EffectReady.Skin と granted でも決まる）
	LimitedSkinPassIds = {
		skin_ball_golden = 2088236381,
	} :: { [string]: number },
	-- （仮）ProcessReceipt でデータの読み込み（Loading / WaitingLock）を待つ上限（秒）。
	-- ロック待ちの上限 Data.LockWaitMax（330）より少し長くする（purchase-grant-spec.md §2.3）
	ReceiptDataWaitMax = 360,
	-- Robux 購入の記録（purchase-grant-spec.md §12.1）。プレイヤーの保存データとは別の DataStore。
	-- Studio では PurchaseLogStoreName .. "_studio"（DataLogic.storeName）
	PurchaseLogStoreName = "PurchaseLog",
	PurchaseLogAttempts = 3, -- 書き込みに失敗したらやり直す回数（購入は取り消さない）
	PurchaseLogRetryDelay = 5, -- やり直す間隔（秒）
	-- Game Pass の購入直後の確認（PassChecker.confirmPurchase）。反映が遅れて false が続いても NotOwned に決めない
	PassConfirmAttempts = 5, -- まず PassConfirmRetryDelay 秒おきにこの回数聞く
	PassConfirmRetryDelay = 5,
	-- それでも true にならなければ Unknown のまま、この間隔（秒）をあけて聞き直す（終わっても Unknown のまま）
	PassConfirmLateDelays = { 30, 60, 120, 240 } :: { number },
	-- 購入の確認中に、ほかの確認（PassChecker.refresh）を始めるのは同じ人・同じキーでこの秒数に1回まで（監査 C）
	PassConfirmRefreshInterval = 30,
	-- 購入の確認の待ちをこの秒数ごとに区切り、ほかの確認が Owned を書いていたら待ちを切り上げてお知らせを出す
	PassConfirmPollInterval = 1,
	-- 所持の確認（PassChecker.refresh）が attempts 回とも失敗したら、その人・そのパスの次の確認をこの秒数始めない
	-- （API 不調のときにラウンド終わり・ショップのたびにやり直さない。購入の確認 confirmPurchase は止めない。監査 4852d50【中】）
	PassCheckFailCooldown = 60,
	-- 所持の確認の失敗の warn は、パスごとにこの秒数に1回まで（残りは数だけ次の warn に付ける）
	PassCheckWarnInterval = 60,
}

-- ショップ（ui-spec.md §2）。価格は ShopCatalog（economy-and-shop.md の確定値）
GameConfig.Shop = {
	ConfirmThreshold = 1000, -- この価格（ZENII）以上は購入確認ダイアログを出す（§2.5）
	RewardAverageBase = 25, -- 「あと約Nラウンド」の暫定の平均（§2.4.2）
	RewardAverageMinRounds = 5, -- この回数以上遊んだら直近の平均を使う
	RoundsToAffordCap = 100, -- これを超えたら「あと約100ラウンド以上」
	ReplyTimeout = 10, -- （仮）購入・装備の返事・Robux の反映をこの秒数待つ
	-- 効果がもうある（買うと実際に何か起きる）カテゴリ（release-checklist.md I5）。false の物はショップに出さず、
	-- サーバーも ZENII の購入を断る（"not_for_sale"）。持っている人の保存データ（owned・装備）は消さない。
	-- 効果ができたら true にすれば元どおり売れる。
	--   Skin    : スキンを物に付ける処理（CosmeticService。I1）ができたら true。ネオンスキンセット（Robux）もこれに従う
	--   Landing : 着地エフェクトを出す処理（I3）ができたら true
	--   Emote   : エモート（ボタン・ホイール・PlayEmote。I4）ができたら true
	--   Title   : 称号は結果画面・ランキングに出るので true
	EffectReady = {
		Skin = false,
		Landing = false,
		Emote = false,
		Title = true,
	} :: { [string]: boolean },
}

-- 投げた物にスキンを付ける（docs/cosmetic-spec.md §9.3。CosmeticService / CosmeticLogic）。すべて（仮）
GameConfig.Cosmetic = {
	-- false にすると全員元の見た目（緊急停止。次に投げた物から）。ショップに出すかは Shop.EffectReady.Skin（別の印）
	ApplySkins = true,
	-- 飾りが本体の箱（Size）から片側にはみ出してよい量（studs）。ちらつき防止（cosmetic-spec.md §3.3）。
	-- 【決定 2026-11-12】0.03（§12 #1。「100% 以内」はこの余白込みで読む）。
	-- 0 にすると「帯」のスキン（§4 の帯 ○）は確かめ（CosmeticLogic.validateLook）で落ち、作り直すまで元の見た目で投げる
	DecorationMargin = 0.03,
	MaxDecorations = 12, -- 1スキンの飾りパーツの上限（§8.1。元の木箱の枠と同じ 12）
	MaxTextures = 2, -- 1スキンのテクスチャ/デカールの上限
}

-- §4.1 方向の上下角（direction の y 成分の範囲 = sin(-30°)..sin(60°)）
GameConfig.Throw = {
	MinPitch = -0.5,
	MaxPitch = 0.866,
}

-- §11 Remote ごとのレート制限（1秒あたりの回数。RemoteEvent は超えたら黙って捨てる。
-- RemoteFunction は { ok = false, code = "rate_limited" } を返す）
GameConfig.RateLimits = {
	ThrowChargeStart = 10,
	ThrowRelease = 10,
	ShopPurchase = 2, -- game-spec.md §11
	ShopEquip = 2, -- （仮）ui-spec.md §9 #10
	ShopPromptRobux = 2, -- （仮）
	ShopGetState = 2, -- （仮）
	TutorialDone = 1, -- （仮）docs/tutorial-spec.md §10.3。超えたら黙って捨てる
}

-- 遊び方表示（docs/tutorial-spec.md §11.3）。ゲームの結果には一切使わない（表示だけ）
GameConfig.Tutorial = {
	Parts = 2, -- 前半（カード1〜3）・後半（カード4〜5）。保存データ tutorialDone の上限
	VeteranRounds = 3, -- （仮）tutorialDone が無い古いデータで、この回数以上遊んでいたら「全部見た」にする
	StudioAutoShow = true, -- Studio（MemoryOnly）でも自動で出すか。本番の MemoryOnly ではこの値に関係なく出さない
	ResendSeconds = 3, -- （仮）「見た」がサーバーに反映されない（属性が追いつかない）とき送り直す間隔
	ShowDelay = 2, -- （仮）キャラが出てから自動で出すまでの秒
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

-- §11 移動距離のチェック（テレポート対策。MovementLogic / MovementService）
-- 「動ける距離」を 経過時間 × (WalkSpeed × SpeedFactor + 上乗せ) ずつためる。1回でたまる量の上限は
-- max(上限, dt × 速さ + Slack)（サーバーが止まった分はまるごと認める）。水平に動いた分を引き、
--   ・その速さ × BankSeconds + Slack を超えたら OverBankUntrustSeconds の間 投げ・拾いを無視するだけ
--   ・その速さ × RollbackBankSeconds + Slack を超えたら最後に信頼できた位置へ戻して、FlagSeconds の間 投げ・拾いを無視
GameConfig.Movement = {
	MinWalkSpeed = 16, -- WalkSpeed がこれより小さくても（Countdown のロック直後など）この速さまでは許す
	SpeedFactor = 1.25,
	Slack = 6, -- たまる上限の余裕（studs）。通信の揺れ・段差の押し出しなど
	BankSeconds = 0.6, -- 投げ・拾いを受け付ける上限（秒ぶん。WalkSpeed 16 で 18 stud）
	OverBankUntrustSeconds = 1.0, -- BankSeconds 分を超えて動いたあと、投げ・拾いを無視する秒数（引き戻さない）
	-- 引き戻す上限（秒ぶん。WalkSpeed 16 で 36 stud）。通信が止まってまとめて届いた移動はこの範囲なら引き戻さない
	RollbackBankSeconds = 1.5,
	FlagSeconds = 2.0, -- 引き戻したあと、投げ・拾いを無視する秒数
	-- 引き戻したあと、この秒数は「戻す先より弾いた位置に近い位置」を遅れて届いた古い位置として無視する（弾き直さない）
	RollbackGrace = 1.0,
	-- 1回の観測で BigStepDistance stud を超えて動いたら（弾かなくても）BigStepUntrustSeconds 秒は投げ・拾いを無視する
	BigStepDistance = 15,
	BigStepUntrustSeconds = 0.5,
	RollbackMinInterval = 0.5, -- 怪しい移動で元の位置へ戻すのは1人この秒数に1回まで
	-- サーバーのテレポート後: 基準はすぐテレポート先にする。この秒数のあいだ、テレポート先よりテレポート前の位置に
	-- 近い位置は「古い位置の遅延」として無視する（基準を更新しない・弾かない。その間は投げ・拾いも無視）
	TeleportGrace = 1.5,
	SpawnExempt = 1.0, -- キャラ出現（リスポーン）後に調べない秒数（出現位置をサーバーが前もって知らないため）
	-- 調べ続けるが速さを上乗せする時間（秒）と上乗せ（studs/s）
	RagdollRecoverBoost = 1.5, -- ラグドール・落下が終わった後（ノックバックの惰性）
	RecoverMaxExtraSpeed = 60, -- 起き上がり時の水平速度（サーバー所有中に測った値）の上限
	PadBoost = 1.5, -- 歩いてボヨンパッドで跳ねた後
	PadExtraSpeed = 10, -- パッドの水平速度ぶん（跳ねは上向きだけだが、縁で押し出される分の余裕）
}

-- 実行時に Workspace 直下へ作るフォルダ名（§1 前提）
GameConfig.RuntimeFolders = {
	Projectiles = "Projectiles",
	Items = "RuntimeItems",
	Gimmicks = "RuntimeGimmicks",
}

function GameConfig.getItemRule(itemId: any): ItemRule?
	if type(itemId) ~= "string" then
		return nil
	end
	return GameConfig.ItemRules[itemId]
end

return GameConfig
