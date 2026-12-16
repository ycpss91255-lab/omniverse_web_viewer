# omniverse_web_viewer

**[English](../README.md)** | **[繁體中文](README.zh-TW.md)** | **[简体中文](README.zh-CN.md)** | **[日本語](README.ja.md)**

通用、与 Kit 解耦的浏览器 WebRTC 查看器 sidecar，用于 Omniverse Kit 串流应用程序（Isaac Sim、USD Viewer 等）。镜像构建于 [`ycpss91255-lab/base`](https://github.com/ycpss91255-lab/base) 之上，启动时提供静态应用：

- **`stream-only`** — 我们自家的全屏自动连接应用，构建于 `stream-core` 包之上。直接进入串流、无需点击；专为 Isaac Sim 与任何无头串流消费端设计。

镜像仅提供静态页面；浏览器 JS 直接连接到 Kit 应用的 WebRTC 信令/媒体端口。本容器不需要 GPU。

## 运作原理

```
Browser (Chrome/Chromium)
  -> http://<host-ip>:<SERVE_PORT>       (this container — a served static app)
  -> ws://<host-ip>:<SIGNALING_PORT>     (browser JS -> Isaac Sim WebRTC signaling)
  -> udp://<host-ip>:<MEDIA_PORT>        (WebRTC media stream)
  -> Omniverse Kit streaming app         (e.g. Isaac Sim stream)
```

查看器采用分层设计：`stream-core` 是唯一接触 NVIDIA 串流库的代码；应用仅负责呈现；镜像层负责提供服务与启动时的配置注入。entrypoint 固定提供 `/app/stream-only/dist`，没有应用选择器（owv#154）。

## 前置条件

- 已启用 NVCF livestream 的 Omniverse Kit 应用程序（例如 Isaac Sim `stream` 阶段）
- Chrome 或 Chromium（Firefox 与 Omniverse WebRTC 不兼容）
- Docker
- 支持的 image 架构：`linux/amd64`、`linux/arm64`

## 快速开始

可部署的阶段是精简的 `runtime` 镜像（仅含已构建的 dist 与 `serve`，无工具链）。

```bash
# 1. Build (one-time)
just docker build

# 2. Run the lean runtime (default: 127.0.0.1:49100, serve on 5173)
just docker run -t runtime -d

# 3. Open Chrome -> http://<host-ip>:5173
#    stream-only (default): auto-connects into the full-screen stream, no click
```

如需覆盖默认的主机 IP 或端口，请编辑 `setup.toml`：

```toml
[environment]
env_1 = "SIGNALING_SERVER=<host-ip>"
env_2 = "SIGNALING_PORT=49100"
env_3 = "SERVE_PORT=5173"
env_4 = "MEDIA_PORT="
env_5 = "SIGNALING_PROTOCOL=ws"
```

`MEDIA_PORT` 留空时会通过 SDP 协商媒体端口，填入 1 到 65535 且不带前导零的整数即可固定媒体端口。

`env_N = KEY=VALUE` 是语法，不是排版风格：`setup.sh` 只收集以 `env_` 开头的
键，这个 section 里不是这个形状的键会被**静默丢弃，且 exit 0、没有任何警告**。
写成 `SIGNALING_SERVER = <host-ip>`（这份文档有四个版本都是这样教的）时，
`apply` 会成功、`compose.yaml` 里什么都没有，viewer 静静地连向 `127.0.0.1`、
返回 HTTP 200，而画面永远不会出现。

然后运行 `./script/setup.sh apply` 以重新生成 `compose.yaml`。

## 搭配 isaac 使用

在 isaac 的本地仓库中执行：

```bash
just docker build -t stream
just run stream
```

在浏览器中打开 `Viewer:` 那一行显示的地址。

默认的 OWV 版本由 isaac 固定。可通过 `OWV_IMAGE` 为单次运行指定其他查看器镜像，例如验证候选版本时，请将下方示例标签换成要测试的标签。

```bash
OWV_IMAGE=ghcr.io/ycpss91255-lab/omniverse_web_viewer:1.2.3-rc1 just run stream
```

将 `SIGNALING_SERVER` 设为浏览器可连接的地址。搭配 isaac 使用时，请将 `SIGNALING_PORT` 设为其 `livestream.ports.signal` 的值。

[isaac docs](https://github.com/ycpss91255-lab/isaac#stream-viewer)

## 发布的镜像

每个 git tag 都会在同一次 CI run、以同一个 commit，同时发布 GitHub Release **和**对应的容器镜像，两者永远成对存在 — 拿到镜像可以回溯它的 release，拿到 release 也能找到它的镜像：

```
ghcr.io/ycpss91255-lab/omniverse_web_viewer:<version>
```

> **路径变更（2026-11-22）：** GitHub 组织已由 `ycpss91255-docker` 改名为 `ycpss91255-lab`。镜像新路径为 `ghcr.io/ycpss91255-lab/omniverse_web_viewer`，旧的 `ghcr.io/ycpss91255-docker/...` 已无法拉取，请更新已有的固定引用。

镜像的 tag 就是 release 版本号去掉开头的 `v`。这个值由 CI 从 git tag 推导得出，不是人工填写，release 与镜像因此不可能对不上：

| Git tag | 镜像 |
|---------|------|
| `v0.3.0` | `ghcr.io/ycpss91255-lab/omniverse_web_viewer:0.3.0` |
| `v0.3.0-rc1` | `ghcr.io/ycpss91255-lab/omniverse_web_viewer:0.3.0-rc1` |

Release candidate 同样会发布：正式 tag 出来之前，真正被验证的就是 rc。

发布**只在 tag 时发生**（外加维护者手动触发的重新发布通道）。Pull request 或 `main` push 都不会发布任何东西。刻意不提供 `:latest`：请锁定版本号，才不会被之后的 release 或某个 rc 悄悄替换掉正在运行的东西。

发布的是精简的 `runtime` stage，架构为 `linux/amd64`（CI 唯一会构建并把关的平台）。其他架构请用 `just docker build` 在本机自行构建。

```bash
docker run --rm -d --name owv \
  -e SIGNALING_SERVER=<host-ip> \
  -e SIGNALING_PORT=49100 \
  -p 5173:5173 \
  ghcr.io/ycpss91255-lab/omniverse_web_viewer:<version>
```

然后用 Chrome 打开 `http://<host-ip>:5173`。可调参数即下方环境变量表所列。

## 环境变量

| 变量 | 默认值 | 用途 |
|------|--------|------|
| `SIGNALING_SERVER` | `127.0.0.1` | WebRTC 信令的主机 IP |
| `SIGNALING_PORT` | `49100` | WebRTC 信令端口（必须与 Kit 应用的 `--/app/livestream/port` 一致）。搭配 isaac 使用时，请采用其 `livestream.ports.signal` 设置。 |
| `SIGNALING_PROTOCOL` | `ws` | WebRTC 信令协议。仅接受 `ws` 或 `wss`。主机名由终止 TLS 的反向代理提供服务时，请设为 `wss`。不接受空值。 |
| `MEDIA_PORT` | null（协商） | WebRTC 媒体端口 — 未设置则通过 SDP 协商，设置则固定（D1，仅 `stream-only` 应用适用） |
| `SERVE_PORT` | `5173` | 静态文件服务器监听的端口 |

`SERVE_PORT` 指定固定的监听地址。如果端口已被占用，启动会失败，容器会以非零状态码退出。日志会记录 `EADDRINUSE` 和被占用的端口。服务器不会自动切换端口。

`SIGNALING_SERVER`、`SIGNALING_PORT` 与 `MEDIA_PORT` 是被注入的 sentinel：构建会将每个带有 sentinel 的 chunk 保存为 `*.js.tmpl`，entrypoint 在每次启动时重新渲染 `*.js.tmpl -> *.js`（具幂等性 — 重启或值变更会在下次启动被采用）。校验即是转义处理：无效值会让容器失败（`exit 1`），而非烤进损坏的 JS。会被拒绝的有：`SIGNALING_SERVER` 含 `A-Za-z0-9.-` 以外的字符；`SIGNALING_PORT`、`MEDIA_PORT` 任一不是「1..65535 且不带前导零」的整数 — 因此 `80x`、`0`、`99999`、`049100` 都会失败。前导零这一条并非吹毛求疵：端口 sentinel 是不带引号代入的，`049100` 会渲染成裸的 `049100` token，在 strict mode 是 `SyntaxError`，容器启动正常但查看器一片黑。`SERVE_PORT` 只在有设置时才校验。未设置时会跳过校验，显式设为空值时会被拒绝。`example` stage 使用 `EXAMPLE_PORT`。有效的 `SERVE_PORT` 可以是单纯的端口号或 `serve -l` 的 endpoint — `SERVE_PORT=tcp://127.0.0.1:5173` 只绑 loopback，这是唯一能让查看器不监听所有网卡的方式。支持的形式正好两种：`<port>` 与 `tcp://<host>:<port>`。`serve -l` 另外还列了两种，两种都是「指名拒绝」而非漏掉：UNIX domain socket（`unix:/path/to/socket.sock`）没有任何本容器的消费方能寻址得到（浏览器打的是 URL，镜像自身的 serve 冒烟与两个 e2e runner 都是 curl `http://127.0.0.1:<port>`），而 Windows 具名管道（`pipe:\\.\pipe\Name`）在发布的 linux/amd64 镜像里根本不可能存在。媒体 sentinel 仅存在于 `stream-only` bundle（其 `streamTarget.json`）。已提供服务的 bundle 只以该次渲染为目标来源：`?server=`/`?port=`/`?media=` query string 仅是 `npm run dev` 的便利功能，build 出来的 bundle 会忽略它，因此无法用一条链接把运行中的 viewer 指向别的主机。

单独使用 Compose 时，请在 `setup.toml` 的 `[environment]` 表中设置 `SIGNALING_SERVER`、`SIGNALING_PORT`、`MEDIA_PORT` 和 `SERVE_PORT`。生成的 `.env` 文件会将这些环境变量传给 Compose。

## 多实例

查看器是 sidecar：可独立嵌入的单元，每个实例一个客户端。若要在同一页显示多个串流，请将查看器嵌入 N 次 — 每个实例运行自己的查看器、连接到自己的 Kit 实例，并通过 `.env` 取得自己的端口。例如一个消费端仪表盘就是 N 个 `<iframe>`，各自指向不同实例、各自一条连接。它不会将多个客户端多路复用到同一个 Kit 实例上，也不会将单一串流拆成多个视角（后者由 Kit 端产生）。

每实例的端口递送也走 `.env` 机制：每个实例的 `SIGNALING_PORT` / `MEDIA_PORT` / `SERVE_PORT` 来自该实例的 `.env` 文件（例如 `config/instances/<name>.env`），让每个查看器确定性地对准自己的端口。

## 兼容性

| Kit 应用程序 | 版本 | 是否支持？ |
|-------------|------|-----------|
| Isaac Sim | 6.2.0.1 | 是（owv CI Tier B 使用按 digest 固定的镜像验证） |
| USD Composer | Kit 107.3.1+ | 是 |
| USD Viewer (kit-app-template) | Kit 107.3.1+ | 是（原本即为此设计） |
| 任何启用 NVCF livestream 的自定义 Kit 应用 | Kit 107.3.1+ | 是 |

## 已知限制

- 每个 Kit 实例仅支持一个交互式客户端（第二个连接将被拒绝）（owv CI unverified，尚未由 owv CI 验证）
- Firefox 不兼容 — 必须使用 Chrome/Chromium（owv CI unverified，尚未由 owv CI 验证）

## 示例

- 可嵌入的串流 demo 站台 — [`examples/embedded-site-demo/`](../examples/embedded-site-demo/README.md)

## 故障排查

- **连接被拒绝 / 画面串流始终不出现** — 检查 `SIGNALING_SERVER` / `SIGNALING_PORT` 是否指向正在运行的 Kit 应用，以及该 Kit 应用是否已启用 NVCF livestream。从远程浏览器连接时，请将 `SIGNALING_SERVER` 设为浏览器可连接的 Kit 主机地址。搭配 isaac 使用时，请确认信令端口与其 `livestream.ports.signal` 一致。在 `stream-only` 模式下，查看器尝试连接期间显示 `connecting to <server>:<port>...` — 它不会声称串流已经成功，因为在第一帧渲染出来之前根本无从得知；若约 20 秒后仍没有画面，消息会变成 `no video from the source -- it never started. Check that it is running, then reload.`。若生产端稍后才启动，只要真正的帧开始送达，该消息就会自行消失：查看器在后台仍持续重试 session 启动，而已渲染的帧优先于查看器自己此前作出的判断 — 这种情况无需刷新页面。而且只要帧持续送达，这些后台重试就会保持安静：正在播放的画面优先于重试所声称的任何内容，读出区不会被重新绘制到一个正常工作的串流之上。
- **画面在会话中途冻结，并显示 `stream stopped -- waiting for frames to resume...` 或 `stream ended -- the source is gone`**（仅 `stream-only`）— 串流开始后 Kit 生产端消失了。查看器会从串流库得知，若串流库没有任何通知，也会直接从画面本身判断：约 5 秒没有新帧就足以判定。前者表示查看器正在等待画面是否恢复；系统不会自动替你重新连接，若约 15 秒内没有新帧，将升级为后者的终止消息。待 Kit 应用恢复后刷新页面，通常才是获得新串流的方式；但只要帧真的重新开始送达，该消息就会自行消失，而不会压在正常播放的画面上。请检查串流主机上的 Kit 进程。
- **容器启动后立即退出** — entrypoint 在渲染前会校验配置，无效值会被拒绝并打印错误信息，而不是启动一个损坏的查看器。会被拒绝的有：`SIGNALING_PORT`、`MEDIA_PORT` 不是「1..65535 且不带前导零」的整数 — `80x`、`0`、`99999`、`049100`、`123456` 都会失败；显式设为空值的 `SERVE_PORT`，或`SERVE_PORT` 既不是这样的整数、也不是端口部分同样合规的 `tcp://<host>:<port>` endpoint（`serve -l` 其余两种形式 `unix:` / `pipe:` 会被指名拒绝）；或含非法字符的 `SIGNALING_SERVER`。请根据错误信息修正对应的环境变量。
- **打开浏览器控制台**（F12）— WebRTC 连接错误会记录在那里。

## 冒烟测试

详情请参阅 [TEST.md](test/TEST.md)。

CI 强制检查测试收集数量的下限。`test/test-floor.json` 设置各套件的最低测试数。如果套件收集到的测试数低于下限，或声明的测试文件缺失，`script/ci/check_test_floor.py` 会使该 stage 的构建失败。`example` stage 汇总 `devel-test`、`stream-only-build` 和 `e2e-test` 的验证记录。托管 CI 会运行 Bats、Node 和两个托管的 Playwright 项目，Tier B 项目仅通过 `--list` 计数。实际运行 Tier B 需要 GPU job。降低下限须单独提交一个 commit 并说明原因（见 [TEST.md](test/TEST.md)）。

除了每个 PR 都会运行的关卡之外，还有一个 `tier-b-visual-e2e` job 运行在自建的 GPU runner 上 — merge queue 里改到文档以外内容的每一笔（`main` 一律经过 merge queue 合并，#109）、每次 push 到 `main`、每个 tag 都会运行，PR 上不运行（属于 org 第 4 层系统集成测试，#142）；没有每晚排程（#106）：它会启动真正的 Kit 流媒体来源，并先在 Xvfb 下以有头模式 Chromium 运行诊断（截取整个窗口），再以无头模式 Chromium 运行验收，验证 `stream-only` 查看器确实有画面 — `RTCPeerConnection` 进入 connected、收到 remote track、`videoWidth > 0`，并且抽样的帧不是全黑 — 让「有画面」这件事由 CI 证明，而不是靠人盯着页面看。 也可以通过 `workflow_dispatch` 设置 `run_tier_b=true`，按需运行 Tier B。这个 job 在成功、失败或取消时都会上传 `tier-b-visual-e2e-evidence`（含 `tier-b-frame.png`、`tier-b-frame-stats.json`、`headed-tier-b-window.png`、`headed-tier-b-window-status.png`、`headed-tier-b-window-status.json`、`headed-tier-b-frame-stats.json`、`headed-tier-b-first-frame.json`、`tier-b-first-frame.json` 和日志），因此即使测试通过，也能在 Actions 运行记录中查看实际帧。对于 merge queue 中的条目，另一个由 GitHub 托管的 `tier-b-pr-evidence` job 会在 PR 中发布繁体中文（zh-TW）评论，附上判定结果、帧尺寸、`meanLuma`、`brightFraction`、`patchFraction`，以及 artifact 和运行记录的链接；这个 job 独立于 `gate` 和发布流程，失败不会阻塞流程。

这个 job 同时也是发布关卡：任何版本都必须在该 commit 上通过它才能发布，没有 override、没有 `continue-on-error`，因此 GPU runner 不可用时发布会被挡下而不是放行。这套接线本身也在测试覆盖范围内 — `release_gate_workflow.bats` 会读取 `.github/workflows/main.yaml`，只要关卡的 `if:` / `needs:` 结构被拿掉就会失败；而且它会对「只删掉该项性质」的工作流副本再跑一次检查器，证明每条断言真的会红。 这个检查涵盖 job 层级、step 层级，以及从文件本身推导出来的「会发布东西的 job」集合，而不是一份写死的名单；对两个「工作内容就是单一 driver」的 job（`tier-b-visual-e2e`、`verify-tag-shape`），它会断言那道命令原样、无条件执行，且该 job 内不得有第二个以其他写法调用同一支脚本的 step —— 因为 gate job 即使跑起来什么都没做，仍然回报 `success`，而那正是 `needs:` 唯一看得到的东西。这道 pin 绑的是「这道命令真的被执行」而不是「这串字出现过」：调用 driver 的 step 不得带 `shell:`、`working-directory:`、`env:`，那两个 job 与 workflow 层级也不得有 `defaults.run` —— 因为 `shell: cat {0}` 会把被 pin 的命令打印出来而不是执行它，`TIER_B_*` 变量则决定它去看哪个 image，两者都不会动到 reviewer 读的那一行。另外 `devel-test` stage 现在复制整个 `.github/workflows/` 目录而不是指名单一文件，并有一个 case 断言目录里到底有哪些文件，所以「新增第二个会发布的 workflow」是一个红掉的测试而不是一片安静；检查器本身仍然只读它被指定的那一份 workflow。而且它是把 workflow 当成 YAML 解析，不是拿文本去比对 pattern：`script/ci/check_release_gates.py` 用真正的 parser 读取 `.github/workflows/main.yaml`，因为先前两版基于文本比对的实现都被 review 绕了过去；表达式比对也改成不分大小写，因为 `if: ALWAYS()` 曾经把只比对小写的版本整个绕了过去。它刻意只做一道窄关卡：它看不到什么的完整权威清单放在 `script/ci/check_release_gates.py` 的文件头，只保留那一份，不在这里重述。

`script/ci/required_checks.json` 抄录了 main 的 merge queue ruleset（28318076）要求的 `gate`，以及 tag ruleset（22380777）要求的 `call-docker-build / docker-build`。`required_check_name.bats` 通过 `script/ci/check_required_checks.py` 离线比对 workflow 中显式指定的 `gate` job 名称与该 JSON。检查不会读取 GitHub 上生效的 ruleset，因此任一 ruleset 的 required check 有变更时，都必须同步更新 JSON。Tag ruleset 刻意保留 `call-docker-build / docker-build`，直接要求 reusable workflow 的 build check。如果 tag 改用 `gate`，就会要求包含 GPU job 的汇总检查。内层的 `docker-build` 无法离线验证。

同一个 job 现在**每次推 tag 也会运行**，而且 GitHub Release 与 GHCR image 都以它作为前置关卡：没有为该 commit 验证过画面，就不会发布任何版本。这里刻意没有保留任何强制放行的开关 — GPU runner 不可用时，release 会被拦下来，而不是在未验证的情况下发布。

另外还有一个 `runtime-boot` job（hosted runner，不需要 GPU，运行范围与 build 相同：改到文档以外内容的 PR、merge queue 的每一笔、push 到 `main`、每个 tag），按部署方式启动 `runtime`：用 repo 出货的 `setup.toml` 运行 `setup.sh`，再以本次专属的 compose project 执行 `run.sh -t runtime -d`（#136）。它只构建一次镜像，移除第一个容器后重新应用配置并启动第二次。两次都确认容器收到配置中的 `MEDIA_PORT`，且 bundle 第一次将空值渲染为裸 `null`，第二次渲染为数字 `47998`。每次都要求容器保持 `running` 且 `RestartCount` 为 0、`SERVE_PORT` 返回所选 app 的 `index.html`、`[environment]` 的每个值原样出现在容器内、发送 `SIGTERM` 后会结束，最后一律清理。build 阶段的 smoke 从不启动 compose service，所以像 `SERVE_PORT=` 空值这种 `setup.toml` 写错，以前 CI 照样是绿的、部署出去的容器却一直重启。Release 与 image 也以这个 job 为前提。本地运行：`bash script/ci/runtime_boot_smoke.sh`（`SERVE_PORT` 上已经有服务在响应时会拒绝启动）。`--print-expected-env` 参数打印的是 repo 出货的 `setup.toml` 的值，CI 比对的则是临时覆盖后的值。`script/ci/serve_parentage.sh` 检查 `serve` 是 init 的直接子进程（丢了 `exec` 会多一层 shell，HTTP 却照样返回 200）。

在具备 GPU 的主机上也可以在本地运行同一套验收：

```bash
just docker build -t e2e-test        # 查看器 + 浏览器打包在同一个 image
bash script/ci/tier_b_visual_e2e.sh  # 启动来源端，驱动浏览器
```

它使用带 instance 编号的容器名称，并且会先探测端口是否空闲，因此不会干扰同一台主机上正在运行的开发或演示环境。

## 许可证

[Apache-2.0](../LICENSE)
