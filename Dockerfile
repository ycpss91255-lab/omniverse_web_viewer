ARG BASE_IMAGE="ubuntu:24.04"
ARG TEST_TOOLS_IMAGE="test-tools:local"

############################## sys ##############################
# hadolint ignore=DL3006
FROM ${BASE_IMAGE} AS sys

ARG USER_NAME="user"
ARG USER_GID=1000
ARG USER_UID=1000
ARG USER_GROUP="user"
ARG TZ="Asia/Taipei"
ARG APT_MIRROR_UBUNTU="tw.archive.ubuntu.com"
ARG DEBIAN_FRONTEND=noninteractive

# Requires BASE_IMAGE to provide /bin/bash (true for the default ubuntu:24.04
# and any debian-family base). This SHELL is set before the first RUN, so bash
# cannot be installed first — overriding BASE_IMAGE to a bash-less base (e.g.
# alpine/busybox) requires changing this line too.
SHELL ["/bin/bash", "-x", "-euo", "pipefail", "-c"]

RUN sed -i "s@archive.ubuntu.com@${APT_MIRROR_UBUNTU}@g" /etc/apt/sources.list || true; \
    apt-get update && \
    apt-get install -y --no-install-recommends \
        tzdata \
        locales \
        && \
    apt-get clean && \
    rm -rf /var/lib/apt/lists/* && \
    sed -i 's/^# *en_US.UTF-8/en_US.UTF-8/' /etc/locale.gen && \
    locale-gen && \
    update-locale LANG="en_US.UTF-8" && \
    ln -snf /usr/share/zoneinfo/"${TZ}" /etc/localtime && echo "${TZ}" > /etc/timezone

ENV LC_ALL="en_US.UTF-8"
ENV LANG="en_US.UTF-8"
ENV LANGUAGE="en_US:en"
ENV TZ="${TZ}"

RUN if getent group "${USER_GID}" >/dev/null; then \
        groupmod -n "${USER_GROUP}" "$(getent group "${USER_GID}" | cut -d: -f1)"; \
    else \
        groupadd -g "${USER_GID}" "${USER_GROUP}"; \
    fi && \
    if getent passwd "${USER_UID}" >/dev/null; then \
        usermod -l "${USER_NAME}" -d "/home/${USER_NAME}" -m \
            "$(getent passwd "${USER_UID}" | cut -d: -f1)"; \
    else \
        useradd -m -l -s /bin/bash -u "${USER_UID}" -g "${USER_GID}" "${USER_NAME}"; \
    fi

# NOTE: `sys` deliberately grants NO sudo. It used to end with
# `echo "${USER_NAME} ALL=(ALL) NOPASSWD:ALL" >> /etc/sudoers`, and since
# `runtime` is FROM devel-base is FROM sys, that line was INHERITED BY THE
# PUBLISHED IMAGE -- making its "non-root" USER root-equivalent with a single
# `sudo`, on an image that is pushed publicly to GHCR, pinned by downstream
# consumers (isaac#173), and run there on a network port with --network=host.
# The non-root USER is the containment story for that exposure; nothing in the
# runtime needs privilege (see the runtime-test guard at the bottom of this
# file). The grant now lives ONLY in the stages that actually use it --
# stream-only-build (discarded after the build) and devel (interactive).

############################## devel-base ##############################
FROM sys AS devel-base

ARG DEBIAN_FRONTEND=noninteractive

# DL4006: the bash SHELL with pipefail set in the sys stage carries over
# via FROM (image config); hadolint just doesn't track SHELL across stages.
# hadolint ignore=DL4006
RUN apt-get update && \
    apt-get install -y --no-install-recommends \
        -o Dpkg::Options::="--force-confdef" \
        -o Dpkg::Options::="--force-confold" \
        sudo \
        git \
        curl \
        ca-certificates \
        && \
    curl -fsSL https://deb.nodesource.com/setup_22.x | bash - && \
    apt-get install -y --no-install-recommends nodejs && \
    npm install -g serve@14.2.6 && \
    node -e ' \
      const { readFileSync, writeFileSync } = require("node:fs"); \
      const bundle = process.argv[1]; \
      const source = readFileSync(bundle, "utf8"); \
      const anchor = "if (typeof endpoint.port === \"number\" && !isNaN(endpoint.port) && endpoint.port !== 0) {"; \
      const matches = source.split(anchor).length - 1; \
      if (matches !== 1) throw new Error("serve port-switching patch expected 1 match, got " + matches); \
      writeFileSync(bundle, source.replace(anchor, anchor.replace("if (", "if (!args2[\"--no-port-switching\"] && "))); \
    ' /usr/lib/node_modules/serve/build/main.js && \
    apt-get clean && \
    rm -rf /var/lib/apt/lists/*

############################## stream-only-build ##############################
# Build OUR OWN full-screen stream-only app (apps/stream-only) over stream-core
# inside the npm workspace (D2/D3). The whole workspace must be present so the
# app resolves its sibling `stream-core` dep; an isolated per-app install can't.
# streamTarget.json carries all 3 sentinels (server / port / media); media
# (__OWV_MEDIA_PORT__) is the stream-only app's knob (D1). Output staged at
# /app/stream-only/dist for the runtime COPY.
FROM devel-base AS stream-only-build

ARG USER_NAME="user"
ARG USER_GROUP="user"
ARG USER="${USER_NAME}"
ARG GROUP="${USER_GROUP}"

RUN apt-get update && \
    apt-get install -y --no-install-recommends python3 && \
    apt-get clean && \
    rm -rf /var/lib/apt/lists/*

# Per-stage sudo grant (see the note in `sys`): stage the dist under /app
# while running the build as the non-root user.
RUN echo "${USER_NAME} ALL=(ALL) NOPASSWD:ALL" > "/etc/sudoers.d/${USER_NAME}" && \
    chmod 0440 "/etc/sudoers.d/${USER_NAME}"

USER "${USER}"
ENV HOME="/home/${USER_NAME}"

WORKDIR /build
COPY --chown="${USER}":"${GROUP}" package.json package-lock.json .npmrc /build/
COPY --chown="${USER}":"${GROUP}" packages/stream-core /build/packages/stream-core
COPY --chown="${USER}":"${GROUP}" apps/stream-only /build/apps/stream-only
COPY --chown="${USER}":"${GROUP}" script/ci/check_test_floor.py /build/script/ci/check_test_floor.py
COPY --chown="${USER}":"${GROUP}" script/ci/node_test_floor.mjs /build/script/ci/node_test_floor.mjs
COPY --chown="${USER}":"${GROUP}" test/test-floor.json /build/test/test-floor.json
# `npm ci`, not `npm install`: the bundle this stage emits is what ships in the
# public image, so the tree that produces it must be the COMMITTED one, not
# whatever the ranges resolve to today. `npm ci` also fails loudly on lock drift
# instead of silently rewriting the lockfile. The workspace is deliberately
# PARTIAL here (no examples/) and npm ci simply skips the absent member.
RUN npm ci && \
    mkdir -p /tmp/owv-floor-reports && \
    export NODE_OPTIONS=--test-reporter=/build/script/ci/node_test_floor.mjs NODE_TEST_FLOOR_REPORT=/tmp/owv-floor-reports/stream-core.json && \
    npm -w stream-core test && \
    export NODE_TEST_FLOOR_REPORT=/tmp/owv-floor-reports/stream-only.json && \
    npm -w stream-only test && \
    unset NODE_OPTIONS NODE_TEST_FLOOR_REPORT && \
    npm -w stream-only run lint && \
    python3 -c 'import json; from pathlib import Path; \
    reports = Path("/tmp/owv-floor-reports"); \
    files = {Path(path).relative_to("/build").as_posix(): count \
             for name in ("stream-core.json", "stream-only.json") \
             for path, count in json.loads((reports / name).read_text())["files"].items()}; \
    (reports / "node.json").write_text(json.dumps({"files": files}))' && \
    python3 /build/script/ci/check_test_floor.py check --stage stream-only-build --reports /tmp/owv-floor-reports --floor /build/test/test-floor.json --record /tmp/owv-floor-verified/stream-only-build.json && \
    npm -w stream-only run build && \
    for f in apps/stream-only/dist/assets/*.js; do \
        if grep -q '__OWV_' "${f}"; then cp -- "${f}" "${f}.tmpl"; fi; \
    done && \
    test -n "$(ls apps/stream-only/dist/assets/*.js.tmpl 2>/dev/null)" && \
    sudo mkdir -p /app/stream-only && \
    sudo mv /build/apps/stream-only/dist /app/stream-only/dist && \
    sudo chown -R "${USER}":"${GROUP}" /app/stream-only

############################## runtime ##############################
# LEAN deployed image (replaces the old `serve = FROM devel`). This is the image
# Isaac runs (omniverse_web_viewer:runtime) and the one published to GHCR.
#
# WHAT IT ACTUALLY SHIPS, stated exactly, because the previous wording ("node +
# serve only ... NO build toolchain") was not true of the built image and
# ADR-0001 repeated the claim: `devel-base` apt-installs sudo/git/curl and the
# nodejs deb brings npm + corepack along with node, and ALL of that was
# inherited here. What ships now is node + serve + curl + the built stream-only dist,
# and nothing else from the build:
#   - npm / npx / corepack are DELETED. They are only reachable via node's own
#     package tree, never installed by apt, so they have to be removed rather
#     than not-installed;
#   - git and sudo are PURGED. Nothing in the runtime, or in any stage built
#     FROM it, uses either;
#   - curl STAYS, deliberately. It is the HTTP client the two FROM-runtime test
#     stages use -- runtime-test's RUNTIME_SMOKE_CMD and test/e2e/run-in-image.sh
#     -- and removing it while `node` (which has global fetch) remains would buy
#     no real containment, only a rewrite of that contract.
# Also: NO app node_modules, NO source tree.
#
# Removed HERE rather than never-installed because devel-base must have curl to
# fetch nodesource, and stream-only-build and devel need the toolchain.
FROM devel-base AS runtime

ARG USER_NAME="user"
ARG USER_GROUP="user"
ARG USER="${USER_NAME}"
ARG GROUP="${USER_GROUP}"
ARG ENTRYPOINT_FILE="script/entrypoint.sh"

# First layer of the stage, so it caches independently of the dists below.
# SUDO_FORCE_REMOVE: sudo's prerm refuses to uninstall itself when no root
# password is set, on the reasoning that an interactive host would lock itself
# out of administration. For a single-purpose container image with no root
# password and no administrator, having no path to root is the goal, not the
# accident it warns about.
RUN SUDO_FORCE_REMOVE=yes apt-get purge -y git sudo && \
    rm -rf /usr/lib/node_modules/npm /usr/lib/node_modules/corepack \
           /usr/bin/npm /usr/bin/npx /usr/bin/corepack && \
    rm -rf /var/lib/apt/lists/*

# The repo's BRINGUP, not the container ENTRYPOINT (#77): base's orchestrator
# (installed by the next COPY, named by this stage's ENTRYPOINT) sources it.
COPY --chmod=0755 "./${ENTRYPOINT_FILE}" "/entrypoint.sh"
# base's runtime directory: the orchestrator (entrypoint.sh) plus the helpers
# it sources -- logging.sh (host log tee, no-op until [logging] local_path is
# set) and watchdog.sh (no-op until WATCHDOG_CHECK is set). The directory, not
# a file list, so a subtree pull brings whatever base ships here.
COPY --chmod=0755 .base/dist/script/docker/runtime/ /usr/local/lib/base/

# The entrypoint serves /app/stream-only/dist.
COPY --from=stream-only-build --chown="${USER}":"${GROUP}" /app/stream-only/dist /app/stream-only/dist

USER "${USER}"
ENV HOME="/home/${USER_NAME}"

# Interim runtime ENV defaults (until Phase-2 base-A2 .env). MEDIA_PORT has
# NO default: unset = null = the library negotiates media via SDP (D1).
ENV SIGNALING_SERVER="127.0.0.1"
ENV SIGNALING_PORT="49100"
ENV SIGNALING_PROTOCOL="ws"
ENV SERVE_PORT="5173"

WORKDIR "${HOME}/work"

ENTRYPOINT ["/usr/local/lib/base/entrypoint.sh"]
# `exec serve`, not `serve`. Without it `sh` stays PID 1 and `serve` is its
# child, so the SIGTERM Docker sends on stop goes to a shell that does not
# forward it: MEASURED on the published 0.3.0 image, `docker top` shows
# `sh -c serve ...` as PID 1, `docker kill -s TERM` leaves the container
# running, and `docker stop` takes 10.2 s -- the full grace period, ending in
# SIGKILL. Every `just stop`, every `docker stop`, and isaac's teardown paid
# that, and serve was killed uncleanly each time. With `exec` the same image
# stops in 0.24 s with exit code 0. The `${...}` still expand because `sh -c`
# is still the one doing the expanding; `exec` only replaces the shell with
# the process it was going to fork.
CMD ["sh", "-c", "exec serve -s /app/stream-only/dist -l ${SERVE_PORT} --no-port-switching"]

############################## devel ##############################
# Interactive dev image with the toolchain, sources for in-place builds, and
# the stream-only dist for the entrypoint and devel-test render checks.
FROM devel-base AS devel

ARG USER_NAME="user"
ARG USER_GROUP="user"
ARG USER="${USER_NAME}"
ARG GROUP="${USER_GROUP}"
ARG ENTRYPOINT_FILE="script/entrypoint.sh"
ARG CONFIG_DIR="/tmp/config"
ARG CONFIG_SRC="config"

COPY --chmod=0755 "./${ENTRYPOINT_FILE}" "/entrypoint.sh"
COPY --chmod=0755 .base/dist/script/docker/runtime/ /usr/local/lib/base/
COPY --chown="${USER}":"${GROUP}" --chmod=0755 .base/dist/config "${CONFIG_DIR}"
COPY --chown="${USER}":"${GROUP}" --chmod=0755 "${CONFIG_SRC}" "${CONFIG_DIR}"

RUN echo "${USER_NAME} ALL=(ALL) NOPASSWD:ALL" > "/etc/sudoers.d/${USER_NAME}" && \
    chmod 0440 "/etc/sudoers.d/${USER_NAME}"

USER "${USER}"

ENV HOME="/home/${USER_NAME}"

# Shell setup per Dockerfile.example's devel stage, minus the
# terminator/tmux setup.sh calls: this trimmed devel-base ships
# neither binary (node/serve image), and those scripts hard-fail
# their check_deps when the tool is absent.
RUN cat "${CONFIG_DIR}"/shell/bashrc >> "${HOME}/.bashrc" && \
    chown "${USER}":"${GROUP}" "${HOME}/.bashrc" && \
    mkdir -p "${HOME}/.bashrc.d" && \
    cp -n "${CONFIG_DIR}"/shell/bashrc.d/*.sh "${HOME}/.bashrc.d/" 2>/dev/null || true && \
    chown -R "${USER}":"${GROUP}" "${HOME}/.bashrc.d" && \
    sudo rm -rf "${CONFIG_DIR}"

# The entrypoint serves the same dist in devel and runtime.
COPY --from=stream-only-build --chown="${USER}":"${GROUP}" /app/stream-only/dist /app/stream-only/dist

WORKDIR "${HOME}/work"

ENV SIGNALING_SERVER="127.0.0.1"
ENV SIGNALING_PORT="49100"
ENV SIGNALING_PROTOCOL="ws"
ENV SERVE_PORT="5173"

ENTRYPOINT ["/usr/local/lib/base/entrypoint.sh"]
CMD ["sh", "-c", "exec serve -s /app/stream-only/dist -l ${SERVE_PORT} --no-port-switching"]

############################## runtime-test ##############################
# Install-check smoke for the LEAN runtime image. Mirrors `FROM devel AS
# devel-test` -- ephemeral, build-only, never pushed. CI builds this target
# after `target: runtime` (gated by build_runtime: true); build failure
# surfaces a smoke failure in the GHA log.
#
# Strong baked default: prove the production image actually serves the built
# stream-only dist. Background `serve` on the dist on a spare port, curl it for
# HTTP 200, exit 0/1. Override per repo via build_args: RUNTIME_SMOKE_CMD=<command>.
#
# `bash -c` wrapper required: `RUN ${ARG}` word-splits the value and treats
# shell operators as literal args; wrapping passes it as one string for bash
# to parse (preserving &&, ||, nested quotes, parameter expansion). See
# Dockerfile.example ~lines 387-399.
FROM runtime AS runtime-test

# hadolint ignore=SC2016
ARG RUNTIME_SMOKE_CMD='timeout 30 bash -c '"'"'serve -s /app/stream-only/dist -l 5174 & for _ in $(seq 1 30); do if curl -fsS http://127.0.0.1:5174 >/dev/null 2>&1; then exit 0; fi; sleep 0.5; done; exit 1'"'"''
# Inherit USER from runtime (non-root). The smoke does not need privilege.
RUN bash -c "${RUNTIME_SMOKE_CMD}"

# REGRESSION GUARD for the line above. Asserting the posture is the only thing
# that keeps it true: the `sys` sudoers grant was inherited all the way into the
# published GHCR image for its whole life, and nothing anywhere noticed. This
# runs as the runtime USER, so it asks exactly the question an attacker with a
# foothold in the shipped container would: can this user become root without a
# password? A `sudo` that is absent, or present and refuses, both pass.
RUN if command -v sudo >/dev/null 2>&1 && sudo -n true >/dev/null 2>&1; then \
        echo "runtime-test: the shipped image grants passwordless root to $(id -un)" >&2; \
        exit 1; \
    fi

# REGRESSION GUARD for what the `runtime` stage says it ships. ADR-0001 has an
# invariant ("no npm ... no dev toolchain") that the built image did not hold
# for its whole life, because nothing ever checked. `curl` is deliberately NOT
# in this list -- see the runtime stage header for why it stays.
RUN present=""; \
    for b in git npm npx corepack sudo; do \
        if command -v "${b}" >/dev/null 2>&1; then present="${present} ${b}"; fi; \
    done; \
    if [ -n "${present}" ]; then \
        echo "runtime-test: the shipped image still carries:${present}" >&2; \
        exit 1; \
    fi

############################## ctx-listing ##############################
# owv#156: records the TOP-LEVEL entries of the build context so devel-test can
# assert file-level facts (no `src` gitlink checkout, no `overlay/`, no
# `.gitmodules`) that bats cannot otherwise see. Nothing from this stage ships.
# This stage only sees working-tree top-level names; the git index (tracked
# gitlink / overlay / .gitmodules) is guarded by the CI step
# script/ci/check_no_gitlink_overlay.sh (owv#221).
FROM busybox:1.36.1 AS ctx-listing
COPY . /ctx
RUN ls -A /ctx > /ctx-top-level.txt

############################## devel-test ##############################
# Resolves to test-tools:local (local build.sh) or ghcr.io/.../test-tools:vX.Y.Z (CI).
# hadolint ignore=DL3006
FROM ${TEST_TOOLS_IMAGE} AS test-tools-stage

# kcov from source (glibc). Base's test-tools image ships kcov compiled on
# Alpine/musl; that binary cannot execute on this repo's Ubuntu devel-test
# ("cannot execute: required file not found" -- ld-musl-x86_64.so.1 absent).
# Build kcov here against glibc so it runs natively. Tracked upstream as
# base#1149; when base ships a portable binary, delete this stage and
# COPY --from=test-tools-stage instead.
# hadolint ignore=DL3006,DL3008,DL3003
FROM ${BASE_IMAGE} AS kcov-builder
ARG KCOV_VERSION=v43
RUN apt-get update && \
    apt-get install -y --no-install-recommends \
        cmake make g++ binutils-dev libiberty-dev libcurl4-openssl-dev \
        libssl-dev libdw-dev libelf-dev zlib1g-dev python3 git ca-certificates && \
    git clone --depth 1 -b "${KCOV_VERSION}" \
        https://github.com/SimonKagstrom/kcov /tmp/kcov && \
    cmake -S /tmp/kcov -B /tmp/kcov/build -DCMAKE_INSTALL_PREFIX=/usr/local && \
    make -C /tmp/kcov/build -j"$(nproc)" && \
    make -C /tmp/kcov/build install && \
    apt-get clean && rm -rf /var/lib/apt/lists/* /tmp/kcov

FROM devel AS devel-test

# hadolint ignore=DL3066
USER root

# PyYAML, for script/ci/check_release_gates.py -- the release-invariant
# checker, run by release_gate_workflow.bats below. It parses
# .github/workflows/main.yaml rather than pattern-matching its text, because
# two text-matching versions were walked past by a reviewer (12 mutations,
# then 21) on things a parser handles for free: trailing comments, `"if":` /
# `'if':` / `if :` as four spellings of one key, a `(` inside a quoted string
# breaking parenthesis depth, and a job header with a trailing comment not
# being a job.
#
# python3 is ALREADY here (it comes with the Ubuntu base; `command -v python3`
# answers /usr/bin/python3) -- only the YAML module is missing, so this is one
# apt package and no interpreter.
#
# IT NEVER SHIPS. This stage is a leaf: `runtime` is `FROM devel-base`,
# `runtime-test` and `e2e-test` are `FROM runtime`, `devel-test` is `FROM
# devel`, and nothing anywhere is `FROM devel-test`. No published image gains
# a package from this line. `python3-yaml` rather than pip: this base has no
# pip and PEP 668 marks the interpreter externally managed, so apt is both the
# smaller and the supported route.
#
# pyflakes rides along on the same apt call for the OTHER half of the same
# problem: `shellcheck /ci/*.sh` is a shell glob and cannot see a .py, so the
# Python checker had no static analysis at all -- against this
# repo's own rule that lint counts as testing.
#
# NO LINE COUNT IS QUOTED HERE, or in the two other places that used to quote
# one. Three comments claimed "1265-line" while the file had grown to 1712,
# and the commit that wrote them said in its own changelog entry that the
# number "is not asserted anywhere in the tree" -- while asserting it wrongly
# in three places. A number nothing derives is a number that goes stale on the
# next edit, and a comment caught being wrong about the file it sits in gets
# the next true thing it says discounted too. It catches undefined names,
# unreachable imports and shadowed definitions, and NOTHING about whether a
# property is right; release_gate_workflow.bats, which proves each property
# fails when removed, is still the only thing that does that.
#
# python3-coverage is the third, for the Python coverage gate (#85) at the
# end of this stage. Same leaf argument: nothing ships from here.
RUN apt-get update && \
    apt-get install -y --no-install-recommends python3-yaml python3-pyflakes python3-coverage && \
    apt-get clean && \
    rm -rf /var/lib/apt/lists/*

COPY --from=test-tools-stage /usr/local/bin/shellcheck /usr/local/bin/shellcheck
COPY --from=test-tools-stage /usr/local/bin/hadolint /usr/local/bin/hadolint
COPY --from=test-tools-stage /usr/local/bin/just /usr/local/bin/just
COPY --from=kcov-builder /usr/local/bin/kcov /usr/local/bin/kcov

COPY .hadolint.yaml /lint/.hadolint.yaml
COPY Dockerfile /lint/Dockerfile
COPY --from=ctx-listing /ctx-top-level.txt /lint/ctx-top-level.txt
# script/*.sh = repo entrypoint.sh + the wrapper symlinks (BuildKit
# dereferences them; the targets live inside the build context).
COPY script/*.sh /lint/
# base#406: all helper libs (_lib.sh, i18n.sh, _tui_conf.sh, ...) now
# live under lib/; the wrappers themselves under wrapper/.
COPY .base/dist/script/docker/lib /lint/lib
COPY .base/dist/script/docker/wrapper /lint/wrapper
# CI helpers (#66): script/ci/ lands at /ci/ rather than /lint/ because it is
# also EXECUTED here -- derive_image_tag.bats runs the deriver in-image, which
# is the only proof of the tag -> image-tag mapping available without pushing
# a tag. Copied before the lint RUN so one copy serves both purposes.
#
# The directory also carries check_release_gates.py, which shellcheck does not
# and cannot lint (`/ci/*.sh` is a shell glob) -- pyflakes below is its
# linter, and release_gate_workflow.bats byte-compiles it in memory before
# running it, because a syntax error would otherwise surface as a checker that
# exits 2 on every workflow, which reads like a broken input.
COPY --chmod=0755 script/ci/ /ci/
COPY test/test-floor.json /floor/test-floor.json
# owv#162: base's commit-attribution check is run by CI straight from the subtree
# (`bash ./.base/script/ci/check_commit_attribution.sh`). devel-test also needs
# it so ci_commit_attribution.bats can execute it against a throwaway git repo.
# Kept apart from /ci/ so the subtree file stays out of this repo's `/ci/*.sh`
# shellcheck glob.
COPY --chmod=0755 .base/script/ci/check_commit_attribution.sh /base-ci/check_commit_attribution.sh
# The Tier B scene (#103): not CI logic -- it is the thing Tier B looks at, run
# inside isaac's `stream` image -- but its Isaac-free contract is checked here
# by tier_b_producer.bats, and pyflakes below is its only static check.
COPY test/e2e/producer/ /e2e-producer/
# /lint/*.sh keeps our loose files (script/entrypoint.sh) covered on
# top of the template's wrapper + lib coverage; /ci/*.sh adds the CI
# helpers, which nothing else was linting.
# pyflakes on the same line, because `/ci/*.sh` is a shell glob and cannot see
# check_release_gates.py, a Python file whose only static check was an
# in-memory `compile()` in the bats. One RUN rather than two: hadolint's
# DL3059 refuses consecutive RUNs, and both tools name themselves in their own
# output, so a failure still says which language it came from.
RUN shellcheck -S warning /lint/*.sh /lint/wrapper/*.sh /lint/lib/*.sh /ci/*.sh && \
    python3 -m pyflakes /ci/*.py /e2e-producer/*.py
WORKDIR /lint
RUN hadolint Dockerfile

# The WORKFLOW ITSELF, because the release invariant is now under test rather
# than merely argued for. The picture gate (#70) lives entirely in `if:` /
# `needs:` expressions in .github/workflows/main.yaml and nothing read them, so
# an edit that drops `tier-b-visual-e2e` from a `needs:` list left every gate
# green with the protection gone. release_gate_workflow.bats runs
# /ci/check_release_gates.sh over this file (and over mutated copies of it), so
# the file has to be in the image the bats run in. Same mechanism the specs
# already use for their inputs -- a COPY naming exactly what the stage owns.
#
# AFTER the two lint RUNs, not before. Neither of them reads this file --
# shellcheck takes /lint/ and /ci/, hadolint takes the Dockerfile -- but a
# COPY placed above them invalidates their layers, so editing a COMMENT in the
# workflow re-ran shellcheck, hadolint and all of the bats below (~30 s) for a
# change none of them can see. Nothing in `runtime` is FROM this stage, so the
# ordering has no effect on the published image.
#
# THE DIRECTORY, NOT THE FILE. This used to be `COPY
# .github/workflows/main.yaml /workflows/main.yaml`, and nothing anywhere
# enumerated `.github/workflows/`. That made the cheapest bypass in the repo a
# NEW FILE: a second workflow carrying `on: push: tags: ['v*']` and a `docker
# push` publishes with no picture gate, and every check here stays green --
# including the release-gate checker, which is pointed at main.yaml by name
# and cannot report on a file it was never given. Copying the directory lets
# release_gate_workflow.bats assert what is IN it, so adding a workflow is a
# red test and a decision rather than a silence. It does not make the checker
# read the second file: limitation 1 in check_release_gates.py's header still
# stands, and now says which half of it is closed.
COPY .github/workflows/ /workflows/

# The operator-facing docs and the file they tell an operator to edit, in the
# image, for the same reason and by the same mechanism.
#
# The four READMEs told the user to write `SIGNALING_SERVER = <host-ip>` under
# `[environment]` in setup.toml. The grammar is `env_N =
# KEY=VALUE`: base's setup.sh collects only keys beginning `env_`, and one
# that does not is dropped with no warning and exit 0. Following the primary
# override instruction therefore produced a viewer silently dialling
# 127.0.0.1, serving HTTP 200, with no picture -- the exact failure the
# entrypoint spends 300 lines refusing to cause. It shipped for four versions
# because nothing in this repo reads the READMEs.
#
# One spec pair is not the same as a doc-sync tool: it locks the ONE claim
# that, when wrong, silently misconfigures the product.
COPY README.md /doc/README.md
COPY doc/test/commands.toml /doc/commands.toml
COPY doc/test/COMMANDS.md /doc/COMMANDS.md
COPY doc/test/TEST.md /doc/TEST.md
COPY doc/README.zh-TW.md doc/README.zh-CN.md doc/README.ja.md /doc/
# The changelog too: owv#239 locks its producer-loss wording and the single-entry rule (tier_b_producer_loss.bats).
COPY doc/changelog/CHANGELOG.md /doc/CHANGELOG.md
COPY setup.toml /doc/setup.toml

COPY --from=test-tools-stage /opt/bats /opt/bats
COPY --from=test-tools-stage /usr/lib/bats /usr/lib/bats
RUN ln -sf /opt/bats/bin/bats /usr/local/bin/bats

ENV BATS_LIB_PATH="/usr/lib/bats"

# Tool-first smoke layout, base ADR-00000012: test/bats/smoke/<stage>/ names
# the STAGE each spec is built to run in, so the specs a stage owns are the
# ones its COPY names -- no spec can drift into an image that cannot satisfy
# it. All five of this repo's specs belong to `devel-test`: derive_image_tag
# and tier_b_visual_e2e need /ci/, release_gate_workflow needs /ci/ plus
# /workflows/, and example_demo needs /examples/, all of which exist only
# here, and omniverse_web_viewer_env needs /app/stream-only/dist +
# /entrypoint.sh, which exist in
# `runtime` too -- but `runtime-test` runs RUNTIME_SMOKE_CMD, not bats, so
# there is no second consumer to justify a `shared/` tree today. The day a
# runtime-test bats block is added, moving that one file to shared/ is the
# whole change.
#
# Both trees flatten into /smoke_test/, so `load "${BATS_TEST_DIRNAME}/
# test_helper"` keeps resolving to the shared helper from .base.
COPY .base/dist/test/bats/smoke/shared/ /smoke_test/
COPY .base/dist/test/bats/smoke/devel-test/ /smoke_test/
COPY test/bats/smoke/devel-test/ /smoke_test/

# The Tier B session warm-up (#126) is checked by tier_b_warmup.bats: its
# unit tests under node --test, and the spec's wiring to it. Copied in the
# repo's own layout so the test resolves visual_thresholds.json the same way
# it does from a checkout.
COPY test/e2e/tier-b-warmup.mjs test/e2e/tier-b-warmup.test.mjs test/e2e/tier-b-visual.spec.ts test/e2e/tier-b-webrtc-stats.test.mjs test/e2e/tier-b-webrtc-stats.mjs /tierb/test/e2e/
COPY test/e2e/run-tier-b.sh /tierb/test/e2e/run-tier-b.sh
COPY script/ci/visual_thresholds.json /tierb/script/ci/visual_thresholds.json
COPY script/ci/producer-loss-limits.json /tierb/script/ci/producer-loss-limits.json
# owv#198: the producer-loss judge's unit tests, and the app's status texts and
# TERMINAL_ESCALATION_MS they are bound to (the file has no imports).
COPY test/e2e/tier-b-producer-loss.mjs test/e2e/tier-b-producer-loss.test.mjs /tierb/test/e2e/
COPY test/e2e/tier-b-mode-evidence.mjs test/e2e/tier-b-mode-evidence.test.mjs /tierb/test/e2e/
COPY test/e2e/tier-b-screen.mjs test/e2e/tier-b-screen.test.mjs /tierb/test/e2e/
COPY test/e2e/tier-b-status-evidence.mjs test/e2e/tier-b-status-evidence.test.mjs /tierb/test/e2e/
COPY test/e2e/tier-b-picture-evidence.mjs test/e2e/tier-b-picture-evidence.test.mjs /tierb/test/e2e/
COPY apps/stream-only/src/streamStatus.js /tierb/apps/stream-only/src/
COPY packages/stream-core/src/buildStreamConfig.js /tierb/packages/stream-core/src/

# owv#194: the e2e driver scripts and config-dial spec are scanned by
# no_usd_viewer_dist.bats for leftover mode env plumbing.
COPY test/e2e/config-dial.spec.ts test/e2e/run-in-image.sh test/e2e/run-tier-b.sh /e2e-scan/

# Example source is checked by example_demo.bats (contract + node --test);
# the full example build (lint / vite / serve smoke) runs in the `example`
# stage above.
COPY examples/ /examples/

# Python line-coverage gate (#85): script/ci/*.py must stay at >= 90%.
# The specs run the CI scripts as subprocesses (`python3 /ci/x.py`, some with
# `-I -B`), so the hook is a .pth in the system dist-packages -- the one
# startup path `-I` keeps -- and it does nothing unless COVERAGE_PROCESS_START
# is set, which only the RUN below does. Threshold, denominator (all of /ci)
# and data location live in the rcfile, the single source for all three.
COPY test/coverage-gate/owv_coverage.pth /usr/lib/python3/dist-packages/owv_coverage.pth
COPY test/coverage-gate/python.coveragerc /coverage/python.coveragerc
# Read by coverage_gate_wiring.bats, which locks the JS gate (the flags in
# stream-core's `test` script) the way it locks the RUN below. Data only.
COPY packages/stream-core/package.json /coverage/stream-core.package.json

# The Tier B acceptance spec, for one wiring check only (#147):
# tier_b_boot_phases.bats asserts the spec prints the first-frame line the
# driver's parser (script/ci/tier_b_boot_phases.sh) reads back. The spec
# itself needs a GPU and runs only in Tier B.
COPY test/e2e/tier-b-visual.spec.ts /tier-b-spec/

COPY test/static-server.test.mjs /static-server/test/static-server.test.mjs
COPY script/static-server.mjs /static-server/script/

ARG USER
USER "${USER}"

WORKDIR /static-server
RUN mkdir -p /tmp/owv-floor-reports
ENV NODE_TEST_FLOOR_REPORT=/tmp/owv-floor-reports/static-server.json
RUN node --test --experimental-test-coverage --test-coverage-include=script/static-server.mjs --test-coverage-lines=90 --test-reporter=spec --test-reporter-destination=stdout --test-reporter=/ci/node_test_floor.mjs --test-reporter-destination=/tmp/owv-floor-reports/static-server.tap test/static-server.test.mjs
ENV NODE_TEST_FLOOR_REPORT=
WORKDIR /lint

# ONE bats run, measured, then the gate. `coverage report` exits non-zero
# below `fail_under`, which fails the build; the table it prints names each
# file's missed lines, so a red gate says where.
RUN --mount=type=bind,from=ctx-listing,source=/ctx,target=/ctx-snapshot,readonly \
    mkdir -p /tmp/owv-pycov /tmp/owv-floor-reports && \
    COVERAGE_PROCESS_START=/coverage/python.coveragerc bats /smoke_test/ && \
    python3 -m coverage combine -q --rcfile=/coverage/python.coveragerc && \
    python3 -m coverage report --rcfile=/coverage/python.coveragerc

# hadolint ignore=DL3059
RUN python3 -c 'import json; from pathlib import Path; \
    reports = Path("/tmp/owv-floor-reports"); \
    files = {Path(path).relative_to(root).as_posix(): count \
             for name, root in (("warmup.json", "/tierb"), ("producer-loss.json", "/tierb"), ("mode-evidence.json", "/tierb"), ("picture-evidence.json", "/tierb"), ("screen.json", "/tierb"), ("status-evidence.json", "/tierb"), ("webrtc-stats.json", "/tierb"), ("static-server.json", "/static-server")) \
             for path, count in json.loads((reports / name).read_text())["files"].items()}; \
    (reports / "node.json").write_text(json.dumps({"files": files}))' && \
    python3 /ci/check_test_floor.py collect-bats --smoke-dir /smoke_test --floor /floor/test-floor.json --out /tmp/owv-floor-reports/bats.json && \
    python3 /ci/check_test_floor.py check --stage devel-test --reports /tmp/owv-floor-reports --floor /floor/test-floor.json --record /tmp/owv-floor-verified/devel-test.json

############################## e2e-test ##############################
# Tier-1 browser config-dial e2e (#47). FROM runtime so it drives the REAL
# served dist at /app/stream-only/dist through the production entrypoint -- the one
# layer the curl-200 runtime smoke never reaches (does the booted bundle feed
# the injected SIGNALING_SERVER:PORT, and the media port, into the stream
# client?). No GPU / Isaac / Kit: the app dials a dead test host and we record
# what it dials. Standalone, @nvidia-FREE (test/e2e is outside the npm
# workspaces, so installing it here never touches the private streaming-library
# registry). Built only as a build-worker `extra_stage` (per-PR), never pushed.
#
# This stage MUST NOT be named after the standard pipeline stages
# (sys/devel-base/devel/devel-test/runtime-test/runtime) -- base#415 extra_stages
# blocklist.
FROM runtime AS e2e-test

ARG USER_NAME="user"
ARG USER_GROUP="user"
ARG USER="${USER_NAME}"
ARG GROUP="${USER_GROUP}"

# Browsers go to a world-readable path so the non-root USER can run them in the
# gate RUN below (Chromium refuses its sandbox as root). `node` comes from
# devel-base via runtime's FROM chain; `npm` does NOT -- `runtime` deletes it,
# so this stage COPYs it back from devel-base a few lines below.
ENV PLAYWRIGHT_BROWSERS_PATH="/opt/ms-playwright"

# Root for the apt install Playwright's `install --with-deps chromium` performs.
# hadolint ignore=DL3066
USER root

RUN apt-get update && \
    apt-get install -y --no-install-recommends python3 && \
    apt-get clean && \
    rm -rf /var/lib/apt/lists/*

# `runtime` deletes npm/npx so the SHIPPED image does not carry a package
# manager. This stage is never pushed and needs one to install Playwright, so it
# takes npm back from `devel-base` rather than the shipped image keeping it for
# everyone's benefit. `node` itself comes from runtime's FROM chain, as before.
COPY --from=devel-base /usr/lib/node_modules/npm /usr/lib/node_modules/npm
RUN ln -sf ../lib/node_modules/npm/bin/npm-cli.js /usr/bin/npm && \
    ln -sf ../lib/node_modules/npm/bin/npx-cli.js /usr/bin/npx

WORKDIR /e2e
COPY --chown="${USER}":"${GROUP}" test/e2e/ /e2e/
COPY --chown="${USER}":"${GROUP}" script/ci/check_test_floor.py test/test-floor.json /e2e-floor/
# tier-b-visual.spec.ts 以 ../../script/ci/visual_thresholds.json 讀門檻值
# （spec、driver 與 verify_tier_b_attestation.py 共用同一份，#88），從 /e2e
# 解析就是 /script/ci/。少了這一行 spec 載入不了；run-in-image.sh 的載入檢查會擋。
COPY --chown="${USER}":"${GROUP}" script/ci/visual_thresholds.json /script/ci/visual_thresholds.json
COPY --chown="${USER}":"${GROUP}" script/ci/producer-loss-limits.json /script/ci/producer-loss-limits.json

RUN apt-get update && \
    apt-get install -y --no-install-recommends xvfb imagemagick && \
    apt-get clean && \
    rm -rf /var/lib/apt/lists/*

# Install the e2e tooling (Playwright only -- no @nvidia) and the Chromium
# browser plus its OS deps. `--with-deps` apt-installs the headless libs.
# Browsers land in the world-readable PLAYWRIGHT_BROWSERS_PATH so the non-root
# user can launch them. hadolint ignore=DL3016
RUN npm ci --no-audit --no-fund && \
    npx playwright install --with-deps chromium && \
    chmod -R a+rx "${PLAYWRIGHT_BROWSERS_PATH}" && \
    chown -R "${USER}":"${GROUP}" /e2e

# Drop privilege: Chromium must not run as root. The gate renders+serves the
# stream-only dist via the entrypoint with distinctive test values, runs Playwright against
# the live server, and fails the build on any non-zero Playwright exit.
# Orchestration lives in run-in-image.sh (shellcheck-clean) so this RUN stays a
# single call rather than a giant inline script.
USER "${USER}"
RUN bash /e2e/run-in-image.sh
# hadolint ignore=DL3059
RUN python3 /e2e-floor/check_test_floor.py check --stage e2e-test --reports /tmp/owv-floor-reports --floor /e2e-floor/test-floor.json --record /tmp/owv-floor-verified/e2e-test.json

# THE RUNTIME IMAGE'S OWN START COMMAND, run as Docker would run it (#115).
# Everything above -- and runtime-test, and Tier B -- calls `/entrypoint.sh
# serve ...` with its own arguments, so the `ENTRYPOINT` + `CMD` of the
# `runtime` stage were executed by nothing: `${SERVE_PORT}` misspelled there
# left every test green while the deployed container restarted forever. This
# stage is FROM runtime, so the ENV the command reads is the image's own; the
# script takes the command from this Dockerfile (a build step cannot read its
# image config) and requires SERVE_PORT to serve the default app's index.html.
# Last in the stage on purpose: copying the Dockerfile invalidates only these
# two layers, not the Playwright install above.
COPY --chmod=0755 script/ci/runtime_default_cmd_smoke.sh /smoke/runtime_default_cmd_smoke.sh
COPY Dockerfile /smoke/Dockerfile
RUN /smoke/runtime_default_cmd_smoke.sh /smoke/Dockerfile runtime

############################## example ##############################
# Embeddable stream demo site (examples/embedded-site-demo). Vanilla
# TS + Vite, served on EXAMPLE_PORT (8080) -- independent of the main
# viewer so both can run at once. Reuses the same entrypoint, serving the
# example bundle at /app/stream-only/dist. Closes #15.
FROM devel-base AS example

ARG USER_NAME="user"
ARG USER_GROUP="user"
ARG USER="${USER_NAME}"
ARG GROUP="${USER_GROUP}"
ARG ENTRYPOINT_FILE="script/entrypoint.sh"

RUN apt-get update && \
    apt-get install -y --no-install-recommends python3 && \
    apt-get clean && \
    rm -rf /var/lib/apt/lists/*

COPY --chmod=0755 "./${ENTRYPOINT_FILE}" "/entrypoint.sh"
# Same orchestrator + helpers as the runtime/devel stages: this stage builds
# from devel-base, so those COPYs are not inherited and must be repeated.
COPY --chmod=0755 .base/dist/script/docker/runtime/ /usr/local/lib/base/

USER "${USER}"
ENV HOME="/home/${USER_NAME}"

WORKDIR /app
# Workspace-aware build: the example imports its sibling `stream-core`, so the
# whole npm workspace must be present and installed at the root (an isolated
# install of only the example can no longer resolve stream-core). The built
# example dist is placed at /app/stream-only/dist (owv#154) so the
# entrypoint renders it.
COPY --chown="${USER}":"${GROUP}" package.json package-lock.json .npmrc /app/
COPY --chown="${USER}":"${GROUP}" packages/stream-core /app/packages/stream-core
COPY --chown="${USER}":"${GROUP}" examples/embedded-site-demo /app/examples/embedded-site-demo
COPY --chown="${USER}":"${GROUP}" script/ci/check_test_floor.py /app/script/ci/check_test_floor.py
COPY --chown="${USER}":"${GROUP}" script/ci/node_test_floor.mjs /app/script/ci/node_test_floor.mjs
COPY --chown="${USER}":"${GROUP}" test/test-floor.json /app/test/test-floor.json
# Same committed lockfile as stream-only-build; the workspace is partial here
# too (no apps/), which npm ci tolerates.
RUN npm ci && \
    npm -w stream-core test && \
    npm -w embedded-site-demo run lint && \
    mkdir -p /tmp/owv-floor-reports && \
    export NODE_OPTIONS=--test-reporter=/app/script/ci/node_test_floor.mjs NODE_TEST_FLOOR_REPORT=/tmp/owv-floor-reports/example.json && \
    npm -w embedded-site-demo test && \
    unset NODE_OPTIONS NODE_TEST_FLOOR_REPORT && \
    python3 -c 'import json; from pathlib import Path; \
    reports = Path("/tmp/owv-floor-reports"); \
    files = {Path(path).relative_to("/app").as_posix(): count \
             for path, count in json.loads((reports / "example.json").read_text())["files"].items()}; \
    (reports / "node.json").write_text(json.dumps({"files": files}))' && \
    python3 /app/script/ci/check_test_floor.py check --stage example --reports /tmp/owv-floor-reports --floor /app/test/test-floor.json --record /tmp/owv-floor-verified/example.json

RUN --mount=type=bind,from=e2e-test,source=/tmp/owv-floor-verified,target=/verified/e2e-test \
    --mount=type=bind,from=devel-test,source=/tmp/owv-floor-verified,target=/verified/devel-test \
    --mount=type=bind,from=stream-only-build,source=/tmp/owv-floor-verified,target=/verified/stream-only-build \
    python3 /app/script/ci/check_test_floor.py verify-records --floor /app/test/test-floor.json --records /tmp/owv-floor-verified --records /verified/e2e-test --records /verified/devel-test --records /verified/stream-only-build

RUN npm -w embedded-site-demo run build && \
    mkdir -p /app/stream-only && \
    cp -r examples/embedded-site-demo/dist /app/stream-only/dist && \
    for f in /app/stream-only/dist/assets/*.js; do \
        if grep -q '__OWV_' "${f}"; then cp -- "${f}" "${f}.tmpl"; fi; \
    done && \
    test -n "$(ls /app/stream-only/dist/assets/*.js.tmpl 2>/dev/null)"
# Smoke: the static server answers 200 on 8080 (pre-render bundle is fine).
# Run in a bounded inner shell that backgrounds serve and exits as soon as a
# request succeeds; the build step tears the backgrounded server down on exit.
# SC2016: the $ expressions are meant for the inner `bash -c`, not the outer shell.
# hadolint ignore=SC2016
RUN timeout 30 bash -c 'serve -s /app/stream-only/dist -l 8080 & \
    for _ in $(seq 1 30); do \
        curl -fsS http://127.0.0.1:8080 >/dev/null 2>&1 && exit 0; \
        sleep 0.5; \
    done; \
    exit 1'

WORKDIR "${HOME}/work"

ENV SIGNALING_SERVER="127.0.0.1"
ENV SIGNALING_PORT="49100"
ENV SIGNALING_PROTOCOL="ws"
ENV EXAMPLE_PORT="8080"
# This stage builds no stream-only app, so /app/stream-only/dist (the fixed
# path the entrypoint renders, owv#154) holds the example bundle here.

ENTRYPOINT ["/usr/local/lib/base/entrypoint.sh"]
CMD ["sh", "-c", "exec serve -s /app/stream-only/dist -l ${EXAMPLE_PORT}"]
