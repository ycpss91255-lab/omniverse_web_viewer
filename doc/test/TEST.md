# TEST.md

> **No suite total is recorded here, and that is the decision** (aligned
> with base ADR-00000028 sec. 1). An aggregate over the working tree names
> nothing it measured, so it is wrong between every commit and its resync,
> and the line that carried it was one every branch had to edit. Ask the
> run instead: the CI build reports what it ran, and a released version's
> figure belongs to that release.
>
> Bats test descriptions are authored beside the tests as `# why:` markers
> in the spec files, not in this document; a future `sync-doc-counts.sh`
> will regenerate the bats catalogue sections from those markers.

Layout follows base ADR-00000012, the tool-first convention as of base v0.42.0: `test/<tool>/<category>/<stage>/` at the multi-tool repo level, where the leaf names the Dockerfile stage the specs are built to run in, so the specs a stage owns are exactly the ones its `COPY` names. Each npm package still carries its own single-tool `test/`, and `test/e2e/` stays flat (three browser suites across four Playwright projects, plus Node checks; its runners resolve self-relatively).

## 測試層級對照（org 五層，ISTQB CTFL v4.0.1 §2.2.1）

依 org 的測試分級規範（ycpss91255-lab/.github#56，五層定義；#55，三階段；正式規範在 ycpss91255-lab/software_factory#59）把 owv 現有的每一個 test suite 歸到一層。規範允許用對照表，不強制搬目錄，所以目錄維持上面的 tool-first 配置，層級只記在這張表。本節只做歸類，不改變任何 suite 的內容或執行方式（#141）。

### 五層的名稱與判準

| # | `--level` | 中文 | ISTQB 原名 | owv 的判準 |
|---|---|---|---|---|
| 1 | `unit` | 元件測試（單元測試） | Component testing (unit testing) | 只載入一支腳本或一個模組，其餘一律替身：`connectStream` 的 `_lib` seam、PATH 上的 stub `docker`、測試自建的暫存 git repo、固定輸入 |
| 2 | `integration` | 元件整合測試 | Component integration testing | 兩個以上自家產物一起用真的（entrypoint 與建好的 dist、checker 與真的 `main.yaml`、README 與 `setup.toml`），但沒有把產品整個啟動起來 |
| 3 | `e2e` | 系統測試 | System testing | 啟動建好的映像、照產品的方式 serve，對整個產品斷言；外部系統可以模擬（不存在的 signaling host、瀏覽器內的 WebRTC loopback），不依賴任何外部服務的即時狀態 |
| 4 | `external` | 系統整合測試 | System integration testing | 接真的外部系統：真的 Kit producer（NVIDIA 的 Isaac Sim 映像）、真的 GPU runner |
| 5 | `acceptance` | 驗收測試 | Acceptance testing | 使用者能不能用：維護者在真的 GPU 主機上開瀏覽器看到串流畫面。結果只代表那一臺機器 |

**第 3、4 層的分界是外部依賴**（.github#56「界線說明」，以及 owner 2026-11-29 的釐清：https://github.com/ycpss91255-lab/.github/issues/56#issuecomment-7250043770 ）：外部可以模擬就是第 3 層；只要接真的外部系統就是第 4 層。真的外部系統只指 org 外的東西，例如 NVIDIA 官方映像、GitHub API、GHCR 推送與拉取的副作用、硬體。**org 內其他 repo 發佈、版本固定的映像算內部元件**，用到它不會讓測試升到第 4 層。

- 同樣是 Playwright，`config-dial` / `status-loopback` 在第 3 層，`tier-b-visual` 在第 4 層（接 NVIDIA 官方 `nvcr.io/nvidia/isaac-sim` 與 GPU 硬體）。
- `devel-test` stage 的 ShellCheck、Hadolint、bats 來自 base 發佈、版本固定的 test-tools 映像（`Dockerfile` 的 `FROM ${TEST_TOOLS_IMAGE} AS test-tools-stage`）。這個映像是內部元件，所以 bats 檔案照它們自己的範圍分在第 1、2 層，不因此升到第 4 層。

靜態檢查（lint、byte-compile）與門檻（coverage）不是測試層級，另列一列。

### 每個 suite 的層級

| Suite | 層級 | 判斷依據 |
|---|---|---|
| `packages/stream-core/test/`（`node --test`） | 1 `unit` | NVIDIA streaming library 經 `_lib` seam 換成替身，registry-free；`manifest.test.js` 只讀 `package.json` |
| `apps/stream-only/test/`（`node --test`） | 1 `unit` | `resolveTarget`、`streamStatus` 的輸入（target、frame 事件、library 回呼）由測試注入，不載入 NVIDIA streaming library、不需要 Vite；`manifest.test.js` 只讀兩個 manifest 比對 major |
| `examples/embedded-site-demo/test/`（`node --test`，經 `example_demo.bats` 在映像內執行） | 1 `unit` | 只測 example 自己的 `resolveTarget` |
| `test/static-server.test.mjs`（`node --test`，在 `devel-test` 執行） | 17 `integration` | 透過 HTTP 驗證靜態伺服器回傳實際建置的 stream-only 入口頁及 dist 檔案的內容與 MIME 類型，並在 SPA 路徑找不到檔案時回傳入口頁；路徑經一次解碼後若含有 `..` 區段或空字元，或百分比編碼無效，會拒絕請求並回傳 HTTP 400。原始請求目標未以 `/` 開頭，或解碼後的路徑含有 `//`，也會回傳 HTTP 400。指向 dist 根目錄外的符號連結會回傳 HTTP 403，且回應本文為空。非 GET、HEAD 的請求在解析目標前即回傳 HTTP 405。解碼後的路徑若含有反斜線，也會回傳 HTTP 400。非一般檔案（例如 FIFO）也會回傳 `index.html`。dist 內指向 dist 內檔案的符號連結，其 `Content-Type` 依目標檔案的副檔名決定。 |
| `derive_image_tag.bats` | 15 `unit` | 單一腳本 `derive_image_tag.sh`，輸入是 ref 表 |
| `tier_b_visual_e2e.bats` | 65 `unit` | 單一 driver 的結束碼；`docker` 是 PATH 上的 stub，沒有 GPU / Kit / docker daemon |
| `tier_b_runner.bats` | 5 `unit` | 以 stub 驗證 runner 的 Playwright 執行順序、`DISPLAY`、子行程清理與 Xvfb 中途退出時的處理，以及有頭模式與 headless 之間的等待時間與 Xvfb 尺寸設定 |
| `tier_b_mode_evidence.bats` | 1 `unit` | 以固定輸入與暫存目錄驗證 `writeModeEvidence` 的檔名及 JSON 內容 |
| `tier_b_screen.bats` | 1 `unit` | 驗證 `parseXvfbScreen` 的尺寸解析、預設值與格式檢查 |
| `tier_b_status_evidence.bats` | 1 `unit` | 驗證 `captureStatusEvidence` 的視窗狀態截圖檔名、DOM 文字、PNG 寬高與 Xvfb 畫面尺寸比對結果，並確認截圖失敗時記錄 `statusCaptured: false` 與 `captureError` |
| `tier_b_picture_evidence.bats` | 1 `unit` | 驗證 `recordPictureEvidence` 依專案名稱選擇模式、擷取視窗與決定是否繼續產生 attestation |
| `tier_b_spec_wiring.bats` | 5 `unit` | 檢查 Playwright spec 的畫面證據、啟動狀態證據與視窗擷取函式匯入，證據函式的呼叫次數與有頭專案的名稱判斷，以及既有首幀日誌與影格產物只由 headless 專案輸出，並確認有頭模式的畫面樣本日誌使用 `[tier-b-headed] sample:` 前綴 |
| `tier_b_docs_sync.bats` | 3 `unit` | 從證據模組推導有頭模式的產物檔名，檢查四份 README 與測試說明是否記載這些證據，並驗證 runner 先在 Xvfb 下執行有頭專案，再執行 headless 專案 |
| `tier_b_producer.bats` | 14 `unit` | `tier_b_producer.py` 不需要 Kit 的部分（stage 建構以假 `omni.usd` / `pxr` 驗證）；真實 USD / camera / streaming 留給第 4 層 |
| `require_attestation.bats` | 17 `unit` | 單一腳本的拒絕分支 |
| `verify_tier_b_attestation.bats` | 35 `unit` | 單一 verifier 的拒絕分支，輸入是測試給的 attestation 檔 |
| `ci_scope.bats` | 19 `unit` | `changed_scope.py`、`gate_result.py` 各自單獨測；git diff 來自測試建的暫存 repo，不碰 GitHub |
| `ci_no_gitlink_overlay.bats` | 7 `integration` | 在測試自建的暫存 git repo 執行 `check_no_gitlink_overlay.sh`，斷言結束碼與訊息。另解析真的 `.github/workflows/main.yaml`，確認 checker 是 hosted job 的無條件步驟，且該 job 列在 `gate.needs`。 |
| `check_release_tree.bats` | 18 `integration` | 在暫存 Git 儲存庫執行 `check_release_tree.sh`，以實際的 tag 與 Git tree 驗證比對，並用 `gh` 替身提供 CI 結果。 |
| `commands_table.bats` | 11 `integration` | 驗證指令表的 CI job 與手動依據，檢查已提交的指令表和生成文件，並比對公開 recipe 與 README 指令 |
| `stale_naming.bats` | 16 `integration` | 用暫存目錄與 NUL 分隔的檔案清單執行 `check_stale_naming.py`，斷言結束碼與命中位置，並在暫存 Git 儲存庫驗證透過 Git 索引列舉檔案的行為。 |
| `test_collection_floor.bats` | 35 `integration` | 用暫存測試資料與實際的清單檔驗證 `check_test_floor.py`、`collect-bats` 與 `inventory`，並解析 `Dockerfile` 與 `main.yaml` 的結構。 |
| `example_demo.bats` | 9 `unit` | example 原始碼與 stage 的契約（依賴、import、sentinel、signaling protocol 預設值）與它自己的 `node --test` |
| `omniverse_web_viewer_env.bats` | 41 `integration` | 真的 entrypoint 對真的建好的 `/app/*/dist` 重新 render sentinel、驗 signaling protocol 與 signaling / media port；不 serve、不開瀏覽器，所以不是第 3 層 |
| `readme_operator_claims.bats` | 9 `integration` | 四語 README 寫給使用者的設定範例與真的 `setup.toml` 兩個自家產物之間的介面（README 提到的變數必須存在於 `setup.toml`）。`env_N` 文法由測試自己的 `case` 重述，不執行也不讀 `setup.sh`，所以 `setup.sh` 的文法改了這個測試不會發現。另比對四語 README 的 isaac 操作說明，檢查指令、環境變數與設定鍵是否齊全。另比對四語 README 的 Isaac Sim 相容性表版本與 Tier B 釘選的版本一致（owv#285）。檢查四語 README 的「已知限制」標題已移除版本號，且每條限制都標註 `owv CI unverified`（owv#285）。比對四語 README 疑難排解的啟動說明與檢視器的實際狀態文字及 120 秒保底上限（owv#345）。另比對四語 README 的串流中途疑難排解與檢視器的重連及終止行為（owv#345）。 |
| `app_dir_permissions.bats` | 3 `integration` | `COPY --chown` 只設定 `dist` 的所有權，並隱式建立父目錄 `/app` 與 `/app/stream-only`。目錄權限與入口頁可讀性是出貨的 devel-test 映像建置產物的屬性，在實際建好的映像內用 `stat -c` 與 `test -r` 驗證 |
| `no_usd_viewer_dist.bats` | 4 `integration` | Dockerfile 的 `RUNTIME_SMOKE_CMD` 預設值與 workflow `build_args` 的副本是兩個自家產物；兩邊各自解碼後必須是同一條只 serve entrypoint 實際 serve 的 dist 的命令。解碼用真的 shell 與 YAML parser，dist 路徑讀 `entrypoint.sh`，不在測試裡手寫 |
| `no_upstream_submodule.bats` | 2 `integration` | Dockerfile 不得有來源在 `src/` 或 `overlay/` 的 `COPY` / `ADD`（含 `./src/` 前綴、JSON array 寫法、大小寫變體，以及整個 context 的 `COPY . /app`，僅 `ctx-listing` stage 豁免），也不得有未鎖版的 `npm install`（含 `npm i`、`npm add`、多空白寫法；只允許 `npm ci` 與 `npm install -g|--global <pkg>@<x.y.z>`）；先用正反兩組 fixture 證明 matcher 咬得到，再對真的 Dockerfile 斷言 |
| `release_gate_workflow.bats` | 242 `integration` | `check_release_gates.py` 讀真的 `.github/workflows/main.yaml`，並對它的變體斷言；checker 與 workflow 兩個自家產物一起用真的。workflow 本身不被執行 |
| `required_check_name.bats` | 24 `integration` | `check_required_checks.py` 離線比對出貨的 workflow 和 `required_checks.json`，用這兩份檔案的變異副本驗證違約及格式錯誤會失敗，並確認保留 `name: "gate"` 時可重新命名 job key |
| base 提供的 specs（`.base/dist/test/bats/smoke/{shared,devel-test}/`：`entrypoint.bats`、`reproducibility.bats`、`display_env.bats`、`script_help.bats`） | 依 base 的分類 | base 擁有，與 owv 的 specs 在同一次 `bats /smoke_test/` 執行；層級由 base 的對照決定（base ADR-18 只採四層，見 software_factory#59 第 7 點），owv 不另行歸類 |
| `runtime-test` stage（serve stream-only dist + curl 200，加兩個 posture guard） | 3 `e2e` | 對要出貨的 `runtime` 映像本身斷言：serve 起得來、沒有 passwordless root、沒有 toolchain |
| `playwright-projects.check.mjs`（`node --test`，`e2e-test` stage） | 3 `integration` | 載入實際的 Playwright 設定並列出兩個 Tier B 專案的測試，驗證啟動參數與 spec 選擇，無須啟動瀏覽器 |
| `tier-b-window-capture.check.mjs`（`node --test`，`e2e-test` stage） | 1 `integration` | 啟動實際的 Xvfb 與有頭模式 Chromium，驗證擷取結果包含整個 Xvfb 畫面與瀏覽器內容 |
| `config-dial.spec.ts`（Playwright，`e2e-test` stage，6 個案例） | 3 `e2e` | 映像內用正式 entrypoint render 後 serve 真的 dist，headless Chromium 對整個 app 斷言；signaling 是不存在的測試 host（`203.0.113.7:49177`），外部系統是模擬的 |
| `status-loopback.spec.ts`（Playwright，`e2e-test` stage，8 個案例） | 3 `e2e` | 同上；media 來自瀏覽器內的 WebRTC loopback（canvas `captureStream()`），沒有 GPU / Isaac / Kit |
| `tier-b-visual.spec.ts`（Tier B，`tier-b-visual-e2e` job，兩個專案各收集 1 個案例） | 4 `external` | 接真的外部系統：NVIDIA 的 `nvcr.io/nvidia/isaac-sim` 映像（digest 釘住）在 self-hosted GPU runner 上當 producer，先在 Xvfb 下以有頭模式 Chromium 執行診斷，再由無頭模式 Chromium 驗證畫面與 WebRTC 解碼影格增量，並決定驗收結果 |
| 人工 GPU 驗收 | 5 `acceptance` | 維護者在真的 GPU 主機上開瀏覽器確認：`stream-only` 開機直接進 stream、不用點、有畫面。不在 CI 裡 |
| 靜態檢查：ShellCheck（`devel-test`：`/lint/`、`/ci/*.sh`）、Hadolint（`devel-test`：`Dockerfile`）、eslint（`stream-only-build`：`stream-only`；`example` stage：`embedded-site-demo`）、`check_release_gates.py` 的 byte-compile（`release_gate_workflow.bats`） | 靜態檢查 | 不執行受測程式 |
| coverage 門檻 | JS 與 Python 的行覆蓋率門檻（各 90%） | JS：`stream-core` 的 `npm test` 用 Node 測試執行器量測 `src/**` 的行覆蓋率，`--test-coverage-lines=90` 由 `stream-only-build` 與 `example` 兩個 stage 執行。Python：`test/coverage-gate/python.coveragerc` 設定 `source = /ci` 與 `fail_under = 90`，納入 `/ci` 下每個 `.py`（由 `script/ci/` 複製而來，包含 `script/ci/*.py`），未執行的檔案以 0% 計，沒有排除項目。Dockerfile 的 `devel-test` 透過 `.pth` 收集 bats 啟動的 Python 子行程覆蓋率，合併後以 `coverage report` 執行行覆蓋率門檻。Shell 沒有 coverage 門檻。 |

### 每一層在哪些階段執行（`main.yaml` 現況）

`call-docker-build`（base 的 `build-worker.yaml`）build `devel-test`、`devel`、`runtime-test`、`runtime` 與 `extra_stages: e2e-test`，第 1–3 層與靜態檢查都是這些 stage 的 `RUN`，所以跟著同一個 job 執行。它依 `changes` job（`script/ci/changed_scope.py`）的 `viewer` 決定要不要跑：PR 與 merge queue 只要改到任何一個不是文件的檔案（`*.md`、`doc/`、`LICENSE` 以外）就跑；push 到 main、tag、手動 dispatch 一律跑。另外 `build-worker.yaml` 的 `build` job 有同 repo guard：**fork PR 的 build 會被跳過，第 1–3 層與靜態檢查都不跑**，該 workflow 的結果 check 會失敗並要求改從同 repo branch 送出；merge queue 因為 `main.yaml` 傳了 `merge_group_same_repo: 'true'` 而視為同 repo。

| 層級 | PR | merge queue（`merge_group`） | push 到 main | tag（`v*.*.*`、`-rcN`） |
|---|---|---|---|---|
| 靜態檢查（有接上 stage 的部分，見下方「與規範不一致」） | 同 repo branch 的非文件變更：ShellCheck、Hadolint、`stream-only` 的 eslint、byte-compile | 非文件變更時同左 | 同左 | 同左 |
| 1 `unit` | 同 repo branch 的非文件變更：全部 | 非文件變更時全部 | 全部 | 全部 |
| 2 `integration` | 同 repo branch 的非文件變更：全部 | 非文件變更時全部 | 全部 | 全部 |
| 3 `e2e` | 同 repo branch 的非文件變更：全部 | 非文件變更時全部 | 全部 | 全部 |
| 4 `external`（Tier B） | 同 repo branch 的非文件變更 | 非文件變更 | 一律 | 一律，且是 `call-release` 與 `publish-image` 的硬性 `needs`（`require-picture-evidence` 再驗 attestation） |
| 5 `acceptance` | 不跑 | 不跑 | 不跑 | 不在 CI；維護者在正式版 `vX.Y.Z` 前確認 |

- 選擇的單位是整個 build，不是個別 suite：只要不是純文件變更，第 1–3 層就全量跑，沒有「只跑受影響的測試」。
- 靜態檢查不是全部都有跑：`packages/stream-core` 的 `lint` script 沒有任何 stage 執行，`example` stage 的 eslint 不在 CI 的 build 路徑上（見「與規範不一致的地方」）。
- merge queue 只等 `gate` 一個 check（`script/ci/gate_result.py`，#109）。Workflow 以 `name: gate` 固定名稱，由 `required_check_name.bats` 離線驗證（owv#244）。
- 手動 dispatch 跑第 1–3 層；第 4 層只在勾選 `run_tier_b` 或填了 `publish_image_tag` 時跑。
- **即將改變**：#142 會讓 Tier B 不在 PR 上跑，只在 merge queue、push 到 main、tag、手動 dispatch 跑（第 4 層 PR 欄變成「不跑」）。#136 追蹤第 3 層缺少的「照部署方式啟動」：用 compose 起 `runtime` service（`env_file`、`init`、`restart` 等）尚無測試涵蓋此啟動方式。

### 指令對應

| 指令 | 涵蓋 |
|---|---|
| `just docker build test` | build `devel-test` 目標，連帶 build `stream-only-build`：靜態檢查（ShellCheck、Hadolint、`stream-only` 的 eslint）、第 1 層（stream-core、stream-only 的 `node --test`，全部 bats 第 1 層檔案，含 example 的 `node --test`）、第 2 層（bats 第 2 層檔案），以及 base 的 specs。**不含** `runtime-test`（第 3 層的 serve smoke 與 posture guard）與 `example` stage（example 的 eslint 與完整 build） |
| `just docker build e2e-test` | build `e2e-test` 目標（`FROM runtime`，連帶 build `stream-only-build`，所以包含其中的第 1 層 node 測試與 eslint）：第 3 層的 `config-dial` 與 `status-loopback`。**不含** bats 與 `runtime-test` |
| （本機沒有） | `runtime-test`（第 3 層的 serve smoke 與兩個 posture guard）目前只在 CI 跑：`compose.yaml` 由 base 的 `setup.sh` 產生，沒有 `runtime-test` service（#136「另一項」） |
| `script/ci/tier_b_visual_e2e.sh`（只在 CI 的 self-hosted GPU runner） | 第 4 層。不在本機跑：GPU 是共用的 CI runner |
| 無 | 第 5 層是人工驗收 |

org 統一介面 `test --changed` / `test --all` / `test --level <unit|integration|e2e|external|acceptance>`（.github#60）owv 尚未實作；要等 software_factory#59 的參考實作出來再對齊，到時以本節的層級作為 `--level` 的對應。

### 與規範不一致的地方

| 規範（.github#55、#56、software_factory#59） | owv 現況 | 理由 |
|---|---|---|
| PR 只跑受變更影響的第 1–3 層 | 非文件變更就全量跑 | 第 1–3 層全部是 Docker build 裡的 `RUN`，選擇單位是整個 build；尚未提供依 suite 選擇的函式，也就沒有本機與 CI 共用的 `test --changed`；等 software_factory#59 的參考實作再對齊 |
| mutation、全量 coverage 門檻在 PR 上只對變更的程式碼 | 尚無 mutation testing。JS 與 Python 的行覆蓋率門檻已實作（#85），每次建置執行對應 stage 的測試步驟時，都按各自設定的完整範圍檢查。 | 門檻由 Dockerfile 的 stage 執行，未依 PR diff 篩選程式碼。JS 門檻在 `stream-only-build` 與 `example` 執行，其中 `example` 只在 CI 建置，本機 `just docker build test` 不建置它，`stream-only-build` 的同一道門檻本機與 CI 相同；Python 門檻在 `devel-test`，本機與 CI 相同。純文件 PR（`viewer != true`）由 CI 跳過建置。 |
| 第 4 層不在 PR 上跑 | 同 repo branch 的非文件 PR 會跑 Tier B | 由 #106 照 isaac#434 加入；#142 已決定拿掉（owner 2026-11-29） |
| 第 5 層「無法在 CI 跑的實機／GPU 驗收須有紀錄，否則不發布」 | 人工驗收沒有 CI 可檢查的紀錄；CI 只強制第 4 層的 attestation（`require-picture-evidence`） | 由正式版 `vX.Y.Z` 必須經 owner 明確同意的流程把關；紀錄方式尚未定 |
| 靜態檢查涵蓋所有自家程式碼 | `packages/stream-core` 有 `lint` script，但沒有任何 stage 執行它；`example` stage（example 的 eslint）不在 CI 與 `just docker build test` 的路徑上 | 現況記錄，尚未處理 |

<!-- generated: catalogue sections -->

## test/bats/smoke/devel-test/omniverse_web_viewer_env.bats (41)

The stream-only build preserves sentinel-bearing chunks as `*.js.tmpl` under `/app/stream-only/dist`. On each boot, the entrypoint validates the environment and replaces the server, signaling port, signaling protocol, and media port sentinels.

| Test | Description |
|------|-------------|
| `entrypoint.sh is installed and executable` | Entrypoint check |
| `bash is available on PATH` | Shell availability |
| `SIGNALING_SERVER env defaults to 127.0.0.1` | Runtime env default |
| `SIGNALING_PORT env defaults to 49100` | Runtime env default |
| `SIGNALING_PROTOCOL env defaults to ws` | Checks the devel image environment for the literal value `ws` |
| `SERVE_PORT env defaults to 5173` | Runtime env default |
| `stream-only dist assets exist` | `/app/stream-only/dist` is present in devel |
| `stream-only bundle ships the ov-web-rtc chunk, not the renamed 5.x one` | The shipped bundle carries the 6.x library chunk and not the renamed 5.x one -- manifests are declarations, this is the artifact (#98) |
| `stream-only build preserves all three sentinels in templates` | stream-only carries server/port/media (from `streamTarget.json`) |
| `default mode (stream-only) renders defaults + clears sentinels` | Render path: sentinels gone from `*.js`, kept in `*.js.tmpl` |
| `stream-only unset MEDIA_PORT renders literal null (negotiate, D1)` | Media default = null = SDP negotiation |
| `stream-only MEDIA_PORT=47998 pins the media port` | Media knob pinned when set (D1) |
| `re-render is idempotent with changed values (de-one-shot, #17)` | Second render wins, first value gone |
| `non-numeric SIGNALING_PORT is rejected` | Validation (exit 1) |
| `SIGNALING_PORT with a leading zero is rejected` | `049100` renders as the bare token `049100`, a strict-mode SyntaxError -> black page from a container that started fine (exit 1) |
| `out-of-range SIGNALING_PORT is rejected` | 1..65535, same rule MEDIA_PORT always had (exit 1) |
| `#347 oversized SIGNALING_PORT is rejected by name` | Rejects an oversized digit string with `invalid SIGNALING_PORT` and no shell integer diagnostic (exit 1) |
| `#347 oversized MEDIA_PORT is rejected by name` | Rejects an oversized digit string with `invalid MEDIA_PORT` and no shell integer diagnostic (exit 1). |
| `#347 oversized SERVE_PORT is rejected by name` | Rejects an oversized digit string, bare or as the port of `tcp://<host>:<port>`, with `invalid SERVE_PORT` and no shell integer diagnostic (exit 1). |
| `#347 empty SERVE_PORT is rejected by name` | Rejects an explicitly empty `SERVE_PORT` with `invalid SERVE_PORT` and no shell integer diagnostic (exit 1). |
| `#347 unset SERVE_PORT is accepted` | Skips serve port validation when `SERVE_PORT` is unset (exit 0). |
| `#347 boundary ports 1 and 65535 are accepted` | Accepts 1 and 65535 for all three port variables, including both values in `tcp://<host>:<port>` form for `SERVE_PORT` (exit 0). |
| `#347 six-digit ports are rejected by name` | Rejects 123456 for all three port variables, including in `tcp://<host>:<port>` form for `SERVE_PORT`, with the variable name and no shell integer diagnostic (exit 1). |
| `#347 tcp SERVE_PORT with an empty port is rejected by name` | Rejects `tcp://127.0.0.1:` with `invalid SERVE_PORT` and no shell integer diagnostic (exit 1). |
| `non-numeric MEDIA_PORT is rejected` | Optional-knob validation (exit 1) |
| `out-of-range MEDIA_PORT is rejected` | 1..65535 (exit 1) |
| `MEDIA_PORT with a leading zero is rejected` | Same bare-token substitution, same SyntaxError (exit 1) |
| `out-of-range SERVE_PORT is rejected` | `SERVE_PORT=0` would serve the viewer on a port nobody chose (exit 1) |
| `SERVE_PORT accepts a tcp:// listen endpoint` | `serve -l` takes an endpoint, and that is the only way to scope the listen ADDRESS (`tcp://127.0.0.1:5173` binds loopback only) |
| `a malformed tcp:// serve endpoint is rejected` | Host with no port, and a host with a bad port, both fail fast (exit 1) |
| `a unix:/pipe: serve endpoint is refused by name` | `serve --help` documents four endpoint forms; only the two NETWORK ones are supported. A UNIX socket is unreachable by the browser and by every HTTP gate here, a Windows named pipe cannot exist in the published linux/amd64 image, and the message says that instead of reporting a bad integer (exit 1) |
| `SIGNALING_SERVER with shell/sed metacharacters is rejected` | Validation IS the escaping (security) |
| `env: every CMD that serves the bundle execs it (PID 1 gets SIGTERM)` | MEASURED on the published `0.3.0` image: `docker top` shows `sh -c serve ...` as PID 1, `docker kill -s TERM` leaves the container running, and `docker stop` takes 10.2 s ending in SIGKILL. With `exec` the same image stops in 0.24 s, exit 0. This Bats case runs inside an image and checks only the text in `/lint/Dockerfile` (counted both ways, so a fourth CMD without `exec` is red). The `runtime-test` stage smoke-tests at build time. The `runtime-boot` CI job (#136) covers the real container lifecycle through `script/ci/runtime_boot_smoke.sh`, which deploys with Compose, uses `script/ci/serve_parentage.sh` to check the process tree, and checks that the container exits within the SIGTERM deadline. |
| `env: every ENTRYPOINT is base's orchestrator, not the bringup` | The entry point is base's orchestrator in all three booting stages, so base's logging / watchdog / exec plumbing updates with the subtree instead of being frozen in a repo-owned copy (#77) |
| `env: base's upgrade detectors find no entrypoint or bringup residue` | The bringup is SOURCED by the orchestrator, so an `exec` in it pre-empts the watchdog and a base helper source in it runs that helper twice; base's own upgrade detectors (entrypoint_orchestrator / bringup_residue) must find nothing to warn about (#77) |
| `env: the entry point replaces itself with the CMD (same PID)` | The entry point exec's the CMD (same PID), so `docker stop`'s SIGTERM reaches the workload instead of stopping at a forking parent |
| `SIGNALING_PROTOCOL rejects invalid values` | Rejects unsupported schemes, mixed case, trailing whitespace, and shell punctuation with an error naming the variable |
| `SIGNALING_PROTOCOL rejects an empty value` | Rejects an explicitly empty value with an error naming the variable |
| `the protocol sentinel occurs exactly once in the bundle template` | Counts protocol sentinel occurrences across all stream-only JavaScript templates |
| `SIGNALING_PROTOCOL renders ws and wss` | Parses both rendered protocol strings and checks that no rendered chunk retains the sentinel |
| `unset SIGNALING_PROTOCOL renders ws` | Removes the image environment variable and parses the rendered default `"ws"` |


## test/bats/smoke/devel-test/legacy_ui_mode_ignored.bats (1)

| Test | Description |
|------|-------------|
| `legacy VIEWER_UI_MODE environment variable is ignored (owv#154)` | 以 `stream-only`、`usd-viewer`、任意無效值及空值設定 `VIEWER_UI_MODE`。entrypoint 均成功結束，且 stream-only bundle 均以當次的 `SIGNALING_SERVER` 渲染。 |

## test/bats/smoke/devel-test/legacy_host_yaml_rejected.bats (1)

| Test | Description |
|------|-------------|
| `a mounted /etc/host.yaml fails startup and points to SIGNALING_SERVER (owv#321)` | 分別以檔案及目錄建立 `/etc/host.yaml`，確認 entrypoint 啟動失敗，且輸出同時指出該路徑及 `SIGNALING_SERVER`。 |

## test/bats/smoke/devel-test/app_dir_permissions.bats (3)

owv#222 (#191 項目 3)

預期擁有者與群組皆為 image 使用者，目錄權限模式為 `755`。測試範圍僅涵蓋 devel-test 映像。

| Test | Description |
|------|-------------|
| `/app has the configured image ownership and mode (owv#222)` | `/app` 的擁有者與群組須符合映像設定的使用者，權限模式須符合探測值 |
| `/app/stream-only has the configured image ownership and mode (owv#222)` | `/app/stream-only` 須獨立檢查，擁有者與群組須符合映像設定的使用者，權限模式須符合探測值 |
| `configured non-root user can read the stream-only entry page (owv#222)` | 映像設定的非 root 使用者須能讀取隨映像出貨的入口頁 `/app/stream-only/dist/index.html` |

## test/bats/smoke/devel-test/no_usd_viewer_dist.bats (4)

owv#155：image 不再 build 或出貨 usd-viewer dist（owv#153 / owv#154 之後 entrypoint 只 serve stream-only）。

| Test | Description |
|------|-------------|
| `both RUNTIME_SMOKE_CMD copies decode to one stream-only-only serve+curl (#155)` | Dockerfile ARG 預設值（shell 解碼）與 workflow `build_args`（YAML 解碼）兩份 smoke 命令解碼後逐位元相同；每份只 serve `entrypoint.sh` 的 `assets_dir` 推出的 dist、curl 同一個 port、不含 `usd-viewer`。以前兩份都 serve `/app/usd-viewer/dist` 與 `/app/stream-only/dist` |
| `image ships no usd-viewer dist and keeps the stream-only dist (owv#155)` | Dockerfile 不含 `usd-viewer-build`；devel-test image 沒有 `/app/usd-viewer`，`entrypoint.sh` serve 的 stream-only dist 仍有 `index.html` |
| `test tree has no path reference to the removed app outside the absence assertion (owv#188)` | 掃描 devel-test image 帶的測試樹（`/smoke_test`、`/tierb`、`/e2e-producer`、`/ci`），任何以 `/` 開頭的已移除 app 拼法都不得出現；唯一允許的命中檔是本檔的不存在斷言。這是文字層的次要守衛，fixture 目錄集合由 `runtime_boot_smoke.bats` 把關 |
| `test tree has no e2e mode env var plumbing (owv#194)` | 掃描 devel-test image 的測試樹與 `/e2e-scan`（Dockerfile COPY 進來的 `config-dial.spec.ts`、`run-in-image.sh`、`run-tier-b.sh`），整字 `OWV_MODE` 不得出現；grep 必須回 1（回 2 代表 `/e2e-scan` 不存在、守衛空轉）。pattern 以字串拼接避免命中自己。文字層的次要守衛 |

## test/bats/smoke/devel-test/no_upstream_submodule.bats (2)

owv#156：移除 `src` submodule、`overlay/` 與 devel 階段的 upstream 安裝後，Dockerfile 不得再引入它們。

| Test | Description |
|------|-------------|
| `Dockerfile has no COPY from src/ or overlay/ and no unpinned npm install` | 真的 Dockerfile 的 `COPY` 來源不含 `src/`、`overlay/`；每個 `npm install` 都是 `-g <name>@<x.y.z>`。matcher 先對正反 fixture 自我驗證 |
| `build context has no src submodule checkout, overlay/ or .gitmodules` | `ctx-listing` stage 把 build context 頂層條目列成 `/lint/ctx-top-level.txt`；不得有 `src`、`overlay`、`.gitmodules`，且清單含 `Dockerfile`、`packages` 以確認是真的頂層清單（檔案層級，補 Dockerfile 文字檢查看不到的部分） |

## test/bats/smoke/devel-test/example_demo.bats (9)

| Test | Description |
|------|-------------|
| `example: key files exist` | index.html / package.json / main.ts / resolveTarget.js + its test |
| `example: depends on stream-core + the streaming library only` | Exactly 2 runtime deps |
| `example: imports the factory from stream-core (local copy deleted)` | No duplicate `buildStreamConfig` (S3 dedup) |
| `example: streamTarget.json carries all four sentinels` | Checks the server, signaling port, signaling protocol, and media port sentinels |
| `example: resolveTarget unit tests pass (node --test)` | Runs the example's own glue tests in-image |
| `example: onStart does not claim the stream is live (#63)` | `onStart` fires when an ATTEMPT begins and re-fires on every session-start retry, so `streaming <server>:<port>` reports a live stream with nothing connected. Fixed in `apps/stream-only` on 2026-08-14; this second consumer of the same stream-core interface kept the defect for three weeks and was edited again in between, because nothing asserted it. Over the source, not a rendered page: the demo has no browser suite, and the trade is admitted rather than skipped |
| `example: a failed connect is not rendered with String()` | The library rejects with plain objects (`throw{action,status,info:"..."}`), so `String(e)` is `[object Object]` and the only actionable sentence is discarded. Asserts `describeStreamError` is used instead |
| `example: stage block names no usd-viewer path (owv#152)` | The example stage borrows the default mode dir as a path alias; its block (incl. comments) must not name `usd-viewer`, an app it does not build |
| `example: SIGNALING_PROTOCOL image default is ws` | Checks the literal `ws` ENV declaration in the example Dockerfile stage |


## test/bats/smoke/devel-test/readme_operator_claims.bats (9)

The operator-facing claims that MISCONFIGURE THE PRODUCT when they are wrong. Not a doc-sync tool and not a spell check: the four READMEs each told the user to write `SIGNALING_SERVER = <host-ip>` under `[environment]` in `setup.toml`, and the grammar is `env_N = KEY=VALUE` -- base's `setup.sh` collects only keys beginning `env_`, and one that does not is dropped with no warning and exit 0. Reproduced on a scratch copy before this spec was written: with the README's form `./script/setup.sh apply` exits 0 with zero warnings and the generated `compose.yaml` contains no `SIGNALING_SERVER` at all; with the `env_N` form it carries it. An operator following the primary override instruction got a viewer dialling `127.0.0.1`, HTTP 200, and no picture -- indistinguishable from a broken producer. It shipped for four versions because nothing in this repo reads a README. The `devel-test` stage `COPY`s the four READMEs and `setup.toml` to `/doc/`, below the lint RUNs for the same layer-invalidation reason the workflow COPY gives. The suite also checks that all four READMEs document the isaac viewer workflow (owv#284).

| Test | Description |
|------|-------------|
| `readme: the docs and setup.toml are both in the image` | The spec is worthless if its inputs are missing |
| `readme: the [environment] example uses the grammar setup.sh collects` | Every key in the fenced `[environment]` example must be `env_N`; asserts the block was non-empty, so an example that disappears is not a silent pass |
| `readme: every variable the example names exists in setup.toml` | The README cannot name a variable the shipped `setup.toml` does not set |
| `readme: setup.toml's own [environment] keys are all env_N` | The other direction: the file the README points at must itself hold the grammar |
| `readme: all four editions document the isaac viewer workflow` | Checks that all four READMEs document the stream commands, the `Viewer:` URL, the `OWV_IMAGE` override, and the `SIGNALING_SERVER` address and `livestream.ports.signal` guidance in the isaac workflow and connection troubleshooting (owv#284) |
| `readme: the Isaac Sim compatibility row states the version Tier B pins (owv#285)` | Reads the Isaac Sim tag from the comment above PRODUCER_IMAGE_DEFAULT in /ci/tier_b_visual_e2e.sh (fails loudly on zero or multiple matches), checks it against a hand-written version/digest baseline, and requires each README's single Isaac Sim row to carry exactly that version plus a Tier B and digest basis |
| `readme: Known limitations heading carries no version and each limitation states its basis (owv#285)` | Requires exactly one known-limitations heading per README matching the per-language heading text in full, with no version suffix, and checks that the bullet count is exactly two in all four READMEs. Requires one bullet to name Kit, a separate bullet to name both Firefox and Chrome/Chromium, and every bullet to contain the literal `owv CI unverified`. |
| `readme: startup troubleshooting matches the viewer verdict` | 從 `streamStatus.js` 讀取連線逾時常數與實際狀態文字，要求四語 README 的啟動疑難排解條目說明串流函式庫放棄時的判定與 120 秒保底上限，保留伺服器與連接埠的檢查，並移除過時的約 20 秒與背景持續重試說法（owv#345）。 |
| `readme: mid-session troubleshooting matches viewer recovery` | 從 `streamStatus.js` 讀取 `TERMINAL_ESCALATION_MS`、`FRAME_STALL_POLL_MS` × `FRAME_STALL_SAMPLES` 與實際重連訊息，並從 `buildStreamConfig.js` 讀取 `maxReconnects`。要求四語 README 說明重連訊息、120 秒保底上限、5 次重連嘗試與約 5 秒的畫面停滯偵測，並移除過時的等待畫面恢復、15 秒與不會自動重連說法（owv#345）。 |

## test/bats/smoke/devel-test/derive_image_tag.bats (15)

Guards `script/ci/derive_image_tag.sh`, which decides the GHCR image tag for the `publish-image` job (#66). The release/image pairing only holds because that tag is DERIVED from the git ref instead of typed in, so this is the table of refs a real push produces -- and the only part of the tag-triggered publish path provable without pushing a tag. The script is copied into the image at `/ci/` by the `devel-test` stage and run there.

| Test | Description |
|------|-------------|
| `script is present and executable` | The deriver is actually shipped into the image at `/ci/` |
| `a release tag drops the v (v0.3.0 -> 0.3.0)` | The primary path: git ref -> image tag |
| `an rc tag is preserved (v0.3.0-rc1 -> 0.3.0-rc1)` | Pre-releases are first-class -- the rc is what gets verified |
| `a tag without the v prefix still resolves` | `v` is stripped, not required |
| `the git ref wins over a differing dispatch input` | The escape hatch cannot override a tag -- that would BE the drift |
| `workflow_dispatch input is used off a branch` | The escape hatch works where there is no tag to derive from |
| `a v-prefixed dispatch input is tolerated` | Typing `v0.3.0` in the box still yields `0.3.0` |
| `the resolved tag is the only thing on stdout` | The workflow captures stdout verbatim; provenance stays on stderr |
| `provenance names the rule that fired` | The CI log records WHICH rule produced the tag |
| `a plain main push publishes nothing` | Nothing publishes on a `main` push |
| `a dispatch with an empty input publishes nothing` | An empty escape hatch is a no-op, not a guess |
| `a non-version tag is refused, not published` | `vlatest` can no longer reach the workflow (the push trigger matches the version SHAPE, not `v*`), but the dispatch escape hatch types a version by hand and no glob sees it |
| `a malformed pre-release suffix is refused` | The refs that DO still slip past the trigger: GitHub's tag filters have no alternation or anchored classes, so `v[0-9]+.[0-9]+.[0-9]+-*` accepts `v1.2.3-`, `v1.2.3-rc_1`, `v1.2.3-rc1+b`. The `verify-tag-shape` job stops them by running this script before anything irreversible, so this is the assertion that job rests on |
| `a truncated version tag is refused` | `v0.3` is not MAJOR.MINOR.PATCH |
| `a dispatch input that is not a version is refused` | Same validation on the escape-hatch path |

## test/bats/smoke/devel-test/tier_b_visual_e2e.bats (65)

Guards the EXIT STATUS of `script/ci/tier_b_visual_e2e.sh`, the Tier B driver. Its header says `Exit 0 = a real browser saw a real, non-black frame`, and the workflow's picture gate believes exactly that -- so exiting 0 without having asserted a picture is the one failure this script may never have. It could: `cleanup()` took `local rc=$?` and ended `exit "${rc}"` while trapped on `EXIT INT TERM`, and on a signal path `$?` is the last COMPLETED command (the boot-wait `sleep 5`, i.e. 0). No GPU, Kit or docker daemon is involved -- a stub `docker` on `PATH` answers just enough for the driver to reach its boot-wait loop and stay there, which is the state under test. The script is copied into the image at `/ci/`.

| Test | Description |
|------|-------------|
| `the producer image is pinned by digest, not by a mutable tag` | The producer runs with `--gpus all` on the persistent GPU runner, and registry tags are mutable; the workflow's pull step asks the driver for the reference, so this covers the pull too |
| `the producer is NVIDIA's official Isaac Sim image, not an isaac-built one` | The viewer's contract is with NVIDIA's Kit, so Tier B runs the official image (#103); isaac removes `isaac-stream-source` once nothing pulls it (isaac#432), so neither the run nor the workflow's pull may name it |
| `SIGTERM exits non-zero, so a killed run cannot claim a picture` | A GitHub step timeout / job cancellation must not be readable as a verified picture (143) |
| `SIGINT exits non-zero, so a killed run cannot claim a picture` | Same for an interrupt (130) |
| `teardown runs exactly once on a signal path` | The signal handler and the EXIT handler used to be the same function, so its own `exit` re-entered it and `producer.log` was written twice |
| `the producer runs this repo's scene, mounted read-only` | The scene is this repo's file now (#103), so the run mounts THAT file read-only and hands it to `/isaac-sim/python.sh` AS THE ENTRYPOINT: the official entrypoint `runheadless.sh` treats a command as Kit arguments, so passed as a command the scene never ran and NVIDIA's full streaming app booted instead |
| `the producer runs as the image's own user unless told otherwise` | The official image's user (isaac-sim) owns Kit's directories, so nothing needs root; the old `--user 0:0` was a workaround for isaac#244 in an image no longer run. An explicit override is still honoured |
| `the producer gets a private, sized /dev/shm, not the host's` | `--ipc=host` shares the host's `/dev/shm`, where carb names shared memory by PID; container PIDs repeat, so a file another uid left behind stopped Kit booting (`carb-RStringInternals-14`). `--shm-size=2g` gives the media pipeline room without the shared namespace |
| `no docker run uses the host network or publishes a port` | owv#167 -- with the host network Kit bound its signaling/media ports in the shared runner's namespace, so a Kit stream from another job on the same host collided with it (NVST_R_BUSY). Asserts only the ABSENCE half, on the real argv of EVERY `docker run` the driver emits: no host network, no published port |
| `the argv check rejects every spelling of host network and publish` | owv#168 -- the argv guard must not depend on how a flag is spelled. Literal argv rows run through the token-walk helper `_forbidden_run_args`: attached `-p8080:80` and detached `-p 8080:80` are rejected, a flag that merely carries a port-looking value (`-e PORT=8080`) is accepted |
| `the argv check rejects --publish and --publish= and accepts look-alikes` | owv#168 review round 1 -- `--publish 8080:80`, `--publish=8080:80` and `-d --publish=127.0.0.1:8080:80` are rejected (no other row covered the long spellings). `-e MODE=--publish` (value that looks like the flag) and the `-p`-prefixed long flags `--platform`, `--pull`, `--pid` are accepted |
| `the argv check rejects publish inside a clustered short flag` | owv#168 -- docker accepts clustered short flags. `-dp 8080:80` and `-itp8080:80` are rejected; `-it`, `-dv /a:/b` and `-dvp:/x` are accepted because a value-taking letter (`v`) ends the cluster and the `p` after it belongs to the value. |
| `the argv check rejects publish-all in both spellings` | owv#168 -- `-P` and `--publish-all` publish every EXPOSEd port to a random host port, the same leak as `-p`; both are rejected. `-e MODE=P` (a value that merely looks like the flag) and `--expose 8080` (declares a port, publishes nothing) are accepted |
| `the argv check rejects the host network in every spelling` | owv#168 -- `--network` and its alias `--net`, each with a detached value or an `=`-joined one, put the container on the host network; all four spellings are rejected. `--network container:<name>`, `--network=bridge`, `--net container:x` and `--net=none` are accepted: only the value `host` is forbidden |
| `scanning an argv log fails on a line that publishes a port` | owv#168 -- the rules only protect the driver if the scan applies them to every logged line. A hand-written log whose second line has the attached `-p8080:80` fails and names that line; a log of value-carrying flags (`-e PORT=8080 --network container:a`) passes. The driver test `no docker run uses the host network or publishes a port` runs the same scan (`_assert_argv_log_clean`) over the real stub log |
| `the producer has a private network and the viewer joins it, still dialing 127.0.0.1` | The wiring half: the producer selects no network flag (private default bridge), the viewer carries exactly `--network container:<producer>` (either flag spelling is read the same way), `SIGNALING_SERVER`/`PUBLIC_IP` stay `127.0.0.1`, and `--shm-size=2g` / `--gpus all` are unchanged |
| `host listeners on the serve and signaling ports do not change the run` | A REAL listener on the host holds 5399 and 49399; the driver still passes and hands the containers those same default ports (the old host probe shifted to 5400/49400) |
| `the driver creates no docker network, so none can leak` | Observed on every docker subcommand the driver issues: none is `network`, so there is nothing to remove on the cleanup path |
| `the producer accepts the EULA and does not opt in to data collection` | The official image refuses to start without `ACCEPT_EULA=Y` (approved by the repo owner); `PRIVACY_CONSENT` opts in to data collection and must stay off |
| `a missing scene fails before any container starts` | Handed to docker, a missing bind-mount source is silently CREATED as an empty directory, and the failure surfaces minutes later as Kit refusing to run it |
| `by default the scene is the repo's test/e2e/producer/tier_b_producer.py` | Without an override the scene is resolved from the checkout; in-image the checkout root is `/` and the file is absent, which also proves the default path is checked, not assumed |
| `with no python3 on the host, a matching attestation is verified` | The GPU runner host has no python3; a real, matching attestation must still be verified there, inside a container, and exit 0 |
| `with no python3 on the host, a different commit is still rejected` | Moving the verifier into a container must not open the gate: a commit that is not this run's is still refused with no host python3 |
| `with no python3 on the host, a different run is still rejected` | Same for a run that is not this run -- asserted on the verifier's own refusal, since a run that never verified also exits non-zero |
| `with no python3 on the host, a black frame is still rejected` | Same for a degenerate (black) frame, asserted on the verifier's refusal |
| `with no python3 on the host, an unparseable attestation is rejected` | Same for an attestation that is not JSON at all, asserted on the verifier's refusal |
| `a verifier image that cannot be pulled is a failure, not a pass` | The verifier image cannot be pulled (registry down, no network): nothing verified the picture, so the driver must exit non-zero |
| `verifier output with an extra line is not a frame summary` | The summary is what publish-image is handed; a verifier container that exits 0 having printed more than the one summary line must not be read as a picture |
| `verifier output that is not the summary shape is refused` | Same for a verifier container that exits 0 printing something that is not the summary shape at all |
| `the verifier runs offline in a digest-pinned image with the commit and run passed in` | The verifier container is what decides the gate, so it must be the image the driver names (pinned by digest: GHCR/Hub tags are mutable), run offline, and handed the commit and run it binds the attestation to -- an unset GITHUB_SHA reads as "not applicable" to the verifier, so a missing `-e` would silently disable the commit check |
| `a passing run reports each boot phase and one summary line` | Boot phases (#147): a passing run states every phase and ends with `boot phases: container=... kit_start=... stream_server=... app_ready=... scene_ready=... first_frame=... total=...`, in the CI log and in `boot-phases.txt`. The producer stub's log unfolds in time and is stamped the way `docker logs --timestamps` stamps it; the start, app and ready lines come from the scene itself (`START_MARKER`, `APP_READY_MARKER`, `_ready_line()`) |
| `a producer that never starts Kit fails in the container phase` | The first phase (container -> the scene's start line) has its own budget, `TIER_B_KIT_START_TIMEOUT`; the failure names the phase and the variable, well before the total, and the browser never runs |
| `other output, or docker logs failing, is not Kit starting` | Kit's start is the scene's own start line, not any output: a launcher line before it, or `docker logs` failing and leaving the daemon's error where the log would be, keeps the driver in the container phase. Otherwise the scene budget would start from a moment Kit never reached and the first phase's budget would stop being checked |
| `a scene that never gets ready fails in the Kit phase, naming it` | The second phase (the scene's start line -> its ready line) has its own budget, `TIER_B_SCENE_READY_TIMEOUT`; the summary still shows the Kit start the run did reach |
| `the scene budget starts when Kit starts, not when the container does` | The point of #147: Kit starts 4 s in and is ready 1 s later, and a 3 s scene budget holds, which it could not if it were counted from the container |
| `the total budget is still the backstop over both phases` | With both phase budgets generous, `TIER_B_BOOT_TIMEOUT` still ends the wait and names the phase the producer was stuck in |
| `by default the phases get 180 s and 720 s, inside an unchanged 900 s` | The defaults; #147 keeps the 900 s total. Isaac measured a cold-cache first picture at 215-262 s after start, at least 349 s under load (isaac#529) |
| `a budget that is not whole seconds is refused before anything starts` | `10m` or `1.5` would otherwise reach shell arithmetic minutes into a run; both are refused before any container exists |
| `a budget with leading zeros is read as decimal seconds` | `08`, `010` and `0900` are whole seconds; bash arithmetic would read them as octal and die on `08` / `0900` after the producer is already running, or read `010` as 8, so the driver normalises them to decimal first |
| `in CI the producer's timestamped log is printed, folded` | On GitHub Actions the whole timestamped producer log goes into the job log inside `::group::`, on success too (the job log is where the phase markers are confirmed); off CI there is no group syntax |
| `the driver takes the VRAM baseline before the producer starts and reports the peak after teardown` | #175: the library is only worth anything if the driver calls it; baseline before the producer's `docker run`, report after teardown in the job log and in the step summary |
| `tier_b: the producer is stopped only after the viewer reports a stable stream` | owv#198: the driver stops the producer from the host only after the spec announces a stable stream (`producer-loss-ready`); stopping at a fixed delay or at viewer start would cut the stream before any picture. The order is read from the stub's own event log (`VIEWER_READY` before `STOP <producer>`) |
| `tier_b: the producer is not stopped before the spec writes producer-loss-ready` | owv#198 review round 1: the stub delays `producer-loss-ready` by 2 s (`OWV_STUB_LOSS_READY_DELAY`) and records `STOP_BEFORE_READY` if a `STOP` line already exists when it writes it; the driver must stop only after `READY_WRITTEN`, so a stop at a fixed delay or at viewer start fails |
| `tier_b: a spec that never reached the producer-loss phase fails the run` | owv#198: the spec exits 0 and writes the attestation but never writes `producer-loss-ready` (skip, early return); the driver treats the missing evidence as a failure ("never reached the producer-loss phase") and prints no PASS line; it also asserts the events log has no `STOP <producer>` line, since no stable picture was ever announced (review round 1) |
| `tier_b: a producer that could not be stopped fails the run` | owv#198: `docker stop` of the producer fails, so no `producer-stopped` marker exists even though the spec wrote a passing `producer-loss.json`; the driver fails the run ("producer was never stopped") and prints no PASS line |
| `tier_b: a producer-loss phase that left no result fails the run` | owv#198: the spec announces `producer-loss-ready` but writes no `producer-loss.json` (threw or was killed while sampling); the stub viewer runs with `OWV_STUB_LOSS_MODE=ready_only`. The driver must exit non-zero, name `producer-loss.json` in its log and print no PASS; announcing the phase is not a verdict. |
| `tier_b: a producer-loss result that is not a passing sequence fails the run` | owv#198: the stub viewer writes a `producer-loss.json` that is `ok:false`, a `["terminal"]`-only sequence (spaced spelling), or `ok:true` with `elapsedMs` 120001; the driver does not trust the spec's `ok` alone, so it must exit non-zero, name `producer-loss` in its log and print no PASS. |
| `tier_b: the driver tells the spec the producer was stopped, after the stop` | owv#198: after `docker stop` of the producer the driver creates `producer-stopped`, the file the spec waits for before sampling `#stream-status`; the stub viewer (`OWV_STUB_WAIT_STOPPED=1`) waits for it and logs `SAW_PRODUCER_STOPPED`, and the order `VIEWER_READY`, `STOP <producer>`, `SAW_PRODUCER_STOPPED` is read from the stub's own event log |
| `tier_b: the driver allows the detection tolerance past 120000 ms and no further` | owv#237: a producer-loss result carrying `toleranceMs` 7000 (5 x 1000 ms stall samples + 2000 ms stop grace, `script/ci/producer-loss-limits.json`) passes the driver at `elapsedMs` 127000 (120000 + 7000) in a compact and a spaced spelling and fails at 127001; the bounds are hand-written literals. A result without `toleranceMs` keeps the plain 120000 limit (the 120001 row above) |
| `tier_b: the driver rejects a producer-loss tolerance the limits file does not back` | owv#237: the result is written by the spec, so a claimed `toleranceMs` must equal poll x samples + grace from `producer-loss-limits.json`; 130000 ms with a claimed 99999 ms fails with `tolerance mismatch` instead of passing on the subtraction alone |
| `tier_b: the driver fails closed on a malformed toleranceMs in the producer-loss result` | owv#237: a `toleranceMs` that is present but not a non-negative integer (`"7000"` as a string, `-5`; compact and spaced spelling) matches no number pattern; the driver must fail with `malformed toleranceMs` instead of reading it as 0 and passing a 41800 ms result |
| `tier_b: the driver reads the tolerance from the limits file it is pointed at` | owv#237: with `TIER_B_LOSS_LIMITS` pointing at a file of poll 500 x 4 samples + 1000 ms grace (3000 ms), a result claiming 3000 ms passes at 123000 ms and fails at 123001 ms (a driver hard-wiring 7000 ms would reject the claim as a mismatch); a pointed-at file that does not exist fails with a `... is missing` message naming it, not an arithmetic error |
| `tier_b: a passing producer-loss result is reported in the log and the step summary` | owv#198: with the stub viewer writing a valid `reconnecting -> terminal` result (41800 ms), the driver logs `[tier-b] producer-loss: reconnecting -> terminal after 41800 ms (limit 120000)` and appends a `### Tier B producer-loss` section with the same line to `$GITHUB_STEP_SUMMARY`; the strings are hand-written, so a driver that only checks the file but never reports it fails |
| `tier_b: the producer-loss report states its time origin (since producer-stopped)` | owv#260: the report line names where the figure is measured from. Run with the stubbed 41800 ms result, plain and with a 7000 ms detection tolerance, the driver log and the `$GITHUB_STEP_SUMMARY` file each carry `since producer-stopped` exactly once, on the line that also holds `after 41800 ms (limit 120000)` (and `detection tolerance 7000 ms` in the tolerance shape); the strings are hand-written literals |

## test/bats/smoke/devel-test/tier_b_runner.bats (5)

以 stub 取代 entrypoint、`curl`、`Xvfb` 與 `npx`，執行 `devel-test` 映像內的實際 runner `/tierb/test/e2e/run-tier-b.sh`（owv#283）。

| 測試 | 說明 |
|---|---|
| `tier_b_runner: headed Playwright runs first under Xvfb, then headless runs` | 先執行 `chromium-tier-b-headed` 並帶入 Xvfb 回報的 `DISPLAY`，結束後才執行未帶 `DISPLAY` 的 `chromium-tier-b`，並確認 runner 結束時 Xvfb 與 entrypoint 子行程均已停止 |
| `tier_b_runner: TERM during the headed run stops Xvfb, serve and Playwright and skips headless` | 在有頭模式執行期間向 runner 傳送 `TERM`，確認 runner 以非零狀態結束、Xvfb、serve 與 Playwright 均已停止，且未啟動 headless 專案 |
| `tier_b_runner: Xvfb dying during the headed run does not hang and the headless gate still runs` | 在有頭模式執行期間以 `SIGKILL` 結束 Xvfb，確認 runner 在時限內結束、停止有頭模式的 Playwright，且 headless 專案執行一次並決定 runner 的結束碼 |
| `tier_b_runner: waits OWV_HEADED_SETTLE_SECONDS after the headed run before starting headless` | 將 `OWV_HEADED_SETTLE_SECONDS` 設為 2，確認有頭模式結束到 headless 啟動的間隔至少為 2 秒且小於 6 秒 |
| `tier_b_runner: OWV_XVFB_SCREEN sets the Xvfb screen and is handed to the headed Playwright run` | 將 `OWV_XVFB_SCREEN` 設為 `1024x768`，確認 Xvfb 收到 `-screen 0 1024x768x24`，且有頭模式的 Playwright 收到相同的尺寸設定 |

## test/bats/smoke/devel-test/tier_b_mode_evidence.bats (1)

`devel-test` 將模組與測試複製到 `/tierb/test/e2e/`（owv#283）。

| 測試 | 說明 |
|---|---|
| `tier_b_mode_evidence: unit tests pass (node --test)` | 執行 `tier-b-mode-evidence.test.mjs` 並確認結束碼為 0 |

## test/bats/smoke/devel-test/tier_b_screen.bats (1)

`devel-test` 將模組與測試複製到 `/tierb/test/e2e/`（owv#283）。

| 測試 | 說明 |
|---|---|
| `tier_b_screen: unit tests pass (node --test)` | 執行 `tier-b-screen.test.mjs` 並確認結束碼為 0 |

## test/bats/smoke/devel-test/tier_b_status_evidence.bats (1)

`devel-test` 將模組與測試複製到 `/tierb/test/e2e/`（owv#283）。

| 測試 | 說明 |
|---|---|
| `tier_b_status_evidence: unit tests pass (node --test)` | 執行 `tier-b-status-evidence.test.mjs` 並確認結束碼為 0 |

## test/bats/smoke/devel-test/tier_b_picture_evidence.bats (1)

`devel-test` 將模組與測試複製到 `/tierb/test/e2e/`（owv#283）。

| 測試 | 說明 |
|---|---|
| `tier_b_picture_evidence: unit tests pass (node --test)` | 執行 `tier-b-picture-evidence.test.mjs` 並確認結束碼為 0 |

## test/bats/smoke/devel-test/tier_b_spec_wiring.bats (5)

在 `devel-test` 讀取 `/tierb/test/e2e/tier-b-visual.spec.ts`，檢查畫面證據的接線（owv#283）。

| 測試 | 說明 |
|---|---|
| `tier_b_spec_wiring: the spec imports the evidence and window capture helpers` | 用 `grep` 確認 spec 分別從 `tier-b-picture-evidence.mjs` 與 `tier-b-window-capture.mjs` 各匯入一次 `recordPictureEvidence` 與 `captureWindow`，且只有一行含有 `await recordPictureEvidence({` |
| `tier_b_spec_wiring: the spec captures the startup status through captureStatusEvidence on the headed project only` | 用 `grep` 確認 spec 從 `tier-b-status-evidence.mjs` 匯入一次 `captureStatusEvidence`，只有一行含有 `await captureStatusEvidence({`，且包含 `testInfo.project.name === 'chromium-tier-b-headed'` 的專案名稱判斷 |
| `tier_b_spec_wiring: the legacy first-frame line and frame artifacts are emitted by the headless project only` | 用 `awk` 確認 spec 中含有 `[tier-b] first frame at`、`saveArtifact('tier-b-frame-stats.json'`、`saveArtifact('tier-b-frame.png'` 的行各出現一次，且皆直接位於 `testInfo.project.name === 'chromium-tier-b'` 的條件區塊內 |
| `tier_b_spec_wiring: the spec derives the status capture screen from parseXvfbScreen(OWV_XVFB_SCREEN), not a literal` | 用 `grep` 確認 spec 匯入 `parseXvfbScreen` 並以 `process.env.OWV_XVFB_SCREEN` 呼叫一次，且未寫死寬度 1280 或高度 720 |
| `tier_b_spec_wiring: headed picture samples are logged with the [tier-b-headed] prefix and the headless sample line keeps [tier-b]` | 用 `grep` 確認 spec 同時含有 `[tier-b-headed] sample:` 與 `[tier-b] sample:` 兩種日誌前綴 |

## test/bats/smoke/devel-test/tier_b_docs_sync.bats (3)

在 `devel-test` 從 `/tierb/test/e2e/` 的證據模組推導至少五個相異的有頭模式產物檔名（owv#283）。

| Test | Description |
|---|---|
| `tier_b_docs_sync: READMEs document headed evidence` | 四份 README 的 Tier B 證據段落須列出所有推導出的檔名，並提及 headed 或 Xvfb |
| `tier_b_docs_sync: TEST.md documents headed evidence` | Tier B 段落須列出所有推導出的檔名並提及 Xvfb |
| `tier_b_docs_sync: the runner executes the headed project under Xvfb before the headless project` | `run-tier-b.sh` 須先啟動 Xvfb，再依序執行 `chromium-tier-b-headed` 與 `chromium-tier-b` |

## test/bats/smoke/devel-test/tier_b_boot_phases.bats (14)

`script/ci/tier_b_boot_phases.sh`, the parser the Tier B driver splits the producer's boot with (#147). The driver used to wait for one span, producer start -> scene ready, under one 900 s budget, which mixed the container start, Kit loading, the cold-cache RTX compile (106-119 s, isaac#529), the stream server and the scene: a slow run could not say where its time went. The points are read from the producer's `docker logs --timestamps` capture and the acceptance spec's output. Lines the real producer prints are taken from the code that prints them (the scene's `START_MARKER`, `APP_READY_MARKER` and `_ready_line()`, a real `toISOString()` from node); Kit's own stream server lines are the documented ones (isaac `script/ci/stream_smoke.sh` for Kit 110, this repo's READY_MARKER note for Kit 107), and expected epoch values are computed with python's `calendar.timegm` from the date's components, not by the `date` parse under test. The `devel-test` stage copies the library to `/ci/`, the scene to `/e2e-producer/` and `test/e2e/tier-b-visual.spec.ts` to `/tier-b-spec/`.

| Test | Description |
|------|-------------|
| `docker's timestamp spellings all parse to the right instant` | Go's RFC3339Nano keeps nine fraction digits but trims trailing zeros, so one log carries `.123456789Z`, `.5Z` and, on a whole second, no fraction |
| `a JavaScript toISOString() parses` | The first-frame time is written by the spec, a different writer with three fraction digits |
| `what is not a UTC timestamp is refused` | A line with no timestamp, a zone-less time or another zone must be unreadable, never some other instant |
| `Kit's start is the scene's start line, not the first line` | Kit's start is the scene's `START_MARKER`, printed before it imports Isaac Sim; a line before it (a launcher's, or docker's own error) does not move the boundary |
| `no start line means no Kit start` | An empty capture, a missing one, or one holding only a daemon error has no Kit start, which keeps the driver in the container phase |
| `the app-ready point is the scene's app line` | `APP_READY_MARKER`, printed as SimulationApp() returns, is what splits Kit's own boot (extensions, renderer) from building the scene; which side a cold cache's cost lands on is what the CI numbers answer |
| `the stream server point is either Kit generation's line` | Kit 110 logs `Started primary stream server` (isaac#291), Kit 107 logged `Streaming server started.`; either is the point. Optional: it is `n/a` if Kit's console never shows it |
| `the scene's ready line is found by its marker, both forms` | The scene appends the port and either an explicit address or `(container)`; both are found by the driver's `READY_MARKER` |
| `a marker that is not in the capture is not found` | A point that never happened must not be reported as some time |
| `the spec's first-frame line is read back from the viewer output` | Read out of the viewer's output, with and without the trailing carriage return a reporter may add |
| `the spec prints the first-frame line the driver reads` | The line and its parser live in two files; drift would make the first-frame phase `n/a` on every real run |
| `the summary gives each phase's own duration and the total` | One line: each phase as the time since the one before it, and the total from the driver starting the producer |
| `a phase that was not seen is n/a and the next one spans it` | A point the log never showed (the stream server line, say) is `n/a`, and the durations still add up to the total |
| `a phase is overdue once its budget has elapsed since its start` | Budgets are whole seconds from the phase's own start; the boundary counts as used up |
| `tier_b: the driver records the GPU encoder state before the producer starts, in the log and the step summary` | owv#254: a `docker` wrapper and a fake `nvidia-smi` append `DOCKER <sub>` / `SMI <argv>` to one events file as they execute; the first encoder query must precede the first `docker run`, the driver log carries `[tier-b] GPU encoder (before producer start): sessions=2 avgFps=30 avgLatency=9500` and `$GITHUB_STEP_SUMMARY` a `### Tier B GPU encoder (before producer start)` section |
| `tier_b: a failed run records the GPU encoder state at failure, before teardown, in the log and the step summary` | owv#254: same events file; a failing run (exit 1) makes exactly two encoder queries, the second precedes both teardown `docker rm` events, the driver log carries `[tier-b] GPU encoder (at failure): sessions=2 avgFps=30 avgLatency=9500`, and the step summary has the `before producer start` section before the `at failure` one |
| `tier_b: a producer that dies during the boot wait fails with its name and a readable reason` | owv#214 (#168 item 5): a stub docker (wrapping the passing stub) lists the producer as gone right after its `docker run`. The driver must exit 1, print `exited before the streaming server started`, and name `owv-tierb-<instance>-producer` (from its teardown line). The stub's own event log, written when the driver really calls `docker rm`, must show the viewer removed before the producer, counted only after `PRODUCER_RUN` so the pre-start clean-up removals do not mask a swapped teardown order. |
| `tier_b: a producer gone before the viewer starts fails with its name and the viewer is removed before the producer` | owv#214 (#168 item 5): the stub lets the producer report ready, then the viewer `docker run --network container:<producer>` fails with 125 and `ps` lists nothing from then on. The driver must exit 125 (not swallow the status), print its own `visual acceptance failed (exit 125)` line, and name `owv-tierb-<instance>-producer` (from its teardown line, not the stub's stderr). The stub's event log must show `PRODUCER_RUN` < `VIEWER_RUN` < the teardown removals, with `RM` viewer before `RM` producer (counted after `PRODUCER_RUN`, via the first two `RM` lines). |

## test/bats/smoke/devel-test/tier_b_gpu_diag.bats (9)

`script/ci/tier_b_gpu_diag.sh`, the library the Tier B driver uses to record the GPU encoder state and the GPU process list (owv#254), so an NVST_R_BUSY flake leaves evidence behind. A fake `nvidia-smi` on PATH answers only the exact query argument strings the library is specified to send (and exits 1 for any other); the answers and expected output are worked literals, not output of the code under test.

| Test | Description |
|------|-------------|
| `tier_b_gpu_diag: snapshot writes labelled encoder and process data to the log and the step summary` | With the fake answering `2, 30, 9500` and `1234, python, 5120`, the log carries `[tier-b] GPU encoder (before producer start): sessions=2 avgFps=30 avgLatency=9500` and the process line; `$GITHUB_STEP_SUMMARY` is appended to (earlier lines survive) with a `### Tier B GPU encoder (before producer start)` section holding the process line |
| `tier_b_gpu_diag: a hanging nvidia-smi is cut off at the timeout, warns with label and reason, returns 0` | A fake `nvidia-smi` that sleeps 30 s with `TIER_B_GPU_DIAG_TIMEOUT_S=1`: the snapshot returns 0 in under timeout + 2 s, the warning names the label and says `timed out`, and the second query is skipped (one fake call). |
| `tier_b_gpu_diag: an empty GPU process list is recorded as 'no compute processes'` | The fake answers the encoder query `0, 0, 0` and prints nothing (exit 0) for the compute-apps query: the log carries the encoder line and `no compute processes`, no `not recorded` warning, and the step summary section holds `no compute processes`, so an idle GPU is not mistaken for a missing record |
| `tier_b_gpu_diag: a two-GPU host records one encoder line per GPU, tagged with its row index` | The fake answers the encoder query with two differing rows (`2, 30, 9500` and `0, 0, 0`): the log carries one `[tier-b] GPU encoder (at failure): ...` line per row ending in `gpu=0` and `gpu=1`, and the step summary table has one row per GPU, so a second GPU's encoder state is not lost |
| `tier_b_gpu_diag: a nvidia-smi that ignores SIGTERM is still cut off, returns 0` | A fake `nvidia-smi` that traps and ignores SIGTERM and sleeps 60 s, with `TIER_B_GPU_DIAG_TIMEOUT_S=1`: the snapshot still returns 0 well inside the fake's sleep (timeout + 20 s) and warns `not recorded`, because the query is bounded with `timeout -k` (SIGKILL after SIGTERM); a plain `timeout` would wait the full sleep and hold the EXIT-trap teardown of the `--gpus all` producer |
| `tier_b_gpu_diag: a nvidia-smi that exits non-zero warns with label and exit status, returns 0, writes no section` | A fake `nvidia-smi` that exits 3: the snapshot returns 0, stderr carries `warning: GPU diag 'before producer start' not recorded` and `exit 3` (so a driver error is told apart from a timeout), and the step summary stays empty (no section for an unrecorded snapshot) |
| `tier_b_gpu_diag: an empty encoder answer with exit 0 warns with label and reason, writes no section` | A fake `nvidia-smi` that prints nothing and exits 0: the snapshot returns 0, stderr carries `warning: GPU diag 'at failure' not recorded` and `no output`, and the step summary stays empty, so an empty answer is not recorded as a snapshot with an empty table |
| `tier_b_gpu_diag: a missing nvidia-smi warns with label and exit 127, returns 0, writes no section` | PATH is narrowed (inside the called function only) to a directory holding just a symlink to `timeout`, so nvidia-smi is absent while the bound still works: the snapshot returns 0, stderr carries `warning: GPU diag 'before producer start' not recorded` and `exit 127`, and the step summary stays empty |
| `tier_b_gpu_diag: a failing process query is recorded as not recorded, never as 'no compute processes'` | The fake answers the encoder query and exits 4 for compute-apps: the encoder line is recorded, the log and the step summary carry `process list not recorded (nvidia-smi failed, exit 4)` and neither says `no compute processes`, so a failed query is not false evidence of an idle GPU |

## test/bats/smoke/devel-test/tier_b_vram.bats (9)

`script/ci/tier_b_vram.sh`, the library the Tier B driver uses to measure how much GPU memory a run takes (#175), so the two self-hosted runners can be capacity-planned. A fake `nvidia-smi` on PATH answers with the real `--format=csv,noheader,nounits` shapes; the expected deltas are worked literals, not output of the parser under test.

| Test | Description |
|------|-------------|
| `report is the max sample minus the baseline, in MiB` | The reported number is the HIGHEST sample minus the baseline taken before the producer started. The last sample (teardown) and the first are not the peak, and the peak is not the raw maximum. Two differently shaped sample files: falling after the peak, and unsorted with CRLF and trailing-space lines. The line ends with the note `[sampled every 1 s, lower bound]` (the peak is a sampling lower bound, owv#229) |
| `report appends delta, baseline, max, GPU and total to GITHUB_STEP_SUMMARY` | The job summary page receives a table with the peak delta, baseline, maximum, GPU model and total capacity. The heading carries the note `(sampled every 1 s; lower bound)` and a sentence `nvidia-smi sampled at 1 s intervals, so the peak is a lower bound.` follows, separated from the table by a blank line (owv#229). The file is appended to (earlier steps' lines survive) and with the variable unset the report still succeeds |
| `a broken or missing nvidia-smi only warns and returns 0` | Measuring never decides the Tier B gate. With nvidia-smi erroring out, printing `N/A` / `[Not Supported]`, or absent, start, stop and report each return 0 and warn, and no VRAM-peak number is printed (an unparsable sample is not 0 MiB) |
| `sampler is nvidia-smi -l 1 in the background, stop takes a final sample and kills it` | The sampler is exactly `nvidia-smi --query-gpu=memory.used --format=csv,noheader,nounits -l 1` in the background (not a shell polling loop), already running when `tbv_start_sampler` returns. `tbv_stop_sampler` takes one more one-shot sample after the loop and the process is gone afterwards (a leaked `-l 1` child would hang the CI step). `--query-compute-apps` is never used |
| `sampler writes after the final sample do not overwrite it (O_APPEND)` | The fake sampler writes once more in its TERM handler, after `tbv_stop_sampler` appended the final one-shot sample. The file must read `5555`, `2222`, `7777` in that order: a sampler opened with `>` (own offset) would overwrite the final line and leave `5555`, `7777` (#176) |
| `a CRLF memory.used baseline is trimmed, then stop and report return 0` | `nvidia-smi` answering `1200\r\n` or `1200 \r\n` (`$(...)` strips only the LF) is still 1200: start prints `VRAM baseline: 1200 MiB` with no warning, then stop and report return 0 and report `VRAM peak: 300 MiB` from a CRLF sample file. Guards the whitespace strip at `tier_b_vram.sh:61` (owv#228, Refs #176) |
| `an empty memory.used answer warns and returns 0` | `nvidia-smi` exiting 0 with a bare newline or with no output at all: start warns, prints no `VRAM baseline:` line (empty is not 0 MiB), stop and report return 0, and report prints no `VRAM peak:` for a file with no numeric sample. Guards the `''` branch at `tier_b_vram.sh:73` (owv#228, Refs #176) |
| `under set -e the tbv_* functions never abort the caller, in every abnormal mode` | In a child bash with `set -e`, start, stop and report run in sequence for each of error, garbage, empty, crlf and absent nvidia-smi modes and the trailing `echo reached` is still executed. The plain-call child carries the guarantee (no `||` guard; dropping the `|| peak=""` guard at `tier_b_vram.sh:114` makes the mode=error report abort it); the `( ... ) || true` form the callers use is kept for AC parity but proves only runnability, since `set -e` is suppressed on the left of `||`. Failures name the mode (owv#228, Refs #176) |
| `more than one GPU warns and measures nothing, returns 0` | A fake `nvidia-smi` answering `1000` and `24000` (2 GPUs), the same with CRLF and trailing spaces, and three lines (3 GPUs): start warns with the GPU count (`2 GPUs` / `3 GPUs`) and `owv#226`, prints no `VRAM baseline:` line, starts no sampler (`TBV_SAMPLER_PID`, `TBV_BASELINE` empty, sample file empty), then stop returns 0 and report on a file that was never created warns and prints no `VRAM peak:`. Samples carry no GPU identity, so GPU 0's baseline against any GPU's peak would report 23000 MiB for a card that never held more than 1000 (owv#226, Refs #176) |

## test/bats/smoke/devel-test/tier_b_producer.bats (14)

The contract of `test/e2e/producer/tier_b_producer.py`, the scene Tier B looks at (#103). It used to be isaac's, baked into `isaac-stream-source` and tested there; moving it here moves the obligation, because the only other thing that runs it is Tier B -- nightly, on a GPU, where a wrong Kit setting is a 15-minute boot timeout. Checks what can be checked without Isaac Sim, in the devel-test image (copied to `/e2e-producer/`). Stage authoring is checked against fake `omni.usd` and `pxr` modules (owv#265). Real USD behaviour, the camera, streaming and the rendered frame need Kit and a GPU. Tier B's frame thresholds are their test.

| Test | Description |
|------|-------------|
| `importing the scene loads no Isaac module` | Every isaacsim / omni / pxr / carb import must stay function-local, or nothing outside an Isaac Sim image can load the file -- including these tests |
| `with no environment it uses the documented defaults` | The driver passes nothing but the environment, so the defaults are what Tier B runs with whenever a variable is missing |
| `the environment sets the address and both ports` | This is how the driver hands the scene its ports (`docker run -e`) |
| `a flag overrides the environment, spaced or with =` | Both spellings argparse accepts |
| `a non-numeric port in the environment falls back` | Falls back to the default instead of a traceback before Kit starts |
| `the Kit settings use the 6.x livestream paths` | 6.x ignores the 5.x `/app/livestream/*` paths silently (isaac#252: booted, reported ready, bound no port); `streamType` is what creates the stream |
| `the livestream extension loads at Kit's boot` | Enabled after SimulationApp starts (NVIDIA's livestream example), the first session on the official image got advancing BLACK frames then `SERVER_DISCONNECTED`, 3 runs of 3, which the warm-up accepted until #126; `--enable` at boot reached a picture 2 of 2. The flag and the name must stay adjacent |
| `no public address means no publicIp setting` | An empty `publicIp` would advertise an empty endpoint instead of the container's own |
| `the line the scene prints is the line the driver waits for` | The driver waits for one exact line before a browser connects; drift between the two copies is a boot timeout with nothing in either log saying why |
| `the boot lines the scene prints are the ones the driver reads` | `START_MARKER` and `APP_READY_MARKER` must equal the driver's `KIT_START_MARKER` and `APP_READY_MARKER` (#147); drift would leave a phase silently never seen |
| `main prints the start line before Isaac Sim, the app line after it` | Runs `main()` against a stand-in `isaacsim` that announces its import and its construction: the start line comes before the import, the app line right after `SimulationApp()` returns, and the app is still closed when the scene then fails |
| `--help works without Isaac Sim` | Cheapest proof the file parses and its top level imports nothing heavy |
| `the scene's patch colour is the one the verdict counts (owv#143)` | `PATCH_RGB` (the emissive magenta panel the scene adds) must equal `patchColor` in `visual_thresholds.json`, the colour the spec's final assertion and the verifier count (the warm-up and the spec's picture poll deliberately stay luma-only: they judge session health, and reloading cannot fix a wrong scene); a scene painting the patch another colour would fail every real frame on the patch check with nothing hosted saying why |
| `the empty lit stage authors a magenta ColorPatch cube (owv#265)` | Runs the real `_build_empty_lit_stage()` against fake `omni.usd` and `pxr` modules injected into `sys.modules`, recording `Define`, `CreateInput`, `Set` and `Bind` calls. Asserts exactly one `Cube` Define at `/World/ColorPatch`, that the last `emissiveColor` write on `/World/Looks/ColorPatch/Shader` equals the literal `Vec3f(1.0, 0.0, 1.0)` independently of `PATCH_RGB` (unscaled bytes or a wrong colour fail with expected and actual values in the message), that the input type is `Color3f`, and that the patch is bound to `/World/Looks/ColorPatch`. Real USD authoring and the rendered frame stay with Tier B. |

## test/bats/smoke/devel-test/tier_b_warmup.bats (9)

The Tier B session warm-up (#126): which session `tier-b-visual.spec.ts` accepts before it asserts a picture. The spec needs a GPU and a real Kit; the decision it makes about each session does not, so it lives in `test/e2e/tier-b-warmup.mjs` as a pure function of what the page reports. The `devel-test` stage copies the module, its test and the spec to `/tierb/` in the repo's own layout (plus `script/ci/visual_thresholds.json`), so the test reads the same thresholds the spec does.

`devel-test` 也將 Tier B WebRTC 判定模組 `test/e2e/tier-b-webrtc-stats.mjs` 與單元測試依原目錄結構複製到 `/tierb/`。

| Test | Description |
|------|-------------|
| `unit tests pass (node --test)` | Runs `tier-b-warmup.test.mjs`, which replays run 46061434067: a first session with advancing BLACK frames was accepted, then the spec sampled it for 120 s after it died (`SERVER_DISCONNECTED`, `NVST_R_BUSY`) instead of opening a new one. Also runs the hosted check that the `toString()`-injected reducer matches the direct call (owv#264). Also runs the channel-diff-64 boundary check for the patch tolerance and the adjacent 64/65 pair check, which excludes diff 65 (owv#267). |
| `tier_b_warmup: webrtc stats unit tests pass (node --test)` | 執行 `tier-b-webrtc-stats.test.mjs` 的十三項測試，驗證 `judgeInboundVideo` 在 `framesDecoded` 維持 41 時判定失敗，以及 `runStatsWindow` 取樣兩次、在兩次取樣之間等待 `webrtcStatsWindowMs`、寫入佐證資料並對凍結的串流回傳失敗。第三項確認解碼影格數增加時，`freezeCount` 從 7 增至 8 判定失敗，維持 7 則判定通過。第四項確認 `judgeInboundVideo` 依 ID 配對兩次取樣中唯一共有的視訊報告，不受音訊報告、未配對的視訊報告或排列順序影響，並在視訊報告被不同 ID 的報告取代時判定失敗（owv#290）。第五項確認即使 `framesDecoded` 增加，`freezeCount` 從 8 倒退至 7 時仍會視為計數器重設並判定失敗（owv#290）。第六項確認兩次取樣皆缺少 `freezeCount` 或僅其中一次有此欄位時，`judgeInboundVideo` 會略過此檢查，在 `skips` 中記錄一筆提及 `freezeCount` 的項目，並將 `freezeCountDelta` 保持為 `null`；兩次取樣皆有此欄位時，`skips` 為空（owv#290）。第七項確認 `runStatsWindow` 的佐證資料包含解碼影格、遺失封包及 `qpSum` 的增量與每影格平均 QP，並涵蓋缺少 `qpSum`、解碼影格數零增量及遺失封包數倒退的情況（owv#290）。第八項確認 `judgeInboundVideo` 在任一取樣的 `framesDecoded` 為數字字串、`undefined`、`NaN` 或 `null` 時判定失敗且 `framesDecodedDelta` 為 `null`，41 增至 44 則通過且增量為 3（owv#290）。第九項確認 `webrtcStatsWindowMs` 與 `minFramesDecodedDelta` 須為至少 1 的整數、`maxFreezeCountDelta` 須為非負整數，`runStatsWindow` 在門檻缺失或不符合條件時會在取樣前拋出含門檻名稱的錯誤，並接受儲存庫的門檻設定（owv#290）。第十項確認 `runStatsWindow` 將每筆略過訊息傳給注入的 `log`，且兩次取樣皆有 `freezeCount` 時不記錄訊息（owv#290）。第十一項確認第二次取樣失敗時，`runStatsWindow` 寫入第一次取樣、值為 `null` 的 `after` 與錯誤訊息，再拋出原始錯誤（owv#290）。第十二項確認 `minFramesDecodedDelta` 或 `webrtcStatsWindowMs` 為 0 時，`runStatsWindow` 在取樣前拋出含門檻名稱的錯誤，避免凍結的 41 至 41 視窗通過（owv#290）。第十三項確認 `visual_thresholds.json` 中的 `webrtcStatsWindowMs`、`minFramesDecodedDelta` 與 `maxFreezeCountDelta` 皆為符合下限的整數，值依序為 5000、1 與 0。測試逐一移除欄位或改填字串、1.5、-1，確認 `runStatsWindow` 在取樣前拒絕，並確認解碼影格增量達到門檻 1 或 3 時通過（owv#290）。 |
| `the spec takes its warm-up from the module` | The unit tests only prove the module. The spec must import `isPicture` and `warmUpSession` from it in one import statement (shared with `buildAttestation`, owv#242), call it once, and open sessions nowhere else (one `page.goto(` call site) |
| `tier_b_warmup: the spec takes its getStats window from the module (owv#290)` | 確認 spec 以單行匯入 `runStatsWindow` 並呼叫一次，且 `statsWindowBudgetMs(visualThresholds)` 恰好出現一次。擷取呼叫區塊，確認傳入 `sample`、`wait`、`writeEvidence` 與 `log`，區塊內沒有寫死的 `5000` 或 `webrtcStatsWindowMs` 欄位名稱。 |
| `tier_b_warmup: the spec hands a copy of visualThresholds to runStatsWindow (owv#290)` | 確認擷取的 `runStatsWindow` 呼叫區塊包含 `thresholds: { ...visualThresholds },`，且整份 spec 未宣告 `const thresholds = visualThresholds` 別名。 |
| `the picture poll uses the same predicate as the warm-up` | Otherwise the warm-up could accept a session the picture assertion then rejects |
| `the spec reduces with reduceFrame and attests patchFraction (owv#143)` | The spec must sample with the shared `reduceFrame` (injected into the page as source, not an inline copy), assert `isVerifiedPicture` once, and build the attestation through `buildAttestation(stats, process.env)` once with `JSON.stringify(attestation, null, 2)` written out and no inline `patchFraction: stats.patchFraction` copy left (owv#242; the former text grep for that inline line is replaced, the contract itself is proven by the next test) |
| `buildAttestation output passes the verifier (owv#242)` | Feeds the real `buildAttestation` output (worked literals, `GITHUB_SHA` / `GITHUB_RUN_ID` set, `OWV_MIN_*` overrides cleared) to the real `verify_tier_b_attestation.py`: exit 0 and the verifier's own summary line shows width, height, meanLuma and brightFraction arrived with the right values |
| `buildAttestation output missing patchFraction is refused (owv#242)` | Same pipeline with stats lacking `patchFraction` (dropped by `JSON.stringify`, the real failure mode): the verifier must exit exactly 1 with `attestation has no 'patchFraction' field` on stderr |

## test/bats/smoke/devel-test/tier_b_producer_loss.bats (11)

The Tier B producer-loss judge (#198): the order `reconnecting` -> terminal the viewer status must show after the producer disappears mid-stream. The spec needs a GPU and a real Kit; the decision about what was observed does not, so it lives in `test/e2e/tier-b-producer-loss.mjs` as a pure function of the sampled status. The `devel-test` stage copies the module, its test and `apps/stream-only/src/streamStatus.js` to `/tierb/` in the repo's own layout.

| Test | Description |
|------|-------------|
| `unit tests pass (node --test)` | Runs `tier-b-producer-loss.test.mjs`, which feeds the judge a status sequence (streaming, `reconnecting`, then the terminal error text at 41800 ms) and expects ok with the sequence `reconnecting`, `terminal` |
| `the spec timeout includes the producer-loss budget` | The spec's `test.setTimeout` adds `producerLossBudgetMs({ deadlineMs: 120_000, stopWaitMs: 60_000, marginMs: 30_000 })` (210000 ms) to the old session-and-frame terms, which stay in place; a timeout sized for one stream session would kill the run mid-phase and read as a producer-loss failure |
| `the spec signals producer-loss-ready only after the attestation is written` | The spec writes `producer-loss-ready` once, after `tier-b-attestation.json`; a ready signal before the picture gate could let the host stop the producer before a verified frame |
| `the spec waits for producer-stopped then writes producer-loss.json from the judge` | owv#198: the spec polls for the driver's `producer-stopped` after `producer-loss-ready`, only then samples `#stream-status`, passes the ordered samples to `judgeProducerLoss(` and writes the verdict as `producer-loss.json` the driver re-checks; the order ready, stopped, judge, write is read from the spec's line numbers. A spec that writes a result without waiting for the stop, or never writes it, leaves the case unproven |
| `the driver and spec limits equal the app's TERMINAL_ESCALATION_MS` | owv#198 review round 1: the number is read from `streamStatus.js` and the driver's `-gt N ]`, `(limit N)`, `within N ms` and the spec's `deadlineMs: N` and `sampleBudgetMs = N +` must carry it, so a moved app constant fails here instead of leaving Tier B judging against a stale copy |
| `the spec maps each status sample through toObservation with the hidden state` | owv#198 review round 2: `streamStatus.js` hide() only adds the `hidden` class and keeps the last text, so on a healthy stream `#stream-status` is hidden but still holds `Connecting...`; the spec must read the hidden state (class or computed `display: none`) and build each observation with `toObservation(`, never push the raw `textContent` (the raw push must be gone) |
| `the spec passes the shared detection tolerance to the judge and records it` | owv#237: the spec imports `producer-loss-limits.json`, derives the tolerance with `detectionToleranceMs(producerLossLimits)`, passes it to `judgeProducerLoss(` as `toleranceMs` and writes `toleranceMs` into `producer-loss.json` for the driver to cross-check. A text check of the wiring only; the behaviour is covered by the judge unit tests and the driver bats, the live run is Tier B only |
| `the spec timeout covers the stop wait plus the tolerance-extended sampling budget` | owv#237 review round 1: the `test.setTimeout` expression adds `LOSS_TOLERANCE_MS` to `producerLossBudgetMs(...)` (210000 ms), so the producer-loss share is 217000 ms (60000 stop wait + 120000 + 7000 + 30000 margin), not shorter than the `sampleBudgetMs` the spec samples to. Text check only; the live run is GPU-only |
| `the spec's producer-loss console line states the time origin (since producer-stopped)` | owv#260: the `console.log(` line that carries `producer-loss` in `tier-b-visual.spec.ts` also carries `since producer-stopped`, so the logged `elapsedMs` names where it is measured from (the first spec observation of the `producer-stopped` marker, not `docker stop`). A text check of that one line (the live run is GPU-only); a mention elsewhere in the file does not count |
| `changelog: no internal progress wording on producer-loss entries` | owv#239: the `[Unreleased]` `### Added` section of the changelog shipped at `/doc/CHANGELOG.md` must not carry progress wording on lines mentioning producer-loss, owv#198 or owv#237: no `第N步` (Arabic or Chinese numeral, optional spaces), no `後續 commit`, no `review round` (any case, spacing or hyphen). The helper fails loudly if the file or the Added section is missing, so a header rename cannot make the scan vacuous. |
| `changelog: exactly one Added entry mentions producer-loss` | owv#239: the `[Unreleased]` `### Added` section must hold exactly one entry (a `- ` bullet plus its continuation lines, joined structurally, not counted by physical line) that mentions producer-loss (also `producer loss` / `producer_loss`, any case). Two or more clean producer-loss bullets fail; the same helper guard applies (missing file or empty section fails loudly). An elapsed-start-point note (owv#260) goes inside that one entry. |

## test/bats/smoke/devel-test/require_attestation.bats (17)

Refusal-branch coverage for `script/ci/require_attestation.sh`, the shell guard that refuses a release whose picture left no evidence. The script exits 0 only when `ATTESTATION` is a non-empty string matching the frame-summary pattern `<W>x<H> meanLuma=<n> brightFraction=<n>`. Every other input -- empty, unset, a placeholder like `ok` or `true`, a partial or malformed summary, leading or trailing whitespace -- exits 1 and blocks the release.

| Test | Description |
|------|-------------|
| `empty ATTESTATION is refused` | Empty string exits 1 with "produced no attestation" |
| `unset ATTESTATION is refused` | Unset variable exits 1 with "produced no attestation" |
| `placeholder 'ok' is refused` | Literal `ok` does not match the frame-summary regex |
| `placeholder 'true' is refused` | Literal `true` does not match |
| `single dot is refused` | Literal `.` does not match |
| `number-only string is refused` | Bare number does not match |
| `missing brightFraction is refused` | Partial summary with only `meanLuma` |
| `missing meanLuma is refused` | Partial summary with only `brightFraction` |
| `missing dimensions is refused` | Summary without leading `<W>x<H>` |
| `trailing whitespace is refused` | Regex is `$`-anchored |
| `leading whitespace is refused` | Regex is `^`-anchored |
| `valid summary is accepted` | Canonical frame summary exits 0 |
| `scientific notation is accepted` | `4.2e+1` matches `[0-9.e+-]+` |
| `small dimensions are accepted` | `1x1` is a valid dimension pair |
| `GITHUB_SHA appears in refusal message` | Commit hash propagated to stderr |
| `GITHUB_SHA appears in success message` | Commit hash propagated to stdout |
| `step summary is written on success` | `GITHUB_STEP_SUMMARY` file written |

## test/bats/smoke/devel-test/runtime_default_cmd.bats (11)

`script/ci/runtime_default_cmd_smoke.sh` 的覆蓋（#115）。這支腳本把 `runtime` stage 的 `ENTRYPOINT` + `CMD` 從 Dockerfile 讀出來、照 Docker 的方式執行，要求 `SERVE_PORT` 回的頁面就是 stream-only 的 `index.html`。`e2e-test` stage（FROM runtime）用真的 image ENV 跑它；這裡證明它分辨得出壞掉的啟動指令。每個壞掉的 Dockerfile 都是從真的 `/lint/Dockerfile` 在單一 stage 內 sed 一行衍生，並檢查確實有改到。

界線：以下 runtime case 在 `devel-test`（FROM devel）裡跑，所以執行的是 `runtime` stage 的 `CMD` / `ENTRYPOINT` 文字，搭配的卻是 `devel` stage 的 ENV 與 `/entrypoint.sh`。它們抓得到 runtime 啟動指令文字的錯誤；runtime stage 自己的 ENV 壞掉（例如刪掉 `ENV SERVE_PORT`）只有 `e2e-test` stage 的那一步抓得到（腳本會因 `SERVE_PORT is unset` 以 exit 2 讓 build 失敗）。

| Test | Description |
|------|-------------|
| `the shipped runtime CMD serves the default app with no override` | 不覆寫任何值，預設 app 在預設 port 上被 serve |
| `the shipped runtime CMD follows an operator-selected port` | 第二種合法寫法：另一個 `SERVE_PORT`（owv#153 後只剩 stream-only） |
| `a runtime CMD reading a misspelled port variable fails (#115)` | issue 的重現：`${SERVE_PORTX}`，serve 回 `ARG_MISSING_REQUIRED_LONGARG` |
| `a runtime CMD listening on a port other than SERVE_PORT fails` | 程序活著但 `SERVE_PORT` 沒人回應 |
| `the shipped runtime CMD serves stream-only with VIEWER_UI_MODE unset` | owv#154：選擇器移除後，CMD 不得依賴該變數；未設時仍 serve `/app/stream-only/dist` 並回 200 |
| `a broken runtime ENTRYPOINT fails` | ENTRYPOINT 也是啟動指令的一半 |
| `a broken CMD in another stage does not change the runtime verdict` | 改壞 `devel` 的 CMD 不影響結果，證明讀的是 `runtime` stage |
| `a Dockerfile with no runtime stage is a usage error` | 沒有 runtime stage 是 exit 2，不是通過 |
| `a shell-form runtime CMD is refused rather than guessed at` | 只接受單行 exec form，其他 exit 2 |
| `a SERVE_PORT that is already answering is refused, not passed` | 探針在啟動前已有服務回應時拒絕執行，避免把既有服務的 HTTP 回應算成通過 |
| `the shipped devel CMD fails startup when SERVE_PORT is already occupied (#318)` | 先占用 `SERVE_PORT`，執行 devel 的啟動指令，確認以非零狀態結束、日誌包含 `EADDRINUSE` 及被占用的連接埠，且沒有成功啟動訊息或新增監聽埠 |

## test/bats/smoke/devel-test/verify_tier_b_attestation.bats (35)

Refusal-branch coverage for `script/ci/verify_tier_b_attestation.py`, the Python verifier that re-checks attestation numbers and binds them to the commit and run being published. The script exits 0 only when the attestation file contains valid JSON with every required field, correct bindings, and threshold-passing numbers. Missing file, unreadable file, malformed JSON, a missing or non-numeric field, a degenerate frame, a commit or run mismatch -- every one exits 1.

| Test | Description |
|------|-------------|
| `OWV_ATTESTATION unset is refused` | Env var not set |
| `OWV_ATTESTATION empty string is refused` | Env var set to empty |
| `nonexistent file is refused` | Path does not exist |
| `invalid JSON is refused` | File contains non-JSON text |
| `JSON array (not object) is refused` | Top-level `[...]` instead of `{...}` |
| `duplicate keys are refused` | `_no_duplicate_keys` hook catches repeated keys |
| `NaN constant is refused` | `parse_constant` hook rejects non-standard `NaN` |
| `Infinity constant is refused` | `parse_constant` hook rejects non-standard `Infinity` |
| `missing width is refused` | Required field absent |
| `missing meanLuma is refused` | Required field absent |
| `missing maxLuma is refused` | Required field absent |
| `missing brightFraction is refused` | Required field absent |
| `bool as meanLuma is refused` | `bool` is a subclass of `int` in Python; explicitly rejected |
| `string as width is refused` | Non-numeric type |
| `null as height is refused` | Non-numeric type |
| `float NaN value in field is refused` | Guard via `parse_constant` path |
| `zero width is refused` | Dimension must be >= 1 |
| `fractional width is refused` | Dimension must be integral |
| `negative height is refused` | Dimension must be >= 1 |
| `wrong commit is refused` | `GITHUB_SHA` set but attestation names a different commit |
| `wrong run_id is refused` | `GITHUB_RUN_ID` set but attestation names a different run |
| `missing commit field when GITHUB_SHA set is refused` | Binding expected but field absent |
| `meanLuma below threshold is refused` | Below `OWV_MIN_MEAN_LUMA` default (8) |
| `maxLuma below threshold is refused` | Below `OWV_MIN_MAX_LUMA` default (32) |
| `brightFraction below threshold is refused` | Below `OWV_MIN_BRIGHT_FRACTION` default (0.1) |
| `luma ok but patchFraction below threshold is refused (owv#143)` | 亮度過關時，以 0.016 為門檻，寫入略低的 0.0159，驗證 exit 1 與診斷 `patchFraction <略低比例> < <門檻>`；其他門檻值使測試失敗 |
| `custom threshold raises the bar` | `OWV_MIN_MEAN_LUMA=100` makes a passing frame fail |
| `non-numeric threshold env is refused` | `env_float` rejects junk |
| `valid doc without binding is accepted` | No `GITHUB_SHA` / `GITHUB_RUN_ID` in env |
| `valid doc with correct binding is accepted` | Both bindings match |
| `boundary values at threshold are accepted` | 1×1 畫面的亮度與色塊比例剛好達門檻時通過；門檻固定為 0.016，其他門檻值使測試失敗 |
| `missing patchFraction is refused (owv#143)` | 缺 `patchFraction` 欄位的 attestation 被拒（`no 'patchFraction' field`），偽造的 attestation 不能靠省略欄位跳過色塊檢查 |
| `patchFraction exactly at the threshold is accepted (owv#143)` | `patchFraction` 剛好等於 `minPatchFraction` 時通過；門檻固定為 0.016，其他門檻值使測試失敗 |
| `default minPatchFraction is calibrated to half the measured 0.0328 (owv#266)` | 使用預設門檻時，拒絕略低的 0.0159 並通過實測值 0.03281079110462997 |
| `OWV_MIN_PATCH_FRACTION override raises the bar (owv#143)` | 同一份 attestation 預設通過，`OWV_MIN_PATCH_FRACTION=0.5` 後被拒，證明 env 覆寫真的接線 |

## test/bats/smoke/devel-test/ci_scope.bats (19)

CI 依變更範圍執行（#106，對齊 isaac#434）的兩支判斷腳本。`changed_scope` 的 PR 案例用真的暫存 git repo 產生 diff，不把「變更了哪些檔案」直接餵給腳本。兩支腳本都由 devel-test stage 複製到 `/ci/`。

| Test | Description |
|------|-------------|
| `scope: a push or a dispatch always selects the viewer` | push 到 main、tag、手動 dispatch 一律全跑 |
| `scope: a PR touching only docs selects nothing` | `*.md`、`doc/`、`LICENSE` 三種文件形式都認得 |
| `scope: a PR touching code and docs selects the viewer` | 程式那一半就需要驗畫面 |
| `scope: a path no rule names selects the viewer` | workflow、Dockerfile 等沒有對應規則的路徑一律全跑 |
| `scope: a code file under a directory named like a doc is still code` | 判斷看檔案路徑本身 |
| `scope: a merge_group touching only docs selects nothing` | merge queue（#109）裡的一筆和 PR 一樣依範圍選，只改文件的不佔 GPU |
| `scope: a merge_group touching code selects the viewer` | 佇列裡改到程式的那一筆必須跑 Tier B |
| `scope: a PR with no base or head selects the viewer` | 判斷不出來時寧可多 build 一次（Tier B 不在 PR 上跑，#142） |
| `scope: a PR with no changed file selects the viewer` | 同上 |
| `scope: a diff that git cannot compute fails the job` | 失敗要讓 job 失敗，不能輸出一個猜的結果 |
| `scope: README and command table input changes select nothing but the viewer line` | 分別只改 `README.md`、`doc/test/commands.toml` 或 `doc/test/COMMANDS.md` 時只輸出 `viewer=false`；改到程式碼時只輸出 `viewer=true` |
| `scope: the changes scope step declares no shell override` | 解析 workflow，確認 `changes` job 的 `scope` 步驟未指定 `shell` |
| `gate: every selected job succeeding passes` | |
| `gate: a job skipped by scope passes` | 依範圍被跳過的 job 不能讓 PR 卡住 |
| `gate: a failed or cancelled job fails` | |
| `gate: changes not succeeding fails even when everything else is skipped` | 否則 gate 會在什麼都沒檢查的情況下通過 |
| `gate: a needs list without changes fails` | 沒有人保證範圍判斷真的跑過 |
| `gate: an unknown result fails` | 新的狀態值不能被當成通過 |
| `gate: unreadable or empty needs fail` | |

## test/bats/smoke/devel-test/ci_stage_coverage.bats (8)

Dockerfile 裡每一個 stage，CI 都要 build 得到（#116）。CI 會 build 哪些 stage 從兩個真的檔案推導：workflow 裡每一個呼叫 base `build-worker.yaml` 的 job（標準流程的 `devel` / `devel-test`、`build_runtime` 不是 false 時的 `runtime` / `runtime-test`、`extra_stages` 與其 `<stage>-test`），再沿著 Dockerfile 的 `FROM <stage>` 與 `--from=<stage>` 往上走。走不到的 stage 就是 CI 永遠不會 build 的 stage。不寫死「`extra_stages` 要有 `example`」，所以下一個新增的 stage 沒有人 build 時同一個測試會紅。變形案例都改寫 `/lint/Dockerfile` 與 `/workflows/main.yaml` 的複本。

| Test | Description |
|------|-------------|
| `stage coverage: CI builds every Dockerfile stage` | 出貨的 Dockerfile 與 `main.yaml`：每一個 stage CI 都 build 得到 |
| `stage coverage: dropping example from extra_stages is caught` | #116 的回歸 |
| `stage coverage: dropping extra_stages entirely lists both extra stages` | `e2e-test` 與 `example` 都要被列出來 |
| `stage coverage: other spellings of the same extra_stages are accepted` | 有空白、換順序、加引號的寫法不能被誤判成漏 build |
| `stage coverage: a new stage nothing builds is reported` | 不用另外補規則 |
| `stage coverage: a stage reached only through COPY --from is tracked` | 拿掉 `COPY --from=kcov-builder` 就要列出 `kcov-builder` |
| `stage coverage: build_runtime false drops runtime-test only` | `runtime` 仍經由 `e2e-test` 的 `FROM` 被 build |
| `stage coverage: no build-worker call builds nothing` | 沒有 build-worker 呼叫時所有 stage 都沒有人 build |


## test/bats/smoke/devel-test/ci_commit_attribution.bats (6)

PR / merge queue 的 commit 署名檢查（#162）。直接執行 base subtree 的 `check_commit_attribution.sh`，對象是真的暫存 git repo 與真的 commit range；腳本由 devel-test stage 複製到 `/base-ci/`。

| Test | Description |
|------|-------------|
| `check_commit_attribution.sh: PR 範圍內有署名 trailer 的 commit 會失敗並指名 sha (#162)` | 核心情境：範圍內有帶署名 trailer 的 commit 必須非 0 並印出該 sha |
| `check_commit_attribution.sh: PR 範圍內只有一筆一般 commit 時會通過 (#162)` | 一般 commit 應通過，回報檢查了一筆 commit，且不輸出錯誤 |
| `check_commit_attribution.sh: PR 範圍內兩筆 commit 含人工簽署 trailer 時會通過 (#162)` | 兩筆 commit 中有一筆帶人工簽署 trailer 時應通過，回報兩筆且不輸出錯誤 |
| `check_commit_attribution.sh: push 有署名 trailer 時會通過並輸出通知 (#162)` | push 範圍含 AI 署名時仍應通過並輸出通知 |
| `check_commit_attribution.sh: PR 範圍中間的署名 trailer 會失敗並指名 sha (#162)` | HEAD 無 AI 署名時，仍須因範圍中間的 AI 署名而失敗並印出該筆 sha |
| `main.yaml: commit-attribution job 接上 base 腳本並列入 gate.needs (#162)` | 解析 main.yaml：job 唯一 run 為 base 腳本、fetch-depth 為 0、env 與 `changes` 相同，且列入 `gate.needs` |

## test/bats/smoke/devel-test/ci_no_gitlink_overlay.bats (7)

git index 不得追蹤 gitlink（mode 160000）、`overlay/`、`.gitmodules`（owv#221，Refs #191 項目 2）。直接執行 `/ci/check_no_gitlink_overlay.sh`，對象是真的暫存 git repo。

| Test | Description |
|------|-------------|
| `check_no_gitlink_overlay.sh: index 內有 mode 160000 的 gitlink 會失敗並指名路徑 (#221)` | 以 `git update-index --add --cacheinfo 160000,<sha>,x` 加入 gitlink，必須 exit 1 並印出 `::error::tracked gitlink: x` |
| `check_no_gitlink_overlay.sh: index 內追蹤 overlay/ 下的檔案（僅 staged）會失敗並指名路徑 (#221)` | 只 `git add overlay/x` 不 commit，必須 exit 1 並印出 `::error::tracked overlay: overlay/x` |
| `check_no_gitlink_overlay.sh: 追蹤根目錄與子目錄的 .gitmodules 都會失敗並指名路徑 (#221)` | 根目錄 `.gitmodules` 與 `a/.gitmodules` 各自斷言 exit 1 並印出 `::error::tracked .gitmodules: <path>` |
| `check_no_gitlink_overlay.sh: 非 git repo 的目錄 fail-closed 以 exit 2 結束 (#221)` | 目錄不是 git repo 時必須 exit 2（不是任意非 0，也不是 0），且不得印出 `OK:` |
| `check_no_gitlink_overlay.sh: 只追蹤一般檔案的乾淨 git repo 會成功 (#221)` | 暫存 repo 只追蹤一個已 commit 的一般檔案，必須 exit 0 並印出 `OK:`（防止腳本誤判乾淨 repo 而讓 gate 永遠紅） |
| `main.yaml: check_no_gitlink_overlay.sh 是 hosted job 內無條件的 step，且該 job 在 gate.needs (#221)` | 解析 main.yaml：恰有一個 step 的 run 為 `bash ./script/ci/check_no_gitlink_overlay.sh`（在 `changes` job，step 與 job 皆無 `if:` / `continue-on-error`、跑在 `ubuntu-latest`），且該 job 列入 `gate.needs` |
| `註解指標: Dockerfile ctx-listing 與 no_upstream_submodule.bats 點名 check_no_gitlink_overlay.sh (#221)` | 兩處註解（Dockerfile ctx-listing、`no_upstream_submodule.bats` 檔頭）都要含腳本檔名，避免註解指向不存在的步驟 |

## 測試收集數量下限（test/test-floor.json）

- `test/test-floor.json` 獨立於 `TEST.md`，每個套件都有 `id`、`runner`（`bats`、`node` 或 `playwright`）、`stage`、`min` 和 `files`。Tier B 設定 `"count": "collected"`，因為執行需要 GPU，hosted CI 透過 `--list` 收集案例。
- Dockerfile 的 `devel-test` 檢查 `bats-repo`、`bats-base`、`node-warmup`、`node-webrtc-stats`、`node-producer-loss`、`node-mode-evidence`、`node-picture-evidence`、`node-screen`、`node-status-evidence`、`node-static-server`，`stream-only-build` 檢查 `node-stream-core`、`node-stream-only`，`example` 檢查 `node-example`，`e2e-test` 檢查 `chromium`、`chromium-loopback`、`chromium-tier-b`。`changes` job 無條件執行 `check_test_floor.py inventory`，略過 `node_modules`、`.git` 及上游原始測試目錄 `.base/test/bats` 和 `.base/test/fixtures`，仍清查 `.base/dist/test` 及其餘路徑，並檢查 `unassigned`、`duplicate`、`stale` 和 `basename collision`。
- `devel-test` 執行靜態伺服器測試的 RUN 會寫入 `/tmp/owv-floor-reports/static-server.json`。下限檢查前，該報告會以相對於 `/static-server` 的檔案路徑為鍵，與 warmup、producer-loss、mode-evidence、picture-evidence、screen、status-evidence 及 webrtc-stats 的報告合併至 `node.json`。
- 各階段以 `check --record PATH` 在下限檢查通過後原子寫入 JSON 記錄，內容包含下限檔的 SHA-256 摘要、階段名稱與各套件的計數。`example` 在建置範例前掛載其餘階段的記錄，以 `verify-records --floor F --records DIR`（可重複指定 `--records`）驗證四個階段的記錄。缺少記錄、摘要或階段不符、套件 ID 集合不符，或計數不是達到下限的整數時，會在 stderr 回報階段並以狀態碼 1 結束。
- Bats 以 `bats --count` 計算收集的案例，使用 `skip` 的案例仍會計入。Node 計算通過的案例。Playwright hosted 專案計算已完成且未跳過的案例，重試在 JSON 報告中仍是同一筆案例，因此只計一次。Tier B 計算收集的案例。
- 清查略過上游原始測試目錄 `.base/test/bats` 和 `.base/test/fixtures`，仍掃描 `.base/dist/test` 中匯出的測試及其餘路徑。`bats-base` 包含 `.base/dist/test/bats/smoke/` 下的 4 個檔案。若 `just base upgrade` 變更這些檔案或案例數，須在該升級 PR 更新下限設定。
- `devel-test` 的下限清單也包含 `node-mode-evidence`（4）、`node-picture-evidence`（3）、`node-screen`（1）和 `node-status-evidence`（2）。Dockerfile 將這四個測試套件的 Node 報告與 warmup、producer-loss 的報告合併至 `node.json`。
- 降低 `min` 或移除任何套件或檔案條目，必須另立 commit，並在 commit 訊息中說明原因。提高 `min` 可併入新增測試的同一個 commit 或 PR。稽核時先執行 `git log -p origin/main..HEAD -- test/test-floor.json`，再對每筆下修執行 `git show --format=full --name-only <sha>`。

## test/bats/smoke/devel-test/test_collection_floor.bats (35)

| Test | Description |
|------|-------------|
| `check_test_floor.py: Bats 套件缺少一個檔案，收集數低於下限時以狀態碼 1 結束並回報 3 < 5 與缺少的檔案 (#302)` | 執行 `/ci/check_test_floor.py check`，驗證缺少的檔案以零計算，並回報套件 ID、`3 < 5` 和缺少的檔案路徑。 |
| `check_test_floor.py: 清查發現未列入任何套件的 Bats 測試檔時以狀態碼 1 結束並回報該檔案 (#302)` | 執行 `/ci/check_test_floor.py inventory`，驗證清查發現未列入任何套件的 Bats 測試檔時，會回報該檔案的相對路徑並以狀態碼 1 結束。 |
| `check_test_floor.py: 清查發現 Bats 測試檔重複列入兩個套件時以狀態碼 1 結束並回報兩個套件 ID 與檔案路徑 (#302)` | 執行 `/ci/check_test_floor.py inventory`，驗證同一檔案列入兩個套件時，會回報 `duplicate`、檔案路徑與兩個套件 ID，並以狀態碼 1 結束。 |
| `check_test_floor.py: Node 套件的測試數已達下限但缺少一個檔案時以狀態碼 1 結束並回報缺少的檔案 (#302)` | 執行 `/ci/check_test_floor.py check`，驗證 Node 套件即使達到下限，仍會在報告缺少宣告的檔案時回報套件 ID 與檔案路徑，並以狀態碼 1 結束。 |
| `check_test_floor.py: Node 套件的總數已達下限但報告中某個檔案通過數為 0 時以狀態碼 1 結束並回報該檔案 (#302)` | 執行 `/ci/check_test_floor.py check`，驗證 Node 套件即使達到下限，仍會在報告中宣告的檔案通過數為 0 時回報套件 ID 與檔案路徑，並以狀態碼 1 結束。 |
| `check_test_floor.py: e2e-test 階段缺少 chromium-loopback 專案的 Playwright 報告時以狀態碼 1 結束並回報該專案 ID (#302)` | 執行 `/ci/check_test_floor.py check`，驗證缺少 `playwright-chromium-loopback.json` 時會回報 `chromium-loopback` 並以狀態碼 1 結束。 |
| `check_test_floor.py: 清查會辨識 *.bats、*.test.js、*.test.mjs、*.spec.ts 四種測試檔命名，未列入任何套件時各自回報其路徑 (#302)` | 執行 `/ci/check_test_floor.py inventory`，驗證四種測試檔命名（`*.bats`、`*.test.js`、`*.test.mjs`、`*.spec.ts`）未列入任何套件時，各自的相對路徑都會被回報並以狀態碼 1 結束。 |
| `check_test_floor.py: 清查發現套件列出的檔案已不在磁碟上時以狀態碼 1 結束並回報 stale 與該檔案路徑 (#302)` | 執行 `/ci/check_test_floor.py inventory`，驗證套件列出的檔案已不在磁碟上時，會回報 `stale`、套件 ID 與檔案的相對路徑，並以狀態碼 1 結束。 |
| `check_test_floor.py: Playwright 報告存在但完成的非跳過測試數低於下限時以狀態碼 1 結束並回報 1 < 2 (#302)` | 執行 `/ci/check_test_floor.py check`，Playwright 報告含一個通過與一個跳過的測試、下限為 2 時，驗證只計入完成的非跳過測試，會回報套件 ID 與 `1 < 2` 並以狀態碼 1 結束。 |
| `check_test_floor.py: 清查發現兩個來源目錄有同名 Bats 檔會在 /smoke_test 攤平時互相覆蓋，以狀態碼 1 結束並回報 basename collision 與兩個路徑 (#302)` | 執行 `/ci/check_test_floor.py inventory`，驗證不同目錄中的同名 Bats 測試檔會觸發 `basename collision`，依序列出排序後的相對路徑，並以狀態碼 1 結束。 |
| `check_test_floor.py: 清查略過 .base/test 內的同名 Bats 檔並以狀態碼 0 結束 (#302)` | 在 `.base/test/bats` 下建立同名 Bats 檔，並建立一個已列入套件的檔案，驗證清查成功且輸出不含 `.base/test` 與 `basename collision`。 |
| `check_test_floor.py: 清查只回報 .base/dist/test 內未列入套件的 Bats 檔並以狀態碼 1 結束 (#302)` | 在相同目錄結構中加入未列入套件的 `.base/dist/test/bats/y_spec.bats`，驗證清查失敗且只回報該檔案為 `unassigned`。 |
| `check_test_floor.py: 清查略過 CI 的 .worker-base 內的 Bats 檔，以狀態碼 0 結束且輸出為空 (#302)` | 建立一個已列入套件的 Bats 檔，以及 `.worker-base/dist/test/bats/smoke` 下 `shared` 和 `devel-test` 各一個 Bats 檔，驗證清查以狀態碼 0 結束且無輸出。 |
| `check_test_floor.py: 清查使用實際建置上下文與下限檔時以狀態碼 0 結束 (#302)` | 使用 devel-test 執行 Bats 時掛載的 `/ctx-snapshot` 及其中的 `test/test-floor.json`，驗證包含 `.base/test/bats` 上游測試的實際建置上下文可通過清查且無輸出。 |
| `node_test_floor.mjs: 報告以測試檔路徑為鍵並記錄該檔案通過的兩個測試 (#302)` | 以 `node --test --test-reporter=/ci/node_test_floor.mjs` 執行含兩個通過測試的 fixture 並設定 `NODE_TEST_FLOOR_REPORT`，驗證報告的 `files` 以該測試檔的絕對路徑為鍵、值為 2。 |
| `check_test_floor.py: devel-test 階段缺少 Node 報告時以狀態碼 1 結束並回報套件 ID 與 node.json (#302)` | 執行 `/ci/check_test_floor.py check --stage devel-test`，驗證報告目錄為空時會回報 `node-example` 與 `missing report: node.json`，並以狀態碼 1 結束。 |
| `check_test_floor.py: Playwright 套件的案例數已達下限但報告缺少一個宣告的檔案時以狀態碼 1 結束並回報該檔案 (#302)` | 執行 `/ci/check_test_floor.py check`，驗證 Playwright 套件即使達到下限，仍會在報告缺少宣告的檔案時回報套件 ID 與檔案路徑，並以狀態碼 1 結束。 |
| `check_test_floor.py: Bats 套件總數已達下限但報告缺少一個宣告的檔案時以狀態碼 1 結束並回報該檔案 (#302)` | 執行 `/ci/check_test_floor.py check`，驗證 Bats 套件即使達到下限，仍會在報告缺少宣告的檔案時回報套件 ID 與 `missing:` 檔案路徑，並以狀態碼 1 結束。 |
| `check_test_floor.py: 階段名稱在下限檔中沒有任何套件時以狀態碼 1 結束並回報該階段名稱 (#302)` | 執行 `/ci/check_test_floor.py check --stage devel-tset`，驗證下限檔中沒有任何套件屬於該階段時，會在 stderr 回報 `no suites for stage` 與該階段名稱，並以狀態碼 1 結束。 |
| `check_test_floor.py: 套件的下限 min 不是正整數（0）時以狀態碼 1 結束並回報該套件 ID 與 min (#302)` | 執行 `/ci/check_test_floor.py check`，驗證下限檔中套件的 `min` 為 0（不是正整數）時，會在 stderr 回報套件 ID 與 `min`，並以狀態碼 1 結束。 |
| `check_test_floor.py: 清查略過 node_modules 與 .git 目錄內的測試檔，只有目錄外已列入的檔案時以狀態碼 0 結束 (#302)` | 執行 `/ci/check_test_floor.py inventory`，驗證 `node_modules` 與 `.git` 目錄內的 `*.test.js`、`*.spec.ts`、`*.bats` 不會被視為未列入的測試檔，只有目錄外已列入的檔案時以狀態碼 0 結束且輸出不含這些路徑。 |
| `check_test_floor.py: Bats 套件總數已達下限但報告中某個檔案收集數為 0時以狀態碼 1 結束並回報該檔案 (#302)` | 執行 `/ci/check_test_floor.py check`，驗證 Bats 套件即使達到下限，報告中宣告檔案的收集數為 0 時，仍會在 stderr 回報套件 ID 與 `no collected tests:` 檔案路徑，並以狀態碼 1 結束。 |
| `check_test_floor.py: Playwright 報告的測試全屬其他專案時不計入該套件，以狀態碼 1 結束並回報 chromium 的 0 < 1 (#302)` | 執行 `/ci/check_test_floor.py check`，驗證 chromium 的報告只含 chromium-loopback 的測試時，會回報 `chromium: 0 < 1` 並以狀態碼 1 結束。 |
| `check_test_floor.py: count 為 collected 的 Playwright 套件以 --list 報告的收集案例數計算，results 為空仍以狀態碼 0 結束 (#302)` | 執行 `/ci/check_test_floor.py check`，驗證下限檔中套件的 `count` 為 `collected` 時，Playwright 報告中同名專案的測試即使狀態為 skipped 且 results 為空也計入收集數，達到下限時以狀態碼 0 結束。 |
| `test-floor.json: 隨映像放入的下限檔涵蓋 bats、node、playwright 三種執行器，套件 ID 不重複且 min 皆為正整數 (#302)` | 讀取映像內的 `/floor/test-floor.json`，驗證執行器集合恰為這三種、套件 ID 不重複，且每個套件的 `min` 都是正整數、`files` 清單皆非空。 |
| `check_test_floor.py: collect-bats 將攤平的 /smoke_test 檔案依檔名對回下限檔宣告的路徑，並以 bats --count 記錄各檔收集數 (#302)` | 執行 `/ci/check_test_floor.py collect-bats`，驗證報告以宣告的路徑為鍵，記錄兩個攤平的 Bats 測試檔各自收集到的 2 與 1 個案例。 |
| `Dockerfile: devel-test 在 bats /smoke_test/ 之後依序以 collect-bats 記錄收集數並以 check --stage devel-test 驗證下限 (#302)` | 檢查 Dockerfile 中三個命令的行號，驗證先執行 Bats，再收集案例數，最後驗證此階段的下限。 |
| `main.yaml: changes job 以無條件 step 執行 check_test_floor.py inventory 且在 gate.needs (#302)` | 解析 main.yaml，驗證 `changes` job 恰有一個無條件執行 `python3 script/ci/check_test_floor.py inventory --root . --floor test/test-floor.json` 的步驟，且 `changes` 列入 `gate.needs`。 |
| `Dockerfile: stream-only-build 以 NODE_TEST_FLOOR_REPORT 記錄 stream-core 與 stream-only 的 Node 測試，並在搬出 dist 前以 check --stage stream-only-build 驗證下限 (#302)` | 檢查 Dockerfile 是否將檢查所需的檔案複製至 `stream-only-build`，設定 Node 報告路徑，並在 `stream-only` 測試之後、搬出 `dist` 之前驗證下限，同時確認 `runtime` 階段未引用檢查程式或報告器。 |
| `Dockerfile: 下限檔宣告的每個階段皆執行對應的下限檢查，且 e2e-test 複製 Playwright 套件所需檔案 (#302)` | 檢查下限檔宣告的每個 Dockerfile 階段是否執行對應的 `check --stage`，並確認 `e2e-test` 複製檢查程式與下限檔。 |
| `下限檢查通過時寫入清單摘要、階段與套件計數，低於下限時以狀態碼 1 結束且不寫入記錄 (#302)` | 執行 `check --record`，核對 JSON 中的 SHA-256 摘要、階段名稱與各套件的整數計數，並驗證提高下限使檢查失敗時不產生記錄。 |
| `驗證記錄齊全時列出四個階段，缺少記錄或清單摘要不符時以狀態碼 1 結束並回報階段 (#302)` | 以多個 `--records` 目錄執行 `verify-records`，驗證成功時依序列出排序後的階段名稱，並確認缺少記錄或摘要不符時會在 stderr 回報階段及原因。 |
| `映像建置的各階段執行下限檢查並寫入記錄，範例階段掛載其餘階段的記錄後一併驗證 (#302)` | 解析 Dockerfile，確認每個宣告階段都指定對應的 `--record` 路徑，且 `example` 在自身下限檢查後掛載其他階段的記錄目錄並執行 `verify-records`。 |
| `映像建置的端對端下限檢查改成輸出命令或刪除時，結構檢查以狀態碼 1 結束並回報該階段 (#302)` | 將 `e2e-test` 的檢查指令改為 `echo` 或刪除該指令，確認兩種情況皆會回報 `e2e-test: missing checker RUN`。 |
| `映像建置先執行端對端測試再檢查下限，對調順序時檢查失敗，測試腳本遇錯停止並按專案輸出報告 (#302)` | 確認 `e2e-test` 在 `run-in-image.sh` 之後檢查下限，對調兩個步驟時回報錯誤，並檢查測試腳本的錯誤處理設定與各專案的 JSON 報告路徑。 |

## test/bats/smoke/devel-test/check_release_tree.bats (18)

| Test | Description |
|------|-------------|
| `release tree accepts identical content at different commits` | 正式 tag 與同版本 rc 指向不同 commit，但 Git tree 相同，且 `gh` 替身回報該 rc commit 的 CI run 已成功完成時，檢查須以 exit 0 結束。 |
| `release tree queries only push runs of main.yaml for the rc branch` | 檢查須成功，且只以 `gh run list` 查詢指定儲存庫中 rc 分支的 `main.yaml` push run，限制一筆並核對完整參數。 |
| `release tree rejects a final tag whose tree differs from the checked-out tree` | 正式 tag 的 Git tree 與 CI checkout 的 Git tree（`HEAD^{tree}`）不同時，檢查須以 exit 1 結束，並在 stderr 以 `checked-out` 指出 checkout 的 tree。 |
| `release tree rejects ambiguous rc numbering` | 同版本的 `rc1` 與 `rc01` 並列最大 rc 編號時，檢查須以 exit 1 結束，在 stderr 列出衝突的 tag，且不得呼叫 `gh`。 |
| `release tree rejects a final tag whose tree differs from the newest rc` | Checkout 位於正式 tag，但其 Git tree 與最新 rc 不同時，須以 exit 1 結束、點名該 rc，且不得呼叫 `gh`。 |
| `release tree requires a same-version rc` | 只有其他版本的 rc 且該 rc 的 CI 成功時，仍須以 exit 1 結束、指出缺少同版本 rc，且不得呼叫 `gh`。 |
| `release tree ignores rc tags of a longer version prefix` | 只有 `v1.2.30-rc1` 與 `v1.2.3-foo-rc1` 時，須以 exit 1 結束、指出 `v1.2.3` 缺少 rc，且不得呼叫 `gh`。 |
| `release tree prefers rc10 over rc2` | 即使 `rc2` 的 tag 日期較晚，仍須依數字選擇 Git tree 相符的 `rc10`，只查詢 `rc10` 的 CI 並以 exit 0 結束。 |
| `release tree rejects a failed rc run` | CI run 已完成但結果為失敗時，須以 exit 1 結束並指出需要一筆已成功完成的 CI run。 |
| `release tree rejects a pending rc run` | CI run 仍在執行且尚無結果時，須以 exit 1 結束並指出需要一筆已成功完成的 CI run。 |
| `release tree rejects an rc run at a different commit` | CI run 的 commit SHA 屬於正式 tag時，須以 exit 1 結束並指出需要一筆已成功完成的 CI run。 |
| `release tree rejects an rc run for a different branch` | CI run 的 head branch 為另一個 rc時，須以 exit 1 結束並指出需要一筆已成功完成的 CI run。 |
| `release tree rejects an empty rc run list` | `gh` 回傳空陣列時，須以 exit 1 結束並指出需要一筆已成功完成的 CI run。 |
| `release tree rejects a failing run lookup` | `gh` 查詢以 exit 1 結束且無輸出時，須以 exit 1 結束並指出無法查詢 CI run。 |
| `release tree rejects malformed run json` | `gh` 回傳無效 JSON 時，須以 exit 1 結束並指出需要一筆已成功完成的 CI run。 |
| `release tree accepts a lightweight rc tag` | 輕量 rc tag 的 Git tree 與正式 tag 相同，且對應 commit 的 CI run 已成功完成時，須以 exit 0 結束。 |
| `release tree skips an rc tag` | 事件 ref 為 rc tag 時，須以 exit 0 結束且不得呼叫 `gh`。 |
| `release tree requires GITHUB_REF_NAME and GITHUB_REPOSITORY` | 分別取消設定兩個必要的環境變數。兩次檢查皆須以 exit 1 結束，並指出兩個變數都必須設定。 |

## test/bats/smoke/devel-test/commands_table.bats (11)

`commands_table.py` 讀取暫存的指令表與 devel-test 映像中的 `/workflows/main.yaml`，驗證每一列都有 CI job 或手動驗證依據。測試也檢查生成文件是否一致，並比對公開 recipe 與指令表。README 指令比對涵蓋不同的旗標順序，以及直接指定環境變數或加上 `env` 的前綴寫法。README 找不到任何 `just` 指令時，比對也會失敗（owv#298）。

| Test | Description |
|------|-------------|
| `command table requires evidence` | 指定現有 workflow job 或同時提供非空白的理由與手動步驟時通過。理由或手動步驟為空白時以 exit 1 結束，並指出指令與欄位 |
| `command table jobs exist in the workflow` | 拒絕不存在或非字串的 job 名稱，以及同時指定 `job` 與 `interim_job` 的列 |
| `generated command document is current` | 逐位元組比對生成結果與已提交文件。文件過期時，`--check` 以 exit 1 結束並指出文件路徑 |
| `public recipes match the command table` | 以暫存 justfile 與模組跑真的 `just --list --list-submodules`，與指令表一致時通過。新增模組 recipe 或移除表內 recipe 都以 exit 1 結束並指名該指令，just 本身失敗或列不出 recipe 時以非 0 結束 |
| `README invocations are in the command table` | 驗證 README 指令的比對規則，以及漏列指令或找不到指令時的錯誤 |
| `committed command table matches the repository inputs` | 使用映像中的 `commands.toml`、`COMMANDS.md`、workflow 與 README，驗證表格依據、生成文件的位元組一致性及 README 指令收錄情形 |
| `committed command table links to workflow jobs` | 檢查已提交的指令表以 `interim_job` 連結託管建置與 runtime 啟動，並確認任一 workflow job 改名時驗證會失敗 |
| `committed command table links the runtime smoke driver to its direct job` | 確認 runtime smoke 指令以 `job` 直接連結 `runtime-boot`，並驗證該 job 改名時檢查會失敗 |
| `committed command table lists the real just recipes` | devel-test 執行 coverage 量測的 bats 時，將 `ctx-listing` 中的建置上下文唯讀掛載至 `/ctx-snapshot`，測試使用其中的根目錄 `justfile` 比對實際 recipe 與指令表 |
| `command table catalogue counts match bats` | 以 `bats --count` 取得 commands_table.bats 的測試數，`catalogue` 子命令比對 TEST.md 章節標題與索引表的數字，任一處被改動都以 exit 1 結束並指出 heading 或 index (owv#298) |
| `gate builds devel-test on pull_request and merge_group` | 檢查 `gate` 在 `ubuntu-latest` 上恰有一個建置 `devel-test` 的步驟，涵蓋 `pull_request` 與 `merge_group`，失敗會使 `gate` 失敗，且步驟位於最後的 `gate_result.py` 之前 |

## test/bats/smoke/devel-test/stale_naming.bats (16)

執行 `/ci/check_stale_naming.py`，用 NUL 分隔的檔案清單指定暫存目錄中要掃描的檔案，並在暫存 Git 儲存庫中驗證透過 Git 索引列舉檔案的行為。另驗證 CI 工作流程中的掃描步驟（owv#303）。

| Test | Description |
|------|-------------|
| `check_stale_naming.py: 舊 org ycpss91255-docker 出現在一般檔案會 exit 1 並指名 notes.txt:1 (#303)` | 將舊 org 名稱寫入 `notes.txt` 第一行，檢查程式須以 exit 1 結束並印出 `notes.txt:1` |
| `check_stale_naming.py: 檔名含大小寫混用的舊 org 而內容乾淨也會 exit 1 並指名該路徑 (#303)` | 透過 NUL 分隔的檔案清單掃描內容不含舊名稱的 `docs/YCPSS91255-Docker-notes.txt`。檢查程式對相對路徑與檔案內容皆以不區分大小寫的方式比對規則，因此須以 exit 1 結束並印出該相對路徑。 |
| `check_stale_naming.py: 一般檔案出現已移除的 VIEWER_UI_MODE 指派會 exit 1 並指名 run_viewer.sh:2 (#303)` | 將 `export VIEWER_UI_MODE=stream-only` 寫入 `run_viewer.sh` 第二行，檢查程式須以 exit 1 結束並印出 `run_viewer.sh:2` |
| `check_stale_naming.py: README.md 的歷史 org 改名說明行放行為 exit 0，同一行出現在 notes.md 則 exit 1 並指名 notes.md:1 (#303)` | 將歷史 org 改名說明寫入 `README.md` 第一行，檢查程式須以 exit 0 結束。將同一行寫入 `notes.md` 第一行時，須以 exit 1 結束並印出 `notes.md:1` |
| `check_stale_naming.py: 不帶 --file-list 時走 git index，未追蹤的檔案與 .base、node_modules 底下的追蹤檔不掃，暫存的 stale 檔 exit 1 並指名路徑 (#303)` | 建立暫存 Git 儲存庫，用 `git ls-files` 確認含舊名稱的未追蹤檔案未列入索引，而 `.base` 與 `node_modules` 下含舊名稱的檔案已追蹤。省略 `--file-list` 執行檢查時，這些檔案皆不掃描，程式以 exit 0 結束。將含舊名稱的 `docs/leak.txt` 加入暫存區後，以相同方式執行則以 exit 1 結束並印出 `docs/leak.txt:1`。 |
| `main.yaml: changes job 在 checkout 之後無條件執行 check_stale_naming.py，且 changes 在 gate.needs (#303)` | 解析 `main.yaml`，確認 `changes` job 在 checkout 後恰好有一個無條件執行掃描的步驟，且 `gate.needs` 包含 `changes`。 |
| `check_stale_naming.py: 已移除的 usd-viewer app 以連字號或底線拼寫出現在一般檔案都會 exit 1 並指名該行 (#303)` | 分別掃描含 `usd-viewer` 的 `build_notes.txt` 與含 `Usd_Viewer` 的 `deploy.yaml`，兩次皆須以 exit 1 結束並印出對應檔案的第 2 行。 |
| `check_stale_naming.py: Dockerfile 與 script/entrypoint.sh 的歷史註解行放行為 exit 0，同樣的行出現在 notes.md 則 exit 1 (#303)` | 將 `Dockerfile` 與 `script/entrypoint.sh` 的歷史註解行寫入暫存目錄中的對應檔案，檢查程式須以 exit 0 結束。將相同註解行寫入 `notes.md` 時，須以 exit 1 結束並印出 `notes.md:1`。 |
| `check_stale_naming.py: 追蹤的 symlink 只讀連結文字，不跟進樹外含舊 org 的目標檔，連結文字含舊 org 則 exit 1 (#303)` | 掃描指向樹外檔案的 `link.txt` 時，即使目標檔內容含舊 org，仍須以 exit 0 結束。掃描連結文字含舊 org 的懸空連結 `named.txt` 時，須以 exit 1 結束並印出 `named.txt:1`。 |
| `check_stale_naming.py: test/bats/smoke/devel-test/no_usd_viewer_dist.bats 的檔名含 usd_viewer 放行為 exit 0（內容乾淨），同樣檔名換到 test/bats/smoke/devel-test/other_usd_viewer_dist.bats 則 exit 1 並指名該路徑 (#303)` | 掃描內容乾淨、檔名含 usd_viewer 的 `no_usd_viewer_dist.bats`（allowlist 以路徑放行）須以 exit 0 結束；同樣內容改放在 `other_usd_viewer_dist.bats` 則須以 exit 1 結束並印出該相對路徑。 |
| `check_stale_naming.py: git index 內已追蹤但在工作樹被刪除的檔案會被略過，不影響其他檔案掃描：乾淨樹 exit 0，另有暫存的 stale 檔時 exit 1 並指名該檔 (#303)` | 將 `gone.txt` 加入 Git 索引後從工作樹刪除，掃描須以 exit 0 結束。再將含舊 org 的 `docs/leak.txt` 加入索引，掃描須以 exit 1 結束並印出 `docs/leak.txt:1`。 |
| `check_stale_naming.py: CHANGELOG、ADR、TEST.md 內的歷史紀錄含舊 org、VIEWER_UI_MODE、usd-viewer 放行為 exit 0，同樣內容出現在 notes.md 則 exit 1 (#303)` | 將同一筆歷史紀錄寫入 `CHANGELOG.md`、`0001-dockerfile-stage-topology.md` 與 `TEST.md` 的對應路徑，掃描須以 exit 0 結束。將相同紀錄寫入 `notes.md` 時，須以 exit 1 結束並印出 `notes.md:1`。 |
| `check_stale_naming.py: 三份翻譯 README 的歷史 org 改名說明行放行為 exit 0，同樣的行出現在 notes.md 則 exit 1 (#303)` | 將各語言的歷史 org 改名說明寫入暫存目錄中的 `doc/README.zh-TW.md`、`doc/README.zh-CN.md` 與 `doc/README.ja.md`，掃描須以 exit 0 結束。將同樣的行寫入 `notes.md` 第一行時，須以 exit 1 結束並印出 `notes.md:1`。 |
| `check_stale_naming.py: example_demo、legacy_ui_mode_ignored、no_upstream_submodule、readme_operator_claims、runtime_boot_smoke、runtime_default_cmd 六份回歸 spec 含 usd-viewer 與 VIEWER_UI_MODE 放行為 exit 0，同樣內容出現在 other_spec.bats 則 exit 1 (#303)` | 將同一行含有 `usd-viewer` 與 `VIEWER_UI_MODE` 的內容寫入 `test/bats/smoke/devel-test/` 下六份回歸 spec 的對應路徑，掃描須以 exit 0 結束。將同一行寫入同目錄下的 `other_spec.bats` 時，須以 exit 1 結束並印出 `other_spec.bats:1`。 |
| `check_stale_naming.py: 以映像內真實的 checker 設定、本 spec、README、CHANGELOG、workflows 依 repo 路徑組成樹掃描為 exit 0 (#303)` | 將測試映像內的 `/ci`、本 spec、README、三份翻譯 README、CHANGELOG 與 workflows 複製到暫存樹中對應的 repo 相對路徑。確認掃描清單包含 `stale_naming.json`、`check_stale_naming.py` 與 `stale_naming.bats`，確保實際掃描這些檔案。掃描須以 exit 0 結束且無輸出，驗證出貨設定會放行設定檔與本 spec 必須包含的舊名稱。 |
| `check_stale_naming.py: 測試下限檔掃描為 exit 0 且無輸出，同一行出現在 notes.md 則 exit 1 並指名 notes.md:1 (#302)` | 將測試映像內的 `/floor/test-floor.json` 複製到暫存樹的 `test/test-floor.json`，確認掃描清單包含該路徑，再用映像內的 checker 與設定驗證掃描以 exit 0 結束且無輸出。將含 `no_usd_viewer_dist.bats` 的原始行寫入 `notes.md` 後，掃描須以 exit 1 結束並印出 `notes.md:1`。 |

## test/bats/smoke/devel-test/python_coverage_gate.bats (4)

`script/ci/*.py` 的 Python line coverage 關卡（#85）。關卡本身是 devel-test stage 最後的 RUN（在 `COVERAGE_PROCESS_START` 底下跑一次 bats，再 `coverage report`，低於 `test/coverage-gate/python.coveragerc` 的 `fail_under = 90` 就讓 build 失敗）；這裡測那個 RUN 看不到的接線與分母。rcfile 與 `.pth` hook 都是 devel-test 實際安裝的那一份。

| Test | Description |
|------|-------------|
| `pycov: a plain and an isolated python3 subprocess are both measured` | specs 用子行程跑 CI 腳本，一般與 `-I -B` 兩種叫法都要量得到 |
| `pycov: the startup hook is inert without COVERAGE_PROCESS_START` | 沒設環境變數時不載入 coverage |
| `pycov: the report fails below the threshold` | 門檻是真的：資料不足時 report 以 exit 2 失敗 |
| `pycov: every script under /ci is in the denominator, run or not` | 沒跑到的檔案以 0% 算進分母，不會因為沒人測就消失 |

## test/bats/smoke/devel-test/coverage_gate_wiring.bats (25)

兩個 line coverage 關卡（#85）的**接線**結構鎖。`python_coverage_gate.bats` 證明 rcfile 與 hook 有用，但沒證明 build 有用到它們；這裡讀 `/lint/Dockerfile` 與 `/coverage/stream-core.package.json`（devel-test 安裝的那兩份），比照 `release_gate_workflow.bats` 的做法：每個性質證兩次，出貨的檔案必須成立，拿掉那一項的副本必須被擋並點名；`_mutate` 的 sed 沒改到任何東西就直接失敗。接受案例把出貨檔案改成另一種等價寫法，檢查不是逐字比對。

| Test | Description |
|------|-------------|
| `wiring: the shipped Dockerfile wires the Python coverage gate` | devel-test 裝了 `.pth` hook 與 rcfile，且有一個 RUN 在 `COVERAGE_PROCESS_START` 底下跑 bats 再 `coverage report` |
| `wiring: python gate accepts an equivalent spelling of the RUN` | `coverage` 直接叫、`--rcfile <path>`、combine 不加 `-q` 都要收 |
| `wiring: python gate refuses a bats run without COVERAGE_PROCESS_START` | 子行程量不到，關卡只剩空殼 |
| `wiring: python gate refuses a RUN without coverage report` | 量了也不會讓 build 失敗 |
| `wiring: python gate refuses a masked coverage report` | `\|\| true` 吃掉失敗 |
| `wiring: python gate refuses a threshold override on the command line` | `--fail-under=0` 等於拿掉關卡 |
| `wiring: python gate refuses ';' between the bats run and combine` | bats 失敗也會繼續往下 |
| `wiring: python gate refuses a stage without the startup hook` | 沒有 `.pth`，子行程不啟動 coverage |
| `wiring: the shipped files wire the JS coverage gate` | stream-core `test` script 開 coverage、門檻 >= 90、範圍 `src/`；`stream-only-build` 與 `example` 都不遮蔽地跑它；runtime 從 `stream-only-build` 建 |
| `wiring: js gate accepts an equivalent spelling of flag and call` | `--test-coverage-lines 95`、`npm --workspace=stream-core test` 都要收 |
| `wiring: js gate refuses a test script without --test-coverage-lines` | 只印表不擋 build |
| `wiring: js gate refuses a threshold below 90` | 門檻被調低 |
| `wiring: js gate refuses a test script without --experimental-test-coverage` | 沒開 coverage，門檻不生效 |
| `wiring: js gate refuses an exclude that shrinks the denominator` | `--test-coverage-exclude` 把檔案移出分母 |
| `wiring: js gate refuses a test script that masks its exit status` | package script 自己 `\|\| true` |
| `wiring: js gate refuses stream-only-build without the stream-core tests` | 出貨的 bundle 不受關卡管 |
| `wiring: js gate refuses an example stage without the stream-core tests` | example stage 拿掉一樣要擋 |
| `wiring: js gate refuses a masked stream-core test call` | `npm -w stream-core test \|\| true` |
| `wiring: static server module is copied by literal path` | devel-test 複製到 `/static-server/script/` 的唯一來源必須是字面路徑 `script/static-server.mjs`，接受 JSON 陣列與 COPY 旗標，拒絕 glob |
| `wiring: static server coverage RUN exists` | devel-test 有一個 RUN 在 `--experimental-test-coverage` 下執行 `test/static-server.test.mjs`，否則靜態伺服器不在 coverage 分母內 |
| `wiring: static server coverage refuses masking` | 靜態伺服器的 coverage RUN 末尾接 `\|\| true`、`; true`、`\|\| :` 或 `\| cat` 時必須被擋並點名 `mask`，否則測試失敗不會讓 build 失敗 |
| `wiring: static server coverage refuses threshold below 90` | 靜態伺服器的 coverage RUN 若將 `--test-coverage-lines` 設為低於 90（`=89` 與 `89` 兩種寫法），或缺少該參數，都必須被擋並點名 `below 90`，否則調低門檻後 build 仍可能通過 |
| `wiring: static server coverage requires module include` | 靜態伺服器的 coverage RUN 必須以 `--test-coverage-include` 將 `script/static-server.mjs` 納入 coverage 範圍，接受等號或空格分隔 |
| `wiring: static server coverage refuses exclude` | 靜態伺服器的 coverage RUN 若加入 `--test-coverage-exclude`（等號或空格兩種寫法，含 glob）必須被擋並點名 `denominator`，否則該模組可被移出 coverage 分母 |
| `wiring: static server gate accepts equivalent spellings of the RUN` | 接受以空格分隔 coverage 旗標與值的 shell 形式、使用 JSON 陣列的 exec 形式，以及對調兩組 reporter 旗標的寫法 |

## test/bats/smoke/devel-test/release_gate_workflow.bats (242)

Structural lock on the RELEASE INVARIANT, read off `.github/workflows/main.yaml` itself. The rule (#70, after `v0.3.0-rc1` published with no picture ever verified for it) is absolute: no version may publish without the Tier B picture gate having passed on that commit -- no override, no `continue-on-error`, no status-function escape, and an unavailable GPU runner BLOCKS the release. Until this file existed that rule was defended by prose: it lived in `if:` / `needs:` expressions and comments in one workflow and nothing read them, so `|| github.event_name == 'workflow_dispatch'` added to a gate while debugging, or `tier-b-visual-e2e` dropped from a `needs:` list, left every other gate green with the protection gone. The reading is done by `script/ci/check_release_gates.py`, a real YAML parse (PyYAML), fronted by `script/ci/check_release_gates.sh`, which verifies the one dependency out loud and refuses with exit 2 -- never a skip -- when `python3` or PyYAML is missing. PyYAML is added by the `devel-test` Dockerfile stage as `python3-yaml` and never ships: `runtime` is `FROM devel-base`, `devel-test` is `FROM devel`, and nothing is `FROM devel-test`. The workflow is `COPY`d to `/workflows/main.yaml` and `script/ci/` to `/ci/`, the same mechanism the other specs use for their inputs. No GPU, no tag push, no GitHub, no network: it runs on every PR.

**Why a parser and not a grep.** The first version of this spec claimed the invariant and did not deliver it: property 2 was a substring test, so the very `||` the sentence above names walked past it. An independent reviewer wrote 23 mutations the author had not anticipated and 12 were not caught, four of which publish or release with no picture verified while all fourteen tests stayed green. What changed then: `needs:` is read as a LIST and matched by membership (a decoy job merely NAMED after the gate no longer satisfies it); a requirement is a MANDATORY TOP-LEVEL CONJUNCT rather than a substring (a gate wrapped into a `||`, or one `||` appended to the end of a whole condition, is caught); STEP level is examined, so a gate job whose work step is skipped is no longer a passed gate; the set of jobs that must carry the gate is DERIVED from the file rather than listed by name; the GPU runner, the report-only jobs and the tag globs' ability to match a real version are asserted; and two semantically equivalent spellings that were reported as violations are now accepted, because a gate that cries wolf on a correct edit teaches maintainers to route around it. That hardening was 885 lines of bash and awk, and a reviewer landed 21 more mutations past it -- four of which removed the picture gate entirely while the checker printed "holds the release invariant". Almost none of the 21 were mistakes in an individual rule; they were properties of reading YAML with line regexes: (a) trailing comments, since stripping whole-line comments and then testing substrings over raw values means one `#` satisfies or evades the check; (b) `if:` / `"if":` / `'if':` / `if :` being four YAML spellings of one key, at step level AND at job level, in both places where ABSENCE is what the property asserts; (c) parenthesis counting that was not string-literal aware, so one `(` inside a quoted string pinned depth off zero and hid every top-level operator after it; (d) a job header with a trailing comment not being a job header, its body silently attributed to the job above it. A real parser answers (a), (b) and (d) outright and reduces (c) to one tokeniser the checker owns. A real parser closed 28 of 35 live bypasses. A third reviewer then landed 39 fresh mutations against THAT and 15 still walked through, in five groups: (e) case-sensitive matching of a case-INSENSITIVE language, so `if: ALWAYS()` on `call-release` was invisible to the one property that keeps a status function off that job -- paired with a work step suffixed `|| true`, the entire invariant, defeated by two capital letters, while the checker printed "holds the release invariant"; (f) the gate's work identified by COUNTING steps that name something under `script/ci/` rather than by IDENTITY, so `|| true`, `--help`, `--version`, a `set +e; ...; exit 0` wrapper, a different helper entirely, and three flavours of unconditional decoy beside a guarded real work step all satisfied the count with no picture taken; (g) shell-comment stripping applied when DERIVING publishing, where losing the signal means the job is never required to stand behind the gate at all -- a `#` inside a double-quoted shell string swallowed the `docker push` after it; (h) `PUBLISH_RUN_RE` being an enumeration (`docker image push`, `buildah push`, `podman push`, `gh api -X POST .../releases`, and a shell line continuation that defeated every row at once); (i) questions asked in one shape of a construct that has four -- a `!`-negated tag glob compiled as a literal, a `paths:` filter never considered, a `runs-on:` runner-group mapping and a matrix-driven `runs-on` both reported as valid edits gone wrong. **Case names below describe what each case DOES.** They used to carry a reviewer's identifiers, reconstructed from a brief rather than from the review's corpus; a later reviewer who had the corpus found 24 of 25 sitting on a different mutation than the one they claimed, five of them on green cases whose named bypass was still live. The labels and the claim that went with them are deleted rather than repaired.

**What the checker cannot see** is stated in exactly one place: the `WHAT THIS CANNOT SEE` section of `script/ci/check_release_gates.py`'s header, twelve numbered items. It names in those words what survives this round: the gate's work can still be a NO-OP in any job other than the two whose driver is pinned by identity; `PUBLISH_RUN_RE` is an enumeration that does not converge; the checker still reads ONE workflow file, now loudly rather than silently (the stage copies the directory and a case asserts its contents, so a second workflow is a red test, but nothing reads it); and four things around the pinned drivers are named there one by one, including a step that prepares the ground for a later step without naming the driver, and `container:` / `services:` on the job. It is not restated here, and this section is not the place to look it up -- four restatements in four documents is precisely how that list drifted into four different lists, none of which named the comment channel, the single most productive attack in the last review. The list is deliberately narrow, because an over-claimed gate is worse than a narrow one: it stops people looking.

Every property is proved TWICE -- once against the shipped workflow (it must hold) and once against a copy with that one property removed (the checker must name its `[id]`). An assertion that cannot fail is the failure this repo has been bitten by three times, so `_mutate` hard-fails when its `sed` matches nothing rather than asserting against an unmodified file. Twenty-six cases assert the checker SUCCEEDS -- on semantically identical rewrites, and on legal edits an earlier version reported as violations -- and each is paired with a failing case in the same spelling so the acceptance cannot widen into a blanket pass.

| Test | Description |
|------|-------------|
| `the checker and the workflow are both in the image` | The spec is worthless if either input is missing; the wrapper, the Python checker and the workflow are all asserted |
| `the checker byte-compiles` | The checker is Python now and shellcheck's `/ci/*.sh` glob cannot lint it. A syntax error would otherwise reach a maintainer as "exit 2 on every workflow", which reads like a broken input rather than a broken checker |
| `the image the checker runs in has PyYAML` | The one dependency, asserted in the image that is supposed to have it. `devel-test` installs `python3-yaml` and nothing is `FROM devel-test`, so this is also the proof the install landed where it was meant to |
| `the shipped workflow holds the release invariant` | Every property holds on `main.yaml` as committed |
| `a workflow that cannot be read is an error, not a pass` | Vacuity guard: a checker that "passes" on a file it never read reports an invariant that protects nothing (exit 2, distinct from a violation's exit 1) |
| `a workflow with no jobs is an error, not a vacuous pass` | Same guard for a file whose jobs are gone (exit 2) |
| `a workflow that is not valid YAML is an error, not a pass` | New with the parser: a file that is not YAML at all used to be read line by line and reported on regardless (exit 2) |
| `a duplicate key in a job is refused rather than silently resolved` | A duplicate key is last-wins in PyYAML and rejected by GitHub, so a job with `if:` twice is one condition to the checker and another to the maintainer reading top to bottom -- and the disagreement is invisible both ways (exit 2) |
| `a python3 without PyYAML is refused, not skipped` | The dependency check is a REFUSAL. A checker that quietly does nothing when its parser is missing is the silent green board this file exists to end, so the path is exercised with a `python3` that cannot import it -- exit 2, saying "NOT verified" |
| `dropping tier-b from publish-image's needs is caught` | `[publish-image-needs-tier-b]` -- an image pushed for a commit whose picture was never verified |
| `dropping publish-image's tier-b success requirement is caught` | `[publish-image-requires-tier-b-success]` -- its `!cancelled()` means a SKIPPED gate no longer skips the job, so the explicit `result == 'success'` is the only thing left blocking the push |
| `the tier-b success requirement demoted to an alternative is caught` | **M1**, uncaught before: `(needs.tier-b-visual-e2e.result == 'success' \|\| inputs.publish_image_tag != '')`. The required string is present character for character, but it is now an ALTERNATIVE a hand-typed tag satisfies on its own. The check is a top-level `&&` term, not a substring |
| `a top-level \|\| appended to publish-image's whole condition is caught` | **M55**, uncaught before: `[publish-image-gate-is-not-optional]`. Nothing removed, nothing wrapped -- one `\|\|` at the END. `&&` binds tighter, so the whole gate chain becomes one side of a disjunction and the other side publishes alone |
| `dropping tier-b from call-release's needs is caught` | `[call-release-needs-tier-b]` -- a Release cut for a commit whose picture was never verified |
| `adding a status function to call-release's if is caught` | `[call-release-carries-no-status-function]` -- the load-bearing ABSENCE: with no `always()` / `success()` / `failure()` / `cancelled()`, GitHub's default skip propagation applies, and that default is the whole mechanism by which an unavailable GPU runner blocks a release |
| `continue-on-error on a gate job is caught` | `[gate-job-has-no-continue-on-error]` -- turns a gate into a suggestion, at job or step level, on the named gate jobs AND on every derived publishing job |
| `a gate job that is gone is reported as gone` | `[gate-job-is-defined]` -- a new id, split out because a missing gate job used to be reported under `[gate-job-has-no-continue-on-error]`, which is not what happened: the job is absent, and it has no `continue-on-error` precisely because it has nothing. That message sends a maintainer looking for a flag that is not there |
| `an if: on the Tier B acceptance STEP is caught` | **M9**, uncaught before: `[gate-job-work-step-is-unconditional]`. `if: github.event_name == 'schedule'` on the STEP (not the job): the job runs, the step that looks at a frame is skipped, the job is `success`, and the image publishes with no picture ever taken |
| `if: false on verify-tag-shape's only step is caught` | **M54**, uncaught before: same id. The shape check never runs, the job succeeds, and a malformed tag reaches the Release |
| `deleting the Tier B acceptance step is caught` | The other half of that property: a gate job with no work left in it is a gate in name only. A `--print-<something>` query does not keep the count non-zero |
| `making a report-only job a dependency is caught` | `[no-job-needs-a-report-only-job]` -- `release-blocked-report` uses `always()` and exists only to ADD a failure; a job that waits on it inherits that `always()` (`nightly-tier-b-report` went with the nightly schedule, #106) |
| `a nightly schedule coming back is caught` | `[no-schedule-or-trigger-path-filter]` -- 每晚跑的檢查沒有發揮作用：Tier B 從 2026-09-06 起每晚都紅，兩個多月沒有人處理（#104、#106） |
| `a trigger-level path filter is caught` | 同一個 id：觸發層的 `paths` / `paths-ignore` 會讓整個 workflow 被略過，PR 上的狀態永遠停在 pending；兩種鍵、兩個事件都驗 |
| `Tier B running on pull_request is caught` | `[tier-b-not-on-pull-request]` -- Tier B 接真的 Isaac Sim，屬於 org 第 4 層系統整合測試，PR 上不跑（.github#55 / #56）；merge queue 已經擋住 main，PR 上那一次只是重複佔用 GPU（#142） |
| `Tier B on pull_request with the event test reversed is caught` | 同一個 id：運算元前後對調、不帶其他條件的單純事件判斷也是同一件事 |
| `Tier B on pull_request nested inside a grouped alternative is caught` | 同一個 id：包在括號群組裡的 `\|\|` 也是讓 PR 跑 Tier B 的選項，不能因為不在最外層就看不見 |
| `a workflow without the merge_group trigger is caught` | `[merge-queue-trigger]` -- 沒有 `merge_group:` 觸發時，queue 等不到 `gate`，排進佇列的 PR 會卡到逾時（#109） |
| `Tier B not running in the merge queue is caught` | `[tier-b-runs-in-merge-queue]` -- `gate` 把被跳過的 Tier B 算成通過，Tier B 在佇列裡不跑時畫面壞掉的變更也會被合進 main（#109） |
| `the merge_group event test with its operands reversed is accepted` | 運算元前後對調的事件判斷是同一件事 |
| `a test that excludes pull_request is accepted` | 排除 pull_request 的判斷（`!=`，兩種運算元順序）不是讓 PR 跑的選項，不能被當成違規（和上面的失敗案例成對） |
| `always() in place of publish-image's !cancelled() is caught` | **M16**, uncaught before: `[publish-image-status-function-is-narrow]`. Property 4 checked `call-release` only. `always()` also runs the job in a CANCELLED run, and a cancelled Tier B (evicted from the GPU concurrency group as a pending member) is a documented case here. The id was `[publish-image-carries-no-always]` until M5 below: naming the property after one literal is what let a second literal through |
| `a decoy job named after the gate does not satisfy a needs` | **M33**, uncaught before: `[call-release-needs-tier-b]` + `[no-job-needs-a-status-gated-job]`. An `always()`-gated `tier-b-visual-e2e-summary` satisfied a SUBSTRING search of `needs:`, so a Release was cut for a commit whose Tier B failed. `needs:` is now a list matched by membership, and nothing may need a job whose own condition carries a status function |
| `a quoted needs list is read as the same list` | Reading `needs:` as a list is only an improvement if it still reads the other valid spellings of the same list: `["a", "b"]` is `[a, b]`, and a membership test that keeps the quotes reports a correct workflow as missing its gate |
| `a needs naming a job that does not exist is caught` | `[needs-name-a-job-that-exists]` -- GitHub refuses such a workflow, and the checker would otherwise read the dangling name's absent `if:` as "no status function" |
| `a NEW publishing job with no picture gate is caught` | **M2**, uncaught before: `[publishing-job-is-behind-the-picture-gate]`. A `publish-image-hotfix:` job that logs in to GHCR and pushes, `needs: [call-docker-build]` only, was invisible to a name list. The publishing set is now derived from the file |
| `a workflow whose jobs publish nothing is an error, not a pass` | `[publishing-jobs-are-identifiable]` -- a gate that can no longer find the thing it gates is reporting on nothing |
| `deleting the report-only jobs is caught` | **M50**, uncaught before: `[report-only-jobs-still-exist]`. Nothing depends on them by design, so deleting both broke no other check and silently restored the silence they were added to end |
| `a report-only job that can no longer observe the gate is caught` | Same id: narrowing `!= 'success'` to one result is the same loss as deleting the job |
| `moving the picture gate off the GPU runner is caught` | **M52**, uncaught before: `[tier-b-runs-on-the-gpu-runner]`. No hosted runner has NVENC, so `runs-on: ubuntu-latest` does not slow the gate down, it removes it |
| `removing the tag push trigger is caught` | `[workflow-triggers-on-tag-push]` -- a tag that does not start the workflow never reaches the gate |
| `tag globs that match no real version are caught` | **M20**, uncaught before: `[tag-globs-match-a-real-version]`. Presence was all that was checked, so `- 'never-matches-anything'` passed while `v1.2.3` started no workflow at all -- fails safe AND silently. Real tags are now tried against the patterns, translated from GitHub's filter syntax to an ERE |
| `tag globs that stop matching pre-release tags are caught` | Same id, `v1.2.3-rc1`: the incident behind this rule was an rc, so a glob set that quietly stops matching pre-releases is the same hole |
| `tier-b losing its bare tag-push alternative is caught` | `[tier-b-reachable-on-every-tag-push]` -- the gate must run for every tag push, not some |
| `tier-b's tag alternative becoming a top-level AND is caught` | Same id, subtler mutation: the alternative is still there but ANDed, so the condition is false for an ordinary tag push. A substring grep passes this; splitting the expression at parenthesis depth 0 does not |
| `github.ref_type == 'tag' is accepted as the tag-ref test` | **M22**, a FALSE POSITIVE before: rejected as a violation even though `verify-tag-shape` ten lines away in the same file guards its own step with exactly that spelling. Tag-ref tests are matched against a set of spellings, and the error message names the set |
| `a ${{ }}-wrapped tier-b condition with the tag test last passes` | **M6**, a FALSE POSITIVE before: the wrapper is Actions notation and order does not change a disjunction, but the trailing ` }}` was glued onto whichever term came last, so only that term became unrecognisable |
| `a ${{ }}-wrapped tier-b condition missing the tag test is caught` | The pair for the case above: the acceptance must not have become a blanket pass |
| `giving verify-tag-shape a job-level if is caught` | `[verify-tag-shape-has-no-job-level-if]` -- the gate needs it, and a SKIPPED need skips its dependent, so it carries no job-level `if:` by design (the tag check is guarded per-step) |
| `the Tier B work step neutered by a trailing comment is caught` | **C3**, uncaught in round 5: `[gate-job-work-step-is-unconditional]`. The gate's work step runs `true` and the helper it should run survives in a TRAILING COMMENT, which was all the "is there still work here" check read. The job ran, did nothing, reported success, and the image published with no picture taken |
| `the GPU pin defeated by a trailing comment is caught` | **C4**: `[tier-b-runs-on-the-gpu-runner]`, defeated the same way -- `runs-on: ubuntu-latest  # was [self-hosted, gpu]`. Both words the check looked for are still on the line, in the comment |
| `a report-only job neutered by a trailing comment is caught` | **C5**: `[report-only-jobs-still-exist]`. Both report conditions become `&& false` with the `!= 'success'` the shape check wanted surviving in the comment, so a blocked release goes back to a grey job on a green-looking run |
| `a commented steps: hiding an if: on the push step is caught` | **T1**: `[publishing-step-is-unconditional]`, a new id. `steps:` with a trailing comment is not `steps:` to a line regex, so nothing below it was parsed and every step-level `if:` in `publish-image` became invisible -- here on the step that actually pushes. The job reports success having published nothing, and a tag cuts a Release with no image behind it |
| `a job header with a trailing comment is still a job` | **J1**: `[publishing-job-is-behind-the-picture-gate]`. A job header with a trailing comment is not a job header to a line regex, so the job was invisible to the job list, never derived as publishing and never required to carry the gate, while its body was silently attributed to the job above it |
| `a double-quoted "if": on the Tier B work step is caught` | **U1**: `[gate-job-work-step-is-unconditional]`. `"if":` is one of four valid YAML spellings of the key and a regex anchored on `if:` sees one. The Tier B acceptance step is disabled outright: the job runs, the step that looks at a frame does not, the job reports success and the image publishes |
| `a single-quoted 'if': on the Tier B work step is caught` | **U2**: same id, the single-quoted `'if':` spelling |
| `a spaced 'if :' on the Tier B work step is caught` | **D1**: same id, the spaced `if :` spelling |
| `a double-quoted "if": hiding a status function on call-release is caught` | **B1**: `[call-release-carries-no-status-function]`. The same spellings at JOB level, where the property is the ABSENCE of a status function -- one written under a key the checker could not see overrides GitHub's default skip propagation, and a skipped picture gate stops blocking the Release |
| `a single-quoted 'if': hiding a status function on call-release is caught` | **B2**: same id, the single-quoted spelling at job level |
| `a spaced 'if :' hiding a status function on call-release is caught` | **E1**: same id, the spaced spelling at job level |
| `a double-quoted "if": on verify-tag-shape is caught` | **E2**: `[verify-tag-shape-has-no-job-level-if]`. The same evasion where ANY job-level `if:` is forbidden: this job is a need of the picture gate, and a skipped need skips its dependent, so it must always run |
| `a spaced 'if :' on verify-tag-shape is caught` | **E3**: same id, the spaced spelling |
| `a '(' inside a string hiding a top-level \|\| is caught` | **G1**: `[publish-image-gate-is-not-optional]`. The round-5 tokeniser counted every `(` in the text, quoted strings included, so an unbalanced `(` inside a string literal pinned depth above zero, the `\|\|` appended after it was invisible, and the whole gate chain became one alternative of a disjunction |
| `a ')' inside a string hiding a top-level \|\| is caught` | **F1**: same id, from the opposite side -- a `)` inside a string drives depth BELOW zero for the same effect |
| `a parenthesis inside a string literal is not a bypass by itself` | The acceptance half, so the fix is a string-literal-aware tokeniser and not a ban on parentheses in strings: a condition that legitimately mentions one still passes |
| `an unbalanced condition is refused rather than mis-split` | `[condition-is-a-well-formed-expression]` -- a new id. A condition whose parentheses do not balance outside its strings cannot be split into terms at all; guessing at one and reporting the invariant as held is the failure mode, refusing is not |
| `a publishing command folded across lines is still publishing` | **F2**: `[publishing-job-is-behind-the-picture-gate]`. A publishing command split across a folded scalar never appears contiguously in the raw text, so a substring search over the job body could not find it and the job was never derived as publishing. The parser folds the scalar before anything looks at it |
| `permissions: write-all is a publishing job` | **N4**: same id. The publishing set was called DERIVED but was a search for nine literal strings, and `permissions: write-all` is one token that grants every scope there is |
| `a workflow-level permissions grant reaches every job` | **N5**: same id. A workflow-level `permissions:` block is the grant every job WITHOUT its own block runs with, so reading only job-level blocks made a workflow that handed write to everything look read-only |
| `docker buildx build --push is publishing` | **H1**: same id. `docker buildx build --push` names neither `docker push` nor `push: true`, the two docker spellings on the list |
| `push: with an expression value is publishing` | **H2**: same id. A `push:` whose value is an expression could be true on any run; the list held the literal `push: true` |
| `a build that explicitly does not push is not a publishing job` | The acceptance half of that widening: `push: false` is a build that does not push, and reporting it as a publishing job would teach a maintainer that the derivation is noise |
| `!failure() in place of publish-image's !cancelled() is caught` | **M5**: `[publish-image-status-function-is-narrow]`. `!failure()` is true in a cancelled run, exactly like `always()`, and round 5 tested for the literal `always(` -- so the same escape walked through under another name. That is why the id names the PROPERTY the condition must have rather than one banned literal |
| `cancelled() == false is accepted as the narrow status test` | The acceptance half: another spelling of the SAME narrow test must not be reported as a violation, or the property becomes a ban on one literal all over again |
| `continue-on-error: false is not a violation` | **I1**, a legal edit round 5 reported as a violation: `continue-on-error: false` is the DEFAULT written out loud, and the check was a substring search for the word |
| `a trailing comment after needs: is not four missing jobs` | **I2**, legal edit: a trailing comment after a `needs:` list was split on whitespace along with the list, and the words in it were reported as jobs that do not exist -- "#", "the", "picture", "gate" |
| `the quoted 'on': trigger key is read` | **P3**, legal edit: `'on':` is the YAML-1.1-safe spelling of the trigger key -- YAML 1.1 resolves a bare `on` to the boolean true, which is why the quoted form exists -- and reading only the bare spelling reported a workflow with no triggers at all |
| `equivalent expressions without optional whitespace pass` | **P4**, legal edit: expressions were compared as strings against literal spellings, so the optional whitespace was load-bearing. `result=='success'` and `startsWith(github.ref,'refs/tags/')` are the expressions the workflow already contains, written without spaces GitHub does not require |
| `whitespace insensitivity does not accept a different expression` | `[publish-image-requires-tier-b-success]` -- the pairing that stops P4's whitespace-insensitivity widening into "any expression containing the right words": the same spelling with the operand changed is still caught |
| `ALWAYS() on call-release is a status function like any other` | `[call-release-carries-no-status-function]` + `[gate-job-runs-its-driver-verbatim]`. GitHub expression function names are case-INSENSITIVE and the match was not, so `if: ALWAYS() && startsWith(...)` was invisible to the property whose whole job is to keep a status function off `call-release` -- and that ABSENCE is what keeps GitHub's default skip propagation, which is what makes an unavailable GPU runner block the release. Paired with a work step suffixed `\|\| true`, it is the entire invariant |
| `Always() in mixed case is a status function like any other` | Same id, the mixed-case spelling: the fix is a case-insensitive match, not a second literal |
| `ALWAYS() in place of publish-image's !cancelled() is caught` | `[publish-image-status-function-is-narrow]` -- the same root cause pointed at the job where the property is "the only status function here is the narrow `!cancelled()`" |
| `STARTSWITH in capitals is still the tag-ref test` | The acceptance half, and the reason case-sensitivity was worth fixing rather than working around: it failed OPEN for the spelling an attacker wants and CLOSED for one a maintainer might write. `STARTSWITH(GitHub.ref, ...)` is the tag-ref test the workflow already has |
| `!CANCELLED() in capitals is still the narrow status test` | Same acceptance, on the narrow status test |
| `the Tier B driver suffixed with || true is caught` | `[gate-job-runs-its-driver-verbatim]` -- a new id. The old property COUNTED steps naming something under `script/ci/`, so the driver with `\|\| true` after it still counted. The gate ran, swallowed its own failure, reported success, and the image published with no picture taken |
| `the Tier B driver reduced to --help is caught` | Same id: `--help` exits 0 at once, and the count could not tell it from the job's work |
| `the Tier B driver reduced to --version is caught` | Same id, the `--version` spelling |
| `the Tier B driver wrapped in set +e and exit 0 is caught` | Same id: `set +e; ...; exit 0` keeps the driver on the line and throws its result away |
| `the Tier B work step pointed at a different helper is caught` | Same id: the count could not tell `tier_b_visual_e2e.sh` from `derive_image_tag.sh`, so pointing the picture gate's work step at the tag deriver satisfied it exactly |
| `an echo decoy plus the real work behind env indirection is caught` | Same id: an UNCONDITIONAL `echo` naming `script/ci/` keeps the old count satisfied while `run: $CMD`, with the command in `env:`, sits behind an `if:` that is never true |
| `an echo decoy plus a guarded third-party action is caught` | Same id, with the real work as a third-party action |
| `an echo decoy plus a guarded inline run is caught` | Same id, with the real work as a plain inline `run:` |
| `the tag deriver suffixed with || true is caught` | Same id on the OTHER driver job: `verify-tag-shape` runs the deriver before anything irreversible, and `\|\| true` there lets a tag the deriver cannot publish reach the GPU gate and the Release |
| `an if: on the driver's --print- query is caught` | Same id. A `--print-<x>` query is the one other spelling the job may contain -- this repo pulls the producer image the driver names -- and it must be unconditional too, because a skipped query fails the step that consumes it |
| `extra whitespace inside the driver invocation still passes` | The acceptance half, so "exact" does not mean "byte-identical": whitespace inside the command is not meaning, an ARGUMENT is. Adding one is a violation whose message says to record the new spelling in `GATE_WORK_DRIVERS` |
| `a # inside a shell string does not hide the docker push after it` | `[publishing-job-is-behind-the-picture-gate]`. Shell-comment stripping ends a line at a whitespace-preceded `#`, which is right for recognising gate WORK and exactly wrong for deriving PUBLISHING -- losing the signal means the job is never required to stand behind the gate at all. Publishing is now derived from the RAW `run:` body |
| `a # inside a shell string does not hide the gh release after it` | Same id, with `gh release create` as the swallowed command |
| `docker image push is publishing` | Same id: `docker image push` is the subcommand spelling the table did not hold |
| `buildah push is publishing` | Same id |
| `podman push is publishing` | Same id |
| `a REST write to the releases API is publishing` | Same id: `gh api -X POST /repos/<r>/releases` cuts a Release with no `gh release` on the line at all |
| `a push split by a shell line continuation is still publishing` | Same id, and the one that defeated EVERY row at once rather than one of them: each pattern matches within a single line, so a trailing `\` hid all of them. Continuations are joined before matching |
| `a push written as an env value is still publishing` | Same id: `step_text()` read `run` and `uses` only, so a command written as an `env:` value and reached with `eval "$CMD"` was invisible. `env:` values are searched for publishing signals -- deliberately, and only for publishing |
| `a push written as a job-level env value is still publishing` | Same id, with the command in the JOB's `env:` rather than the step's -- reported as the job's, because a command written twenty lines above the steps would otherwise send a maintainer to the wrong step |
| `a GET against the releases API is not publishing` | The acceptance half, and the one that matters most here: this repo's own `publish-image` READS `/repos/<r>/releases/tags/v<version>` from behind an `if:`, to refuse a publish with no Release behind it. Deriving that GET as the publishing act would report the guard itself as a violation, so the REST pattern is scoped to an explicit write method |
| `a negative tag glob that excludes every rc is caught` | `[tag-globs-match-a-real-version]` -- `glob_to_regex()` had no `!` case, so a NEGATIVE pattern compiled to a literal one and matched nothing. Appending `- '!v[0-9]+.[0-9]+.[0-9]+-*'` silently excluded every release candidate while the property whose own comment reads PRESENCE IS NOT REACHABILITY passed. The incident behind this whole file was an rc |
| `a negation that excludes no real version still passes` | The acceptance half, so honouring `!` does not become "any `!` is a violation" |
| `a paths filter on the tag trigger is refused` | `[tag-trigger-has-no-path-filter]` -- a new id. Whether GitHub applies a `paths:` filter to a TAG push is not settled from the workflow text, and under the reading that matters an unmatchable filter silences every tag push while the tag patterns still look right. Refused rather than guessed |
| `a runner group that still declares the labels passes` | `{group: gpu-hosts, labels: [self-hosted, gpu]}` is documented GitHub syntax and `as_list()` on a mapping yielded `str(dict)`, so it was reported as a gate that had left the GPU -- a false positive that would fire the day the org moves the GPU host into a runner group |
| `a matrix whose every runner is the GPU runner passes` | Same false positive for `runs-on: ${{ matrix.runner }}`, now resolved against the job's own `strategy.matrix` |
| `a runner group with no labels is not proof of a GPU runner` | `[tier-b-runs-on-the-gpu-runner]` -- the failing half. Which machines are in a group is a repo SETTING, which the checker cannot read, so a group with no labels comes back as unresolved rather than as a silent pass |
| `a matrix with one hosted runner is caught` | Same id: EVERY value the matrix could take must satisfy the requirement, or the gate runs off the GPU for half its variants |
| `a runs-on expression from outside this file is caught` | Same id: an expression whose value is decided by an input or a caller is not determined here, and is reported rather than guessed |
| `/workflows/ holds exactly the workflows the checker was run against` | Limitation 1, made LOUD. The checker reads ONE file and nothing enumerated `.github/workflows/`, so a SECOND workflow with `on: push: tags: ['v*']` and a `docker push` published with no gate while every check here stayed green. The stage now `COPY`s the DIRECTORY and this case asserts its contents. It does not make the checker read a second file -- it makes adding one a decision in a red test instead of a silence |
| `shell: cat {0} on the Tier B work step is caught` | `[gate-driver-runs-unmodified]` -- GitHub's documented custom-shell form is `command [...options] {0}`, so the pinned driver is PRINTED and never runs while the step and the job report success. The pin compared a STRING; four sibling keys decide what that string does |
| `shell: bash -n {0} on the Tier B work step is caught` | Same id: syntax-check only, and it reads as a lint tweak in review |
| `working-directory: on the Tier B work step is caught` | Same id: the verbatim string resolved against another tree -- a fixture holding a stub of the same path |
| `env: on the Tier B work step is caught` | Same id: the driver reads `TIER_B_PRODUCER_IMAGE` / `TIER_B_VIEWER_IMAGE` / `TIER_B_BOOT_TIMEOUT` from its environment, so the "picture" becomes one of whatever image the editor chose, with the pinned line intact |
| `a job-level env: on the picture gate is caught` | Same id, one level up, where no step-level rule can see it |
| `a workflow-level env: reaching the picture gate is caught` | Same id, two levels up, where it reaches every job in the file including this one |
| `a job-level defaults.run.shell on the picture gate is caught` | Same id. THE PINNED LINE IS UNTOUCHED: the diff shows only a `defaults:` block |
| `a workflow-level defaults.run.shell is caught` | Same id, and it is one block at the top of the file |
| `a workflow-level defaults.run.working-directory is caught` | Same id: the driver resolved from another tree, again with no edit to the step |
| `a --print- decoy carrying a --help invocation is caught` | `[gate-job-runs-its-driver-verbatim]` -- clause (c) was `"--print-" in run`, a SUBSTRING test, so any unconditional step containing that literal anywhere got a free pass to invoke the driver in any spelling. Now every occurrence of the script in the step must itself be a `--print-<x>` query |
| `a second genuine --print- query on the driver still passes` | The acceptance pair for it: what makes the case above a violation is the `--help` invocation, not the presence of a second step |
| `env: on a non-driver step of the gate job still passes` | Acceptance pair for the `env:` refusal: a step that does not invoke the driver is a different process and cannot change what the driver does |
| `defaults.run.shell on a job with no pinned driver still passes` | Acceptance pair for the `defaults:` refusal, which is scoped to the two `GATE_WORK_DRIVERS` jobs and to the workflow level that reaches them -- not to the file |
| `runner labels in mixed case are the same runner` | GitHub matches runner labels case-insensitively and this file did not, while matching expressions case-insensitively -- the exact inconsistency the expression change argued against one round earlier. It failed CLOSED, so noise rather than a hole; noise is still how a check gets switched off |
| `a mixed-case label set that has lost the GPU is still caught` | `[tier-b-runs-on-the-gpu-runner]` -- the failing half, so case-insensitivity did not become "any label set will do" |
| `regctl image copy is publishing` | `[publishing-job-is-behind-the-picture-gate]` -- `PUBLISH_RUN_RE` carried a row that matched NOTHING REAL: `regctl (push\|copy)`, and regctl has neither subcommand. A row that looks like coverage and provides none is worse than an admitted gap, because the name in the table is what stops anyone checking |
| `regctl artifact put is publishing` | Same id, the other real spelling |
| `regctl registry login is publishing` | Same id: a registry login in a job that publishes nothing is not a normal pattern -- the same reasoning that puts `docker/login-action` in `PUBLISH_USES`. Added with the row it tests, because a row nothing exercises is the failure the two cases above correct |
| `regctl image digest is not publishing` | Acceptance pair: a registry READ is not a publish, so the corrected rows did not widen into `regctl <anything>` |
| `the checker never exits without saying why` | The awk implementation this replaced could die with status 141 and NO OUTPUT AT ALL -- a SIGPIPE between two of its own helpers, deterministic on the J1 input above. A checker that says nothing and exits non-zero teaches a maintainer to re-run it until it is quiet, which is a gate with a retry button. Every exit says something, and only 0, 1 and 2 are defined |

| `gates: tier-b publishes its attestation as a job output` | Removing the Tier B `attestation` job output triggers `[picture-leaves-evidence]` with exit 1 |
| `gates: tier-b attestation removal keeps outputs siblings parseable` | A sibling after `attestation` survives the mutation, and the checker reports the missing attestation with exit 1 |
| `gates: tier-b attestation removal edits only the attestation line` | With a sibling before `attestation` or siblings on both sides, only the attestation line is removed. In the shipped workflow, the Tier B `outputs:` header is also removed and the `changes` job retains its outputs |
| `a publisher making the evidence gate one arm of an OR is caught` | `[picture-leaves-evidence]` -- the evidence conjunct was compared by SUBSTRING while the tier-b conjunct beside it was compared structurally, and `has_top_level_or` sees a `||` only at depth 0. One pair of parentheses made the picture evidence one ALTERNATIVE, and `publish-image` carries `!cancelled()`, so a failed evidence gate does not skip it. Executed against the shipped workflow before this case existed: `holds the release invariant`, exit 0 |
| `a publisher requiring the evidence gate only on tags is caught` | Same id, the same shape one level in: a parenthesised alternative that MENTIONS the job without requiring it |
| `an undeclared job on the self-hosted runner is caught in any case` | `[gate-job-runs-only-declared-steps]` -- the check iterated `runs_on_variants()`, which returns a `(variants, problem)` TUPLE, and matched `self-hosted` case-SENSITIVELY in a file whose own `canon_key()` argues that GitHub matches labels case-insensitively. `[Self-Hosted, GPU]` reached the shared runner undeclared |
| `an undeclared job on a mixed-case self-hosted scalar is caught` | Same id, the scalar `runs-on` shape |
| `an undeclared job on an undeterminable runner is caught` | Same id, and the DECISION the tuple bug was making by accident: a runner group names machines listed in a repo setting this file cannot read, so it is refused rather than waved through. The old code refused it only because the remedy text happened to contain the words `self-hosted` |
| `an undeclared job that calls a reusable workflow is accepted` | Acceptance pair for the rule above: a job with a job-level `uses:` declares no `runs-on` at all, and both `call-docker-build` and `call-release` are that shape -- without this exemption the shipped workflow fails its own checker |
| `repointing a declared checkout at another ref is caught` | `[gate-job-runs-only-declared-steps]` -- `with:` was invisible to `step_signature`, so the pinned action stayed byte-identical while what it did changed: `ref:` on the gate job's own checkout replaces the tree the driver is read from. Header item 3(a) named this bypass and said the evidence chain covered it; it does not, because the swapped tree's driver can print a well-shaped attestation and `require_attestation.sh` only checks the shape. The global `^        with:$` match set currently yields a violation only for Tier B's `actions/upload-artifact` step; the checkouts themselves are covered by the owv#192 runtime-boot case and the owv#218 tier-b-visual-e2e case. |
| `adding a with: input to a declared checkout is caught (owv#192)` | Same id. owv#156 removed the submodule, so the declared checkouts carry no `with:`; adding one to a bare checkout is a change to what the step does (replaces the old `submodules: recursive` rewrite, whose premise is gone, owv#192). This case targets the runtime-boot checkout and asserts that the violation names `gate job 'runtime-boot'`. |
| `adding a with: input to the tier-b-visual-e2e checkout is caught (owv#218)` | `[gate-job-runs-only-declared-steps]` -- injecting `with.ref` into the bare checkout of the self-hosted tier-b-visual-e2e job reports `gate job 'tier-b-visual-e2e'` |
| `the shipped workflow sets no submodules input (owv#192)` | No `submodules:` setting remains in `main.yaml`, and the checker still accepts the workflow |
| `dropping runtime-boot from publish-image's needs is caught` | `[publish-image-needs-runtime-boot]` -- 沒有照部署方式啟動過的 runtime image 不能推上 GHCR（#136） |
| `dropping publish-image's runtime-boot success requirement is caught` | `[publish-image-requires-runtime-boot-success]` -- publish-image 的 `!cancelled()` 讓被跳過的 runtime-boot 不再擋住它，只剩這一條 |
| `the runtime-boot success requirement demoted to an alternative is caught` | 同一個 id：要求還在、但變成 `\|\|` 的一個選項 |
| `the runtime-boot success requirement with its operands reversed is accepted` | 運算元前後對調是同一個判斷 |
| `dropping runtime-boot from call-release's needs is caught` | `[call-release-needs-runtime-boot]` -- 沒有照部署方式啟動過的版本不能切 Release |
| `dropping runtime-boot from gate's needs is caught` | `[gate-needs-runtime-boot]` -- gate 不 needs 它，PR 與 merge queue 上它失敗也不會紅 |
| `runtime-boot no longer running when the build does is caught` | `[runtime-boot-runs-when-the-build-does]` -- gate 把被跳過算成通過，條件改窄時 PR 上就再也不跑 |
| `runtime-boot's condition written another way is accepted` | 運算元對調、包在 `${{ }}` 裡的同一個範圍判斷 |
| `a status function on runtime-boot is caught` | `[no-job-needs-a-status-gated-job]` -- 發版端等一個帶 `always()` 的 job，等於繞過預設的 skip 傳遞 |
| `continue-on-error on runtime-boot is caught` | `[gate-job-has-no-continue-on-error]` -- runtime-boot 列在 `GATE_JOBS` |
| `runtime-boot's driver suffixed with \|\| true is caught` | `[gate-job-runs-its-driver-verbatim]` -- 工作釘在 `GATE_WORK_DRIVERS` |
| `an env: on runtime-boot's driver step is caught` | `[gate-driver-runs-unmodified]` -- 例如把等待時間設成 0 |
| `an undeclared step in runtime-boot is caught` | `[gate-job-runs-only-declared-steps]` -- 在 driver 之前多一步就能改掉 driver |
| `gates: tier-b-visual-e2e runs-on declares a vram-gb-N label covering the measured 1593 MiB peak` | owv#174 -- 用 YAML parser 載入 workflow，`jobs.tier-b-visual-e2e.runs-on` 必須恰有一個 `vram-gb-N`，N 屬於 {1,2,4,8,16,32}，且 N*1024 MiB 不小於實測峰值 1593 MiB（run 46357920047，字面值，不從 workflow 算）。拿掉 label、`vram-gb-1`、`vram-gb-all`、`vram-gb-3` 都會失敗 |
| `gates: tier-b VRAM check rejects a string runs-on with a readable message` | owv#182 -- 把 `runs-on` 改成單一字串 `ubuntu-latest` 的 workflow 變體，VRAM 檢查必須失敗，訊息要明說 `runs-on is a string`，且不得出現 Python Traceback |
| `gates: tier-b VRAM check rejects an expression runs-on with a readable message` | owv#182 -- 把 `runs-on` 改成 expression `${{ matrix.runner }}` 的 workflow 變體（先斷言變體真的含該字串，確認 mutation 不是 no-op），VRAM 檢查必須失敗，訊息要明說 `expression` 與 `cannot resolve`，且不得出現 Python Traceback |
| `gates: tier-b VRAM check accepts a mapping runs-on whose labels carry vram-gb-2` | owv#182 -- 把 `runs-on` 改成 mapping（`labels: [self-hosted, gpu, vram-gb-2]`）的 workflow 變體（先斷言變體真的含該行），VRAM 檢查必須通過；不得把 mapping 的 key（`labels`）當成 label 而誤判失敗 |
| `gates: tier-b VRAM check rejects a group-only mapping runs-on with a readable message` | owv#182 -- 把 `runs-on` 改成只有 `group:`、沒有 `labels:` 的 mapping 變體（先斷言變體真的含該行），VRAM 檢查必須失敗，訊息要明說 `mapping` 與缺 `labels`，且不得出現 Python Traceback |
| `gates: tier-b VRAM check rejects a null runs-on with a readable message` | owv#182 -- 把 `runs-on` 留空（YAML null）的 workflow 變體（先斷言變體真的含該行），VRAM 檢查必須失敗，訊息要點名 `NoneType`，且不得出現 `for l in None` 的 Python Traceback；非 sequence / string / mapping 的型別一律走具名訊息 |
| `gates: tier-b VRAM check rejects a list runs-on with a non-string item` | owv#235 -- `runs-on: [self-hosted, 123, vram-gb-2]`（先以 `grep -c` 斷言變體真的含該行），清單元素不是字串時 VRAM 檢查必須失敗，訊息要同時含 `is int` 與 `expected a literal string label`（只比 `int` 太鬆，`point` 也會過），且不得出現 Traceback；元素不再被 `str()` 吞掉而誤判通過 |
| `gates: tier-b VRAM check rejects a list runs-on with an expression item` | owv#235 -- `runs-on: [self-hosted, "${{matrix.x}}"]`（無內側空白寫法；先以 `grep -c` 斷言變體真的含該行），清單元素是 expression 時 VRAM 檢查必須失敗，訊息要明說 `expression` 與 `cannot resolve`，且不得出現 Traceback；不能只因湊不出 vram-gb-N 而報 `got []` |
| `gates: tier-b VRAM check rejects a mapping runs-on whose labels is an expression` | owv#235 -- `runs-on: {labels: "${{ matrix.labels }}"}`（先以 `grep -c` 斷言變體真的含該行），labels 解開後仍是 expression 時 VRAM 檢查必須失敗，訊息要明說 `expression` 與 `cannot resolve`，且不得出現 Traceback |
| `gates: a label set that lost the GPU says at least self-hosted and gpu` | owv#232 -- 把 `runs-on` 改成 `[self-hosted, ubuntu-latest]`（缺 gpu）的變體，Tier B runs-on 檢查必須失敗，訊息要說「至少含 self-hosted 與 gpu」（`at least self-hosted and gpu`），且不得再寫成恰好 `must run on [self-hosted, gpu]`；實際判斷是超集合檢查（出貨的 `[self-hosted, gpu, vram-gb-2]` 會通過） |
| `gates: an unresolved runs-on says at least self-hosted and gpu` | owv#232 -- `runs-on` 是沒有 labels 的 runner group（`{group: gpu-hosts}`）而無法解析時，另一條違規訊息也要說「至少含 self-hosted 與 gpu」（`at least self-hosted and gpu`），且不得再寫成恰好 `must run on [self-hosted, gpu]`；兩條路徑的訊息是分開的，必須各自斷言 |
| `gates: the module docstring says the runner labels are at least self-hosted and gpu` | owv#232 -- 以 `ast.get_docstring` 讀 checker 模組 docstring（不 import 執行、不 regex 掃原始碼），第 7 項要寫成「至少含 `self-hosted` 與 `gpu`」（`at least `self-hosted` and `gpu``），不再寫成恰好 `[self-hosted, gpu]` |
| `release tree workflow requires the job` | `main.yaml` 須有 hosted 的 `verify-release-tree` job，`check_release_gates.py` 對真的 workflow 通過，刪除該 job 的變體必須失敗並點名 `verify-release-tree`。 |
| `release tree workflow gates call-release` | `call-release` 的 `needs` 須含 `verify-release-tree`，移除該項的變體必須失敗並點名 `call-release` 與 `verify-release-tree`。 |
| `release tree workflow gates publish-image` | `publish-image` 的 `needs` 須含 `verify-release-tree`，移除該項的變體必須失敗並點名 `publish-image` 與 `verify-release-tree`。 |
| `release tree workflow reaches gate` | `gate` 的 `needs` 須含 `verify-release-tree`，移除該項的變體必須失敗並點名 `gate` 與 `verify-release-tree`。 |
| `release tree workflow requires publish success` | `publish-image` 的 `if` 須有強制的頂層 `&&` 項 `needs.verify-release-tree.result == 'success'`，把它改成也接受 `skipped` 的變體必須失敗並點名 `verify-release-tree` 與 `publish-image`。 |
| `release tree workflow requires the tag guard on the checkout step` | `verify-release-tree` 的 `actions/checkout` 步驟須有 `if: ${{ github.ref_type == 'tag' }}`，移除此步驟條件的變體必須失敗並點名 `verify-release-tree` 與 `github.ref_type == 'tag'`。 |
| `release tree workflow requires the GH_TOKEN binding` | `verify-release-tree` 的 job 層級 `GH_TOKEN` 須綁定 `${{ secrets.GITHUB_TOKEN }}`，移除此綁定的變體必須失敗並點名 `verify-release-tree` 與 `GH_TOKEN`。 |
| `release tree workflow requires job-local read-only permissions` | `verify-release-tree` 的 job 層級 `permissions` 須剛好是 `contents: read` 與 `actions: read`，移除 `actions: read` 的變體必須失敗並點名 `verify-release-tree` 與 `permissions`。 |
| `release tree workflow requires the tag guard on the driver step` | `verify-release-tree` 執行 `script/ci/check_release_tree.sh` 的步驟須有 `if: ${{ github.ref_type == 'tag' }}`，移除此步驟條件的變體必須失敗並點名 `verify-release-tree` 與 `github.ref_type == 'tag'`。 |
| `release tree workflow rejects a job-level if` | 為 `verify-release-tree` 新增 job 層級的 tag 條件時，須以 `[verify-release-tree-has-no-job-level-if]` 拒絕。 |
| `release tree workflow requires its driver step` | 刪除 `verify-release-tree` 的 driver 步驟時，須以 `[gate-job-work-step-is-unconditional]` 拒絕。 |
| `release tree workflow rejects an unconditional decoy driver` | 保留原 driver 並新增無條件執行 driver 的 `--help` 步驟時，須以 `[gate-job-runs-its-driver-verbatim]` 拒絕。 |
| `release tree workflow rejects a non-tag if on the driver step` | 將 driver 步驟的條件改為檢查 ref 名稱是否為 `main` 時，須以 `[gate-job-work-step-is-unconditional]` 拒絕。 |
| `tier-b upload evidence contract: success also uploads the evidence dir, hidden files included` | owv#282 — 驗證成功、失敗與取消時都會上傳 `.tier-b-artifacts`，並以 `include-hidden-files: true` 包含隱藏目錄。也確認 Tier B spec 會儲存截圖與統計資料。 |
| `tier_b: no source text claims the evidence upload runs only on failure` | owv#282 — 不區分大小寫掃描 Tier B driver、Bats 測試與主 workflow，任一檔案宣稱證據只在失敗時上傳即判定失敗。 |
| `tier-b queue ref parsing: merge-queue refs yield the PR number, other refs yield none` | owv#282 — 驗證 `script/ci/tier_b_pr_evidence.py parse-ref` 能從 `gh-readonly-queue/main/pr-<N>-<sha>` 取得 PR 編號，接受有無 `refs/heads/` 前綴的 ref，遇到不符格式的 ref（main、pr-0、非十六進位 SHA、額外路徑、其他目標分支或空字串）時不輸出。 |
| `tier-b PR comment rendering: renders verdict, metrics and distinct artifact/run links; missing stats shown as unavailable` | owv#282 — 驗證繁體中文驗收結果、數值與兩個獨立連結，並確認缺漏或無效的統計資料及空白的產物網址會顯示為不可用。 |
| `tier-b PR evidence wiring: a hosted, non-gating reporter job posts the PR comment non-fatally` | owv#282 — 驗證由獨立的 hosted job 讀取 Tier B 結果與產物連結並發送 merge queue PR 留言，PR 寫入權限與 GPU job 隔離，且留言失敗不影響 gate。 |

`script/ci/check_release_gates.sh` and `script/ci/check_release_gates.py` are the checker, not counted specs.

## test/bats/smoke/devel-test/required_check_name.bats (24)

`script/ci/required_checks.json` 抄錄 main 的 merge queue ruleset 28318076 與 tag ruleset 22380777 的 required check。離線測試不查 GitHub 上生效的 ruleset，變更任一 ruleset 的 required check 時必須同步更新 JSON。Tag ruleset 保留 `call-docker-build / docker-build`，直接要求 reusable workflow 的 build check。若 tag 改用 `gate`，就會要求包含 GPU job 的總結檢查。內層的 `docker-build` 無法離線驗證。

| Test | Expected result | Rationale |
|------|-----------------|-----------|
| `shipped workflow pins the required check name` | Pass (0) | `# why:` The shipped workflow explicitly pins the required merge queue context (`gate`). |
| `gate without an explicit name fails` | Fail (1), `[explicit-name-missing]` | `# why:` The job key alone cannot pin the required check name. |
| `gate renamed to gate2 fails` | Fail (1), `[name-mismatch]` | `# why:` The diagnostic must identify the required name and the renamed check. |
| `gate key renamed to summary with quoted gate name passes` | Pass (0), reports `required check declarations hold` and `not verifiable offline` | `# why:` A quoted literal preserves the context through a job-key rename. |
| `gate key renamed to summary without a name fails` | Fail (1), `[missing-context]` | `# why:` Once the key changes, the implicit name no longer produces gate. |
| `gate with an expression name fails` | Fail (1), `[nonliteral-name]` | `# why:` Even an expression that evaluates to gate does not pin a literal name. |
| `gate with an integer name fails` | Fail (1), `[nonliteral-name]` | `# why:` YAML can parse a job name as an integer. |
| `second ordinary job named gate fails` | Fail (1), `[duplicate-context]` | `# why:` The required context must have a unique ordinary producer. |
| `reusable workflow caller named gate fails as sole producer` | Fail (1), `[missing-context]` | `# why:` A caller's display name cannot supply an ordinary job context. |
| `declaration requiring no-such-check fails` | Fail (1), `[missing-context]` | `# why:` The ordinary context comes from the declaration. |
| `renamed call-docker-build key fails` | Fail (1), `[missing-workflow-call]` | `# why:` The tag context includes the caller's job key. |
| `call-docker-build without uses fails` | Fail (1), `[missing-workflow-call]` | `# why:` The tag context requires a reusable workflow invocation at that key. |
| `missing declaration file is an input error` | Fail (2), `error: [Errno 2] No such file or directory: '<path>'` | `# why:` The checker needs the declaration to establish the required contexts. |
| `declaration containing invalid JSON is an input error` | Fail (2), `error: Expecting value: line 1 column 1` | `# why:` A JSON syntax error must produce a parser diagnostic. |
| `declaration with a non-object root is an input error` | Fail (2), `error: <path> must contain a nonempty required_checks list` | `# why:` The checker requires an object containing the checks list. |
| `declaration with an empty required_checks list is an input error` | Fail (2), `error: <path> must contain a nonempty required_checks list` | `# why:` An empty list would let the checker succeed without checking a context. |
| `declaration with a string integration_id is an input error` | Fail (2), `error: <path> has an invalid required_checks[0] record` | `# why:` Integration IDs must be JSON integers. |
| `declaration with an unknown kind is an input error` | Fail (2), `error: unknown required check kind 'unknown-kind'` | `# why:` The declaration must select an implemented kind of check. |
| `declaration with no reusable context separator is an input error` | Fail (2), `error: invalid reusable workflow context 'call-docker-build'` | `# why:` The reusable context must identify both the caller and the inner check. |
| `declaration with a blank reusable inner check is an input error` | Fail (2), `error: invalid reusable workflow context 'call-docker-build / '` | `# why:` A separator with a blank inner check is also malformed. |
| `workflow without a jobs mapping is an input error` | Fail (2), `error: <path> must contain a jobs mapping` | `# why:` A workflow without a jobs mapping cannot produce the declared checks. |
| `workflow with a scalar gate job is an input error` | Fail (2), `error: <path> has an invalid job entry for 'gate'` | `# why:` Job entries must be mappings before their fields can be checked. |
| `missing workflow file is an input error` | Fail (2), `check_release_gates: cannot read workflow <path> (No such file or directory)` | `# why:` An unreadable workflow should identify the input that could not be read. |
| `importing the checker does not run the CLI` | Pass (0), empty output | `# why:` Importing the checker must leave CLI argument parsing to the entry point. |

## test/bats/smoke/devel-test/serve_parentage.bats (2)

`script/ci/serve_parentage.sh`（#136）。init 是 bash 複本改名成 `tini`，透過映像的 ENTRYPOINT `/usr/local/lib/base/entrypoint.sh` 啟動 serve。基底啟動腳本會 source `/entrypoint.sh` 和輔助腳本。預期的父行程 PID 由核心（`ps -o ppid=`）獨立回報。在實際容器中，只有 `runtime-boot` 啟動的 Compose 部署會抓到 Dockerfile 的 CMD（`sh -c "exec serve ..."`）漏掉 `exec` 所造成的行程樹變化，Bats 對這條啟動鏈只檢查 Dockerfile 文字與基底 ENTRYPOINT 的 `exec`。

- 基底啟動腳本有 exec，serve 的父行程就是 init。
- 基底啟動腳本的複本只移除縮排兩格的 `exec "${@}"` 中的 `exec`，仍以傳入的參數呼叫 main 並載入原有腳本。探針會失敗並指出中間的 bash 父行程（PPid 與 parent comm）。

## test/bats/smoke/devel-test/runtime_boot_smoke.bats (34)

`script/ci/runtime_boot_smoke.sh` 的判斷（#136，ycpss91255-lab/.github#56 第 3 層「系統測試」，做法對齊 isaac#461）。腳本暫時覆寫出貨的 `setup.toml`，以專屬的 Compose project 與映像名稱照部署方式啟動 runtime 兩次。第一次保留 `MEDIA_PORT=`，執行 `setup.sh apply`、`build.sh -t runtime` 與 `run.sh -t runtime -d`。移除第一個容器後，將 `MEDIA_PORT` 設為 `47998`，重新套用設定並用同一映像啟動。兩次都要求容器在等待期間維持 `running` 且 `RestartCount == 0`、`SERVE_PORT` 回傳 `/app/stream-only/dist/index.html`、容器環境符合 `setup.toml`、`serve` 是 init 的直接子行程，且容器在收到 `SIGTERM` 後如期結束。bundle 的 media slot 須分別為裸 `null` 和數字 `47998`，且兩次都不得殘留 `__OWV_MEDIA_PORT__`。結束時清理容器並還原 `setup.toml` 與 `.env.generated`。CI 的 `runtime-boot` job 執行實際部署，Bats 使用假的 `docker`、`curl` 與 base wrapper。假的 docker 不讀 `setup.toml`，容器的值與 serve 的頁面由各個 case 另外指定，腳本要自己讀出預期值再比。在實際容器中，只有 `runtime-boot` 啟動的 Compose 部署會抓到 Dockerfile 的 CMD（`sh -c "exec serve ..."`）漏掉 `exec` 所造成的行程樹變化，Bats 對這條啟動鏈只檢查 Dockerfile 文字與基底 ENTRYPOINT 的 `exec`。

| Test | Description |
|------|-------------|
| `the shipped setup.toml booting as deployed passes` | 出貨的 `setup.toml`，全部條件成立；也確認 wrapper 以 `apply`、`-t runtime`、`-t runtime -d` 被呼叫，並且收掉 |
| `minified media slot ignores earlier matches in both boots` | 壓縮 bundle 的 `frameLoss=="number"` 與另一個作用域的 `s=5` 都出現在 media slot 之前。確認依 template 上下文找到真正的 `s=null` 與 `s=47998`，即使上下文含有 `$`、`.` 和被替換的 signaling port |
| `removes both busy-port containers before the second boot` | 假 Docker 在 `compose down` 後仍列出兩個連接埠占用測試容器，直到各自被 `docker rm` 移除。確認兩次啟動都通過，且第二次執行 `run.sh` 前的 `docker.argv` 已記錄兩筆移除指令 |
| `both boots keep the smoke project when setup queues a rename` | 假 `setup.sh` 第二次套用設定時寫入 `PROJECT_NAME_PENDING`。確認兩次啟動的 `run.sh` 都採用 smoke 指定的 Compose project |
| `a second boot pins MEDIA_PORT from setup.toml and the container and bundle follow` | 確認兩次啟動時的 `setup.toml` 分別寫入 `MEDIA_PORT=` 與 `MEDIA_PORT=47998`，容器環境與 bundle 隨之更新，套用設定兩次、建置一次，並完成清理 |
| `another way of writing the same [environment] passes` | 第二種人類寫法：literal 字串、等號兩側沒有空白、行尾註解、`env_` 以外的鍵被忽略（和 `setup.sh` 一樣） |
| `a tcp:// SERVE_PORT is probed on its own port` | 保留 `tcp://<host>:<port>` 的 host，改用 5199 探測 |
| `the stack runs under its own project and image name` | `run.sh` 讀到的是這次專屬的 `PROJECT_NAME` / `DOCKER_HUB_USER`，結束後還原 |
| `setup.toml is restored byte-for-byte on success and failure` | 用 `cmp` 確認成功與 `setup.sh` 失敗後都逐位元組還原出貨的 `setup.toml` |
| `a container that has restarted fails` | 重啟中的容器在兩次重啟之間也是 running，所以看 `RestartCount` |
| `a restart during the settle window fails` | 整段等待都要檢查 |
| `a container that is not running fails` | 狀態不是 `running` |
| `no container in the project fails` | `run.sh` 回 0 但找不到容器 |
| `run.sh failing fails and still tears down` | 失敗時一樣要收掉 |
| `serving the other app's page fails` | `SERVE_PORT` 回的是另一個 app 的 `index.html` |
| `nothing answering on SERVE_PORT fails` | `SERVE_PORT` 上沒有東西回應 |
| `a SERVE_PORT already in use is refused before starting` | runtime 用 host network，啟動前就有別的服務在回應時不啟動，否則量到的是別人 |
| `a container value differing from setup.toml fails` | 說出是哪個鍵、兩邊各是什麼值 |
| `a key missing from the container fails` | `setup.toml` 有、容器裡沒有 |
| `an empty MEDIA_PORT boot whose rendered bundle slot is not bare null fails` | 從含有 `__OWV_MEDIA_PORT__` 的 `.js.tmpl` 找到 media slot，`MEDIA_PORT` 為空時，渲染後的 bundle 裡該 slot 若不是裸 `null`（例如 `"null"`），就判定失敗並收掉 |
| `a container left on the image defaults fails against the non-default values` | 容器仍使用 image ENV 預設值時，比對會失敗並列出差異 |
| `an override equal to an image default is refused` | 覆寫值等於 built image 的 `Config.Env` 預設值時拒絕執行並指出鍵，否則比對分不出 `env_file` 有沒有生效 |
| `a failing serve_parentage probe fails the run and gets the repo script on stdin` | `docker exec -i ... bash -s` 的 stdin 要是 repo 的 `serve_parentage.sh`，探針非 0 就讓整次失敗並帶出它的輸出 |
| `a container that ignores SIGTERM fails` | 送 `docker kill --signal TERM` 後時限內沒結束 |
| `an [environment] value that is not a TOML string is refused` | 讀不懂就拒絕，不猜 |
| `a setup.toml with no env_N entries is refused` | 沒有東西可比，不能當成一致 |
| `an invalid project name is refused` | 不合法的 compose project 名稱不帶去 `down` |
| `runtime-boot: a runtime that exits 0 on an occupied SERVE_PORT fails the run (#318)` | 腳本先用占位容器占用 `SERVE_PORT`，再於同一個網路命名空間以預設 `CMD` 和 `--restart=no` 啟動 runtime image。如果結束碼為 0、日誌中沒有同時包含 `EADDRINUSE` 和連接埠的同一行，或 `RestartCount` 不為 0，測試就失敗 |
| `runtime-boot: a busy-port runtime that logs a startup message fails the run (#318)` | 模擬 runtime 因連接埠被占用而以非零狀態結束，日誌同時出現 `EADDRINUSE` 和 `Accepting connections`。確認 smoke 腳本指出成功啟動訊息、判定失敗並完成清理 |
| `runtime-boot: the script header carries no non-directive busy-port comment (#318)` | 用 `grep -F` 在 `script/ci/runtime_boot_smoke.sh` 搜尋 `驗證連接埠被占用時會失敗`；如果腳本還留著這行非指令註解，測試就失敗 |
| `--print-expected-env reads the shipped setup.toml` | 從出貨的 `setup.toml` 讀出四個鍵，包含空值 `MEDIA_PORT=` |
| `print-expected-env lists SIGNALING_PROTOCOL=ws for the shipped setup.toml` | 確認出貨設定列出 `SIGNALING_PROTOCOL=ws` |
| `a setup.toml without SIGNALING_PROTOCOL is rejected` | 移除出貨設定的 `env_5` 後，確認腳本失敗並指出缺少 `SIGNALING_PROTOCOL` |
| `the fixture holds exactly the stream-only and decoy app dirs (owv#188)` | 假容器的 `app/` 只有 `stream-only` 與 decoy `other-app` 兩個目錄，不留 owv#155 已移除的 usd-viewer stub |

<!-- generated: catalogue sections -->

The signaling protocol tests cover `forceWSS` for `ws` and `wss` on localhost, a DNS hostname, and an IPv4 literal, the default and invalid protocols, and both resolvers' target protocol selection, query override isolation, and fallback to `ws` for the unrendered sentinel.

## packages/stream-core/test/ (48, node --test)

The kernel's contract -- the ONLY package touching the NVIDIA streaming library (lazy import; tests run registry-free). The `test` script runs with `--experimental-test-coverage --test-coverage-lines=90` over `src/**` (#85), so a line-coverage drop below 90% fails the build stage that runs it.

- `buildStreamConfig.test.js` (20): valid server+port config shape (DIRECT essentials incl. `remote-video`/`remote-audio` ids), string-port coercion, hostname accept; rejects empty/whitespace/sentinel/metachar server, non-numeric / non-integer / out-of-range port; media-port arg -- omitted when unset/null, pinned when valid int, string coerced, non-integer / out-of-range throw (D1); and the reconnect budget pinned at 5, the library's own default (#101). It REPLACES #98's spec, which pinned 6 on the model "6 x ~2 s is ~12 s, inside the 15 s window": measured, each attempt costs ~10 s of an internal sign-in timeout no public config field reaches, so the budget is not computable from the config and nothing is sized against it any more -- the verdict waits for the library's own STOPPED instead.
- `manifest.test.js` (3): the library this package wraps, which nothing asserted before #98 -- `connectStream`'s `_lib` seam keeps the real library off the test path so the specs run registry-free, which is the right trade for testing behaviour and exactly why the DECLARATION needs its own check. Peer declared, pinned to a 6.x range, and the renamed 5.x package absent from every dependency field.
- `index.test.js` (2): the barrel the apps import as `stream-core` exports exactly `buildStreamConfig` / `buildStreamProps` / `connectStream` / `describeStreamError`, each the module implementation itself. Node counts only files a test loads, so without this the barrel sat outside the coverage denominator (#85).
- `sources.test.js` (1): imports every `.js` under `src/`, listed off the directory rather than written down. Node's coverage counts only files a test process loads and `--test-coverage-include` filters that set without adding to it, so a new src file that neither the barrel nor a test imports would otherwise be missing from the denominator instead of counting at 0% (#85).
- `connectStream.test.js` (12): `buildStreamProps` defaults all 5 lifecycle handlers to no-ops, preserves config fields, caller handler wins. Status translation (#101, 4): the library's `onStreamStatusChange` reaches the caller as `onGaveUp` for STOPPED and for nothing else -- so no status can claim the stream is live, which is the readout's job from rendered frames alone; the comparison is against the `StreamStatus` the loaded library exports (the fake uses non-real values, so a hardcoded `=== 4` fails); and without a `StreamStatus` the translator reports nothing. Instance API (#101, 5): through the `_lib` seam -- a stand-in for the library MODULE, replacing the old `_connect` function seam that skipped exactly the part that differs -- `connectStream` constructs an `AppStreamer` and connects through the INSTANCE, never the deprecated static (whose fake rejects, since the real one keeps working and would not fail loudly); connects with the caller handlers and the status translation in place; returns a handle whose `terminate()` passes `false` so the Kit app is never stopped, works before the lazily loaded library exists, and whose `connected` rejects with the library's own value unwrapped.
- `describeStreamError.test.js` (10): the renderer for a failed connect. The shapes are read out of the shipped bundle, not invented -- twenty-two `throw{action,status,info:"..."}` sites (re-counted against 6.8.2 under #98, up from 18 in 5.6.0; 6.x also throws real `Error`s in 10 places, which makes the `message` case a live path) where `info` holds the only actionable sentence, which `String(e)` flattened to `[object Object]`. Covers: `info` surfaced whole (including multi-line), `Error.message`, a bare string, `message` as fallback, an object with neither serialised rather than stringified, a non-string `info` serialised, `null`/`undefined` given a stable sentence, a circular object, and a throwing getter -- the last two because this runs inside a `.catch()` on the boot path, so a renderer that throws leaves the viewer with no message at all

## apps/stream-only/test/ (88, node --test)

- `manifest.test.js` (3): stream-core declares the streaming library as a PEER, so this app is what installs it and a correct stream-core manifest is not sufficient alone. The library declared, the renamed 5.x package absent, and the installed major matching stream-core's peer major -- asserted as a pair, because asserting each side separately lets them drift (#98).
- `resolveTarget.test.js` (12): target fallback (entrypoint-substituted values), `?server=&port=` override, `?media=` override, unsubstituted media sentinel -> null, missing/empty media -> null, server sentinel passes through (rejected downstream by `buildStreamConfig`), and the two that describe the PUBLISHED bundle: the query override is ignored when the caller does not opt in, and an explicit `false` is the same as omitting it. Protocol cases cover passing through `ws` and `wss`, defaulting to `ws` for missing values and unrendered placeholders, and rejecting invalid values. The override is a `npm run dev` convenience -- `main.ts` passes `import.meta.env.DEV`, which `vite build` replaces with `false` -- so a URL cannot repoint a shipped viewer (and, with `nativeTouchEvents`, take its user's input with it).
- `streamStatus.test.js` (73): the `#stream-status` show/hide controller (#53), the producer-loss transitions (#56), the locally derived terminal state (#58), the honest recoverable wording (#60, re-derived for 6.x in #98), the media-driven loss detection (#62), the bounded connect attempt (#63), the latch that outranks claims but not observation (#73), the same rule applied to the live state (#75), and the library's own verdict with every verdict made true (#101), and progress that means ADVANCED, not "differs" (#113). Library verdict (11, same injected clock): `gaveUp()` in the connect window declares never-started at once and leaves no window to fire as well; after a loss it declares the stream ended at once; over a stream that did start, with no window pending, it says ended and never "never started"; it is a claim, so a playing picture outranks it and nothing is stopped; it is a no-op once terminal. Every verdict calls the injected `abandon` exactly once -- the connect ceiling, the loss ceiling, and `gaveUp()` itself, so "terminal implies nothing is still trying" does not depend on which arrived first -- except where #75's media guard withdraws the verdict, because stopping the library there would take away the picture the guard decided to keep (that spec passes vacuously against a controller with no `abandon` at all; it was checked by mutation, moving `abandon` ahead of the guard, which turns it red). A controller built without `abandon` still declares. Both ceilings must outlast the measured ~71 s reconnect budget, or a ceiling becomes the trigger again and cuts short a recovery the library could still make. Show/hide (7): `show()` writes the readout and leaves it visible; `show(text, true)` sets the error class; the readout hides on the first video `playing` event (and on `loadeddata`); re-showing after a hide un-hides it (reconnect/error); `show`/error route to `logger.info` / `logger.error`; tolerates null status/video elements. Producer loss (8): `stopped()` re-shows a visible, non-error, reconnecting readout after the first frame had cleared it; the recoverable state says reconnecting while the TERMINAL state still may not (#98 -- 6.x reconnects for real, so #60's refusal of the word lost its premise, but the terminal state is reached only after the budget is spent); `terminated()` shows a distinct terminal state with the error class; the terminal state is sticky against a later `stopped()` and against a stray video event; `stopped()` logs as info and `terminated()` as error; the #53 happy path (start -> first frame -> cleared, no error) is locked as a no-regression case; the lifecycle transitions tolerate null status/video elements. Terminal-state derivation (12, all driven by an injected fake clock -- no real waiting): `show()` alone arms nothing; `stopped()` arms exactly one escalation with the injected delay; firing it reaches the terminal state with no `onTerminate` callback; a frame after `stopped()` disarms the escalation, clears the readout (#53) and a stale timer cannot resurrect the terminal state; a stop after a recovery re-arms; repeated `stopped()` keeps a single timer; the escalated terminal state is latched against a later `stopped()` (no re-arm) and against a stray video event; `terminated()` disarms a pending escalation; the escalation logs as an error; it tolerates null status/video elements; the exported default delay is long enough not to disturb the config-dial e2e. Media-driven loss detection (9, same injected clock, plus a fake video element that reports frame progress): a video element that reports no progress never arms the watchdog (which is what leaves every spec above, and the dead-host config-dial e2e, untouched); the watchdog arms on the first rendered frame and not before; frames that keep arriving never announce a loss; frames that stop arriving announce the recoverable (reconnecting) state with no `onStop` involved and arm the ordinary #58 escalation; resumed frames clear it and disarm the escalation (#53); an unrecovered stall escalates to the same terminal state; `onStop` stays an accelerator (a stall detected after it neither re-announces nor re-arms -- same timer id, so the terminal state still lands one window after the first signal); the terminal state turns the watchdog into a recovery watch (the poll survives the transition, a frozen picture holds the state poll after poll, and frames that advance again clear it with no video event involved -- rewritten by #73, having previously asserted the defect: that nothing stayed armed and later frames could not clear it); the exported stall window is long enough to ride out a hiccup and shorter than the escalation window. Connect attempt (10, same injected clock): `connecting()` shows a visible, non-error attempting readout and arms exactly one window with the injected `connectDelayMs`; the window elapsing with no frame ever rendered reaches an actionable terminal state (`no video` + `reload`, error class, and no claim of a stream, a wait or a reconnect); that never-started copy is distinct from the mid-session terminal one and does not say anything ended; a first frame cancels the connect window, clears the readout (#53) and a stale timer cannot then declare a live stream dead; repeated `connecting()` (the session-start retries `onStart` makes) keeps the SAME timer, so the deadline is never pushed back; `show()` cannot overwrite the terminal state (the guard `hide()` / `stopped()` always had -- its absence was defect 2); `connecting()` after the terminal state is ignored and arms nothing; a connect retry does not overwrite an announced producer loss nor re-arm its escalation; it tolerates null status/video elements; the exported default connect window is long enough not to disturb the config-dial e2e. Claims vs. observation (5, same injected clock plus the progress-reporting fake video element): frames arriving after the connect window elapsed clear the terminal state and withdraw its error styling; a session-start retry (`connecting()` / `show()`) cannot touch it even once frames have advanced, while the media path on the same controller and the same frames still can; `stopped()` cannot touch it on the same terms; a terminal state with no frames stays terminal poll after poll, including against a `playing` event with no frame progress behind it (the #63 case, which must not regress); and a recovered viewer is fully live again -- a later stall re-announces the recoverable state and re-escalates. Claims over a LIVE picture (6, same injected clock and progress-reporting fake element): a session-start retry arriving while frames advance neither repaints the readout nor arms a window; five such retries in a row leave nothing that a connect window could turn into a false terminal; a retry landing in the gap between two frames IS let through (a point sample cannot tell, and a fourth boolean would be the flag-shaped mistake of the first three bugs) and the next sample that sees the picture move withdraws both the readout and the window, with no video event involved; an escalation armed by a claim (`onStop` over a stream that is still playing) cannot declare that picture dead when its window elapses -- nothing latches and no error is painted; the guard is not a mute, so a picture that stops after a retry was suppressed still announces the recoverable state and still escalates (#57 / #58 / #62 intact); and the #63 case is locked against an element that CAN report progress but never advances -- the retries change nothing, the window keeps its original deadline and elapsing it still reaches `no video` / `reload`. A counter that goes back is not a picture (5, same injected clock and progress-reporting fake element, which can now also be emptied -- what the library does to `#remote-video` at every session-start attempt): an element emptied during a stall leaves the recoverable readout up and the SAME loss ceiling pending, and a real frame after the reset still clears it; an element emptied after the verdict does not withdraw it, and frames that count up from the reset do (#73 intact). A NEW stream reads below the old baseline too, but past 0 -- decoded after the reset -- and that is a picture at once: its `playing` withdraws a verdict latched at a higher count with no poll in between, the recovery watch withdraws it on the first poll that sees it, and the stall watch clears the recoverable readout on the first poll that sees it even when no poll ever read the 0 in between.

## examples/embedded-site-demo/test/ (11, node --test)

`resolveTarget.test.js` (11): target fallback, query override (opt-in), `?media=` override (opt-in), unsubstituted media sentinel -> null, server sentinel pass-through, plus the two built-bundle cases -- the query override is ignored by default and an explicit `false` is the same as omitting it. Protocol cases cover passing through `ws` and `wss`, defaulting to `ws` for missing values and unrendered placeholders, and rejecting invalid values. (The example's `buildStreamConfig` tests moved to `stream-core` in S1/S3.)

## test/e2e/tier-b-warmup.test.mjs (17, node --test)

The Tier B session warm-up decision (#126), run in the `devel-test` image by `tier_b_warmup.bats`. The frame readings are copied from the log of run 46061434067 (attempt 1 failed, attempt 2 passed), and the thresholds are read from `script/ci/visual_thresholds.json`, not restated. Covers: a session with advancing black frames that then dies is rejected and the next session accepted (the #126 regression); a session with a picture is accepted on its first advancing reading, whether it is already decoding or starts from zero frames; a frozen picture is never accepted; a producer that is black on every session fails closed after the last attempt; each session gets exactly its window; `isPicture` passes the observed picture and fails the observed black and empty frames, with inclusive bounds and both luma bounds required; `classifyReading` never treats a session's first reading as advancing, and tells advancing black frames apart from a usable session. Also: a frame whose luma passes every threshold but whose known-colour patch fraction is absent is not a verified picture (`isVerifiedPicture`, owv#143, the isaac default-grey-grid case of isaac#173); `reduceFrame` counts patch-coloured pixels within `patchTolerance` (exact, inside, just outside) at the given stride and reports 0 for the producer's grey checkerboard (owv#143). The owv#264 case rebuilds `reduceFrame` in Node from the `toString()` output of `isPatchPixel` and `reduceFrame` as the spec does, checks that it has a different function identity and returns a deeply equal result to the direct call on a 100-pixel RGBA buffer at strides 1 (`sampled: 100`, `patchFraction: 0.1`) and 2 (`sampled: 50`, `patchFraction: 0.16`), and checks for `ReferenceError: isPatchPixel is not defined` when the reducer is rebuilt without the helper and called. The first owv#267 case checks that `reduceFrame` counts a pixel whose R, G or B channel differs from `patchColor` by exactly 64 (the inclusive `patchTolerance` boundary, `<=`) as well as 63, one channel at a time, at stride 1 (`sampled: 1`, `patchFraction: 1`). The second owv#267 case places a diff-64 pixel next to a diff-65 pixel, one channel at a time, and checks at stride 1 that both pixels are sampled and only the diff-64 pixel counts toward the patch (`sampled: 2`, `patchFraction: 0.5`), excluding diff 65.

The inclusive patch threshold test (owv#143, owv#279) uses the threshold/just-below pair 0.016/0.0159 calibrated in owv#266. It checks that `hasPatch` and `isVerifiedPicture` accept the exact boundary and 0.05 and reject the just-below value. Any other configured threshold fails with an explicit diagnostic.

## test/e2e/tier-b-webrtc-stats.test.mjs (13, node --test)

`tier_b_warmup.bats` 在 `devel-test` 映像內執行十三項測試。第一項確認即使收到的封包數增加，`judgeInboundVideo` 仍會在解碼影格數維持 41 時回傳失敗，且 `framesDecodedDelta` 為 0。第二項確認 `runStatsWindow` 取樣兩次、在兩次取樣之間等待 `webrtcStatsWindowMs`、寫入包含兩次取樣與判定結果的佐證資料，並對解碼影格數同樣維持 41 的凍結串流回傳失敗。第三項確認解碼影格數增加時，`freezeCount` 從 7 增至 8 判定失敗，維持 7 則判定通過。第四項確認 `judgeInboundVideo` 依 ID 配對兩次取樣中唯一共有的視訊報告，不受音訊報告、未配對的視訊報告或排列順序影響，並在視訊報告被不同 ID 的報告取代時判定失敗（owv#290）。第五項確認即使 `framesDecoded` 增加，`freezeCount` 從 8 倒退至 7 時仍會視為計數器重設並判定失敗（owv#290）。第六項確認兩次取樣皆缺少 `freezeCount` 或僅其中一次有此欄位時，`judgeInboundVideo` 會略過此檢查，在 `skips` 中記錄一筆提及 `freezeCount` 的項目，並將 `freezeCountDelta` 保持為 `null`；兩次取樣皆有此欄位時，`skips` 為空（owv#290）。第七項確認 `runStatsWindow` 的佐證資料包含解碼影格、遺失封包及 `qpSum` 的增量與每影格平均 QP，並涵蓋缺少 `qpSum`、解碼影格數零增量及遺失封包數倒退的情況（owv#290）。第八項確認 `judgeInboundVideo` 在任一取樣的 `framesDecoded` 為數字字串、`undefined`、`NaN` 或 `null` 時判定失敗且 `framesDecodedDelta` 為 `null`，41 增至 44 則通過且增量為 3（owv#290）。第九項確認 `webrtcStatsWindowMs` 與 `minFramesDecodedDelta` 須為至少 1 的整數、`maxFreezeCountDelta` 須為非負整數，`runStatsWindow` 在門檻缺失或不符合條件時會在取樣前拋出含門檻名稱的錯誤，並接受儲存庫的門檻設定（owv#290）。第十項確認 `runStatsWindow` 將每筆略過訊息傳給注入的 `log`，且兩次取樣皆有 `freezeCount` 時不記錄訊息（owv#290）。第十一項確認第二次取樣失敗時，`runStatsWindow` 寫入第一次取樣、值為 `null` 的 `after` 與錯誤訊息，再拋出原始錯誤（owv#290）。第十二項確認 `minFramesDecodedDelta` 或 `webrtcStatsWindowMs` 為 0 時，`runStatsWindow` 在取樣前拋出含門檻名稱的錯誤，避免凍結的 41 至 41 視窗通過（owv#290）。第十三項確認 `visual_thresholds.json` 中的 `webrtcStatsWindowMs`、`minFramesDecodedDelta` 與 `maxFreezeCountDelta` 皆為符合下限的整數，值依序為 5000、1 與 0。測試逐一移除欄位或改填字串、1.5、-1，確認 `runStatsWindow` 在取樣前拒絕，並確認解碼影格增量達到門檻 1 或 3 時通過（owv#290）。

## test/e2e/tier-b-producer-loss.test.mjs (12, node --test)

The Tier B producer-loss judge (#198), run in the `devel-test` image by `tier_b_producer_loss.bats`. The status texts are copied from `apps/stream-only/src/streamStatus.js`, not derived from the module. Covers: streaming, then reconnecting, then terminal inside the deadline is ok, with the observed sequence and the elapsed time to the terminal state. `producerLossBudgetMs` adds the stop wait and the margin on top of the deadline (120000 + 60000 + 30000 = 210000), the budget the spec adds to its own test timeout. `pollUntil` is bounded: driven by a fake clock, a check that never turns true rejects with `timed out after 1000 ms` after exactly 5 checks (t=0,250,500,750,1000) instead of waiting forever. A terminal state at 120001 ms (one ms past the deadline) is not ok, and the reason names the 120000 ms deadline rather than a generic `unexpected sequence`. A status that stays `reconnecting` and never reaches the terminal state is not ok either, and its reason says the terminal state was never reached within the 120000 ms deadline. The judge is also bound to the app: the real `STOPPED_TEXT` and `TERMINATED_TEXT` are read from the copied `streamStatus.js` source and must classify as `reconnecting` and `terminal`, and the default deadline accepts a terminal state at the imported `TERMINAL_ESCALATION_MS` and rejects one ms past it, so a text or limit changed in the app fails here and not only in the GPU-only Tier B run (review round 1). `toObservation` (review round 2): a hidden `#stream-status` that still holds stale text (`Connecting...`, which `hide()` leaves in place) maps to the streaming sample (empty text, no error), and a judge run over samples built that way accepts the real hidden, reconnecting, terminal sequence; a visible status keeps its text and error flag.

- `judgeProducerLoss: a detection tolerance extends the deadline by exactly that much (owv#237)` -- with `{toleranceMs: 7000}` a terminal at 127000 ms (120000 + 5 x 1000 ms stall samples + 2000 ms stop grace, hand-written literal) is ok and carries `toleranceMs`, 127001 ms is not ok and the reason names both 120000 and 7000. Existing tests without the option keep the 120000 ms hard limit.
- `detectionToleranceMs: poll x samples + stop grace, from the given limits (owv#237)` -- `{1000, 5, 2000}` gives 7000 and `{500, 4, 1000}` gives 3000 (hand-written worked literals), so the helper is not a hard-coded 7000.
- `producer-loss-limits.json: poll and samples equal the app's FRAME_STALL_* exports, grace is 2000 ms (owv#237)` -- `script/ci/producer-loss-limits.json`, the one file the spec and the driver read the detection tolerance from, must carry `frameStallPollMs` / `frameStallSamples` equal to the app's `FRAME_STALL_POLL_MS` / `FRAME_STALL_SAMPLES` exports and `stopGraceMs` 2000 (the driver's `docker stop --time 2`), so a changed app constant fails a test instead of silently skewing Tier B. The `devel-test` stage copies the file to `/tierb/script/ci/`.

## test/static-server.test.mjs (17, node --test)

`devel-test` 在 `/static-server` 執行 `node --test`，使用 `--experimental-test-coverage`、`--test-coverage-include=script/static-server.mjs` 及 `--test-coverage-lines=90` 檢查靜態伺服器的行覆蓋率（owv#320）。

| Case | What it verifies |
|---|---|
| `root serves index` | `GET /` returns HTTP 200 and the exact bytes of `/app/stream-only/dist/index.html`. The body is nonempty and starts with an HTML doctype after leading whitespace is removed. |
| `dist MIME types` | Every regular file under `/app/stream-only/dist` returns HTTP 200, its exact bytes, and the `Content-Type` specified by a literal extension table. Responses for `.tmpl` omit `Content-Type`. The test cross-checks the table against the installed `serve-handler`'s `mime-types` dependency and fails on any extension missing from the table. |
| `SPA route serves index` | Missing nested routes and a missing path with a query string return HTTP 200, the exact bytes of `index.html`, and `Content-Type: text/html; charset=utf-8`. |
| `missing file-like path serves index` | GET requests to `/missing.js`, `/assets/missing.css`, and `/missing.png` return HTTP 200, the exact bytes of `index.html`, and `Content-Type: text/html; charset=utf-8`. HEAD returns the same status and content type, a `Content-Length` equal to the byte length of `index.html`, and an empty body. |
| `rejects literal parent traversal` | Requests to `/../secret.txt`, `/assets/../../secret.txt`, and `/a/b/../../../secret.txt` return HTTP 400. The response body contains neither the marker from the file outside the dist root nor the bytes of `index.html`. |
| `rejects encoded parent traversal` | Requests to `/%2e%2e/secret.txt`, `/%2E%2E/secret.txt`, `/..%2fsecret.txt`, `/assets/%2e%2e/%2e%2e/secret.txt`, `/%`, `/%zz`, and `/a%00b` return HTTP 400. The response body contains neither the marker from the file outside the dist root nor the bytes of `index.html`. The double-encoded `/%252e%252e/secret.txt` is decoded once, remains a literal path, and returns HTTP 200 with the exact bytes of `index.html`. |
| `rejects absolute paths` | Absolute-form request targets and paths that start with `//` after one decode return HTTP 400. The response body contains neither the marker from the file outside the dist root nor the bytes of `index.html`. |
| `rejects backslash paths` | Paths containing a backslash after one decode return HTTP 400. The response body contains neither the marker from the file outside the dist root nor the bytes of `index.html`. |
| `rejects escaping symlink` | Requests to `/link.txt`, `/linkdir/inner.txt`, and `/linkdir` return HTTP 403 with an empty body when the symlink resolves outside the dist root. |
| `rejects other methods` | 驗證 POST、PUT、DELETE、OPTIONS、PATCH 及 CONNECT 請求回傳 HTTP 405，包含目標路徑含有 `..` 或無效百分比編碼的 POST 請求。回應包含 `Allow: GET, HEAD` 與 `Content-Length: 0`，且本文為空。 |
| `HEAD matches GET headers` | For a static file, the root, and an SPA fallback route, GET and HEAD return HTTP 200 with matching headers except Date. Both report the file size in bytes as `Content-Length` and omit `Transfer-Encoding`. GET returns the file bytes and HEAD returns an empty body. |
| `rejects escaping index symlink` | Requests to `/`, `/missing`, `/missing.js`, and `/a/b/c` return HTTP 403 without exposing bytes from outside the dist root when `index.html` resolves outside it. |
| `rejects unknown and lowercase methods` | Unknown and lowercase methods return HTTP 405 with `Allow: GET, HEAD`, `Content-Length: 0`, and an empty body. |
| `non-regular file falls back to index` | A request for a FIFO returns HTTP 200 with the exact bytes of `index.html` and `Content-Type: text/html; charset=utf-8`. |
| `rejects repeated slashes` | 請求 `/assets//app.js`、`/a//b`、`/session//42`、`//assets/app.js` 與 `/assets///app.js` 均回傳 HTTP 400，回應本文不含 dist 根目錄外檔案的標記，也不等於 `index.html` 的內容。請求 `/assets/app.js` 與 `/assets/app.js?v=1` 均回傳 HTTP 200，本文與 `app.js` 的內容完全相同。 |
| `serves in-dist symlink with target content type` | dist 內的符號連結（`/alias.js`、`/alias.html` 指向 `real.txt`，`/page.js` 指向 `index.html`）回傳 HTTP 200，`Content-Type` 依目標檔案的副檔名決定（`text/plain; charset=utf-8`、`text/html; charset=utf-8`），本文與目標檔案的內容完全相同。 |
| `missing index answers 404 consistently` | When `index.html` is absent or is a directory, GET requests to the root and missing paths return HTTP 404 without exposing the dist path. With the index absent, `HEAD /` returns HTTP 404 with an empty body and `GET /app.js` still returns HTTP 200 with the exact file bytes. |

## test/e2e/tier-b-mode-evidence.test.mjs (4, node --test)

由 `tier_b_mode_evidence.bats` 在 `devel-test` 映像內執行，以暫存目錄驗證 `writeModeEvidence`（owv#283）。

- headless 的影格統計 JSON 與既有檔案逐位元組相同，並另存首幀耗時。
- headed 的影格統計與首幀耗時檔名皆加上 `headed-`，兩份 JSON 皆含 `mode: 'headed'`。
- 兩種模式的檔案可共存於同一目錄。
- 傳入未知模式時同步拋出錯誤。

## test/e2e/tier-b-screen.test.mjs (1, node --test)

由 `tier_b_screen.bats` 在 `devel-test` 映像內執行（owv#283）。

- `parseXvfbScreen parses dimensions, supplies defaults, and rejects malformed values`：驗證合法尺寸轉為數值寬高，未設定或空字串採用 1280×720，格式無效時拋出錯誤。

## test/e2e/tier-b-status-evidence.test.mjs (2, node --test)

由 `tier_b_status_evidence.bats` 在 `devel-test` 映像內執行，以暫存目錄及替身驗證 `captureStatusEvidence`（owv#283）。

- `visible status is captured with its DOM text and PNG size matching the screen`：確認視窗狀態截圖與 JSON 的檔名，並驗證 JSON 記錄可見的 `#stream-status` DOM 文字、PNG 寬高、尺寸是否與 Xvfb 畫面相符，以及 `statusCaptured`。
- `a failed window capture is recorded as statusCaptured false instead of aborting the headed run`：以會拋出錯誤的擷取替身模擬失敗，確認函式正常回傳，且只寫出 `headed-tier-b-window-status.json`。回傳值與 JSON 皆記錄 `statusCaptured: false`、空白狀態文字、`null` 寬高、`screenMatches: false` 與 `captureError`。

## test/e2e/tier-b-picture-evidence.test.mjs (3, node --test)

由 `tier_b_picture_evidence.bats` 在 `devel-test` 映像內執行，以暫存目錄及替身驗證 `recordPictureEvidence`（owv#283）。

- 依專案名稱選擇模式。`chromium-tier-b-headed` 擷取視窗且不繼續產生 attestation，`chromium-tier-b` 不擷取視窗並繼續產生 attestation。
- 傳入未知的專案名稱時拒絕執行。
- 有頭視窗擷取失敗時，已寫出的證據 JSON 保留，回傳 `windowCaptured: false` 與 `captureError`，不中止整個執行。

## test/e2e/ (20, Playwright and Node checks)

三套瀏覽器測試分布於四個 Playwright 專案，共收集 16 個 Playwright 案例，另有兩個 `.check.mjs` 檔案提供 4 個 Node 檢查。瀏覽器測試使用由 `runtime` 映像提供的實際 dist。測試套件獨立於 npm workspaces，且無 `@nvidia` 相依性。

- **Tier 1 (14, per-PR, no GPU)** -- `config-dial.spec.ts` + `status-loopback.spec.ts`. `run-in-image.sh` renders the sentinel templates via the production entrypoint with distinctive test values (RFC 5737 test host `203.0.113.7:49177`, media port `47998`), serves the baseline bundle and five signaling snapshots on separate ports, then runs the two Tier 1 projects. The `ws` cases cover localhost and the RFC 5737 IPv4 literal. The `wss` cases verify `SIGNALING_PROTOCOL` for localhost, the IPv4 literal, and a hostname.
- **Playwright project checks (3, per-PR, no GPU)** -- `run-in-image.sh` separately lists `chromium-tier-b` and `chromium-tier-b-headed` with `playwright test --list`, then runs `node --test playwright-projects.check.mjs`. These checks load the spec without launching a browser and fail the build on configuration or spec-loading errors.
- **Window capture check (1, per-PR, no GPU)** -- `run-in-image.sh` runs `node --test tier-b-window-capture.check.mjs` as the non-root user in the `e2e-test` stage, using Xvfb, headed Chromium, and ImageMagick.
- **Tier B (2 project runs, self-hosted GPU; PRs by scope, push to main, tags -- #106)** -- `tier-b-visual.spec.ts`. `run-tier-b.sh` serves `stream-only` pointed at a real Kit producer and checks for rendered frames in headed Chromium under Xvfb (1280×720), then in headless Chromium. The headless gate also checks WebRTC inbound video via getStats and records `tier-b-webrtc-stats.json`.

### `config-dial.spec.ts` (6) -- project `chromium`

Tier-1 browser config-dial e2e (#47). The specs wrap `window.WebSocket` / `window.RTCPeerConnection` (via `addInitScript`, before app code) to record dial targets and listen for the `owv:dial` CustomEvent; the app dialing a dead host (async failure) is EXPECTED.

| Test | Mode | Description |
|------|------|-------------|
| `stream-only dials the injected target` | stream-only | Asserts the `owv:dial` event detail (server/port/media) matches the injected values, including the RFC 5737 address `203.0.113.7` (media pinned == `MEDIA_PORT`, null when unset, D1); best-effort WS-URL corroboration; `#stream-status` not in error / no `invalid` |
| `signaling constructor localhost ws` | stream-only | With `SIGNALING_PROTOCOL=ws`, asserts every captured sign-in WebSocket uses `ws://localhost:49177/sign_in`. |
| `signaling constructor localhost wss` | stream-only | With `SIGNALING_PROTOCOL=wss`, asserts every captured sign-in WebSocket uses `wss://localhost:49177/sign_in`. |
| `signaling constructor IPv4 ws` | stream-only | With `SIGNALING_PROTOCOL=ws`, asserts every captured sign-in WebSocket uses `ws://203.0.113.7:49177/sign_in`. |
| `signaling constructor IPv4 wss` | stream-only | With `SIGNALING_PROTOCOL=wss`, asserts every captured sign-in WebSocket uses `wss://203.0.113.7:49177/sign_in`. |
| `signaling constructor hostname wss` | stream-only | With `SIGNALING_PROTOCOL=wss`, asserts every captured sign-in WebSocket uses `wss://kit.example.test:49177/sign_in`. |

### `status-loopback.spec.ts` (8) -- project `chromium-loopback`

Browser-level assertions on the `#stream-status` state machine (#62), driven by an in-page WebRTC loopback: a canvas `captureStream()` through a local `RTCPeerConnection` pair into the page's own `#remote-video`, which produces REAL `loadeddata` / `playing` events with real decoded frames behind them -- no GPU, no Isaac, no Kit, no extra service. Stalling the media (`sender.replaceTrack(null)`) is what reaches the loss states, which is only possible because #62 derives them from frame progress rather than from the library's `onStop`. Two specs deliberately start with NO loopback: the never-connected case (#63) is the page dialing the dead test host with no media at all, and the late-producer case (#73, #101) hands the page a stream only after it has been dialing for 25 s. Since #101 the verdicts wait for the library to stop trying, which against this black-holed host is ~71 s (six attempts, each ~10 s of internal sign-in timeout plus the 2 s delay), so the specs that reach a verdict are long. `beforeEach` records the construction time of every WebSocket the page opens -- the real socket is built and returned untouched -- which is how "nothing is still trying" is asserted from network behaviour rather than from the library's log wording. The #75 spec adds one option to the loopback rather than a second harness: `startLoopback(page, true)` holds `#remote-video` against teardown, because the library nulls `srcObject` at the start of every session-start attempt and would otherwise remove the very picture under test. `stream-only` only (the loopback drives OUR app); there is no other app pass since usd-viewer was removed (owv#155).

Its own project because the loopback needs two Chromium switches (`--disable-features=WebRtcHideLocalIpsWithMdns`, `--autoplay-policy=no-user-gesture-required`) that must not change how the config-dial suite launches its browser.

| Test | Description |
|------|-------------|
| `the initial readout is visible and carries the stylesheet base styling` | Real computed style before any frame: visible, text starting `connecting` (the static placeholder or the app's dial readout -- whichever has landed), never `streaming` (#63), `display != none`, colour `rgb(139, 148, 158)`, no `error` class |
| `a viewer whose producer never answers says so only once nothing is still trying (#63, #101)` | NO loopback: dead host, no frame ever -> `connecting to ...` and no `streaming` claim, then once the library stops trying `no video` / `reload` with the `error` class and colour `rgb(248, 81, 73)`; and no WebSocket is opened after that verdict across 15 s (one attempt interval against this host is ~12 s). Unfixed, it failed as #101 measured: verdict at 20507 ms, another socket at 24730 ms |
| `real frames hide the readout through the real stylesheet (#53)` | Loopback frames arrive -> the element is genuinely hidden (`display: none`), not merely carrying a class |
| `stalled frames announce the recoverable state, resumed frames clear it (#60, #62, #98)` | Media cut -> visible `reconnecting` readout in the base colour, no `error` class (6.x reconnects for real, so #60's refusal of the word lost its premise in #98); media restored -> hidden again |
| `an element the library empties during a stall does not read as a picture (#113)` | REAL emptying: after the stall announces `reconnecting`, the spec waits for the library's own next session-start attempt to empty `#remote-video` (an `emptied` event; vacuous-guarded), then samples the readout for 3 s -- it must never reach `display: none`, and still says `reconnect` without the `error` class. Before the fix the decoded-frame counter going back to 0 read as frame progress and hid the readout ~0.5 s after the reset, for five polls |
| `an unrecovered stall escalates to a distinct terminal state, which a real stream then clears (#57, #58, #62, #73)` | Stall held until the library stops trying -> `source is gone` / `reload`, `error` class, colour `rgb(248, 81, 73)` and different from the recoverable colour; the state then holds on its own while the picture stays frozen, and a fresh loopback stream clears it (the second half asserted the opposite before #73). That last step no longer occurs in production -- since #101 a verdict means the library has stopped -- but "observation outranks a verdict" is what makes it safe for a library callback to end the recoverable state at all, and this is the one place it is proved against a real element. Once hidden, the readout is sampled every 100 ms for 3 s and must stay `display: none` throughout (#113), and a failure names the page time and the text of every sample that was shown: a single read after `toBeHidden` once caught it back at `block` on a loaded machine, a source not yet identified, which a single read catches only by luck and cannot describe when it does |
| `a producer that starts while the library is still retrying is picked up with no verdict in between (#73, #101)` | REPLACES `a producer that starts after the connect window has elapsed clears the readout (#73)`, whose premise -- a verdict shown while the producer could still arrive -- is the defect #101 measured. Dead host, the readout sampled every 250 ms from load: no `error` class at any point before a held loopback starts at 25 s (past the old 20 s window, well inside the library's ~71 s); still `connecting to ...`; then the stream arrives and the readout is genuinely hidden with no error. Unfixed, it failed with the never-started verdict on screen from +20.0 s |
| `a session-start retry cannot repaint over a live picture (#75)` | REAL claims: the page dials the dead test host, so the library retries session start on its own and calls `onStart` each time. The loopback holds `#remote-video` against the library's teardown (it nulls `srcObject` at the start of every attempt -- observed, the decoded-frame counter reset to 0 within 200 ms of each `onStart`), so a picture keeps playing under those retries. Held 30 s -- two to three real attempts: the readout must stay `display: none` throughout. Non-vacuous by construction: it counts the library's own session-start log lines and asserts frames were still advancing at the end, so a hidden readout cannot pass by accident. Unfixed, it failed with `connecting to ...` from +5.9 s for a full 20.0 s, then the red `no video` for ~1.0 s |

`run-in-image.sh` is the in-image gate runner (not a counted spec); a non-zero Playwright exit fails the `e2e-test` stage build.

### `playwright-projects.check.mjs` (3, node --test)

| Test | Description |
|------|-------------|
| `chromium-tier-b uses the expected browser settings and lists Tier B tests` | Checks headless mode, the exact Chromium launch arguments, and that the project lists a test from `tier-b-visual.spec.ts` |
| `chromium-tier-b-headed uses the expected browser settings and lists Tier B tests` | Checks headed mode, the required WebRTC and autoplay switches, and that the project lists a test from `tier-b-visual.spec.ts` |
| `chromium-tier-b-headed sizes its window to the Xvfb screen` | 驗證有頭模式的 Chromium 視窗尺寸跟隨 `OWV_XVFB_SCREEN`（預設 1280×720），視窗定位於 `0,0`，且啟動參數不包含 `--disable-dev-shm-usage` |

### `tier-b-window-capture.check.mjs` (1, node --test)

| Test | Description |
|------|-------------|
| `captures the entire Xvfb screen containing headed Chromium` | Starts Xvfb and headed Chromium, captures the root window with `captureWindow`, and checks that the PNG is 1280×720, contains the red page marker, and has a different pixel colour outside the browser window |

### `tier-b-visual.spec.ts` (2, one test per project) -- `chromium-tier-b` and `chromium-tier-b-headed`

Tier B visual acceptance (#48): the gate that finally proves there is actually a picture, so a human never has to look at the browser again. The media comes from NVIDIA's official `nvcr.io/nvidia/isaac-sim:6.2.0.1` pinned by DIGEST (registry tags are mutable and that container runs with `--gpus all` on the persistent GPU runner, so the pin lives in `script/ci/tier_b_visual_e2e.sh` and moves only by a deliberate edit), running this repo's scene `test/e2e/producer/tier_b_producer.py` bind-mounted read-only (#103; until then the scene was baked into the isaac repo's `isaac-stream-source` image) -- a Kit streaming experience rendering a deterministic scene (DomeLight + DistantLight over a 12x12 procedurally built checkerboard floor, fixed camera, RTX auto-exposure disabled) chosen precisely so a connecting browser always gets a non-black frame. A black frame here is a real failure, not scene luck.

ONE test that owns ONE session, asserting five properties of it in order. It wraps `window.RTCPeerConnection` via `addInitScript` to observe the connection the streaming library owns and exposes nothing of.

| # | Assertion | Description |
|---|-----------|-------------|
| 1 | connected peer connection | Polls the recorded `connectionState` until `connected`; logs the full state sequence |
| 2 | a remote media track arrives | A `track` event fired on the library's own peer connection |
| 3 | real dimensions, decoding | `videoWidth > 0` and `getVideoPlaybackQuality().totalVideoFrames > 0` |
| 4 | **the frame is NOT BLACK** | `drawImage` the element into a canvas downscaled to 320 px wide, reduce every 7th pixel to Rec.709 luma: mean >= 8, brightest >= 32, >= 10% of samples above the black floor. Every sample is logged; the frame PNG + stats JSON are saved as evidence |
| 5 | the readout cleared (#53 end-to-end) | `#stream-status` computed `display: none` -- the #53 path closed against a real stream instead of a synthetic one |

**Why one test and not five.** It was five specs in a `describe.serial` sharing a page from `beforeAll`, which reads better but does not work: the stream froze after a single frame every time, while a standalone single-test probe against the same producer, image and flags streamed 3500 frames at 1920x1080 with a mean luma of 152 for a full minute. The page cannot hold a live WebRTC session across test boundaries, so the structure that demonstrably holds a stream is the one used.

**Session warm-up.** `beforeAll`-style warm-up inside the test reloads (each reload is a new session) until frames are *advancing and carry a picture*, up to 6 attempts of 30 s, logging each attempt. The decision is `test/e2e/tier-b-warmup.mjs`, unit-tested by `tier-b-warmup.test.mjs`. Advancing alone is not enough (#126): run 46061434067 accepted a session whose frames advanced but were black, the session then died (`SERVER_DISCONNECTED`; the producer logged `NVST_R_BUSY` when the viewer reconnected) and the picture poll sampled 0x0 frames for 120 s with three of that run's four sessions still unused (the cap was 4 before #103). What this does NOT cover: a session that is accepted WITH a picture and dies afterwards still fails the 120 s picture poll (warm-up never re-runs), and whether the session `page.goto` opens right after a black one is served rather than refused with `NVST_R_BUSY` is only shown by a real Tier B run, not by the unit tests. This works around isaac#245: the producer's first session(s) after boot never deliver video (measured on the old isaac image: 0 frames vs 3521 vs 3525 in 60 s; on NVIDIA's official 6.2.0.1 image since #103, the first streaming session was the 3rd, 3rd, 3rd, 3rd and 4th across five runs -- the 4th being the old cap, hence 6). The gate requires frames to ADVANCE rather than `totalVideoFrames > 0`, because a single frozen frame satisfies the latter -- exactly the false green this tier exists to eliminate. A producer that never streams exhausts the attempts and fails the run, so the warm-up cannot mask a regression.

`stream-only` is the only app (usd-viewer was removed in owv#155). #48 originally asked for both viewer modes. That was wrong against an Isaac-family producer because #18 established that the unmodified upstream `usd-viewer` blanks against Isaac Sim by design. Asserting a picture there would fail forever. That premise is gone now that usd-viewer has been removed.

`run-tier-b.sh` (in-container) and `script/ci/tier_b_visual_e2e.sh` (host orchestrator) are runners, not counted specs.

## Where they run

- bats: `devel-test` stage. The single `bats /smoke_test/` run is measured for Python line coverage of `/ci/*.py` and followed by `coverage report`, which fails the stage below 90% (#85; config `test/coverage-gate/python.coveragerc`). The stage `COPY`s `test/bats/smoke/devel-test/` into `/smoke_test/`, on top of `.base/test/smoke/` (the shared specs + `test_helper.bash`); both trees flatten into that one directory, so `load "${BATS_TEST_DIRNAME}/test_helper"` resolves and `bats /smoke_test/` runs repo and base specs together. The directory name IS the stage name (base ADR-00000012): every spec sits under `devel-test/` because that is the only stage in this repo that runs bats. `derive_image_tag.bats`, `tier_b_visual_e2e.bats`, `tier_b_producer.bats`, `tier_b_warmup.bats`, `tier_b_runner.bats`, `tier_b_spec_wiring.bats`, `release_gate_workflow.bats` and `example_demo.bats` could not run anywhere else in any case (`/ci/`, `/e2e-producer/`, `/tierb/`, `/workflows/` and `/examples/` exist only here); `omniverse_web_viewer_env.bats` asserts `/app/*/dist` + `/entrypoint.sh`, which `runtime` also has, but `runtime-test` runs `RUNTIME_SMOKE_CMD` (serve + curl) rather than bats, so a `shared/` tree would name a second consumer that does not exist -- add a runtime-test bats block first, then move that one file. That stage also ShellCheck-lints `script/ci/` (copied to `/ci/`), which nothing was linting before #66.
- `gate` 在 `pull_request` 與 `merge_group` 上使用 GitHub 託管的 `ubuntu-latest` runner，直接從當次 checkout 建置 `devel-test`。此步驟涵蓋只改文件與來自 fork 的 PR（#298）。
- `example` stage（#116）：build-worker 的 `extra_stages`（`e2e-test,example`），每個非純文件的 PR（`changes` job 判定 `viewer == true`）在 hosted builder 上 build，跑展示站的 eslint、`npm -w embedded-site-demo test`、`vite build` 與 sentinel 檢查。本機用 `just docker build example`；`just docker build test` 不 build 它，但 `ci_stage_coverage.bats` 會在它被移出 CI 時紅。
- node: each package's build stage (`stream-only-build` runs stream-core + stream-only tests; the `example` stage runs stream-core + example tests) and locally via `npm -w <pkg> test`. One exception is not a package: `test/e2e/tier-b-warmup.test.mjs` runs under `node --test` in `devel-test`, invoked by `tier_b_warmup.bats` against the `/tierb/` copy (the module, its test, the spec and `script/ci/visual_thresholds.json`, kept at their repo-relative paths). It also checks the `toString()`-injected reducer in Node (owv#264). stream-core's run carries the 90% line-coverage gate in both stages (#85).
- runtime smoke: `runtime-test` stage serves BOTH app dists and curls each for 200, then runs two POSTURE REGRESSION GUARDS against the same image (none of the three is counted above; they are stage gates, not spec files):
  - **no passwordless root.** Running as the runtime `USER`, it asserts that `sudo -n true` cannot succeed -- a `sudo` that is absent, or present and refuses, both pass. The `sys` sudoers grant was inherited into every published image for its whole life and nothing noticed, so the posture is only true while something asks the question an attacker with a foothold would ask.
  - **no toolchain in the shipped image.** It asserts that `git`, `npm`, `npx`, `corepack` and `sudo` are all absent, which is the ADR-0001 invariant ("no npm ... no dev toolchain") the built image did not hold until it was checked. `curl` is deliberately NOT in that list -- it is the HTTP client of the two `FROM runtime` test stages.
- runtime boot as deployed (#136): the `runtime-boot` job in `.github/workflows/main.yaml`, on a hosted runner (no GPU), with the same scope as `call-docker-build` (every PR that changes anything other than documentation, every merge queue entry, every push to `main`, every tag, every dispatch). It runs `script/ci/runtime_boot_smoke.sh`, which is the one test that starts `runtime` the way it is deployed -- non-default `[environment]` values temporarily written to `setup.toml` before `setup.sh`, then `run.sh -t runtime -d` under a project and image name of its own. It builds once and removes the first container before reapplying the configuration and booting again. Both boots check the rendered bundle, first with empty `MEDIA_PORT` and then with `MEDIA_PORT=47998`. This is also the one that sees what compose adds on top of the image (`env_file` overriding the image ENV, `init`, `network_mode`, `restart: unless-stopped`): the container must stay `running` with `RestartCount == 0` for the settle window, `SERVE_PORT` must answer with the selected app's `index.html`, every `[environment]` key must hold its `setup.toml` value inside the container, and `SIGTERM` must end it in time; cleanup tears down the stack and restores `setup.toml` on every exit. `call-release`, `publish-image` and `gate` all need it, and `release_gate_workflow.bats` fails when any of that wiring is removed. Its judgments are covered by `runtime_boot_smoke.bats` above.
- Playwright e2e, tier 1: `e2e-test` extra stage (`FROM runtime`, built via the build-worker `extra_stages` input, per-PR, no GPU / Isaac / self-hosted runner). Installs Playwright + Chromium at build time and runs `run-in-image.sh` against the served stream-only bundle and signaling snapshots. The `chromium` project runs 6 cases and `chromium-loopback` runs 8.
- runtime 預設啟動指令：`e2e-test` stage 的最後一步（#115）執行 `script/ci/runtime_default_cmd_smoke.sh`，把 `runtime` stage 的 `ENTRYPOINT` + `CMD` 從 Dockerfile 讀出、以 image 自己的 ENV 照 Docker 的方式執行，要求 `SERVE_PORT` 回 200 且內容就是 `/app/stream-only/dist/index.html`。它是 stage gate，不計入上面的數字；它的判別力由 `runtime_default_cmd.bats` 在 `devel-test` 證明。本機用 `just docker build e2e-test` 跑。這個 stage gate 只用 image 自己的 ENV 執行 image 自己的 CMD；compose 部署路徑由 #136 的 `runtime-boot` job 透過 `script/ci/runtime_boot_smoke.sh` 涵蓋（見上方「runtime boot as deployed」條目）：它斷言 `env_file` 覆寫 image ENV、`init`（serve 是 init 的直接子行程）與 `RestartCount == 0`；`network_mode`、`ipc`、volume、`privileged` 與 `restart: unless-stopped` 只是該測試啟動時帶著的設定，腳本沒有逐項斷言。CMD 漏掉 `exec` 時，只有 `runtime-boot` 實際透過 compose 啟動容器的測試能抓到這個執行時問題，該測試透過 `script/ci/serve_parentage.sh` 檢查程序樹，並確認容器收到 SIGTERM 後能如期結束。`omniverse_web_viewer_env.bats` 只檢查 Dockerfile 文字。本機執行 `./script/build.sh runtime-test` 會回傳 `no such service: runtime-test`（`runtime-test` 只在 CI 執行）。
- Playwright e2e, tier B: the `tier-b-visual-e2e` job in `.github/workflows/main.yaml` -- `runs-on: [self-hosted, gpu, vram-gb-2]` (measured peak 1593 MiB, #174), **every tag push and every manual publish** (#70), every push to `main`, every merge queue entry that changes anything other than documentation (selected by the `changes` job, `script/ci/changed_scope.py`; #109), plus a `workflow_dispatch` opt-in input (#106, aligned with isaac#434). It does not run on `pull_request` (#142): it is an org tier-4 system integration test (ycpss91255-lab/.github#55 / #56), and the merge queue already keeps a broken picture out of `main`. There is no nightly `schedule`: Tier B was red every night for two months with nobody acting on it (#104). A `gate` job (`script/ci/gate_result.py`) summarises a PR's selected jobs and is the merge queue's only required check (#109); it is not a release gate -- nothing needs it. The concurrency group is per ref, so a tag's pending Tier B can no longer be evicted by another run. On the release path it is a hard `needs` of `call-release` and of `publish-image`, with no override, no `continue-on-error` and no status-function escape: if it does not report `success`, the Release is not cut and the image is not pushed, and an unavailable GPU runner therefore blocks the release rather than being waved through. That wiring is no longer only asserted in prose -- `release_gate_workflow.bats` drives `script/ci/check_release_gates.py` over the workflow and fails when any of it is removed, at JOB level (needs, conditions, runner, continue-on-error), at STEP level (a gate job whose work step is skipped still reports `success`, which is all a `needs` can see), and over a DERIVED set of publishing jobs rather than a list of names, so a new job that pushes an image cannot sidestep the gate by not being on the list. Its limits are stated in one canonical place, the `WHAT THIS CANNOT SEE` header of `script/ci/check_release_gates.py`; the release_gate_workflow.bats section above points at it rather than restating it. A `concurrency` group serialises it and never cancels mid-teardown, so a tag pushed while the nightly run is in flight queues behind it. `script/ci/tier_b_visual_e2e.sh` boots the producer with `--shm-size=2g` (required: Kit boots fine on the default 64 MB `/dev/shm`, but the media pipeline allocates on client ATTACH, so a small one is invisible to any check that stops at "the port is up"; same root cause isaac#233 records. It replaced `--ipc=host`, which shares the host's `/dev/shm` and collided on carb's PID-named shared memory, #103), waits for the producer's own `[PRODUCER] empty lit stage streaming` scene-ready marker (NOT `Streaming server started.`, which fires ~11 s earlier, before the scene exists -- "the port is listening" is not "streaming works", the reusable lesson of isaac#233), then runs the SAME `e2e-test` image at container runtime (it is `FROM runtime`, so one container is both the viewer and the browser) via `run-tier-b.sh`. Isolation, per #48's acceptance criterion and the isaac#237 / #239 / #240 / #241 incident class: every container is named `owv-tierb-<instance>-*` and the teardown refuses any name outside that prefix and removes only those two names (no compose project, no `down --remove-orphans`), the producer runs in its own network namespace with no published port and the viewer joins it (`--network container:<producer>`, still dialing loopback), so the serve/signaling ports (fixed 5399/49399) cannot collide with anything else on the host (#167), and nothing touches a compose project or a shared name. The browser container runs `--rm`; the producer deliberately does not, so its log survives for diagnosis and is saved before the container is removed. Evidence (frame PNG, luma stats, browser trace, producer log, `headed-tier-b-window.png`, `headed-tier-b-window-status.png`, `headed-tier-b-window-status.json`, `headed-tier-b-frame-stats.json`, `headed-tier-b-first-frame.json`, `tier-b-first-frame.json`, `tier-b-webrtc-stats.json`; `run-tier-b.sh` runs the diagnostic headed Chromium project under Xvfb first, capturing the whole Xvfb screen, then the gating headless Chromium project) uploads on acceptance success, failure, or cancellation, with `include-hidden-files: true` so the upload includes `.tier-b-artifacts` (owv#282). The acceptance step carries its own `timeout-minutes` inside the job's budget so an overrun is a step failure rather than a job cancellation, because `if: failure()` does not run in a cancelled job and the next run's pre-checkout step deletes `.tier-b-artifacts`. The producer is NVIDIA's official Isaac Sim image with this repo's scene bind-mounted read-only and run as the entrypoint through `/isaac-sim/python.sh` (#103), as the image's own user, with `ACCEPT_EULA=Y` and no `PRIVACY_CONSENT`. The boot wait is two phases since #147, each budgeted from its own start: container -> the scene's start line `[PRODUCER] scene script started`, printed before it imports Isaac Sim (`TIER_B_KIT_START_TIMEOUT`, 180 s), and that line -> the scene's ready line (`TIER_B_SCENE_READY_TIMEOUT`, 720 s), under the unchanged 900 s `TIER_B_BOOT_TIMEOUT` as the backstop; a timeout names the phase, and budgets are read as decimal seconds even with a leading zero. Every run ends with `boot phases: container=... kit_start=... stream_server=... app_ready=... scene_ready=... first_frame=... total=...` (also `boot-phases.txt` in the evidence), read by `script/ci/tier_b_boot_phases.sh` from the producer's `docker logs --timestamps` (saved as `producer.log`; `app_ready` is the scene's `[PRODUCER] SimulationApp started`, which splits Kit's own boot from building the scene, and `stream_server` is Kit's own line, `n/a` when the console does not show it) and the spec's `[tier-b] first frame at <ISO>` line (saved with the rest of the viewer output as `viewer.log`); on GitHub Actions the timestamped producer log is also printed into the job log inside `::group::`, on success too.
