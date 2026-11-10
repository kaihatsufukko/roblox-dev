# roblox-dev

クラウド側の Roblox 開発用リポジトリです。ツール管理に [Rokit](https://github.com/rojo-rbx/rokit)、同期・ビルドに [Rojo](https://github.com/rojo-rbx/rojo)、テストに [Lune](https://github.com/lune-org/lune) を使います。

## 必要なもの

- [Rokit](https://github.com/rojo-rbx/rokit)（初回のみ）

```bash
curl -sSf https://raw.githubusercontent.com/rojo-rbx/rokit/main/scripts/install.sh | bash
# シェルを開き直すか、次を実行:
source ~/.rokit/env
```

## セットアップ

リポジトリをクローンしたあと、プロジェクト用ツールを入れます。

```bash
cd roblox-dev
rokit install
```

これで `rojo` / `lune` / `stylua` / `selene` が使えるようになります。

## Rojo

Studio と同期するサーバーを起動:

```bash
rojo serve
```

場所ファイルをビルド:

```bash
rojo build -o game.rbxl
```

## テスト（Lune）

共有モジュール（Roblox API を使わない純粋な Luau）のテストです。

```bash
lune run tests/run
```

成功すると終了コード `0`、失敗すると `1` になります。

## プロジェクト構成

```
├── default.project.json   # Rojo のマップ
├── rokit.toml             # ツールのバージョン固定
├── src/
│   ├── client/            # StarterPlayerScripts
│   ├── server/            # ServerScriptService
│   └── shared/            # ReplicatedStorage.Shared
│       └── MathUtil.luau
└── tests/
    └── run.luau           # Lune テストランナー
```

## 補足

- `src/shared` 配下は Lune からも require できるよう、Roblox 専用 API を使わないコードにしてください。
- StyLua / Selene も `rokit.toml` に含めています（任意）。
