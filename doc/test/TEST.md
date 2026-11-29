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

Layout follows base ADR-00000012, the tool-first convention as of base v0.42.0: `test/<tool>/<category>/<stage>/` at the multi-tool repo level, where the leaf names the Dockerfile stage the specs are built to run in, so the specs a stage owns are exactly the ones its `COPY` names. Each npm package still carries its own single-tool `test/`, and `test/e2e/` stays flat (one tool, one category, three suites split by Playwright project rather than by directory; its runners resolve self-relatively).

<!-- generated: catalogue sections -->

## test/bats/smoke/devel-test/omniverse_web_viewer_env.bats (56)

Two-app config-injection model (S5): the build preserves sentinel-bearing chunks as `*.js.tmpl` per app dir (`/app/usd-viewer/dist`, `/app/stream-only/dist`); the entrypoint resolves `VIEWER_UI_MODE` (app selector), validates every value, and re-renders ONLY the active app's templates on every boot with 3 seds (`__OWV_SERVER__` / `"__OWV_PORT__"` / `"__OWV_MEDIA_PORT__"`).

| Test | Description |
|------|-------------|
| `entrypoint.sh is installed and executable` | Entrypoint check |
| `bash is available on PATH` | Shell availability |
| `SIGNALING_SERVER env defaults to 127.0.0.1` | Runtime env default |
| `SIGNALING_PORT env defaults to 49100` | Runtime env default |
| `SERVE_PORT env defaults to 5173` | Runtime env default |
| `VIEWER_UI_MODE env defaults to stream-only` | App-selector default (D7) |
| `both app dist dirs exist (devel has both modes)` | `/app/usd-viewer/dist` + `/app/stream-only/dist` both present |
| `usd-viewer build preserves server/port templates, no media sentinel` | Per-app sentinel shape: usd-viewer carries server/port ONLY |
| `stream-only bundle ships the ov-web-rtc chunk, not the renamed 5.x one` | The shipped bundle carries the 6.x library chunk and not the renamed 5.x one -- manifests are declarations, this is the artifact (#98) |
| `stream-only build preserves all three sentinels in templates` | stream-only carries server/port/media (from `streamTarget.json`) |
| `default mode (stream-only) renders defaults + clears sentinels` | Render path: sentinels gone from `*.js`, kept in `*.js.tmpl` |
| `default mode renders ONLY the stream-only dir, not usd-viewer` | Mode isolation -- inactive app untouched |
| `usd-viewer applies SIGNALING_SERVER env override` | Distinctive-IP render proof |
| `usd-viewer applies SIGNALING_PORT env override` | Distinctive-PORT render proof -- every other port assertion used 49100, which is the baked default |
| `VIEWER_UI_MODE=stream-only renders the stream-only dir` | App selector switches the render target |
| `stream-only unset MEDIA_PORT renders literal null (negotiate, D1)` | Media default = null = SDP negotiation |
| `stream-only MEDIA_PORT=47998 pins the media port` | Media knob pinned when set (D1) |
| `re-render is idempotent with changed values (de-one-shot, #17)` | Second render wins, first value gone |
| `host.yaml public_ip takes precedence over env` | `host.yaml` > env > default |
| `host.yaml inline comment is stripped from the value` | `yaml_value` comment handling (#104-class) |
| `host.yaml viewer.ui_mode selects the served app` | App selector via host.yaml |
| `host.yaml public_ip in a FOREIGN section does not win` | `/etc/host.yaml` is shared with other containers by design (isaac#65); an unscoped lookup let a foreign section's `public_ip` silently repoint the viewer, exit 0 and HTTP 200 |
| `host.yaml ui_mode in a FOREIGN section is ignored, not enum-checked` | The same unscoped lookup made a foreign `ui_mode` fail our enum and refuse to boot |
| `a FLAT host.yaml key is refused, not silently ignored` | Scoping the lookup to `network:` / `viewer:` stopped matching column 0, so a flat `public_ip:` went from working to being ignored -- exit 0, HTTP 200, dialling the env default instead of the address in the file. Refused with the section named, not guessed at (exit 1) |
| `a top-level key does not refuse when the section supplies the value` | The refusal must not fire on a properly configured file: `/etc/host.yaml` is SHARED (isaac#65), so a stray top-level key someone else's container reads is ordinary, and our own section still wins |
| `a top-level ui_mode does not block a viewer the env configures` | Only the `public_ip` half of the case above was covered, and the `ui_mode` half was where the refusal over-fired: a missing `viewer:` section is the NORMAL documented state (the mode usually comes from env), so the refusal precondition was met on ordinary correct files and the container would not boot over a key another container owns |
| `a top-level ui_mode is named when nothing else supplies a mode` | The genuine case -- an operator who meant that key for us -- is still TOLD, on stderr, naming the mode actually in effect; it is not enforced, because the built-in default is itself a supported configuration and refusing would block a valid boot too |
| `a top-level ui_mode is not reported when the viewer section supplies it` | The note must not become background noise on a correctly written file |
| `a present-but-incomplete section is described as present, not missing` | Both flat-key messages said "but no `<section>:` section supplying it", which is false when the section exists and simply lacks the key (`viewer:` / `theme: "dark"` / `ui_mode: "x"`). An operator reading "no `viewer:` section" against a file whose first line is `viewer:` learns the message is guesswork; the two cases also want different fixes |
| `the refusal describes a present-but-incomplete section correctly` | `refuse_flat_key` shares the phrasing and predates the warning, so it is corrected in the same change rather than left as the odd one out |
| `a genuinely absent section is still described as absent` | The fix must not have swapped one wrong sentence for another |
| `an empty key inside the section is not reported as a missing key` | `flat_key_reason()` had two branches -- section present, section absent -- for four states. A section that DOES carry our key with an EMPTY value takes the flat-key path (the scoped lookup returns nothing) and was then told the section "does not supply `ui_mode`" about a `ui_mode:` sitting plainly inside it, and told to indent a key that is already indented. Both halves are provably false about the file in front of the operator; the remedy now names the empty key and asks for a value |
| `the refusal names an empty key rather than a missing one` | The same shape on the `public_ip` side reaches the `exit 1` REFUSAL, where the stated reason is the only thing the operator has. It stays a refusal -- an empty `public_ip:` plus a column-0 one is still a file that would otherwise dial an address nobody chose -- but with the true reason, and nothing is rendered from the column-0 key |
| `a section key that is really a scalar is not called a section` | `viewer: "not-a-section"` is a top-level SCALAR, but the presence probe only matched `^viewer:` and so reported it as a section that exists -- and the remedy that follows ("indent it under `viewer:`") produces invalid YAML, a mapping key indented under a scalar value. An operator who does what the message says ends up with a file worse than the one they had |
| `a flat_ui_mode_supplier in the environment invents no host.yaml note` | The supplier variable was never initialised and was read as `${flat_ui_mode_supplier:-}` in a script that is the container ENTRYPOINT, so `docker run -e flat_ui_mode_supplier=...` with NO `/etc/host.yaml` mounted printed a fabricated diagnostic about a file that does not exist, with operator text spliced into the boot log. Behaviour was unaffected -- not a bypass, but a log saying something untrue |
| `an inherited flat_ui_mode_supplier reaches the exec'd command intact` | Initialising the variable stopped the fabricated note, but under the OBVIOUS name. A bare assignment does not create a fresh shell-local: an inherited variable keeps its export attribute, so `docker run -e flat_ui_mode_supplier=x` handed the CMD an EMPTIED variable it had set itself. The entrypoint is the last thing between compose and the workload and must not quietly rewrite the environment it passes on, so the name it works with is now the internal `_flat_ui_mode_supplier` |
| `the flat-ui_mode warning does not rewrite the operator's variable` | The same on the path that actually USES the supplier, which is where an assignment to the obvious name would certainly have fired: the warning is still emitted, still names the real supplier, and the operator's variable reaches the `exec`'d command untouched |
| `an unreadable host.yaml fails the container, not falls back` | awk's failure was swallowed, so a mode-000 / wrong-owner file booted silently on env/defaults and dialled an address nobody chose (exit 1) |
| `entrypoint exports the resolved VIEWER_UI_MODE for the CMD` | Export-before-exec so the CMD serves the resolved dir |
| `non-numeric SIGNALING_PORT is rejected` | Validation (exit 1) |
| `SIGNALING_PORT with a leading zero is rejected` | `049100` renders as the bare token `049100`, a strict-mode SyntaxError -> black page from a container that started fine (exit 1) |
| `out-of-range SIGNALING_PORT is rejected` | 1..65535, same rule MEDIA_PORT always had (exit 1) |
| `invalid VIEWER_UI_MODE is rejected` | Enum validation (exit 1) |
| `non-numeric MEDIA_PORT is rejected` | Optional-knob validation (exit 1) |
| `out-of-range MEDIA_PORT is rejected` | 1..65535 (exit 1) |
| `MEDIA_PORT with a leading zero is rejected` | Same bare-token substitution, same SyntaxError (exit 1) |
| `out-of-range SERVE_PORT is rejected` | `SERVE_PORT=0` would serve the viewer on a port nobody chose (exit 1) |
| `SERVE_PORT accepts a tcp:// listen endpoint` | `serve -l` takes an endpoint, and that is the only way to scope the listen ADDRESS (`tcp://127.0.0.1:5173` binds loopback only) |
| `a malformed tcp:// serve endpoint is rejected` | Host with no port, and a host with a bad port, both fail fast (exit 1) |
| `a unix:/pipe: serve endpoint is refused by name` | `serve --help` documents four endpoint forms; only the two NETWORK ones are supported. A UNIX socket is unreachable by the browser and by every HTTP gate here, a Windows named pipe cannot exist in the published linux/amd64 image, and the message says that instead of reporting a bad integer (exit 1) |
| `SIGNALING_SERVER with shell/sed metacharacters is rejected` | Validation IS the escaping (security) |
| `a flow mapping is not called a scalar` | `viewer: {ui_mode: "stream-only"}` is a real mapping written on one line. Deciding "scalar" from "there is text after the colon" reported it as a section set to a value, which is provably false about the file on the operator's screen -- the exact class of diagnostic these helpers exist to end. It now gets its own true reason and its own true remedy |
| `an anchored section header is not called a scalar` | `viewer: &anchor` with an indented body: a YAML ANCHOR is a node property, not the value, and the section below it is an ordinary block mapping |
| `a tagged section header is not called a scalar` | `viewer: !!map` with an indented body: same, for a TAG |
| `an aliased section header is not called a scalar` | The anchor's direct companion, missed by the round that added anchor handling. `viewer: *v` is an ALIAS: every parser resolves it to the anchored node, so the file is valid and `viewer:` really does supply a mapping. "Set to a value rather than opening a section" is provably false about it, and the remedy that follows describes work already done. What is true is that this line-based reader does not FOLLOW the reference |
| `env: every CMD that serves the bundle execs it (PID 1 gets SIGTERM)` | MEASURED on the published `0.3.0` image: `docker top` shows `sh -c serve ...` as PID 1, `docker kill -s TERM` leaves the container running, and `docker stop` takes 10.2 s ending in SIGKILL. With `exec` the same image stops in 0.24 s, exit 0. Asserts the MECHANISM in `/lint/Dockerfile` (counted both ways, so a fourth CMD without `exec` is red) because the behaviour needs a container lifecycle and nothing in this repo runs one -- bats runs inside an image, `runtime-test` smoke-tests at build time |
## test/bats/smoke/devel-test/example_demo.bats (7)

| Test | Description |
|------|-------------|
| `example: key files exist` | index.html / package.json / main.ts / resolveTarget.js + its test |
| `example: depends on stream-core + the streaming library only` | Exactly 2 runtime deps |
| `example: imports the factory from stream-core (local copy deleted)` | No duplicate `buildStreamConfig` (S3 dedup) |
| `example: streamTarget.json carries all three sentinels` | server/port/media sentinels present |
| `example: resolveTarget unit tests pass (node --test)` | Runs the example's own glue tests in-image |
| `example: onStart does not claim the stream is live (#63)` | `onStart` fires when an ATTEMPT begins and re-fires on every session-start retry, so `streaming <server>:<port>` reports a live stream with nothing connected. Fixed in `apps/stream-only` on 2026-08-14; this second consumer of the same stream-core interface kept the defect for three weeks and was edited again in between, because nothing asserted it. Over the source, not a rendered page: the demo has no browser suite, and the trade is admitted rather than skipped |
| `example: a failed connect is not rendered with String()` | The library rejects with plain objects (`throw{action,status,info:"..."}`), so `String(e)` is `[object Object]` and the only actionable sentence is discarded. Asserts `describeStreamError` is used instead |

## test/bats/smoke/devel-test/readme_operator_claims.bats (4)

The operator-facing claims that MISCONFIGURE THE PRODUCT when they are wrong. Not a doc-sync tool and not a spell check: the four READMEs each told the user to write `SIGNALING_SERVER = <host-ip>` under `[environment]` in `setup.toml`, and the grammar is `env_N = KEY=VALUE` -- base's `setup.sh` collects only keys beginning `env_`, and one that does not is dropped with no warning and exit 0. Reproduced on a scratch copy before this spec was written: with the README's form `./script/setup.sh apply` exits 0 with zero warnings and the generated `compose.yaml` contains no `SIGNALING_SERVER` at all; with the `env_N` form it carries it. An operator following the primary override instruction got a viewer dialling `127.0.0.1`, HTTP 200, and no picture -- indistinguishable from a broken producer. It shipped for four versions because nothing in this repo reads a README. The `devel-test` stage `COPY`s the four READMEs and `setup.toml` to `/doc/`, below the lint RUNs for the same layer-invalidation reason the workflow COPY gives.

| Test | Description |
|------|-------------|
| `readme: the docs and setup.toml are both in the image` | The spec is worthless if its inputs are missing |
| `readme: the [environment] example uses the grammar setup.sh collects` | Every key in the fenced `[environment]` example must be `env_N`; asserts the block was non-empty, so an example that disappears is not a silent pass |
| `readme: every variable the example names exists in setup.toml` | The README cannot name a variable the shipped `setup.toml` does not set |
| `readme: setup.toml's own [environment] keys are all env_N` | The other direction: the file the README points at must itself hold the grammar |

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

## test/bats/smoke/devel-test/tier_b_visual_e2e.bats (20)

Guards the EXIT STATUS of `script/ci/tier_b_visual_e2e.sh`, the Tier B driver. Its header says `Exit 0 = a real browser saw a real, non-black frame`, and the workflow's picture gate believes exactly that -- so exiting 0 without having asserted a picture is the one failure this script may never have. It could: `cleanup()` took `local rc=$?` and ended `exit "${rc}"` while trapped on `EXIT INT TERM`, and on a signal path `$?` is the last COMPLETED command (the boot-wait `sleep 5`, i.e. 0). No GPU, Kit or docker daemon is involved -- a stub `docker` on `PATH` answers just enough for the driver to reach its boot-wait loop and stay there, which is the state under test. The script is copied into the image at `/ci/`.

| Test | Description |
|------|-------------|
| `the producer image is pinned by digest, not by a mutable tag` | The producer runs as root with `--network=host --ipc=host --gpus all` on the persistent GPU runner, and GHCR tags are mutable; the workflow's pull step asks the driver for the reference, so this covers the pull too |
| `SIGTERM exits non-zero, so a killed run cannot claim a picture` | A GitHub step timeout / job cancellation must not be readable as a verified picture (143) |
| `SIGINT exits non-zero, so a killed run cannot claim a picture` | Same for an interrupt (130) |
| `teardown runs exactly once on a signal path` | The signal handler and the EXIT handler used to be the same function, so its own `exit` re-entered it and `producer.log` was written twice |
| `with no python3 on the host, a matching attestation is verified` | The GPU runner host has no python3; a real, matching attestation must still be verified there, inside a container, and exit 0 |
| `with no python3 on the host, a different commit is still rejected` | Moving the verifier into a container must not open the gate: a commit that is not this run's is still refused with no host python3 |
| `with no python3 on the host, a different run is still rejected` | Same for a run that is not this run -- asserted on the verifier's own refusal, since a run that never verified also exits non-zero |
| `with no python3 on the host, a black frame is still rejected` | Same for a degenerate (black) frame, asserted on the verifier's refusal |
| `with no python3 on the host, an unparseable attestation is rejected` | Same for an attestation that is not JSON at all, asserted on the verifier's refusal |
| `a verifier image that cannot be pulled is a failure, not a pass` | The verifier image cannot be pulled (registry down, no network): nothing verified the picture, so the driver must exit non-zero |
| `verifier output with an extra line is not a frame summary` | The summary is what publish-image is handed; a verifier container that exits 0 having printed more than the one summary line must not be read as a picture |
| `verifier output that is not the summary shape is refused` | Same for a verifier container that exits 0 printing something that is not the summary shape at all |
| `the verifier runs offline in a digest-pinned image with the commit and run passed in` | The verifier container is what decides the gate, so it must be the image the driver names (pinned by digest: GHCR/Hub tags are mutable), run offline, and handed the commit and run it binds the attestation to -- an unset GITHUB_SHA reads as "not applicable" to the verifier, so a missing `-e` would silently disable the commit check |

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

## test/bats/smoke/devel-test/verify_tier_b_attestation.bats (30)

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
| `custom threshold raises the bar` | `OWV_MIN_MEAN_LUMA=100` makes a passing frame fail |
| `non-numeric threshold env is refused` | `env_float` rejects junk |
| `valid doc without binding is accepted` | No `GITHUB_SHA` / `GITHUB_RUN_ID` in env |
| `valid doc with correct binding is accepted` | Both bindings match |
| `boundary values at threshold are accepted` | Exactly at threshold passes (>=, not >) |

## test/bats/smoke/devel-test/ci_scope.bats (17)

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
| `scope: a PR with no base or head selects the viewer` | 判斷不出來時寧可多跑一次 GPU |
| `scope: a PR with no changed file selects the viewer` | 同上 |
| `scope: a diff that git cannot compute fails the job` | 失敗要讓 job 失敗，不能輸出一個猜的結果 |
| `gate: every selected job succeeding passes` | |
| `gate: a job skipped by scope passes` | 依範圍被跳過的 job 不能讓 PR 卡住 |
| `gate: a failed or cancelled job fails` | |
| `gate: changes not succeeding fails even when everything else is skipped` | 否則 gate 會在什麼都沒檢查的情況下通過 |
| `gate: a needs list without changes fails` | 沒有人保證範圍判斷真的跑過 |
| `gate: an unknown result fails` | 新的狀態值不能被當成通過 |
| `gate: unreadable or empty needs fail` | |

## test/bats/smoke/devel-test/python_coverage_gate.bats (4)

`script/ci/*.py` 的 Python line coverage 關卡（#85）。關卡本身是 devel-test stage 最後的 RUN（在 `COVERAGE_PROCESS_START` 底下跑一次 bats，再 `coverage report`，低於 `test/coverage-gate/python.coveragerc` 的 `fail_under = 90` 就讓 build 失敗）；這裡測那個 RUN 看不到的接線與分母。rcfile 與 `.pth` hook 都是 devel-test 實際安裝的那一份。

| Test | Description |
|------|-------------|
| `pycov: a plain and an isolated python3 subprocess are both measured` | specs 用子行程跑 CI 腳本，一般與 `-I -B` 兩種叫法都要量得到 |
| `pycov: the startup hook is inert without COVERAGE_PROCESS_START` | 沒設環境變數時不載入 coverage |
| `pycov: the report fails below the threshold` | 門檻是真的：資料不足時 report 以 exit 2 失敗 |
| `pycov: every script under /ci is in the denominator, run or not` | 沒跑到的檔案以 0% 算進分母，不會因為沒人測就消失 |

## test/bats/smoke/devel-test/coverage_gate_wiring.bats (18)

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

## test/bats/smoke/devel-test/release_gate_workflow.bats (194)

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
| `Tier B on a PR without the fork guard is caught` | `[tier-b-pr-runs-only-on-own-branches]` -- Tier B 在持久的 self-hosted GPU host 上執行 PR 分支裡的 Dockerfile 與腳本，fork 來的 PR 不能跑 |
| `Tier B on a PR without the scope selection is caught` | `[tier-b-pr-runs-by-scope]` -- 只改文件的 PR 不能佔用 GPU，選不選由 `changes` job 決定 |
| `a workflow without the merge_group trigger is caught` | `[merge-queue-trigger]` -- 沒有 `merge_group:` 觸發時，queue 等不到 `gate`，排進佇列的 PR 會卡到逾時（#109） |
| `Tier B not running in the merge queue is caught` | `[tier-b-runs-in-merge-queue]` -- `gate` 把被跳過的 Tier B 算成通過，Tier B 在佇列裡不跑時畫面壞掉的變更也會被合進 main（#109） |
| `the merge_group event test with its operands reversed is accepted` | 運算元前後對調的事件判斷是同一件事 |
| `the PR guards with their operands reversed are accepted` | 運算元前後對調是同一個判斷，不能被當成違規（和失敗案例成對） |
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

| `a publisher making the evidence gate one arm of an OR is caught` | `[picture-leaves-evidence]` -- the evidence conjunct was compared by SUBSTRING while the tier-b conjunct beside it was compared structurally, and `has_top_level_or` sees a `||` only at depth 0. One pair of parentheses made the picture evidence one ALTERNATIVE, and `publish-image` carries `!cancelled()`, so a failed evidence gate does not skip it. Executed against the shipped workflow before this case existed: `holds the release invariant`, exit 0 |
| `a publisher requiring the evidence gate only on tags is caught` | Same id, the same shape one level in: a parenthesised alternative that MENTIONS the job without requiring it |
| `an undeclared job on the self-hosted runner is caught in any case` | `[gate-job-runs-only-declared-steps]` -- the check iterated `runs_on_variants()`, which returns a `(variants, problem)` TUPLE, and matched `self-hosted` case-SENSITIVELY in a file whose own `canon_key()` argues that GitHub matches labels case-insensitively. `[Self-Hosted, GPU]` reached the shared runner undeclared |
| `an undeclared job on a mixed-case self-hosted scalar is caught` | Same id, the scalar `runs-on` shape |
| `an undeclared job on an undeterminable runner is caught` | Same id, and the DECISION the tuple bug was making by accident: a runner group names machines listed in a repo setting this file cannot read, so it is refused rather than waved through. The old code refused it only because the remedy text happened to contain the words `self-hosted` |
| `an undeclared job that calls a reusable workflow is accepted` | Acceptance pair for the rule above: a job with a job-level `uses:` declares no `runs-on` at all, and both `call-docker-build` and `call-release` are that shape -- without this exemption the shipped workflow fails its own checker |
| `repointing a declared checkout at another ref is caught` | `[gate-job-runs-only-declared-steps]` -- `with:` was invisible to `step_signature`, so the pinned action stayed byte-identical while what it did changed: `ref:` on the gate job's own checkout replaces the tree the driver is read from. Header item 3(a) named this bypass and said the evidence chain covered it; it does not, because the swapped tree's driver can print a well-shaped attestation and `require_attestation.sh` only checks the shape |
| `dropping a declared checkout's with: is caught` | Same id, the other direction: removing or altering a declared input is as much a change as adding one |

`script/ci/check_release_gates.sh` and `script/ci/check_release_gates.py` are the checker, not counted specs.

<!-- generated: catalogue sections -->

## packages/stream-core/test/ (37, node --test)

The kernel's contract -- the ONLY package touching the NVIDIA streaming library (lazy import; tests run registry-free). The `test` script runs with `--experimental-test-coverage --test-coverage-lines=90` over `src/**` (#85), so a line-coverage drop below 90% fails the build stage that runs it.

- `buildStreamConfig.test.js` (17): valid server+port config shape (DIRECT essentials incl. `remote-video`/`remote-audio` ids), string-port coercion, hostname accept; rejects empty/whitespace/sentinel/metachar server, non-numeric / non-integer / out-of-range port; media-port arg -- omitted when unset/null, pinned when valid int, string coerced, non-integer / out-of-range throw (D1); and the reconnect budget pinned at 6, which under ov-web-rtc 6.x is a real attempt budget spaced by `reconnectDelay` -- the product has to stay inside `TERMINAL_ESCALATION_MS` or the viewer calls the source gone while the library is still retrying (#98).
- `manifest.test.js` (3): the library this package wraps, which nothing asserted before #98 -- `connectStream`'s `_connect` seam keeps the library off the test path so the specs run registry-free, which is the right trade for testing behaviour and exactly why the DECLARATION needs its own check. Peer declared, pinned to a 6.x range, and the renamed 5.x package absent from every dependency field.
- `index.test.js` (2): the barrel the apps import as `stream-core` exports exactly `buildStreamConfig` / `buildStreamProps` / `connectStream` / `describeStreamError`, each the module implementation itself. Node counts only files a test loads, so without this the barrel sat outside the coverage denominator (#85).
- `sources.test.js` (1): imports every `.js` under `src/`, listed off the directory rather than written down. Node's coverage counts only files a test process loads and `--test-coverage-include` filters that set without adding to it, so a new src file that neither the barrel nor a test imports would otherwise be missing from the denominator instead of counting at 0% (#85).
- `connectStream.test.js` (4): `buildStreamProps` defaults all 5 lifecycle handlers to no-ops, preserves config fields, caller handler wins; `connectStream` hands the assembled cfg to an injected connector without loading `@nvidia`.
- `describeStreamError.test.js` (10): the renderer for a failed connect. The shapes are read out of the shipped bundle, not invented -- twenty-two `throw{action,status,info:"..."}` sites (re-counted against 6.8.2 under #98, up from 18 in 5.6.0; 6.x also throws real `Error`s in 10 places, which makes the `message` case a live path) where `info` holds the only actionable sentence, which `String(e)` flattened to `[object Object]`. Covers: `info` surfaced whole (including multi-line), `Error.message`, a bare string, `message` as fallback, an object with neither serialised rather than stringified, a non-string `info` serialised, `null`/`undefined` given a stable sentence, a circular object, and a throwing getter -- the last two because this runs inside a `.catch()` on the boot path, so a renderer that throws leaves the viewer with no message at all

## apps/stream-only/test/ (68, node --test)

- `manifest.test.js` (3): stream-core declares the streaming library as a PEER, so this app is what installs it and a correct stream-core manifest is not sufficient alone. The library declared, the renamed 5.x package absent, and the installed major matching stream-core's peer major -- asserted as a pair, because asserting each side separately lets them drift (#98).
- `resolveTarget.test.js` (8): target fallback (entrypoint-substituted values), `?server=&port=` override, `?media=` override, unsubstituted media sentinel -> null, missing/empty media -> null, server sentinel passes through (rejected downstream by `buildStreamConfig`), and the two that describe the PUBLISHED bundle: the query override is ignored when the caller does not opt in, and an explicit `false` is the same as omitting it. The override is a `npm run dev` convenience -- `main.ts` passes `import.meta.env.DEV`, which `vite build` replaces with `false` -- so a URL cannot repoint a shipped viewer (and, with `nativeTouchEvents`, take its user's input with it).
- `streamStatus.test.js` (57): the `#stream-status` show/hide controller (#53), the producer-loss transitions (#56), the locally derived terminal state (#58), the honest recoverable wording (#60, re-derived for 6.x in #98), the media-driven loss detection (#62), the bounded connect attempt (#63), the latch that outranks claims but not observation (#73) and the same rule applied to the live state (#75). Show/hide (7): `show()` writes the readout and leaves it visible; `show(text, true)` sets the error class; the readout hides on the first video `playing` event (and on `loadeddata`); re-showing after a hide un-hides it (reconnect/error); `show`/error route to `logger.info` / `logger.error`; tolerates null status/video elements. Producer loss (8): `stopped()` re-shows a visible, non-error, reconnecting readout after the first frame had cleared it; the recoverable state says reconnecting while the TERMINAL state still may not (#98 -- 6.x reconnects for real, so #60's refusal of the word lost its premise, but the terminal state is reached only after the budget is spent); `terminated()` shows a distinct terminal state with the error class; the terminal state is sticky against a later `stopped()` and against a stray video event; `stopped()` logs as info and `terminated()` as error; the #53 happy path (start -> first frame -> cleared, no error) is locked as a no-regression case; the lifecycle transitions tolerate null status/video elements. Terminal-state derivation (12, all driven by an injected fake clock -- no real waiting): `show()` alone arms nothing; `stopped()` arms exactly one escalation with the injected delay; firing it reaches the terminal state with no `onTerminate` callback; a frame after `stopped()` disarms the escalation, clears the readout (#53) and a stale timer cannot resurrect the terminal state; a stop after a recovery re-arms; repeated `stopped()` keeps a single timer; the escalated terminal state is latched against a later `stopped()` (no re-arm) and against a stray video event; `terminated()` disarms a pending escalation; the escalation logs as an error; it tolerates null status/video elements; the exported default delay is long enough not to disturb the config-dial e2e. Media-driven loss detection (9, same injected clock, plus a fake video element that reports frame progress): a video element that reports no progress never arms the watchdog (which is what leaves every spec above, and the dead-host config-dial e2e, untouched); the watchdog arms on the first rendered frame and not before; frames that keep arriving never announce a loss; frames that stop arriving announce the recoverable (reconnecting) state with no `onStop` involved and arm the ordinary #58 escalation; resumed frames clear it and disarm the escalation (#53); an unrecovered stall escalates to the same terminal state; `onStop` stays an accelerator (a stall detected after it neither re-announces nor re-arms -- same timer id, so the terminal state still lands one window after the first signal); the terminal state turns the watchdog into a recovery watch (the poll survives the transition, a frozen picture holds the state poll after poll, and frames that advance again clear it with no video event involved -- rewritten by #73, having previously asserted the defect: that nothing stayed armed and later frames could not clear it); the exported stall window is long enough to ride out a hiccup and shorter than the escalation window. Connect attempt (10, same injected clock): `connecting()` shows a visible, non-error attempting readout and arms exactly one window with the injected `connectDelayMs`; the window elapsing with no frame ever rendered reaches an actionable terminal state (`no video` + `reload`, error class, and no claim of a stream, a wait or a reconnect); that never-started copy is distinct from the mid-session terminal one and does not say anything ended; a first frame cancels the connect window, clears the readout (#53) and a stale timer cannot then declare a live stream dead; repeated `connecting()` (the session-start retries `onStart` makes) keeps the SAME timer, so the deadline is never pushed back; `show()` cannot overwrite the terminal state (the guard `hide()` / `stopped()` always had -- its absence was defect 2); `connecting()` after the terminal state is ignored and arms nothing; a connect retry does not overwrite an announced producer loss nor re-arm its escalation; it tolerates null status/video elements; the exported default connect window is long enough not to disturb the config-dial e2e. Claims vs. observation (5, same injected clock plus the progress-reporting fake video element): frames arriving after the connect window elapsed clear the terminal state and withdraw its error styling; a session-start retry (`connecting()` / `show()`) cannot touch it even once frames have advanced, while the media path on the same controller and the same frames still can; `stopped()` cannot touch it on the same terms; a terminal state with no frames stays terminal poll after poll, including against a `playing` event with no frame progress behind it (the #63 case, which must not regress); and a recovered viewer is fully live again -- a later stall re-announces the recoverable state and re-escalates. Claims over a LIVE picture (6, same injected clock and progress-reporting fake element): a session-start retry arriving while frames advance neither repaints the readout nor arms a window; five such retries in a row leave nothing that a connect window could turn into a false terminal; a retry landing in the gap between two frames IS let through (a point sample cannot tell, and a fourth boolean would be the flag-shaped mistake of the first three bugs) and the next sample that sees the picture move withdraws both the readout and the window, with no video event involved; an escalation armed by a claim (`onStop` over a stream that is still playing) cannot declare that picture dead when its window elapses -- nothing latches and no error is painted; the guard is not a mute, so a picture that stops after a retry was suppressed still announces the recoverable state and still escalates (#57 / #58 / #62 intact); and the #63 case is locked against an element that CAN report progress but never advances -- the retries change nothing, the window keeps its original deadline and elapsing it still reaches `no video` / `reload`.

## examples/embedded-site-demo/test/ (7, node --test)

`resolveTarget.test.js`: target fallback, query override (opt-in), `?media=` override (opt-in), unsubstituted media sentinel -> null, server sentinel pass-through, plus the two built-bundle cases -- the query override is ignored by default and an explicit `false` is the same as omitting it. (The example's `buildStreamConfig` tests moved to `stream-core` in S1/S3.)

## test/e2e/ (10, Playwright + headless Chromium)

Three suites, three Playwright projects, two gates. Standalone and `@nvidia`-free (outside the npm workspaces). All drive the REAL dist served by the `runtime` image.

- **Tier 1 (9, per-PR, no GPU)** -- `config-dial.spec.ts` + `status-loopback.spec.ts`. `run-in-image.sh` renders the sentinel templates via the production entrypoint with distinctive test values (`10.20.30.40:49100`, media `47998`), serves each mode, then runs Playwright against it. It names its two projects explicitly, so the Tier B project can share the directory without ever being picked up by the per-PR gate. 它另外會對 Tier B 的 project 執行一次 `playwright test --list`：只載入 spec、不執行、不開瀏覽器，所以 Tier B spec 載入失敗（例如 #88 之後 `visual_thresholds.json` 沒進 image、JSON import 少了 import attribute，讓每晚的 GPU job 紅了兩個多月）會在 per-PR 階段就讓 build 失敗。
- **Tier B (1, self-hosted GPU; PRs by scope, push to main, tags -- #106)** -- `tier-b-visual.spec.ts`. `run-tier-b.sh` serves `stream-only` pointed at a REAL Kit producer and asserts real frames render.

### `config-dial.spec.ts` (2) -- project `chromium`

Tier-1 browser config-dial e2e (#47). The specs wrap `window.WebSocket` / `window.RTCPeerConnection` (via `addInitScript`, before app code) to record dial targets and listen for the `owv:dial` CustomEvent; the app dialing a dead host (async failure) is EXPECTED.

| Test | Mode | Description |
|------|------|-------------|
| `stream-only dials the injected target` | stream-only | Asserts the `owv:dial` event detail (server/port/media) matches the injected values (media pinned == `MEDIA_PORT`, null when unset, D1); best-effort WS-URL corroboration; `#stream-status` not in error / no `invalid` |
| `usd-viewer dials the injected target` | usd-viewer | BLACK BOX (upstream unmodified, no event): a short WebSocket-dial window, then a served-JS string-presence fallback -- injected server AND port present, `__OWV_SERVER__` and `__OWV_PORT__` sentinels both absent -- plus no uncaught page error. The dial branch is unreachable against the current upstream build (it starts on `Forms.AppOnly` and only connects after a Next click this spec never performs), which is exactly why the FALLBACK has to be the complete assertion; the window is kept short rather than removed so a future auto-dialing upstream still takes the stronger path |

### `status-loopback.spec.ts` (7) -- project `chromium-loopback`

Browser-level assertions on the `#stream-status` state machine (#62), driven by an in-page WebRTC loopback: a canvas `captureStream()` through a local `RTCPeerConnection` pair into the page's own `#remote-video`, which produces REAL `loadeddata` / `playing` events with real decoded frames behind them -- no GPU, no Isaac, no Kit, no extra service. Stalling the media (`sender.replaceTrack(null)`) is what reaches the loss states, which is only possible because #62 derives them from frame progress rather than from the library's `onStop`. Two specs deliberately start with NO loopback: the never-connected case (#63) is the page dialing the dead test host with no media at all, and the late-producer case (#73) lets that same connect window elapse before handing the page a stream. The #75 spec adds one option to the loopback rather than a second harness: `startLoopback(page, true)` holds `#remote-video` against teardown, because the library nulls `srcObject` at the start of every session-start attempt and would otherwise remove the very picture under test. `stream-only` only (the loopback drives OUR app; `usd-viewer` is black-box), so all seven skip in the `usd-viewer` pass.

Its own project because the loopback needs two Chromium switches (`--disable-features=WebRtcHideLocalIpsWithMdns`, `--autoplay-policy=no-user-gesture-required`) that must not change how the config-dial suite launches its browser.

| Test | Description |
|------|-------------|
| `the initial readout is visible and carries the stylesheet base styling` | Real computed style before any frame: visible, text starting `connecting` (the static placeholder or the app's dial readout -- whichever has landed), never `streaming` (#63), `display != none`, colour `rgb(139, 148, 158)`, no `error` class |
| `a viewer whose producer never answers stops claiming a connection (#63)` | NO loopback: dead host, no frame ever -> `connecting to ...` and no `streaming` claim, then after the connect window `no video` / `reload` with the `error` class and colour `rgb(248, 81, 73)` |
| `real frames hide the readout through the real stylesheet (#53)` | Loopback frames arrive -> the element is genuinely hidden (`display: none`), not merely carrying a class |
| `stalled frames announce the recoverable state, resumed frames clear it (#60, #62)` | Media cut -> visible `waiting for frames` readout in the base colour, no `error` class, no reconnect claim; media restored -> hidden again |
| `an unrecovered stall escalates to a distinct terminal state, which a real stream then clears (#57, #58, #62, #73)` | Stall held past the escalation window -> `source is gone` / `reload`, `error` class, colour `rgb(248, 81, 73)` and different from the recoverable colour; the state then holds on its own while the picture stays frozen, and a fresh loopback stream clears it (the second half asserted the opposite before #73) |
| `a producer that starts after the connect window has elapsed clears the readout (#73)` | The `v0.3.0-rc2` shape: dead host -> the connect window elapses -> `no video` in the error colour -> a loopback stream starts late -> the readout is genuinely hidden (`display: none`) again, with no reload |
| `a session-start retry cannot repaint over a live picture (#75)` | REAL claims: the page dials the dead test host, so the library retries session start on its own and calls `onStart` each time. The loopback holds `#remote-video` against the library's teardown (it nulls `srcObject` at the start of every attempt -- observed, the decoded-frame counter reset to 0 within 200 ms of each `onStart`), so a picture keeps playing under those retries. Held 30 s -- two to three real attempts: the readout must stay `display: none` throughout. Non-vacuous by construction: it counts the library's own session-start log lines and asserts frames were still advancing at the end, so a hidden readout cannot pass by accident. Unfixed, it failed with `connecting to ...` from +5.9 s for a full 20.0 s, then the red `no video` for ~1.0 s |

`run-in-image.sh` is the in-image gate runner (not a counted spec); a non-zero Playwright exit fails the `e2e-test` stage build.

### `tier-b-visual.spec.ts` (1) -- project `chromium-tier-b`

Tier B visual acceptance (#48): the gate that finally proves there is actually a picture, so a human never has to look at the browser again. The media comes from `ghcr.io/ycpss91255-lab/isaac-stream-source` pinned by DIGEST (`@sha256:cb765323...`, the current `:0.0.2` index digest; GHCR tags are mutable and that container runs as root with `--network=host --ipc=host --gpus all` on the persistent GPU runner, so the pin lives in `script/ci/tier_b_visual_e2e.sh` and moves only by a deliberate edit) (isaac#223 / isaac PR #243) -- a pinned Kit streaming experience rendering a deterministic scene (DomeLight + DistantLight over a 12x12 procedurally built checkerboard floor, fixed camera, RTX auto-exposure disabled) chosen precisely so a connecting browser always gets a non-black frame. A black frame here is a real failure, not scene luck.

ONE test that owns ONE session, asserting five properties of it in order. It wraps `window.RTCPeerConnection` via `addInitScript` to observe the connection the streaming library owns and exposes nothing of.

| # | Assertion | Description |
|---|-----------|-------------|
| 1 | connected peer connection | Polls the recorded `connectionState` until `connected`; logs the full state sequence |
| 2 | a remote media track arrives | A `track` event fired on the library's own peer connection |
| 3 | real dimensions, decoding | `videoWidth > 0` and `getVideoPlaybackQuality().totalVideoFrames > 0` |
| 4 | **the frame is NOT BLACK** | `drawImage` the element into a canvas downscaled to 320 px wide, reduce every 7th pixel to Rec.709 luma: mean >= 8, brightest >= 32, >= 10% of samples above the black floor. Every sample is logged; the frame PNG + stats JSON are saved as evidence |
| 5 | the readout cleared (#53 end-to-end) | `#stream-status` computed `display: none` -- the #53 path closed against a real stream instead of a synthetic one |

**Why one test and not five.** It was five specs in a `describe.serial` sharing a page from `beforeAll`, which reads better but does not work: the stream froze after a single frame every time, while a standalone single-test probe against the same producer, image and flags streamed 3500 frames at 1920x1080 with a mean luma of 152 for a full minute. The page cannot hold a live WebRTC session across test boundaries, so the structure that demonstrably holds a stream is the one used.

**Session warm-up.** `beforeAll`-style warm-up inside the test reloads (each reload is a new session) until frames are *advancing*, up to 4 attempts of 30 s, logging each attempt. This works around isaac#245: the producer's FIRST session after boot never delivers video while the 2nd+ do (measured: 0 frames vs 3521 vs 3525 in 60 s on one producer). The gate requires frames to ADVANCE rather than `totalVideoFrames > 0`, because a single frozen frame satisfies the latter -- exactly the false green this tier exists to eliminate. A producer that never streams exhausts the attempts and fails the run, so the warm-up cannot mask a regression.

`stream-only` ONLY, deliberately. #48's acceptance criteria ask for both viewer modes; that is wrong against an Isaac-family producer, because #18 established that `usd-viewer` (the upstream sample, built UNMODIFIED per D2) only works with the kit-app-template USD Viewer and blanks against Isaac Sim BY DESIGN -- asserting a picture there would fail forever. `usd-viewer` keeps its existing per-PR config-dial cover.

`run-tier-b.sh` (in-container) and `script/ci/tier_b_visual_e2e.sh` (host orchestrator) are runners, not counted specs.

## Where they run

- bats: `devel-test` stage. The single `bats /smoke_test/` run is measured for Python line coverage of `/ci/*.py` and followed by `coverage report`, which fails the stage below 90% (#85; config `test/coverage-gate/python.coveragerc`). The stage `COPY`s `test/bats/smoke/devel-test/` into `/smoke_test/`, on top of `.base/test/smoke/` (the shared specs + `test_helper.bash`); both trees flatten into that one directory, so `load "${BATS_TEST_DIRNAME}/test_helper"` resolves and `bats /smoke_test/` runs repo and base specs together. The directory name IS the stage name (base ADR-00000012): all five specs sit under `devel-test/` because that is the only stage in this repo that runs bats. `derive_image_tag.bats`, `tier_b_visual_e2e.bats`, `release_gate_workflow.bats` and `example_demo.bats` could not run anywhere else in any case (`/ci/`, `/workflows/` and `/examples/` exist only here); `omniverse_web_viewer_env.bats` asserts `/app/*/dist` + `/entrypoint.sh`, which `runtime` also has, but `runtime-test` runs `RUNTIME_SMOKE_CMD` (serve + curl) rather than bats, so a `shared/` tree would name a second consumer that does not exist -- add a runtime-test bats block first, then move that one file. That stage also ShellCheck-lints `script/ci/` (copied to `/ci/`), which nothing was linting before #66.
- node: each package's build stage (`stream-only-build` runs stream-core + stream-only tests; the `example` stage runs stream-core + example tests) and locally via `npm -w <pkg> test`. stream-core's run carries the 90% line-coverage gate in both stages (#85).
- runtime smoke: `runtime-test` stage serves BOTH app dists and curls each for 200, then runs two POSTURE REGRESSION GUARDS against the same image (none of the three is counted above; they are stage gates, not spec files):
  - **no passwordless root.** Running as the runtime `USER`, it asserts that `sudo -n true` cannot succeed -- a `sudo` that is absent, or present and refuses, both pass. The `sys` sudoers grant was inherited into every published image for its whole life and nothing noticed, so the posture is only true while something asks the question an attacker with a foothold would ask.
  - **no toolchain in the shipped image.** It asserts that `git`, `npm`, `npx`, `corepack` and `sudo` are all absent, which is the ADR-0001 invariant ("no npm ... no dev toolchain") the built image did not hold until it was checked. `curl` is deliberately NOT in that list -- it is the HTTP client of the two `FROM runtime` test stages.
- Playwright e2e, tier 1: `e2e-test` extra stage (`FROM runtime`, built via the build-worker `extra_stages` input, per-PR, no GPU / Isaac / self-hosted runner). Installs Playwright + Chromium at build time and runs `run-in-image.sh` against the served dists. Both tier-1 projects run in both modes; the mode each suite does not apply to is skipped.
- Playwright e2e, tier B: the `tier-b-visual-e2e` job in `.github/workflows/main.yaml` -- `runs-on: [self-hosted, gpu]`, **every tag push and every manual publish** (#70), every push to `main`, every PR from this repo's own branches that changes anything other than documentation (selected by the `changes` job, `script/ci/changed_scope.py`), every merge queue entry selected the same way (#109), plus a `workflow_dispatch` opt-in input (#106, aligned with isaac#434). There is no nightly `schedule`: Tier B was red every night for two months with nobody acting on it (#104). A `gate` job (`script/ci/gate_result.py`) summarises a PR's selected jobs and is the merge queue's only required check (#109); it is not a release gate -- nothing needs it. The concurrency group is per ref, so a tag's pending Tier B can no longer be evicted by another run. On the release path it is a hard `needs` of `call-release` and of `publish-image`, with no override, no `continue-on-error` and no status-function escape: if it does not report `success`, the Release is not cut and the image is not pushed, and an unavailable GPU runner therefore blocks the release rather than being waved through. That wiring is no longer only asserted in prose -- `release_gate_workflow.bats` drives `script/ci/check_release_gates.py` over the workflow and fails when any of it is removed, at JOB level (needs, conditions, runner, continue-on-error), at STEP level (a gate job whose work step is skipped still reports `success`, which is all a `needs` can see), and over a DERIVED set of publishing jobs rather than a list of names, so a new job that pushes an image cannot sidestep the gate by not being on the list. Its limits are stated in one canonical place, the `WHAT THIS CANNOT SEE` header of `script/ci/check_release_gates.py`; the release_gate_workflow.bats section above points at it rather than restating it. A `concurrency` group serialises it and never cancels mid-teardown, so a tag pushed while the nightly run is in flight queues behind it. `script/ci/tier_b_visual_e2e.sh` boots the producer with `--ipc=host` (required: Kit boots fine on the default 64 MB `/dev/shm`, but the media pipeline allocates on client ATTACH, so its absence is invisible to any check that stops at "the port is up" -- adding it took time-to-first-frame from ~16 s to 1.9 s; same root cause isaac#233 records), waits for the producer's own `[PRODUCER] empty lit stage streaming` scene-ready marker (NOT `Streaming server started.`, which fires ~11 s earlier, before the scene exists -- "the port is listening" is not "streaming works", the reusable lesson of isaac#233), then runs the SAME `e2e-test` image at container runtime (it is `FROM runtime`, so one container is both the viewer and the browser) via `run-tier-b.sh`. Isolation, per #48's acceptance criterion and the isaac#237 / #239 / #240 / #241 incident class: every container is named `owv-tierb-<instance>-*` and the teardown refuses any name outside that prefix and removes only those two names (no compose project, no `down --remove-orphans`), ports are probed free with bash `/dev/tcp` starting well away from the dev/demo ranges (5173/49100, 5174/49200), and nothing touches a compose project or a shared name. The browser container runs `--rm`; the producer deliberately does not, so its log survives for diagnosis and is saved before the container is removed. Evidence (frame PNG, luma stats, browser trace, producer log) uploads on failure OR cancellation -- the acceptance step carries its own `timeout-minutes` inside the job's budget so an overrun is a step failure rather than a job cancellation, because `if: failure()` does not run in a cancelled job and the next run's pre-checkout step deletes `.tier-b-artifacts`. The producer is started with `--user 0:0` (knob `TIER_B_PRODUCER_USER`) to work around isaac#244, in which the published `:0.0.1` image cannot read its own baked driver as its non-root `USER`.
