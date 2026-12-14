# Command coverage

| Checkout | Command | Kind | Evidence |
|---|---|---|---|
| isaac | `OWV_IMAGE=ghcr.io/ycpss91255-lab/omniverse_web_viewer:1.2.3-rc1 just run stream` | invocation | manual: Run from an isaac checkout to test an image override; step: Run the invocation and confirm the viewer uses the specified image and displays the stream at the printed URL. |
| isaac | `just docker build -t stream` | invocation | manual: Run from an isaac checkout to build its stream target; step: Run the invocation in isaac and verify that the stream image builds successfully. |
| isaac | `just run stream` | invocation | manual: Run from an isaac checkout with the default viewer image; step: Run the invocation and confirm the stream appears at the printed viewer URL. |
| owv | `bash script/ci/runtime_boot_smoke.sh` | invocation | job: `runtime-boot` |
| owv | `just base completions` | recipe | manual: Completion depends on the interactive shell; step: Run `just base completions install --shell bash` with a temporary XDG data directory, then load the installed script and tab-complete a recipe name. |
| owv | `just base default` | recipe | manual: The module listing is checked manually; step: Run the recipe and confirm it lists the base recipes. |
| owv | `just base help` | recipe | manual: The help text is checked manually; step: Run the recipe and confirm it describes the base subcommands. |
| owv | `just base init` | recipe | manual: Initialization writes downstream project files; step: Run the recipe in a disposable checkout and confirm it seeds the downstream files. |
| owv | `just base update` | recipe | manual: The update check depends on upstream release information; step: Run the recipe and compare its update status with the installed and latest upstream versions. |
| owv | `just base upgrade` | recipe | manual: The upgrade modifies the vendored subtree; step: Run the recipe with a known newer tag in a disposable checkout and confirm the subtree reaches that version. |
| owv | `just default` | recipe | manual: The root listing is checked manually; step: Run the recipe and confirm it lists the base, docker, and template modules. |
| owv | `just docker build` | recipe | manual: CI builds through call-docker-build, bypassing just. Recipe execution is tracked in owv#306; step: Run the recipe and verify that the configured viewer image builds successfully.; interim job: `call-docker-build` |
| owv | `just docker build -t e2e-test` | invocation | manual: CI builds through call-docker-build, bypassing just. Recipe execution is tracked in owv#306; step: Run the invocation and confirm the e2e-test stage completes successfully.; interim job: `call-docker-build` |
| owv | `just docker default` | recipe | manual: The module listing is checked manually; step: Run the recipe and confirm it lists the docker recipes. |
| owv | `just docker exec` | recipe | manual: The recipe requires a running container; step: Run the recipe against a running development container and verify the shell is inside that container. |
| owv | `just docker help` | recipe | manual: The help text is checked manually; step: Run the recipe and confirm it describes the docker subcommands. |
| owv | `just docker prune` | recipe | manual: The recipe can delete local Docker resources; step: Run the recipe with disposable Docker resources and verify unused resources are removed. |
| owv | `just docker run` | recipe | manual: CI starts the viewer through runtime-boot, bypassing just. Recipe execution is tracked in owv#306; step: Run the recipe with a built image and confirm the configured service starts.; interim job: `runtime-boot` |
| owv | `just docker run -t runtime -d` | invocation | manual: CI starts the viewer through runtime-boot, bypassing just. Recipe execution is tracked in owv#306; step: Run the invocation and confirm the detached runtime service serves the viewer page.; interim job: `runtime-boot` |
| owv | `just docker setup` | recipe | manual: Setup output depends on checkout configuration; step: Run the recipe with apply in a disposable checkout and confirm it regenerates compose.yaml and the environment files. |
| owv | `just docker setup-tui` | recipe | manual: The TUI requires an interactive terminal; step: Run the recipe in a disposable checkout, save a setting, and verify the change in setup.toml. |
| owv | `just docker start` | recipe | manual: This recipe combines a local build and launch; step: Run the recipe and confirm the image builds and its configured service starts. |
| owv | `just docker stop` | recipe | manual: CI tears down the viewer through runtime-boot, bypassing just. Recipe execution is tracked in owv#306; step: Run the recipe after starting a disposable service and verify its container is removed.; interim job: `runtime-boot` |
| owv | `just template default` | recipe | manual: The module help is checked manually; step: Run the recipe and confirm it shows the template subcommands. |
| owv | `just template help` | recipe | manual: The help text is checked manually; step: Run the recipe and confirm it describes how to create a command group. |
| owv | `just template new` | recipe | manual: Scaffolding writes files and updates the local registry; step: Run the recipe with a new group name in a disposable checkout and verify its files and registry entry. |
