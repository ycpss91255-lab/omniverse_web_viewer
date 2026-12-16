# omniverse_web_viewer

**[English](../README.md)** | **[繁體中文](README.zh-TW.md)** | **[简体中文](README.zh-CN.md)** | **[日本語](README.ja.md)**

通用、與 Kit 解耦的瀏覽器 WebRTC 檢視器 sidecar，用於 Omniverse Kit 串流應用程式（Isaac Sim、USD Viewer 等）。映像檔建置於 [`ycpss91255-lab/base`](https://github.com/ycpss91255-lab/base) 之上，啟動時提供靜態應用程式：

- **`stream-only`** — 我們自家的全螢幕自動連線應用程式，建構於 `stream-core` 套件之上。直接進入串流、無需點擊；專為 Isaac Sim 與任何無頭串流消費端設計。

映像檔僅提供靜態頁面；瀏覽器 JS 直接連線至 Kit 應用程式的 WebRTC 信令/媒體埠。此容器不需要 GPU。

## 運作原理

```
Browser (Chrome/Chromium)
  -> http://<host-ip>:<SERVE_PORT>       (this container — a served static app)
  -> ws://<host-ip>:<SIGNALING_PORT>     (browser JS -> Isaac Sim WebRTC signaling)
  -> udp://<host-ip>:<MEDIA_PORT>        (WebRTC media stream)
  -> Omniverse Kit streaming app         (e.g. Isaac Sim stream)
```

檢視器採分層設計：`stream-core` 是唯一接觸 NVIDIA 串流函式庫的程式碼；應用程式僅負責呈現；映像檔層負責提供服務與啟動時的設定注入。entrypoint 固定提供 `/app/stream-only/dist`，沒有應用程式選擇器（owv#154）。

## 前置需求

- 已啟用 NVCF livestream 的 Omniverse Kit 應用程式（例如 Isaac Sim `stream` 階段）
- Chrome 或 Chromium（Firefox 與 Omniverse WebRTC 不相容）
- Docker
- 支援的 image 架構：`linux/amd64`、`linux/arm64`

## 快速開始

可部署的階段是精簡的 `runtime` 映像檔（僅含已建置的 dist 與 `serve`，無工具鏈）。

```bash
# 1. Build (one-time)
just docker build

# 2. Run the lean runtime (default: 127.0.0.1:49100, serve on 5173)
just docker run -t runtime -d

# 3. Open Chrome -> http://<host-ip>:5173
#    stream-only (default): auto-connects into the full-screen stream, no click
```

若要覆寫預設的主機 IP 或連接埠，請編輯 `setup.toml`：

```toml
[environment]
env_1 = "SIGNALING_SERVER=<host-ip>"
env_2 = "SIGNALING_PORT=49100"
env_3 = "SERVE_PORT=5173"
env_4 = "MEDIA_PORT="
env_5 = "SIGNALING_PROTOCOL=ws"
```

`MEDIA_PORT` 留空時會透過 SDP 協商媒體埠，填入 1 到 65535 且不帶前導零的整數即可固定媒體埠。

`env_N = KEY=VALUE` 是文法，不是排版風格：`setup.sh` 只收集開頭為 `env_` 的
鍵，這個 section 裡不是這個形狀的鍵會被**靜默丟棄，且 exit 0、無任何警告**。
寫成 `SIGNALING_SERVER = <host-ip>`（這份文件有四個版本都是這樣教的）時，
`apply` 會成功、`compose.yaml` 裡什麼都沒有，viewer 靜靜地連向 `127.0.0.1`、
回應 HTTP 200，而畫面永遠不會出現。

然後執行 `./script/setup.sh apply` 以重新產生 `compose.yaml`。

## 搭配 isaac 使用

在 isaac 的本機儲存庫中執行：

```bash
just docker build -t stream
just run stream
```

在瀏覽器開啟 `Viewer:` 那一行顯示的網址。

預設的 OWV 版本由 isaac 固定。可透過 `OWV_IMAGE` 為單次執行指定其他檢視器映像檔，例如驗收候選版本時，請將下方範例標籤換成要測試的標籤。

```bash
OWV_IMAGE=ghcr.io/ycpss91255-lab/omniverse_web_viewer:1.2.3-rc1 just run stream
```

將 `SIGNALING_SERVER` 設為瀏覽器可連線的位址。搭配 isaac 使用時，請將 `SIGNALING_PORT` 設為其 `livestream.ports.signal` 的值。

[isaac docs](https://github.com/ycpss91255-lab/isaac#stream-viewer)

## 發佈的映像檔

每個 git tag 都會在同一次 CI run、以同一個 commit，同時發佈 GitHub Release **與**對應的容器映像檔，兩者永遠成對存在 — 拿到映像檔可以回推它的 release，拿到 release 也找得到它的映像檔：

```
ghcr.io/ycpss91255-lab/omniverse_web_viewer:<version>
```

> **路徑變更（2026-11-22）：** GitHub 組織已由 `ycpss91255-docker` 改名為 `ycpss91255-lab`。映像檔新路徑為 `ghcr.io/ycpss91255-lab/omniverse_web_viewer`，舊的 `ghcr.io/ycpss91255-docker/...` 已無法拉取，請更新既有的固定引用。

映像檔的 tag 就是 release 版號去掉開頭的 `v`。這個值由 CI 從 git tag 推導而來，不是人工填寫，release 與映像檔因此不可能對不上：

| Git tag | 映像檔 |
|---------|--------|
| `v0.3.0` | `ghcr.io/ycpss91255-lab/omniverse_web_viewer:0.3.0` |
| `v0.3.0-rc1` | `ghcr.io/ycpss91255-lab/omniverse_web_viewer:0.3.0-rc1` |

Release candidate 同樣會發佈：正式 tag 出來之前，真正被驗證的就是 rc。

發佈**只在 tag 時發生**（外加維護者手動觸發的重新發佈管道）。Pull request 或 `main` push 都不會發佈任何東西。刻意不提供 `:latest`：請釘住版號，才不會被之後的 release 或某個 rc 悄悄換掉正在跑的東西。

發佈的是精簡的 `runtime` stage，架構為 `linux/amd64`（CI 唯一會建置並把關的平台）。其他架構請用 `just docker build` 在本機自行建置。

```bash
docker run --rm -d --name owv \
  -e SIGNALING_SERVER=<host-ip> \
  -e SIGNALING_PORT=49100 \
  -p 5173:5173 \
  ghcr.io/ycpss91255-lab/omniverse_web_viewer:<version>
```

接著用 Chrome 開啟 `http://<host-ip>:5173`。可調參數即下方環境變數表所列。

## 環境變數

| 變數 | 預設值 | 用途 |
|------|--------|------|
| `SIGNALING_SERVER` | `127.0.0.1` | WebRTC 信令的主機 IP |
| `SIGNALING_PORT` | `49100` | WebRTC 信令埠（必須與 Kit 應用程式的 `--/app/livestream/port` 一致）。搭配 isaac 使用時，請採用其 `livestream.ports.signal` 設定。 |
| `SIGNALING_PROTOCOL` | `ws` | WebRTC 信令協定。僅接受 `ws` 或 `wss`。主機名稱由終止 TLS 的反向代理提供服務時，請設為 `wss`。不接受空值。 |
| `MEDIA_PORT` | null（協商） | WebRTC 媒體埠 — 未設定則透過 SDP 協商，設定則固定（D1，僅 `stream-only` 應用程式適用） |
| `SERVE_PORT` | `5173` | 靜態檔案伺服器監聽的連接埠 |

`SERVE_PORT` 指定固定的監聽位址。若連接埠已被占用，啟動會失敗，容器會以非零狀態碼結束。日誌會記錄 `EADDRINUSE` 及被占用的連接埠。伺服器不會自動切換連接埠。

`SIGNALING_SERVER`、`SIGNALING_PORT` 與 `MEDIA_PORT` 是被注入的 sentinel：建置會將每個帶有 sentinel 的 chunk 保存為 `*.js.tmpl`，entrypoint 在每次啟動時重新渲染 `*.js.tmpl -> *.js`（具冪等性 — 重啟或數值變更會在下次啟動被採用）。驗證即是逸出處理：無效值會讓容器失敗（`exit 1`），而非烤進壞掉的 JS。會被拒絕的有：`SIGNALING_SERVER` 含 `A-Za-z0-9.-` 以外的字元；`SIGNALING_PORT`、`MEDIA_PORT` 任一不是「1..65535 且不帶前導零」的整數 — 因此 `80x`、`0`、`99999`、`049100` 都會失敗。前導零這條不是龜毛：埠的 sentinel 是不帶引號代入的，`049100` 會渲染成裸的 `049100` token，在 strict mode 是 `SyntaxError`，容器啟動正常但檢視器一片黑。`SERVE_PORT` 只在有設定時才驗證。未設定時會略過驗證，明確設為空值時會被拒絕。`example` stage 使用 `EXAMPLE_PORT`。有效的 `SERVE_PORT` 可以是單純的埠號或 `serve -l` 的 endpoint — `SERVE_PORT=tcp://127.0.0.1:5173` 只綁 loopback，這是唯一能讓檢視器不監聽所有介面的方式。支援的形式正好兩種：`<port>` 與 `tcp://<host>:<port>`。`serve -l` 另外還列了兩種，兩種都是「指名拒絕」而非漏掉：UNIX domain socket（`unix:/path/to/socket.sock`）沒有任何本容器的消費方定址得到（瀏覽器打的是 URL，映像自身的 serve 冒煙與兩個 e2e runner 都是 curl `http://127.0.0.1:<port>`），而 Windows 具名管道（`pipe:\\.\pipe\Name`）在發布的 linux/amd64 映像裡根本不可能存在。媒體 sentinel 僅存在於 `stream-only` bundle（其 `streamTarget.json`）。已提供服務的 bundle 只以該次渲染為目標來源：`?server=`/`?port=`/`?media=` query string 僅是 `npm run dev` 的便利功能，build 出來的 bundle 會忽略它，因此無法用一條連結把執行中的 viewer 指向別的主機。

單獨使用 Compose 時，請在 `setup.toml` 的 `[environment]` 表設定 `SIGNALING_SERVER`、`SIGNALING_PORT`、`MEDIA_PORT` 和 `SERVE_PORT`。產生的 `.env` 檔會將這些環境變數傳給 Compose。

## 多實例

檢視器是 sidecar：可獨立嵌入的單元，每個實例一個客戶端。若要在同一頁顯示多個串流，請將檢視器嵌入 N 次 — 每個實例執行自己的檢視器、連線至自己的 Kit 實例，並透過 `.env` 取得自己的連接埠。例如一個消費端儀表板就是 N 個 `<iframe>`，各自指向不同實例、各自一條連線。它不會將多個客戶端多工到同一個 Kit 實例上，也不會將單一串流拆成多個視角（後者由 Kit 端產生）。

每實例的連接埠遞送也走 `.env` 機制：每個實例的 `SIGNALING_PORT` / `MEDIA_PORT` / `SERVE_PORT` 來自該實例的 `.env` 檔（例如 `config/instances/<name>.env`），讓每個檢視器確定性地對準自己的連接埠。

## 相容性

| Kit 應用程式 | 版本 | 是否支援？ |
|-------------|------|-----------|
| Isaac Sim | 6.2.0.1 | 是（owv CI Tier B 使用以 digest 釘選的映像驗證） |
| USD Composer | Kit 107.3.1+ | 是 |
| USD Viewer (kit-app-template) | Kit 107.3.1+ | 是（原始設計對象） |
| 任何啟用 NVCF livestream 的自訂 Kit 應用程式 | Kit 107.3.1+ | 是 |

## 已知限制

- 每個 Kit 實例僅支援一個互動式客戶端（第二個連線會被拒絕）（owv CI unverified，尚未由 owv CI 驗證）
- Firefox 不相容，必須使用 Chrome/Chromium（owv CI unverified，尚未由 owv CI 驗證）

## 範例

- 可嵌入的串流 demo 站台 — [`examples/embedded-site-demo/`](../examples/embedded-site-demo/README.md)

## 疑難排解

- **連線被拒 / 串流始終未出現** — 檢查 `SIGNALING_SERVER` / `SIGNALING_PORT` 是否指向正在執行的 Kit 應用程式，且該 Kit 應用程式已啟用 NVCF livestream。若從遠端瀏覽器連線，請將 `SIGNALING_SERVER` 設為瀏覽器可連線的 Kit 主機位址。搭配 isaac 使用時，請確認信令埠與其 `livestream.ports.signal` 一致。在 `stream-only` 模式下，檢視器嘗試連線期間顯示 `connecting to <server>:<port>...` — 它不會宣稱串流已經成功，因為在第一個影格渲染出來之前根本無從得知；若約 20 秒後仍沒有畫面，訊息會變成 `no video from the source -- it never started. Check that it is running, then reload.`。若生產端稍後才啟動，只要真正的影格開始送達，該訊息就會自行消失：檢視器在背景仍持續重試 session 啟動，而已渲染的影格優先於檢視器自己稍早下的判斷 — 這種情況不需要重新整理。而且只要影格持續送達，這些背景重試就會保持安靜：正在播放的畫面優先於重試所宣稱的任何事，讀出區不會被重新畫到一個正常運作的串流之上。
- **串流中途畫面凍結，並顯示 `stream stopped -- waiting for frames to resume...` 或 `stream ended -- the source is gone`**（僅 `stream-only`） — 串流開始後 Kit 生產端消失了。檢視器會從串流函式庫得知，若函式庫沒有任何通知，也會直接從畫面本身判斷：約 5 秒沒有新影格就足以判定。前者表示檢視器正在等待畫面是否回來；系統不會自動替你重新連線，若約 15 秒內沒有新影格，會升級為後者的終止訊息。待 Kit 應用程式恢復後重新整理頁面，通常才是取得新串流的方式；但只要影格真的重新開始送達，該訊息就會自行消失，而不會壓在正常播放的畫面上。請檢查串流主機上的 Kit 程序。
- **容器啟動後立即結束** — entrypoint 在渲染前會驗證設定，無效值會被拒絕並印出錯誤訊息，而非啟動一個壞掉的檢視器。會被拒絕的有：`SIGNALING_PORT`、`MEDIA_PORT` 不是「1..65535 且不帶前導零」的整數 — `80x`、`0`、`99999`、`049100`、`123456` 都會失敗；明確設為空值的 `SERVE_PORT`，或`SERVE_PORT` 既不是這樣的整數、也不是埠部分同樣合規的 `tcp://<host>:<port>` endpoint（`serve -l` 其餘兩種形式 `unix:` / `pipe:` 會被指名拒絕）；或含非法字元的 `SIGNALING_SERVER`。請依錯誤訊息修正對應的環境變數。
- **開啟瀏覽器主控台**（F12） — WebRTC 連線錯誤會記錄在那裡。

## 冒煙測試

詳見 [TEST.md](test/TEST.md)。

CI 強制檢查測試收集數量的下限。`test/test-floor.json` 設定各套件的最低測試數。若套件收集到的測試數低於下限，或宣告的測試檔案遺失，`script/ci/check_test_floor.py` 會使該 stage 的建置失敗。`example` stage 彙整 `devel-test`、`stream-only-build` 與 `e2e-test` 的驗證紀錄。託管 CI 會執行 Bats、Node 與兩個託管的 Playwright 專案，Tier B 專案僅透過 `--list` 計數。實際執行 Tier B 需要 GPU job。降低下限須另立 commit 並說明原因（見 [TEST.md](test/TEST.md)）。

除了每個 PR 都會跑的關卡之外，還有一個 `tier-b-visual-e2e` job 跑在自架的 GPU runner 上 — merge queue 裡改到文件以外內容的每一筆（`main` 一律經過 merge queue 合併，#109）、每次 push 到 `main`、每個 tag 都會跑，PR 上不跑（屬於 org 第 4 層系統整合測試，#142）；沒有每晚排程（#106）：它會啟動真正的 Kit 串流來源，並先在 Xvfb 下以有頭模式 Chromium 執行診斷（擷取整個視窗），再以無頭模式 Chromium 執行驗收，驗證 `stream-only` 檢視器真的有畫面 — `RTCPeerConnection` 進入 connected、收到 remote track、`videoWidth > 0`，而且抽樣的畫格不是全黑 — 讓「有畫面」這件事由 CI 證明，而不是靠人盯著頁面看。 也可以透過 `workflow_dispatch` 設定 `run_tier_b=true`，按需執行 Tier B。這個 job 在成功、失敗或取消時都會上傳 `tier-b-visual-e2e-evidence`（含 `tier-b-frame.png`、`tier-b-frame-stats.json`、`headed-tier-b-window.png`、`headed-tier-b-window-status.png`、`headed-tier-b-window-status.json`、`headed-tier-b-frame-stats.json`、`headed-tier-b-first-frame.json`、`tier-b-first-frame.json` 和日誌），因此即使測試通過，也能在 Actions 執行紀錄中查看實際畫格。對於 merge queue 裡的項目，另一個由 GitHub 託管的 `tier-b-pr-evidence` job 會在 PR 留下繁體中文（zh-TW）留言，附上判定結果、畫格尺寸、`meanLuma`、`brightFraction`、`patchFraction`，以及 artifact 和執行紀錄的連結；這個 job 獨立於 `gate` 與發布流程，失敗不會阻擋流程。

這個 job 同時也是發布關卡：任何版本都必須在該 commit 上通過它才能發布，沒有 override、沒有 `continue-on-error`，因此 GPU runner 不可用時發布會被擋下而不是放行。這套接線本身也在測試涵蓋範圍內 — `release_gate_workflow.bats` 會讀取 `.github/workflows/main.yaml`，只要關卡的 `if:` / `needs:` 結構被拿掉就會失敗；而且它會對「只刪掉該項性質」的工作流程副本再跑一次檢查器，證明每條斷言真的會紅。 這個檢查涵蓋 job 層級、step 層級，以及從檔案本身推導出來的「會發布東西的 job」集合，而不是一份寫死的名單；對兩個「工作內容就是單一 driver」的 job（`tier-b-visual-e2e`、`verify-tag-shape`），它會斷言那道指令原封不動、無條件執行，且該 job 內不得有第二個以其他寫法呼叫同一支腳本的 step — 因為 gate job 就算跑起來什麼都沒做，仍然回報 `success`，而那正是 `needs:` 唯一看得到的東西。這道 pin 綁的是「這道指令真的被執行」而不是「這串字出現過」：呼叫 driver 的 step 不得帶 `shell:`、`working-directory:`、`env:`，那兩個 job 與 workflow 層級也不得有 `defaults.run` — 因為 `shell: cat {0}` 會把被 pin 的指令印出來而不是執行它，`TIER_B_*` 變數則決定它去看哪個 image，兩者都不會動到 reviewer 讀的那一行。另外 `devel-test` stage 現在複製整個 `.github/workflows/` 目錄而不是指名單一檔案，並有一個 case 斷言目錄裡到底有哪些檔案，所以「新增第二個會發布的 workflow」是一個紅掉的測試而不是一片安靜；檢查器本身仍然只讀它被指定的那一份 workflow。而且它是把 workflow 當成 YAML 解析，不是拿文字去比對 pattern：`script/ci/check_release_gates.py` 用真正的 parser 讀 `.github/workflows/main.yaml`，因為先前兩版文字比對的實作都被 review 繞過去了；運算式比對也改成不分大小寫，因為 `if: ALWAYS()` 曾經把只比對小寫的版本整個繞過去。它刻意只當一道窄關卡：它看不到什麼的完整權威清單放在 `script/ci/check_release_gates.py` 的檔頭，只留那一份，不在這裡重述。

`script/ci/required_checks.json` 抄錄了 main 的 merge queue ruleset（28318076）要求的 `gate`，以及 tag ruleset（22380777）要求的 `call-docker-build / docker-build`。`required_check_name.bats` 透過 `script/ci/check_required_checks.py` 離線比對 workflow 中明確指定的 `gate` job 名稱與該 JSON。檢查不會讀取 GitHub 上生效的 ruleset，因此任一 ruleset 的 required check 有變更時，都必須同步更新 JSON。Tag ruleset 刻意保留 `call-docker-build / docker-build`，直接要求 reusable workflow 的 build check。若 tag 改用 `gate`，就會要求包含 GPU job 的總結檢查。內層的 `docker-build` 無法離線驗證。

同一個 job 現在**每次推 tag 也會跑**，而且 GitHub Release 與 GHCR image 都以它為前置關卡：沒有替該 commit 驗證過畫面，就不會發佈任何版本。這裡刻意沒有留任何強制放行的開關 — GPU runner 不可用時，release 會被擋下來，而不是在未驗證的情況下發佈。

另外還有一個 `runtime-boot` job（hosted runner，不需要 GPU，執行範圍與 build 相同：改到文件以外內容的 PR、merge queue 的每一筆、push 到 `main`、每個 tag），照部署方式啟動 `runtime`：用 repo 出貨的 `setup.toml` 跑 `setup.sh`，再以這次專屬的 compose project 執行 `run.sh -t runtime -d`（#136）。它只建置一次映像，移除第一個容器後重新套用設定並啟動第二次。兩次都確認容器收到設定的 `MEDIA_PORT`，且 bundle 第一次將空值渲染為裸 `null`，第二次渲染為數字 `47998`。每次都要求容器維持 `running` 且 `RestartCount` 為 0、`SERVE_PORT` 回所選 app 的 `index.html`、`[environment]` 的每個值原樣出現在容器內、送 `SIGTERM` 後會結束，最後一律收掉。build 階段的 smoke 從不啟動 compose service，所以像 `SERVE_PORT=` 空值這種 `setup.toml` 寫錯，以前 CI 照樣綠、部署出去的容器卻一直重啟。Release 與 image 也以這個 job 為前提。本機執行：`bash script/ci/runtime_boot_smoke.sh`（`SERVE_PORT` 上已經有服務在回應時會拒絕啟動）。`--print-expected-env` 旗標印出的是 repo 出貨的 `setup.toml` 的值，CI 比對的則是暫時覆寫後的值。`script/ci/serve_parentage.sh` 檢查 `serve` 是 init 的直接子行程（掉了 `exec` 會多一層 shell，HTTP 卻照樣回 200）。

在有 GPU 的主機上也可以在本機跑同一套驗收：

```bash
just docker build -t e2e-test        # 檢視器 + 瀏覽器打包在同一個 image
bash script/ci/tier_b_visual_e2e.sh  # 啟動來源端，驅動瀏覽器
```

它使用帶 instance 編號的容器名稱，並且會先探測 port 是否空閒，因此不會干擾同一台主機上正在執行的開發或展示環境。

## 授權條款

[Apache-2.0](../LICENSE)
