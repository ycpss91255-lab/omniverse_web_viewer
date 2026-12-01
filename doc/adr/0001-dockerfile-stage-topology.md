# Dockerfile Stage Topology: Dedicated Build Stages + Lean Runtime From `devel-base`

The Dockerfile is a fork, not a linear chain. A dedicated build stage
(`stream-only-build`) produces the static dist; the shippable `runtime` stage
and the interactive `devel` stage are SIBLINGS, both `FROM devel-base`, and
each `COPY --from` the prebuilt dist. `runtime` is deliberately NOT `FROM devel`
and is NOT downstream of `devel`. (Originally there were two build stages,
`usd-viewer-build` and `stream-only-build`; `usd-viewer-build` was removed in
owv#155 under #37, see the Status section.)

## Context

The stage graph reads, to a first glance, as "wrong" in two recurring ways,
and this ADR exists so the next reviewer does not try to "fix" it:

1. "Shouldn't `runtime` come after `devel`?" -- i.e. `runtime` should
   `COPY --from=devel` the final artifact.
2. "Shouldn't the app builds come before `devel`?" -- i.e. `devel` should be
   downstream of the build stages.

Both intuitions describe a LINEAR pipeline `base -> build -> devel -> runtime`,
where `devel` is the builder and `runtime` is a stripped copy of it. That is a
valid pattern in general, but it conflicts with two properties this image must
hold:

- **Lean runtime (PRD D4 / S5).** The deployable image must carry only
  `node` + `serve` (from `devel-base`) plus the built dist -- no npm,
  no source tree, no app `node_modules`, no dev toolchain.

  Being `FROM devel-base` does not deliver that on its own, and for a long
  time it did not: `devel-base` apt-installs `sudo git curl ca-certificates`
  and the nodejs deb brings `npm` + `corepack` with it, so the published
  image carried all of them while this bullet said otherwise. Anyone sizing
  the sidecar's blast radius from this ADR was underestimating it. The
  `runtime` stage now removes what it does not ship (`npm`, `npx`,
  `corepack`, `git`, `sudo`) and `runtime-test` asserts their absence
  in-image, so this bullet is enforced rather than merely stated. One
  documented exception: **`curl` stays**, because the two `FROM runtime`
  test stages use it as their HTTP client (`RUNTIME_SMOKE_CMD` and
  `test/e2e/run-in-image.sh`), and removing it while `node` -- which has a
  global `fetch` -- remains would change the contract without changing what
  an attacker can do.
- **Two apps with different builds.** (Historical; see the owv#156 note below.)
  `usd-viewer` was the upstream `web-viewer-sample` built UNMODIFIED (D2) from
  its own `src/` + `npm install`; `stream-only` is our own app built through the
  npm WORKSPACE so it resolves its sibling `stream-core`. These were genuinely
  different build procedures.

Key fact that makes the "use devel as the builder" idea misleading: `devel`
was NOT a builder. It ran `npm install` and copied `src/` so a human could
rebuild in place (removed in owv#156), but it did NOT run `npm run build`; the dists it serves are
`COPY --from` the dedicated build stages. Making `runtime` copy from `devel`
would require turning `devel` into a dual-purpose dev-environment-plus-builder
that builds BOTH apps, and would put the fat `devel` image on the production
build path.

## Decision

Use the multi-stage builder pattern with DEDICATED build stages:

```
  sys -> devel-base
            |
            +- stream-only-build --(COPY dist)-> runtime  (ship, lean)
            |        |                              |
            |        |                              +- runtime-test
            |        |                              +- e2e-test
            |        |
            |        +-----------(COPY dist)-> devel
            |                                    |
            |                                    +- devel-test
            |                                       ^
            +- example  (demo site on EXAMPLE_PORT; | COPY bats / shellcheck /
            |            never shipped)             | hadolint / kcov / listing
            |                                       |
            |        test-tools-stage  (FROM ${TEST_TOOLS_IMAGE}; pull-only)
            |        kcov-builder      (FROM ${BASE_IMAGE}; builds glibc kcov)
            |        ctx-listing       (FROM busybox; build-context listing)
```

All TWELVE stages in the Dockerfile appear above (`sys`, `devel-base`,
`stream-only-build`, `runtime`, `devel`, `runtime-test`, `e2e-test`, `example`,
`test-tools-stage`, `kcov-builder`, `ctx-listing`, `devel-test`). The diagram
is the map someone reads before touching the file, so a stage missing from it
is a stage they do not know exists.

- `sys -> devel-base` is the shared foundation (`devel-base` installs `node` +
  `serve`).
- `stream-only-build` is `FROM devel-base`, runs its build, and stages its dist
  at `/app/stream-only/dist`. The `usd-viewer-build` stage was removed in
  owv#155 (upstream archived, see #37).
- `runtime` is `FROM devel-base` and `COPY --from` the stream-only dist. It is
  the only shippable image and stays lean.
- `devel` is a SIBLING `FROM devel-base` for interactive development; it also
  `COPY --from` the stream-only dist so the entrypoint
  behaves identically to `runtime` for `devel-test`.
- `runtime-test` / `e2e-test` are `FROM runtime`; `devel-test` is `FROM devel`.
- `example` is a further `FROM devel-base` sibling: it builds and serves
  `examples/embedded-site-demo` on `EXAMPLE_PORT`, independent of the viewer so
  both can run at once. It ships nothing and is never pushed.
- `test-tools-stage` is `FROM ${TEST_TOOLS_IMAGE}` and builds nothing: it exists
  only so `devel-test` can `COPY --from` bats / shellcheck / hadolint out of a
  pinned image instead of installing them.
- `kcov-builder` is `FROM ${BASE_IMAGE}` and builds a glibc `kcov` that
  `devel-test` copies in; `ctx-listing` is `FROM busybox` and records the
  top-level build-context entries for `devel-test` assertions. Neither ships.

## Consequences

Benefits (why dedicated builders beat devel-as-builder):

- **Lean runtime preserved.** `runtime FROM devel-base` carries no source /
  `node_modules` / toolchain. `runtime FROM devel` would inherit all of it.
- **Build procedures stay separated** from the dev image in their own stage
  instead of being crammed into `devel`. (Historically this separated the two
  different app builds.)
- **Parallel builds.** BuildKit builds `stream-only-build` concurrently with
  the other independent stages (`example`, `kcov-builder`, `ctx-listing`); a
  single in-`devel` build would serialize them. (Historically it also ran
  concurrently with `usd-viewer-build`.)
- **Cache isolation.** A dev-only change (bashrc, entrypoint, shell setup)
  invalidates `devel` but NOT the build stages, so the shipped dist stays
  cached. With devel-as-builder, dev churn would invalidate the artifact.
- **Production does not depend on the dev image.** The ship path
  `sys -> devel-base -> *-build -> runtime` never builds `devel`. Copying from
  `devel` would force the fat, slow dev image onto every production build.

Costs (accepted):

- `devel` and `stream-only-build` each run an install (NOT each run a build).
  Which install differs, and the difference is deliberate: `stream-only-build`
  (and the `example` stage) run `npm ci` from the committed workspace lockfile,
  because the bundle they emit is what ships; `usd-viewer-build` and `devel`
  used to run `npm install`, because that tree was the upstream
  `web-viewer-sample` submodule, which ships no lockfile and which D2 says is
  built UNMODIFIED. (owv#156, 2026-11-30: the `src` submodule, `.gitmodules`,
  `overlay/` and devel's upstream install are gone; only `npm ci` remains.)
  This duplicate install is the unavoidable price of keeping a separate
  interactive dev image AND dedicated builders; it buys all the benefits above.

## Alternatives considered

- **Linear `devel` as the builder** (`runtime COPY --from=devel`). Rejected:
  puts the fat dev image on the production build path, serializes the two app
  builds, couples artifact cache to dev churn, and forces both build procedures
  into one stage.
- **Build inside `runtime`** (no separate builders). Rejected: bloats the
  shippable image with npm + source + `node_modules`, the exact anti-pattern
  S5 removed.

## Status

Accepted.

### Update (owv#155, owv#156, under #37)

Upstream `web-viewer-sample` was archived, so the `usd-viewer` mode was removed
(#37). `usd-viewer-build` was deleted in owv#155 and the upstream submodule,
`overlay/` and `devel`'s upstream install were deleted in owv#156 (2026-11-30).
The decision itself (dedicated build stages; `runtime` and `devel` as siblings
`FROM devel-base`) is unchanged; only the number of build stages dropped from
two to one. The diagram and stage list above describe the current Dockerfile.
Passages marked "historical" describe the topology before that removal.
