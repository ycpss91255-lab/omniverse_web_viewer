# omniverse_web_viewer

**[English](README.md)** | **[繁體中文](doc/README.zh-TW.md)** | **[简体中文](doc/README.zh-CN.md)** | **[日本語](doc/README.ja.md)**

A generic, Kit-agnostic browser-based WebRTC viewer sidecar for Omniverse Kit streaming applications (Isaac Sim, USD Viewer, etc.). Built on [`ycpss91255-lab/base`](https://github.com/ycpss91255-lab/base), the image serves a static app:

- **`stream-only`** — our own full-screen, auto-connect app built over the `stream-core` package. Boots straight into the stream with no click; intended for Isaac Sim and any headless stream consumer.

The image only ships static pages; browser JS connects directly to the Kit app's WebRTC signaling/media ports. No GPU is needed in this container.

## How it works

```
Browser (Chrome/Chromium)
  -> http://<host-ip>:<SERVE_PORT>       (this container — a served static app)
  -> ws://<host-ip>:<SIGNALING_PORT>     (browser JS -> Isaac Sim WebRTC signaling)
  -> udp://<host-ip>:<MEDIA_PORT>        (WebRTC media stream)
  -> Omniverse Kit streaming app         (e.g. Isaac Sim stream)
```

The viewer is layered: `stream-core` is the only code that touches the NVIDIA streaming library; the apps own presentation only; the image layer owns serving plus boot-time config injection. The entrypoint always serves `/app/stream-only/dist`; there is no app selector (owv#154).

## Prerequisites

- An Omniverse Kit application running with NVCF livestream enabled (e.g. Isaac Sim `stream` stage)
- Chrome or Chromium (Firefox incompatible with Omniverse WebRTC)
- Docker
- Supported image architectures: `linux/amd64`, `linux/arm64`

## Quick Start

The deployable stage is the lean `runtime` image (built dists + `serve` only, no toolchain).

```bash
# 1. Build (one-time)
just docker build

# 2. Run the lean runtime (default: 127.0.0.1:49100, serve on 5173)
just docker run -t runtime -d

# 3. Open Chrome -> http://<host-ip>:5173
#    stream-only (default): auto-connects into the full-screen stream, no click
```

To override the default host IP or ports, edit `setup.toml`:

```toml
[environment]
env_1 = "SIGNALING_SERVER=<host-ip>"
env_2 = "SIGNALING_PORT=49100"
env_3 = "SERVE_PORT=5173"
env_4 = "MEDIA_PORT="
env_5 = "SIGNALING_PROTOCOL=ws"
```

Leave `MEDIA_PORT` empty to negotiate the media port via SDP, or set it to an integer from 1 to 65535 without leading zeros to pin the port.

The `env_N = KEY=VALUE` shape is the grammar, not a style: `setup.sh`
collects only keys beginning `env_`, and a key in this section that does not
is dropped with **no warning and exit 0**. Written as `SIGNALING_SERVER =
<host-ip>` -- which four versions of this file told you to write -- `apply`
succeeds, `compose.yaml` carries nothing, and the viewer silently dials
`127.0.0.1` and serves HTTP 200 with a picture that never arrives.

Then run `./script/setup.sh apply` to regenerate `compose.yaml`.

## Use with isaac

From the isaac checkout, run:

```bash
just docker build -t stream
just run stream
```

Open the URL printed on the `Viewer:` line.

isaac pins the default OWV version. Set `OWV_IMAGE` to override the viewer image for one run, for example to validate a release candidate. Replace the example tag below with the tag you want to test.

```bash
OWV_IMAGE=ghcr.io/ycpss91255-lab/omniverse_web_viewer:1.2.3-rc1 just run stream
```

Set `SIGNALING_SERVER` to the address the browser can reach. When using isaac, match `SIGNALING_PORT` to its `livestream.ports.signal` setting.

[isaac docs](https://github.com/ycpss91255-lab/isaac#stream-viewer)

## Released image

Every git tag publishes a GitHub Release **and** a matching container image, from the same commit in the same CI run, so the two always exist as a pair — given an image you can find its source release, and given a release you can find its image:

```
ghcr.io/ycpss91255-lab/omniverse_web_viewer:<version>
```

> **Path change (2026-11-22):** the GitHub org was renamed from `ycpss91255-docker` to `ycpss91255-lab`. The image now lives at `ghcr.io/ycpss91255-lab/omniverse_web_viewer`; the old `ghcr.io/ycpss91255-docker/...` path is no longer pullable, so update any pinned references.

The image tag is the release version with the leading `v` removed. CI derives it from the git tag; nobody types it in, which is what keeps a release and its image from drifting apart:

| Git tag | Image |
|---------|-------|
| `v0.3.0` | `ghcr.io/ycpss91255-lab/omniverse_web_viewer:0.3.0` |
| `v0.3.0-rc1` | `ghcr.io/ycpss91255-lab/omniverse_web_viewer:0.3.0-rc1` |

Release candidates are published as well, since the rc is what gets verified before the final tag is cut.

Publishing happens **on a tag only** (plus a maintainer-only manual dispatch for a republish). A pull request or a `main` push publishes nothing. There is deliberately no `:latest`: pin a version, so a later release — or an rc — can never silently replace what you are running.

The published image is the lean `runtime` stage, built for `linux/amd64` (the one platform CI builds and gates). For other architectures, build locally with `just docker build`.

```bash
docker run --rm -d --name owv \
  -e SIGNALING_SERVER=<host-ip> \
  -e SIGNALING_PORT=49100 \
  -p 5173:5173 \
  ghcr.io/ycpss91255-lab/omniverse_web_viewer:<version>
```

Then open Chrome at `http://<host-ip>:5173`. The knobs are the environment variables documented below.

## Environment variables

| Variable | Default | Purpose |
|----------|---------|---------|
| `SIGNALING_SERVER` | `127.0.0.1` | Host IP for WebRTC signaling |
| `SIGNALING_PORT` | `49100` | WebRTC signaling port (must match Kit app's `--/app/livestream/port`). With isaac, use its `livestream.ports.signal`. |
| `SIGNALING_PROTOCOL` | `ws` | WebRTC signaling protocol. Accepts only `ws` or `wss`. Set `wss` for a hostname behind a reverse proxy that terminates TLS. Empty values are rejected. |
| `MEDIA_PORT` | null (negotiate) | WebRTC media port — unset negotiates via SDP, set pins it (D1, `stream-only` app only) |
| `SERVE_PORT` | `5173` | Port the static file server listens on |

`SERVE_PORT` sets a fixed listen address. If the port is already in use, startup fails and the container exits with a non-zero status. The log reports `EADDRINUSE` and names the occupied port. The server never switches ports automatically.

`SIGNALING_SERVER`, `SIGNALING_PORT`, and `MEDIA_PORT` are the injected sentinels: the build preserves each sentinel-bearing chunk as a `*.js.tmpl`, and the entrypoint re-renders `*.js.tmpl -> *.js` on every boot (idempotent — a restart or changed value is picked up next start). Validation is the escaping: an invalid value fails the container (`exit 1`) rather than baking malformed JS. Rejected: a `SIGNALING_SERVER` carrying anything outside `A-Za-z0-9.-`; and either `SIGNALING_PORT` or `MEDIA_PORT` that is not an integer 1..65535 written WITHOUT a leading zero — so `80x`, `0`, `99999` and `049100` all fail. The leading-zero rule is not pedantry: the port sentinel is substituted unquoted, so `049100` would render a bare `049100` token, which is a strict-mode `SyntaxError` that black-pages the viewer from a container that started fine. The entrypoint validates `SERVE_PORT` only when it is set and rejects an explicitly empty value. If it is unset, validation is skipped. The `example` stage serves on `EXAMPLE_PORT`. A valid `SERVE_PORT` may be either a bare port or a `serve -l` endpoint — `SERVE_PORT=tcp://127.0.0.1:5173` binds loopback only, which is the only way to stop the viewer listening on every interface. Exactly two forms are supported: `<port>` and `tcp://<host>:<port>`. `serve -l` documents two more, and both are refused by name rather than by accident: a UNIX socket (`unix:/path/to/socket.sock`) cannot be addressed by anything that consumes this container — the browser dials a URL, and the image's own serve smoke and both e2e runners curl `http://127.0.0.1:<port>` — and a Windows named pipe (`pipe:\\.\pipe\Name`) cannot exist in the linux/amd64 image that is published. The media sentinel exists ONLY in the `stream-only` bundle (its `streamTarget.json`). The served bundle takes its target from that render ALONE: a `?server=`/`?port=`/`?media=` query string is a `npm run dev` convenience and is ignored by built bundles, so a link cannot repoint a running viewer at another host.

For standalone Compose, set `SIGNALING_SERVER`, `SIGNALING_PORT`, `MEDIA_PORT`, and `SERVE_PORT` through the `[environment]` table in `setup.toml`. These environment variables are passed to Compose through the generated `.env` file.

## Multi-instance

The viewer is a sidecar: an independently-embeddable unit with one client per instance. To show many streams on one page, embed the viewer N times — each instance runs its own viewer, connects to its own Kit instance, and gets its own ports delivered via `.env`. A consumer dashboard, for example, is N `<iframe>`s, each pointed at a different instance with one connection each. It does not multiplex multiple clients onto one Kit instance, and it does not split a single stream into multiple viewpoints (that is produced on the Kit side).

Per-instance port delivery rides the `.env` mechanism: each instance's `SIGNALING_PORT` / `MEDIA_PORT` / `SERVE_PORT` come from that instance's `.env` file (e.g. `config/instances/<name>.env`), so each viewer targets its own ports deterministically.

## Compatibility

| Kit application | Version | Works? |
|-----------------|---------|--------|
| Isaac Sim | 6.2.0.1 | Yes (validated by owv CI Tier B using a digest-pinned image) |
| USD Composer | Kit 107.3.1+ | Yes |
| USD Viewer (kit-app-template) | Kit 107.3.1+ | Yes (originally designed for this) |
| Any custom Kit app with NVCF livestream | Kit 107.3.1+ | Yes |

## Known limitations

- One interactive client per Kit instance (second connection rejected) (owv CI unverified)
- Firefox incompatible — must use Chrome/Chromium (owv CI unverified)

## Examples

- Embeddable stream demo site -- [`examples/embedded-site-demo/`](examples/embedded-site-demo/README.md)

## Troubleshooting

- **Connection refused / stream never appears** — check `SIGNALING_SERVER` / `SIGNALING_PORT` point at the running Kit app, and that the Kit app has NVCF livestream enabled. For remote browsers, set `SIGNALING_SERVER` to the Kit host address reachable from the browser. With isaac, match the signaling port to `livestream.ports.signal`. In `stream-only` the readout reads `connecting to <server>:<port>...` while the viewer is trying — it never claims a working stream, because until a frame renders there is nothing to claim — and if no picture has arrived after about 20 seconds it becomes `no video from the source -- it never started. Check that it is running, then reload.` If the producer comes up later, that message clears itself the moment real frames arrive: the viewer keeps retrying session start in the background, and a rendered frame outranks the viewer's own earlier verdict — so for that case no reload is needed. Those retries stay silent while frames are arriving, too: a picture that is playing outranks whatever a retry claims, so the readout is never repainted over a working stream.
- **Picture freezes mid-session, with `stream stopped -- waiting for frames to resume...` or `stream ended -- the source is gone`** (`stream-only` only) — the Kit producer went away after the stream had started. The viewer notices either from the streaming library or, if the library stays silent, from the picture itself: about 5 seconds with no new frame is enough. The first message means the viewer is waiting to see whether the picture comes back; nothing is reconnecting on your behalf, so if no frame renders within about 15 seconds it escalates to the second, terminal message. Reloading once the Kit app is back is normally what gets you a new stream; but if frames do start arriving again by any route, that message clears itself rather than sitting on top of a working picture. Check the Kit process on the streaming host.
- **Container exits immediately at startup** — the entrypoint validates config before rendering and rejects an invalid value with an error message instead of booting a broken viewer. Rejected: a `SIGNALING_PORT` or `MEDIA_PORT` that is not an integer 1..65535 written without a leading zero — `80x`, `0`, `99999`, `049100` and `123456` all fail; an explicitly empty `SERVE_PORT` or one that is neither such an integer nor a `tcp://<host>:<port>` endpoint whose port half passes the same rule (the two other `serve -l` forms, `unix:` and `pipe:`, are refused by name); a `SIGNALING_SERVER` with illegal characters. Fix the reported environment variable.
- **Open the browser console** (F12) — WebRTC connection errors are logged there.

## Smoke Tests

See [TEST.md](doc/test/TEST.md) for details.

CI enforces test collection floors. `test/test-floor.json` sets a minimum count per suite, and `script/ci/check_test_floor.py` fails the stage build if a suite collects too few tests or a declared test file is missing. The `example` stage aggregates verification records from `devel-test`, `stream-only-build`, and `e2e-test`. Hosted CI runs Bats, Node, and the two hosted Playwright projects. It counts the Tier B project only via `--list`. Running Tier B requires the GPU job. Lowering a floor requires a separate commit explaining why (see [TEST.md](doc/test/TEST.md)).

On top of the per-PR gates, a `tier-b-visual-e2e` job on a self-hosted GPU runner — run on every merge queue entry that changes anything other than documentation (`main` merges only through the merge queue, #109), on every push to `main` and on every tag, but not on pull requests (an org tier-4 system integration test, #142); there is no nightly schedule (#106) — boots a real Kit producer and asserts, first in headed Chromium under Xvfb (whole-window screenshot for diagnostics) and then in headless Chromium (the gating run), that the `stream-only` viewer really renders a picture — a connected `RTCPeerConnection`, a remote track, `videoWidth > 0` and a sampled frame that is not black — so "there is a picture" is proven by CI instead of by someone looking at the page. You can also run Tier B on demand via `workflow_dispatch` with `run_tier_b=true`. The job uploads `tier-b-visual-e2e-evidence` on success, failure, or cancellation, with `tier-b-frame.png`, `tier-b-frame-stats.json`, `headed-tier-b-window.png`, `headed-tier-b-window-status.png`, `headed-tier-b-window-status.json`, `headed-tier-b-frame-stats.json`, `headed-tier-b-first-frame.json`, `tier-b-first-frame.json`, and logs, so you can view the actual frame in Actions even when the run passes. For merge queue entries, the separate, non-blocking hosted job `tier-b-pr-evidence` runs independently of `gate` and release jobs and posts a Traditional Chinese (zh-TW) PR comment with the verdict, frame size, `meanLuma`, `brightFraction`, `patchFraction`, and links to the artifact and run.

That job is also the release gate: no version publishes without it passing on the commit being released, with no override and no `continue-on-error`, so an unavailable GPU runner blocks the release. That wiring is itself under test — `release_gate_workflow.bats` reads `.github/workflows/main.yaml` and fails when any of the gate's `if:` / `needs:` structure is removed, and it proves each assertion can fail by re-running the checker against a workflow copy with that one property deleted. That check reads job level, step level and a set of publishing jobs derived from the file rather than a list of names; for the two jobs whose work IS one named driver (`tier-b-visual-e2e`, `verify-tag-shape`) it asserts that exact command runs, unconditionally, with nothing else in the job invoking the same script in another spelling — because a gate job that runs but does nothing still reports `success`, and that is all a `needs:` can see. That pin is on the INVOCATION and not on the string: `shell:`, `working-directory:` and `env:` are refused on a step that runs one of those drivers, and `defaults.run` is refused on those jobs and at workflow level, because `shell: cat {0}` PRINTS the pinned command instead of running it and a `TIER_B_*` variable decides what it looks at — neither of which edits the line a reviewer reads. The `devel-test` stage also copies `.github/workflows/` rather than one file by name, and a case asserts exactly which files are in it, so a second workflow that publishes is a red test rather than a silence; the checker itself still reads only the workflow it is given. It reads the workflow as YAML rather than pattern-matching its text (`script/ci/check_release_gates.py` parses `.github/workflows/main.yaml` with a real parser, after a reviewer walked two earlier text-matching versions past their own assertions), and it compares expressions case-INSENSITIVELY, after `if: ALWAYS()` walked a case-sensitive version past the entire invariant. It is deliberately a narrow gate; the canonical list of what it cannot see is the header of `script/ci/check_release_gates.py`, kept there in one place instead of restated here.

The required check contexts from the main merge-queue ruleset (28318076), `gate`, and the tag ruleset (22380777), `call-docker-build / docker-build`, are transcribed in `script/ci/required_checks.json`. The `required_check_name.bats` test runs `script/ci/check_required_checks.py` offline to compare the explicit `gate` job name in the workflow with that JSON. The live rulesets are outside the scope of the check, so update the JSON whenever either ruleset’s required check changes. The tag ruleset intentionally keeps `call-docker-build / docker-build` to require the reusable build check directly. Switching tags to `gate` would require the aggregate check, which includes the GPU job. The inner `docker-build` check cannot be verified offline.

The same job also runs on **every tag push**, and both the GitHub Release and the GHCR image are gated on it: no version is published unless the picture was verified for that exact commit. There is deliberately no override — if the GPU runner is unavailable, the release is blocked rather than published unverified.

A `runtime-boot` job (hosted runner, no GPU, same scope as the build: every PR that changes anything other than documentation, every merge queue entry, every push to `main`, every tag) also starts `runtime` the way it is deployed: the shipped `setup.toml` through `setup.sh`, then `run.sh -t runtime -d` under a compose project of its own (#136). It builds one image and boots it twice, removing the first container before reapplying the configuration. It checks that the container gets the configured `MEDIA_PORT` and that the bundle renders bare `null` for the empty value on the first boot and numeric `47998` on the second. Each boot requires the container to stay `running` with `RestartCount` 0, `SERVE_PORT` to answer with the selected app's `index.html`, every `[environment]` value to arrive in the container unchanged, and `SIGTERM` to stop it; it is always torn down. The build-stage smokes never start the compose service, so a `setup.toml` value such as an empty `SERVE_PORT=` used to stay green while the deployed container restarted forever. The Release and the image are gated on this job too. Locally: `bash script/ci/runtime_boot_smoke.sh` (it refuses to start if something already answers on `SERVE_PORT`). The `--print-expected-env` flag prints the values from the shipped `setup.toml`, while CI compares the temporary override values. `script/ci/serve_parentage.sh` checks that `serve` is a direct child of the init (a lost `exec` leaves a shell in between while HTTP still answers 200).

On a GPU host you can run the same acceptance locally:

```bash
just docker build -t e2e-test        # viewer + browser in one image
bash script/ci/tier_b_visual_e2e.sh  # boots the producer, drives the browser
```

It uses instance-scoped container names and probed-free ports, so it will not disturb a dev or demo stack running on the same host.

## License

[Apache-2.0](LICENSE)
