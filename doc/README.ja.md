# omniverse_web_viewer

**[English](../README.md)** | **[繁體中文](README.zh-TW.md)** | **[简体中文](README.zh-CN.md)** | **[日本語](README.ja.md)**

Omniverse Kit ストリーミングアプリケーション（Isaac Sim、USD Viewer など）向けの、汎用かつ Kit 非依存のブラウザベース WebRTC ビューアサイドカー。イメージは [`ycpss91255-lab/base`](https://github.com/ycpss91255-lab/base) 上に構築され、起動時に静的アプリを配信します:

- **`stream-only`** — `stream-core` パッケージ上に構築した自前のフルスクリーン自動接続アプリ。クリック不要でストリームへ直行します。Isaac Sim および任意のヘッドレスストリーム利用者向け。

イメージは静的ページを配信するだけで、ブラウザの JS が Kit アプリの WebRTC シグナリング/メディアポートに直接接続します。このコンテナに GPU は不要です。

## 仕組み

```
Browser (Chrome/Chromium)
  -> http://<host-ip>:<SERVE_PORT>       (this container — a served static app)
  -> ws://<host-ip>:<SIGNALING_PORT>     (browser JS -> Isaac Sim WebRTC signaling)
  -> udp://<host-ip>:<MEDIA_PORT>        (WebRTC media stream)
  -> Omniverse Kit streaming app         (e.g. Isaac Sim stream)
```

ビューアは階層化されています: `stream-core` は NVIDIA ストリーミングライブラリに触れる唯一のコードであり、アプリはプレゼンテーションのみを担い、イメージ層は配信と起動時の設定注入を担います。entrypoint は常に `/app/stream-only/dist` を配信し、アプリセレクタはありません（owv#154）。

## 前提条件

- NVCF ライブストリームが有効な状態で動作している Omniverse Kit アプリケーション（例: Isaac Sim `stream` ステージ）
- Chrome または Chromium（Firefox は Omniverse WebRTC と互換性がありません）
- Docker
- 対応イメージアーキテクチャ：`linux/amd64`、`linux/arm64`

## クイックスタート

デプロイ対象のステージは軽量な `runtime` イメージです（ビルド済み dist と `serve` のみ、ツールチェーンなし）。

```bash
# 1. Build (one-time)
just docker build

# 2. Run the lean runtime (default: 127.0.0.1:49100, serve on 5173)
just docker run -t runtime -d

# 3. Open Chrome -> http://<host-ip>:5173
#    stream-only (default): auto-connects into the full-screen stream, no click
```

デフォルトのホスト IP やポートを変更するには、`setup.toml` を編集してください:

```toml
[environment]
env_1 = "SIGNALING_SERVER=<host-ip>"
env_2 = "SIGNALING_PORT=49100"
env_3 = "SERVE_PORT=5173"
env_4 = "MEDIA_PORT="
env_5 = "SIGNALING_PROTOCOL=ws"
```

`MEDIA_PORT` を空欄にすると SDP でメディアポートがネゴシエーションされ、先頭にゼロを付けずに 1〜65535 の整数を指定するとポートが固定されます。

`env_N = KEY=VALUE` は書式の好みではなく文法です。`setup.sh` が収集するのは
`env_` で始まるキーだけで、このセクション内のそれ以外のキーは**警告なし・
exit 0 のまま黙って捨てられます**。`SIGNALING_SERVER = <host-ip>`（この
ファイルの 4 つの版がそう書けと指示していた形）と書くと `apply` は成功し、
`compose.yaml` には何も入らず、ビューアは黙って `127.0.0.1` に接続して
HTTP 200 を返し、映像は永遠に来ません。

その後 `./script/setup.sh apply` を実行して `compose.yaml` を再生成します。

## isaac と組み合わせて使う

isaac をチェックアウトしたディレクトリで、次のコマンドを実行します。

```bash
just docker build -t stream
just run stream
```

`Viewer:` の行に表示された URL をブラウザで開きます。

既定の OWV バージョンは isaac が固定しています。リリース候補の検証などでは、`OWV_IMAGE` を指定して、その実行時だけビューアのイメージを差し替えられます。以下のタグは例なので、検証対象のタグに置き換えてください。

```bash
OWV_IMAGE=ghcr.io/ycpss91255-lab/omniverse_web_viewer:1.2.3-rc1 just run stream
```

ブラウザから到達できるアドレスを `SIGNALING_SERVER` に設定します。isaac と組み合わせる場合は、`SIGNALING_PORT` を isaac の `livestream.ports.signal` に合わせてください。

[isaac docs](https://github.com/ycpss91255-lab/isaac#stream-viewer)

## 公開イメージ

git tag を打つたびに、同じ commit から同じ CI run のなかで GitHub Release **と**対応するコンテナイメージの両方が公開されます。したがって両者は常に対で存在します — イメージからその元になった release をたどれますし、release からそのイメージも分かります：

```
ghcr.io/ycpss91255-lab/omniverse_web_viewer:<version>
```

> **パス変更（2026-11-22）：** GitHub organization が `ycpss91255-docker` から `ycpss91255-lab` に改名されました。イメージの新しいパスは `ghcr.io/ycpss91255-lab/omniverse_web_viewer` です。旧 `ghcr.io/ycpss91255-docker/...` は取得できなくなったため、固定している参照を更新してください。

イメージの tag は release のバージョンから先頭の `v` を除いたものです。この値は CI が git tag から導出するもので、人が入力することはありません。だからこそ release とイメージがずれることがありません：

| Git tag | イメージ |
|---------|----------|
| `v0.3.0` | `ghcr.io/ycpss91255-lab/omniverse_web_viewer:0.3.0` |
| `v0.3.0-rc1` | `ghcr.io/ycpss91255-lab/omniverse_web_viewer:0.3.0-rc1` |

リリース候補も公開されます。正式な tag を切る前に実際に検証されるのは rc だからです。

公開は **tag のときだけ**行われます（ほかに、メンテナが手動で再公開するための経路があります）。pull request や `main` への push では何も公開されません。`:latest` は意図的に用意していません。バージョンを固定してください。そうすれば、後続の release や rc が動作中のものを黙って置き換えることはありません。

公開されるのは軽量な `runtime` stage で、アーキテクチャは `linux/amd64`（CI がビルドして検証している唯一のプラットフォーム）です。ほかのアーキテクチャは `just docker build` でローカルにビルドしてください。

```bash
docker run --rm -d --name owv \
  -e SIGNALING_SERVER=<host-ip> \
  -e SIGNALING_PORT=49100 \
  -p 5173:5173 \
  ghcr.io/ycpss91255-lab/omniverse_web_viewer:<version>
```

そのうえで Chrome から `http://<host-ip>:5173` を開きます。設定できる項目は下記の環境変数の表のとおりです。

## 環境変数

| 変数 | デフォルト値 | 用途 |
|------|-------------|------|
| `SIGNALING_SERVER` | `127.0.0.1` | WebRTC シグナリング用ホスト IP |
| `SIGNALING_PORT` | `49100` | WebRTC シグナリングポート（Kit アプリの `--/app/livestream/port` と一致させる必要があります）。isaac と組み合わせる場合は、isaac の `livestream.ports.signal` を使います。 |
| `SIGNALING_PROTOCOL` | `ws` | WebRTC シグナリングのプロトコル。`ws` または `wss` のみ指定できます。ホスト名が TLS を終端するリバースプロキシの背後にある場合は `wss` を設定してください。空の値は拒否されます。 |
| `MEDIA_PORT` | null（ネゴシエーション） | WebRTC メディアポート — 未設定なら SDP でネゴシエーション、設定すると固定（D1、`stream-only` アプリのみ） |
| `SERVE_PORT` | `5173` | 静的ファイルサーバーがリッスンするポート |

`SERVE_PORT` は固定のリッスンアドレスを指定します。ポートが使用中の場合は起動に失敗し、コンテナは終了コード 0 以外で終了します。ログには `EADDRINUSE` と使用中のポート番号が記録されます。ポートの自動切り替えは行いません。

`SIGNALING_SERVER`、`SIGNALING_PORT`、`MEDIA_PORT` は注入されるセンチネルです: ビルドはセンチネルを含む各チャンクを `*.js.tmpl` として保存し、entrypoint は起動のたびに `*.js.tmpl -> *.js` を再レンダリングします（冪等 — 再起動や値の変更は次回起動時に反映）。バリデーションがエスケープそのものです: 無効な値はコンテナを失敗させ（`exit 1`）、壊れた JS を焼き込みません。拒否されるのは: `A-Za-z0-9.-` 以外の文字を含む `SIGNALING_SERVER`、および `SIGNALING_PORT` / `MEDIA_PORT` のいずれかが「先頭ゼロなしの 1..65535 の整数」でない場合です — したがって `80x`、`0`、`99999`、`049100` はすべて失敗します。先頭ゼロの規則は些末ではありません: ポートのセンチネルは引用符なしで置換されるため、`049100` は裸の `049100` トークンとしてレンダリングされ、strict mode では `SyntaxError` となり、コンテナは正常に起動したのにビューアは真っ黒になります。`SERVE_PORT` は設定されている場合のみ検証します。未設定の場合は検証をスキップし、明示的に空の値を設定した場合は拒否します。`example` ステージは `EXAMPLE_PORT` で配信します。有効な `SERVE_PORT` は素のポート番号でも `serve -l` のエンドポイントでも構いません — `SERVE_PORT=tcp://127.0.0.1:5173` はループバックのみにバインドし、これがビューアを全インターフェースで待ち受けさせない唯一の方法です。対応する形式はちょうど 2 つ、`<port>` と `tcp://<host>:<port>` です。`serve -l` はさらに 2 形式を挙げていますが、どちらもうっかりではなく明示的に拒否します: UNIX ドメインソケット（`unix:/path/to/socket.sock`）はこのコンテナの利用者から到達できず（ブラウザは URL を叩き、イメージ自身の serve スモークも 2 つの e2e ランナーも `http://127.0.0.1:<port>` を curl します）、Windows の名前付きパイプ（`pipe:\\.\pipe\Name`）は公開される linux/amd64 イメージには存在し得ないためです。メディアセンチネルは `stream-only` バンドル（その `streamTarget.json`）にのみ存在します。配信されるバンドルはそのレンダリング結果のみをターゲットとします: `?server=`/`?port=`/`?media=` のクエリ文字列は `npm run dev` 用の利便機能であり、ビルドされたバンドルでは無視されるため、リンク 1 本で稼働中のビューアを別のホストへ向け直すことはできません。

Compose を単独で使う場合は、`setup.toml` の `[environment]` テーブルで `SIGNALING_SERVER`、`SIGNALING_PORT`、`MEDIA_PORT`、`SERVE_PORT` を設定します。これらの環境変数は生成された `.env` ファイルを通じて Compose に渡されます。

## マルチインスタンス

ビューアはサイドカーです: 独立して埋め込み可能な単位で、インスタンスごとに 1 クライアントです。1 つのページに多数のストリームを表示するには、ビューアを N 回埋め込みます — 各インスタンスは自身のビューアを実行し、自身の Kit インスタンスに接続し、自身のポートを `.env` 経由で受け取ります。例えば利用者のダッシュボードは N 個の `<iframe>` であり、それぞれが異なるインスタンスを指し、それぞれ 1 接続です。複数のクライアントを 1 つの Kit インスタンスに多重化することはなく、単一のストリームを複数の視点に分割することもありません（後者は Kit 側で生成されます）。

インスタンスごとのポート配送も `.env` メカニズムに乗ります: 各インスタンスの `SIGNALING_PORT` / `MEDIA_PORT` / `SERVE_PORT` はそのインスタンスの `.env` ファイル（例: `config/instances/<name>.env`）から来るため、各ビューアは確定的に自身のポートを狙います。

## 互換性

| Kit アプリケーション | バージョン | 動作 |
|---------------------|-----------|------|
| Isaac Sim | 6.2.0.1 | 対応（owv CI Tier B で digest 固定のイメージを使用して検証済み） |
| USD Composer | Kit 107.3.1+ | 対応 |
| USD Viewer (kit-app-template) | Kit 107.3.1+ | 対応（元々このアプリ向けに設計） |
| NVCF ライブストリーム対応のカスタム Kit アプリ | Kit 107.3.1+ | 対応 |

## 既知の制限事項

- Kit インスタンスあたりインタラクティブクライアントは 1 つのみ（2 番目の接続は拒否されます）（owv CI unverified、owv CI では未検証）
- Firefox は非対応 — Chrome/Chromium を使用してください（owv CI unverified、owv CI では未検証）

## サンプル

- 埋め込み可能なストリーム demo サイト — [`examples/embedded-site-demo/`](../examples/embedded-site-demo/README.md)

## トラブルシューティング

- **接続拒否 / ストリームが表示されない** — `SIGNALING_SERVER` / `SIGNALING_PORT` が動作中の Kit アプリを指していること、およびその Kit アプリで NVCF ライブストリームが有効になっていることを確認してください。リモートのブラウザから接続する場合は、ブラウザから到達できる Kit ホストのアドレスを `SIGNALING_SERVER` に設定してください。isaac と組み合わせる場合は、シグナリングポートを isaac の `livestream.ports.signal` に合わせてください。`stream-only` では、接続を試みている間は `connecting to <server>:<port>...` と表示されます — 最初のフレームが描画されるまで判断材料がないため、ストリームが成立したとは決して主張しません。約 20 秒経っても映像が届かない場合は `no video from the source -- it never started. Check that it is running, then reload.` に変わります。プロデューサが後から起動した場合、実際のフレームが届いた時点でこのメッセージは自動的に消えます。ビューアはバックグラウンドでセッション開始のリトライを続けており、描画されたフレームはビューア自身が先に下した判断より優先されるためで、このケースで再読み込みは不要です。またフレームが届き続けている間、これらのリトライは沈黙します。再生中の映像はリトライの主張より優先されるため、正常に動作しているストリームの上に読み出しが描き直されることはありません。
- **セッション中に映像が固まり、`stream stopped -- waiting for frames to resume...` または `stream ended -- the source is gone` と表示される**（`stream-only` のみ） — ストリーム開始後に Kit のプロデューサが消えました。ビューアはストリーミングライブラリからの通知で気づきますが、ライブラリが何も知らせない場合は映像そのものから判断します（約 5 秒間、新しいフレームが来なければ十分です）。前者は映像が戻るかどうかをビューアが待っている状態です。自動で再接続は行われないため、約 15 秒以内に新しいフレームが描画されなければ後者の終了メッセージに切り替わります。Kit アプリの復旧後にページを再読み込みするのが新しいストリームを得る通常の方法ですが、フレームが実際に再び届き始めた場合は、正常に再生されている映像の上に残り続けることなく、このメッセージも自動的に消えます。ストリーミングホスト上の Kit プロセスを確認してください。
- **コンテナが起動直後に終了する** — エントリポイントはレンダリング前に設定を検証し、無効な値はエラーメッセージとともに拒否され、壊れたビューアは起動しません。拒否されるのは: `SIGNALING_PORT` / `MEDIA_PORT` が「先頭ゼロなしの 1..65535 の整数」でない場合 — `80x`、`0`、`99999`、`049100`、`123456` はすべて失敗します。明示的に空の `SERVE_PORT` も拒否されます。`SERVE_PORT` はその整数か、ポート部分が同じ規則を満たす `tcp://<host>:<port>` エンドポイントのどちらかでなければ拒否されます（`serve -l` の残り 2 形式 `unix:` / `pipe:` は理由付きで明示的に拒否します）。ほかに、不正な文字を含む `SIGNALING_SERVER`も拒否されます。エラーメッセージで示された環境変数を修正してください。
- **ブラウザコンソールを開く**（F12） — WebRTC の接続エラーはそこに記録されます。

## スモークテスト

詳細は [TEST.md](test/TEST.md) を参照してください。

CI は収集されたテスト数の下限をチェックします。`test/test-floor.json` がスイートごとの下限を定め、収集されたテスト数が下限を下回るか、宣言済みのテストファイルが欠けている場合は、`script/ci/check_test_floor.py` がそのステージのビルドを失敗させます。`example` ステージは `devel-test`、`stream-only-build`、`e2e-test` の検証記録を集約します。ホスト型 CI では Bats、Node、ホスト型の Playwright プロジェクト 2 件を実行し、Tier B プロジェクトは `--list` で件数のみ確認します。Tier B の実行には GPU ジョブが必要です。下限を引き下げる場合は、理由を記載した個別のコミットが必要です（[TEST.md](test/TEST.md) を参照）。

PR ごとのゲートに加えて、セルフホストの GPU ランナー上で動く `tier-b-visual-e2e` ジョブがあります。ドキュメント以外を変更する merge queue の各エントリ（`main` へのマージは必ず merge queue を通ります、#109）、`main` への push、すべてのタグで実行されます。PR では実行しません（org の第 4 層システム統合テストのため、#142）。夜間スケジュールはありません（#106）。実際の Kit ストリームソースを起動し、まず Xvfb 上の Chromium をウィンドウありで実行して診断用にウィンドウ全体を撮影し、次に合否を判定するヘッドレス Chromium で `stream-only` ビューアに本当に映像が出ていること — `RTCPeerConnection` が connected になり、リモートトラックを受信し、`videoWidth > 0` で、サンプリングしたフレームが真っ黒でないこと — を検証します。つまり「映像が出ている」ことを人がページを見て確かめるのではなく、CI が証明します。 `workflow_dispatch` で `run_tier_b=true` を指定すると、Tier B をオンデマンドで実行できます。このジョブは成功時、失敗時、キャンセル時に `tier-b-visual-e2e-evidence`（`tier-b-frame.png`、`tier-b-frame-stats.json`、`headed-tier-b-window.png`、`headed-tier-b-window-status.png`、`headed-tier-b-window-status.json`、`headed-tier-b-frame-stats.json`、`headed-tier-b-first-frame.json`、`tier-b-first-frame.json`、ログ）をアップロードするため、成功した実行でも Actions の実行ページで実際のフレームを確認できます。merge queue のエントリでは、GitHub ホストの別ジョブ `tier-b-pr-evidence` が、判定結果、フレームサイズ、`meanLuma`、`brightFraction`、`patchFraction`、アーティファクトと実行ページへのリンクを繁体字中国語（zh-TW）のコメントとして PR に投稿します（`gate` とリリースから独立しており、失敗しても処理は続行されます）。

このジョブはリリースゲートでもあります: リリース対象のコミットでこれが通らない限り、いかなるバージョンも公開されません。override も `continue-on-error` もないため、GPU ランナーが利用できなければリリースはブロックされます。この配線自体もテスト対象です — `release_gate_workflow.bats` は `.github/workflows/main.yaml` を読み、ゲートの `if:` / `needs:` 構造が取り除かれると失敗します。さらに、その性質だけを削除したワークフローのコピーに対してチェッカーを再実行し、各アサーションが実際に失敗しうることを証明します。 このチェックは job レベル、step レベル、およびファイルから導出した「公開しうる job」の集合を対象とします — 名前のリストではありません。作業が単一の driver である 2 つの job（`tier-b-visual-e2e`、`verify-tag-shape`）については、そのコマンドが綴りそのままで無条件に実行され、同じスクリプトを別の綴りで呼ぶ step が他に無いことを検証します — 走っただけで何もしない gate job も `success` を返し、`needs:` から見えるのはそれだけだからです。この固定は「文字列が現れること」ではなく「そのコマンドが実際に実行されること」を対象にしています: driver を呼ぶ step には `shell:` / `working-directory:` / `env:` を許さず、その 2 つの job とワークフロー階層では `defaults.run` も許しません — `shell: cat {0}` は固定されたコマンドを実行せずに出力するだけであり、`TIER_B_*` 変数は何を見るかを決めてしまうのに、どちらもレビュアーが読む行を書き換えないからです。さらに `devel-test` ステージはファイル名を指定するのではなく `.github/workflows/` ディレクトリごとコピーし、そこに何が入っているかをケースで検証します。したがって公開しうる 2 つ目のワークフローの追加は、沈黙ではなく赤いテストになります。チェッカー自体は与えられた 1 つのワークフローしか読みません。しかもワークフローをテキストとしてパターンマッチするのではなく、YAML として解析します: `script/ci/check_release_gates.py` が本物のパーサで `.github/workflows/main.yaml` を読みます — テキスト比較だった以前の 2 版がレビューで素通りされたためです。さらに式の比較は大文字小文字を区別しません — `if: ALWAYS()` が小文字だけを見る版を丸ごと素通りしたためです。これは意図的に狭いゲートであり、何が見えないかの正式な一覧は `script/ci/check_release_gates.py` のヘッダにあります。ここでは繰り返さず、その 1 か所に置いています。

`script/ci/required_checks.json` には、main の merge queue ルールセット（28318076）が要求する `gate` と、タグのルールセット（22380777）が要求する `call-docker-build / docker-build` を転記しています。`required_check_name.bats` は `script/ci/check_required_checks.py` を実行し、ワークフローで明示した `gate` ジョブの名前をその JSON とオフラインで照合します。GitHub 上で有効なルールセットは検証対象外なので、どちらかの必須チェックを変更するときは JSON も同時に更新してください。タグのルールセットは、再利用可能なワークフローのビルドチェックを直接要求するため、意図的に `call-docker-build / docker-build` を維持しています。タグを `gate` に切り替えると、GPU ジョブを含む集約チェックが必須になります。内側の `docker-build` チェックはオフラインでは検証できません。

同じジョブは**タグを push するたびにも実行され**、GitHub Release と GHCR image の両方がこのジョブをゲートとしています。そのコミットで映像が検証されていない限り、いかなるバージョンも公開されません。強制的に通すためのスイッチは意図的に用意していません — GPU ランナーが使えない場合、リリースは未検証のまま公開されるのではなく、ブロックされます。

さらに `runtime-boot` ジョブ（hosted runner、GPU 不要、実行範囲はビルドと同じ: ドキュメント以外を変更する PR、merge queue の各エントリ、`main` への push、すべてのタグ）が、デプロイと同じ方法で `runtime` を起動します: リポジトリ同梱の `setup.toml` で `setup.sh` を実行し、この実行専用の compose project で `run.sh -t runtime -d` を実行します（#136）。イメージは一度だけビルドし、最初のコンテナを削除してから設定を適用し直し、2 回目を起動します。どちらの起動でも設定した `MEDIA_PORT` がコンテナに渡ること、およびバンドル内の値が初回は空の設定から引用符なしの `null` に、2 回目は数値の `47998` になることを確認します。各起動では、コンテナが `running` のまま `RestartCount` 0 を保つこと、`SERVE_PORT` が選択された app の `index.html` を返すこと、`[environment]` の各値がそのままコンテナ内に届くこと、`SIGTERM` で停止することを要求し、最後は必ず片付けます。ビルド段階のスモークは compose service を起動しないため、`SERVE_PORT=`（空値）のような `setup.toml` の誤りは CI では緑のまま、デプロイしたコンテナは再起動を繰り返していました。Release と image もこのジョブを前提にしています。ローカル: `bash script/ci/runtime_boot_smoke.sh`（`SERVE_PORT` で既に何かが応答している場合は起動を拒否します）。`--print-expected-env` フラグが出力するのはリポジトリ同梱の `setup.toml` の値で、CI が比較するのは一時的な上書き値です。`script/ci/serve_parentage.sh` は `serve` が init の直接の子プロセスであることを確認する（`exec` が抜けるとシェルが間に残るが HTTP は 200 を返し続ける）。

GPU を備えたホストであれば、同じ受け入れテストをローカルでも実行できます:

```bash
just docker build -t e2e-test        # ビューアとブラウザを 1 つの image に
bash script/ci/tier_b_visual_e2e.sh  # ソースを起動し、ブラウザを駆動する
```

インスタンス単位のコンテナ名を使い、ポートは空いていることを確認してから使用するため、同じホストで動作中の開発用・デモ用スタックを妨げません。

## ライセンス

[Apache-2.0](../LICENSE)
