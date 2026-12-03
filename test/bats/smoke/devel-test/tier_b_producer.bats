#!/usr/bin/env bats
#
# The contract of test/e2e/producer/tier_b_producer.py, the scene Tier B looks
# at (#103).
#
# That file used to be isaac's (`src/script/stream_source_producer.py`, baked
# into the `isaac-stream-source` image) and isaac tested it there. Moving the
# scene here moves the obligation with it: nothing in isaac checks this copy,
# and the only other thing that runs it is Tier B itself -- nightly, on a GPU,
# where a wrong Kit setting costs a 15-minute boot timeout and a log that says
# "booted fine". So the parts that can be checked without Isaac Sim are checked
# here, in the devel-test image, which has python3 and no Isaac at all.
#
# What is NOT here, because it cannot be: the stage, the camera and the
# streaming itself need Kit and a GPU. Tier B is their test, and its frame
# thresholds are the assertion that the scene is not black.
#
# The scene is copied into the image at /e2e-producer/ by the `devel-test`
# stage; the Tier B driver is at /ci/.

SCENE="/e2e-producer/tier_b_producer.py"
DRIVER="/ci/tier_b_visual_e2e.sh"

setup() {
  load "${BATS_TEST_DIRNAME}/test_helper"
}

# _py [VAR=VALUE ...] CODE -- run python CODE with the scene imported as `p`.
# The three variables the scene reads are cleared first, so each test states
# exactly the environment it means; any VAR=VALUE arguments are then set.
_py() {
  local code="${!#}"
  local -a envs=("${@:1:$#-1}")
  env -u PUBLIC_IP -u ISAAC_SIGNAL_PORT -u ISAAC_STREAM_PORT "${envs[@]}" \
    python3 -c "import importlib.util, sys
spec = importlib.util.spec_from_file_location('p', sys.argv[1])
p = importlib.util.module_from_spec(spec)
spec.loader.exec_module(p)
${code}" "${SCENE}"
}

# why: Every isaacsim / omni / pxr / carb import must stay function-local, or
# nothing outside an Isaac Sim image can load the file -- including these
# tests, which would then silently stop being able to check anything
@test "tier_b_producer: importing the scene loads no Isaac module" {
  run _py '
leaked = sorted(m for m in sys.modules
                if m.partition(".")[0] in {"isaacsim", "omni", "pxr", "carb"})
print("leaked=" + ",".join(leaked))'
  assert_success
  assert_output "leaked="
}

# why: The verdict (verify_tier_b_attestation.py and the spec's final
# assertion; the warm-up stays luma-only, see isPicture) counts pixels near patchColor in visual_thresholds.json. A scene
# that paints the patch a different colour would make every real frame fail
# the patch check (owv#143), and nothing hosted would say why, so the scene's
# patch colour is compared with the one the verdict looks for.
@test "tier_b_producer: the scene's patch colour is the one the verdict counts (owv#143)" {
  run _py '
import json
with open("/ci/visual_thresholds.json") as f:
    want = json.load(f)["patchColor"]
print("scene=" + ",".join(str(c) for c in p.PATCH_RGB))
print("verdict=" + ",".join(str(c) for c in want))'
  assert_success
  assert_output "scene=255,0,255
verdict=255,0,255"
}

# why: The driver passes nothing but the environment, so the defaults are the
# values Tier B runs with whenever a variable is missing
@test "tier_b_producer: with no environment it uses the documented defaults" {
  run _py '
a = p._build_arg_parser().parse_args([])
print(repr(a.public_ip), a.port, a.media_port, a.run_seconds)'
  assert_success
  assert_output "'' 49100 47998 0.0"
}

# why: This is how the driver hands the scene its ports (`docker run -e`), so
# it is the wiring Tier B depends on, not an incidental convenience
@test "tier_b_producer: the environment sets the address and both ports" {
  run _py PUBLIC_IP=10.1.2.3 ISAAC_SIGNAL_PORT=50555 ISAAC_STREAM_PORT=47777 '
a = p._build_arg_parser().parse_args([])
print(a.public_ip, a.port, a.media_port)'
  assert_success
  assert_output "10.1.2.3 50555 47777"
}

# why: An explicit flag wins over the environment, in both spellings argparse
# accepts -- a separate value and an `=` value
@test "tier_b_producer: a flag overrides the environment, spaced or with =" {
  run _py PUBLIC_IP=10.1.2.3 ISAAC_SIGNAL_PORT=50555 '
a = p._build_arg_parser().parse_args(["--public-ip", "9.9.9.9", "--port", "40000"])
b = p._build_arg_parser().parse_args(["--public-ip=8.8.8.8", "--port=40001"])
print(a.public_ip, a.port, b.public_ip, b.port)'
  assert_success
  assert_output "9.9.9.9 40000 8.8.8.8 40001"
}

# why: A port that is not a number falls back to the default instead of
# killing the scene with a traceback before Kit even starts
@test "tier_b_producer: a non-numeric port in the environment falls back" {
  run _py ISAAC_SIGNAL_PORT=abc ISAAC_STREAM_PORT=4799x '
a = p._build_arg_parser().parse_args([])
print(a.port, a.media_port)'
  assert_success
  assert_output "49100 47998"
}

# why: Isaac Sim 6.x reads the livestream settings under
# `/exts/omni.kit.livestream.app/primaryStream/` and silently ignores the 5.x
# `/app/livestream/*` paths -- the shape of isaac#252, where an image booted,
# reported ready, and bound no port. `streamType` is what makes the extension
# create a stream at all
@test "tier_b_producer: the Kit settings use the 6.x livestream paths" {
  run _py '
for a in p._kit_args(port=49399, public_ip="10.1.2.3", media_port=47998):
    print(a)'
  assert_success
  assert_line "--/exts/omni.kit.livestream.app/primaryStream/streamType=webrtc"
  assert_line "--/exts/omni.kit.livestream.app/primaryStream/signalPort=49399"
  assert_line "--/exts/omni.kit.livestream.app/primaryStream/streamPort=47998"
  assert_line "--/exts/omni.kit.livestream.app/primaryStream/publicIp=10.1.2.3"
  assert_line "--/app/livestream/nvcf/quitOnSessionEnded=false"
  refute_output --partial "/app/livestream/port"
  refute_output --partial "publicEndpointAddress"
}

# why: The extension that creates the stream must load at Kit's BOOT. Enabled
# later (what NVIDIA's livestream example does), the first session on the
# official 6.2.0.1 image got advancing BLACK frames and then
# SERVER_DISCONNECTED, 3 runs of 3 -- and the warm-up accepts advancing
# frames, so Tier B failed. `--enable` and the name must stay adjacent
@test "tier_b_producer: the livestream extension loads at Kit's boot" {
  run _py '
a = p._kit_args(port=49100, public_ip="")
i = a.index("--enable")
print(a[i + 1])'
  assert_success
  assert_output "omni.kit.livestream.app"
}

# why: With no address, Kit uses the container's own; passing an empty
# publicIp would advertise an empty endpoint instead
@test "tier_b_producer: no public address means no publicIp setting" {
  run _py '
print([a for a in p._kit_args(port=49100, public_ip="") if "publicIp" in a])'
  assert_success
  assert_output "[]"
}

# why: The driver waits for one exact line before it lets a browser connect.
# If the scene's line and the driver's copy drift apart, Tier B becomes a boot
# timeout with nothing in either log saying why
@test "tier_b_producer: the line the scene prints is the line the driver waits for" {
  local marker
  marker="$(sed -n "s/^READY_MARKER='\(.*\)'\$/\1/p" "${DRIVER}")"
  [ -n "${marker}" ]

  run _py 'print(p._ready_line(49399, "127.0.0.1")); print(p._ready_line(49100, ""))'
  assert_success
  assert_line --index 0 --partial "${marker}"
  assert_line --index 1 --partial "${marker}"
}

# why: The driver splits the boot at two more lines the scene prints, Kit's
# start and SimulationApp's return (#147). Same failure mode as the ready
# line if the copies drift: a phase that is silently never seen
@test "tier_b_producer: the boot lines the scene prints are the ones the driver reads" {
  local start app
  start="$(sed -n "s/^KIT_START_MARKER='\(.*\)'\$/\1/p" "${DRIVER}")"
  app="$(sed -n "s/^APP_READY_MARKER='\(.*\)'\$/\1/p" "${DRIVER}")"
  [ -n "${start}" ]
  [ -n "${app}" ]

  run _py 'print(p.START_MARKER); print(p.APP_READY_MARKER)'
  assert_success
  assert_line --index 0 "${start}"
  assert_line --index 1 "${app}"
}

# why: Where the scene prints them is what makes them phase boundaries: the
# start line before anything of Isaac Sim is imported, the app line only once
# SimulationApp() has returned. Checked by running main() against a stand-in
# `isaacsim` that announces its import and its construction; the scene then
# fails on the missing `carb`, as it would on any broken scene, and closes
FAKE_ISAACSIM_MAIN='
import importlib.abc, importlib.machinery

class _App:
    def __init__(self, config):
        print("[FAKE] SimulationApp constructed", flush=True)
    def close(self):
        print("[FAKE] SimulationApp closed", flush=True)

class _Finder(importlib.abc.MetaPathFinder, importlib.abc.Loader):
    def find_spec(self, name, path, target=None):
        if name == "isaacsim":
            return importlib.machinery.ModuleSpec(name, self)
        return None
    def create_module(self, spec):
        return None
    def exec_module(self, module):
        print("[FAKE] import isaacsim", flush=True)
        module.SimulationApp = _App

sys.meta_path.insert(0, _Finder())
sys.argv = ["tier_b_producer.py"]
try:
    p.main()
except ImportError:
    pass
'
@test "tier_b_producer: main prints the start line before Isaac Sim, the app line after it" {
  run _py "${FAKE_ISAACSIM_MAIN}"
  assert_success
  assert_line --index 0 "$(_py 'print(p.START_MARKER)')"
  assert_line --index 1 "[FAKE] import isaacsim"
  assert_line --index 2 "[FAKE] SimulationApp constructed"
  assert_line --index 3 "$(_py 'print(p.APP_READY_MARKER)')"
  assert_output --partial "[FAKE] SimulationApp closed"
}

# why: `--help` must work on a host without Isaac Sim, which is the cheapest
# proof that the file parses and its top level imports nothing heavy
@test "tier_b_producer: --help works without Isaac Sim" {
  run python3 "${SCENE}" --help
  assert_success
  assert_output --partial "--public-ip"
  assert_output --partial "--media-port"
  assert_output --partial "--run-seconds"
}
