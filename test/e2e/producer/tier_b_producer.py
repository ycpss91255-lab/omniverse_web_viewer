"""The scene Tier B looks at, run inside NVIDIA's official Isaac Sim image (#103).

Tier B (#48) needs a REAL Kit producer whose picture is known in advance: a
browser that renders "something" proves little unless the something is
guaranteed non-black. Until #103 that producer was a whole image owned by the
isaac repo (`isaac-stream-source`, its `producer` stage), which baked this
scene and its launcher in. The isaac owner decided (2026-11-20, isaac#426 /
isaac#432) that isaac provides the ENVIRONMENT only and every consumer brings
its own scene. So the scene lives here now -- and it runs on NVIDIA's
official `nvcr.io/nvidia/isaac-sim` image rather than an isaac-built one: the
viewer's contract is with NVIDIA's Kit, so that is what Tier B connects to.
The driver (script/ci/tier_b_visual_e2e.sh) bind-mounts this file read-only
and runs it with the image's own `/isaac-sim/python.sh`.

Moved from isaac's `src/script/stream_source_producer.py` as of isaac PR #253
(the Isaac Sim 6.0 livestream fix), cited by PR rather than by commit because
that repo's history is being rewritten. The scene is unchanged: the same
stage, the same camera, the same Kit settings, the same ready line. Two
things changed. The stream comes from the stock image's default experience
plus Kit's own `--enable omni.kit.livestream.app`, instead of a custom
experience file only the isaac image carries (_kit_args says why at boot and
not later). And
the ready line is built by a function, so the driver's wait is tested against
the line this file really prints rather than against a copy of it.

What the scene is: an EMPTY, lit stage -- a dome light (the background is
never black), a distant key light, and a 12 x 12 checkerboard floor authored
from code, framed by the default perspective camera. No external asset, so
nothing has to be downloaded and the frame is the same on every boot.

What this file takes from the image is only what NVIDIA ships in it:
`/isaac-sim/python.sh`, Isaac Sim, and the `omni.kit.livestream.app`
extension that creates the WebRTC stream.

Container contract: `--public-ip` / `--port` / `--media-port` default from
`PUBLIC_IP` / `ISAAC_SIGNAL_PORT` / `ISAAC_STREAM_PORT`, which is how the driver
passes them (`docker run -e ...`). Runs forever by default; `--run-seconds N`
(> 0) bounds a run.

Every isaacsim / omni / pxr / carb import is function-local. That is what lets
the devel-test image -- which has no Isaac Sim -- import this file and check its
argument and Kit-settings contract (test/bats/smoke/devel-test/
tier_b_producer.bats), and `app.close()` runs in `finally` so a failed scene
still shuts Kit down.
"""

import argparse
import os
import sys
import time

# The extension that creates the WebRTC stream. Loaded at Kit's boot via
# `--enable` (see _kit_args).
LIVESTREAM_EXTENSION = "omni.kit.livestream.app"

# The line the driver waits for before it lets a browser connect. Printed only
# after the stage is built and the camera framed -- the earlier
# `Streaming server started.` arrives about 11 s before there is anything to
# see, and a browser that connects inside that window gets a session that dies
# as the scene takes the app over (the driver's READY_MARKER note has the
# measurement). The driver holds the same string; tier_b_producer.bats checks
# that the line _ready_line() builds contains the driver's copy.
READY_MARKER = "[PRODUCER] empty lit stage streaming"

# Boot phase lines (#147). The driver splits the boot at them, so they are
# printed at exactly these two points and nowhere else:
#   START_MARKER      first thing main() does, before anything of Isaac Sim
#                     is imported -- Kit's boot starts here
#   APP_READY_MARKER  as soon as SimulationApp() returns -- Kit's own boot
#                     (extensions, the renderer) is over
#                     and only the scene is left to build
# Ours rather than Kit's own lines because Kit's console carries warnings and
# up only by default, and its wording changes between Kit generations. The
# driver holds copies; tier_b_producer.bats checks they agree and that main()
# prints them where stated.
START_MARKER = "[PRODUCER] scene script started"
APP_READY_MARKER = "[PRODUCER] SimulationApp started"

# The known-colour patch (owv#143). The verdict (script/ci/visual_thresholds.json
# patchColor / patchTolerance / minPatchFraction) counts frame pixels near this
# colour, so a lit picture of the WRONG scene (isaac's default grey grid,
# isaac#173) no longer passes on luma alone. Magenta because neither the grey
# checkerboard nor the default grid has pixels with R>=191, G<=64, B>=191.
# tier_b_producer.bats checks this equals the JSON's patchColor.
#
# The checkerboard is KEPT, not replaced: it holds the proven luma baseline
# (brightFraction 0.9998) and is the grey picture the patch has to be told
# apart from; replacing it would invalidate every observed fixture and gain
# nothing. The patch is one extra emissive panel.
PATCH_RGB = (255, 0, 255)
# Panel size in metres (width, height) and the centre of its face. Sized to
# cover a few percent of a 1920x1080 frame from the default camera
# (_frame_camera): about 5 x 3 m face-on at roughly 24 m distance.
PATCH_SIZE_M = (5.0, 3.0)
PATCH_CENTER_M = (0.0, 0.0, 1.6)
# Rotation about Z that turns the panel's face (+Y) toward the camera at
# azimuth -45 degrees (eye 15,-15).
PATCH_YAW_DEG = 225.0

DEFAULT_SIGNAL_PORT = 49100
# 6.0 makes the WebRTC media port explicit and separately bindable. Two
# producers on one host collide on it even with distinct signalling ports,
# so it is part of the container contract rather than an implicit default.
DEFAULT_STREAM_PORT = 47998


def _env_port(name, default):
    """Port from env var NAME, else DEFAULT (also for a non-integer value)."""
    raw = os.environ.get(name, "")
    try:
        return int(raw) if raw else default
    except ValueError:
        return default


def _build_arg_parser():
    """Argparse surface for the producer.

    Pure and Isaac-free so the devel-test image can check it. Every flag
    defaults from the environment (the container contract); an explicit flag
    always wins over the environment.
    """
    ap = argparse.ArgumentParser(
        description=(
            "Boot a deterministic non-black checkerboard stage and "
            "livestream it over WebRTC for owv's Tier B visual e2e (#48, "
            "#103)."
        )
    )
    ap.add_argument(
        "--public-ip",
        default=os.environ.get("PUBLIC_IP", ""),
        help="publicEndpointAddress for the WebRTC signaling handshake "
             "(default: $PUBLIC_IP, else the container address).",
    )
    ap.add_argument(
        "--port",
        type=int,
        default=_env_port("ISAAC_SIGNAL_PORT", DEFAULT_SIGNAL_PORT),
        help="WebRTC signaling port "
             f"(default: $ISAAC_SIGNAL_PORT, else {DEFAULT_SIGNAL_PORT}).",
    )
    ap.add_argument(
        "--media-port",
        type=int,
        default=_env_port("ISAAC_STREAM_PORT", DEFAULT_STREAM_PORT),
        help="WebRTC media port "
             f"(default: $ISAAC_STREAM_PORT, else {DEFAULT_STREAM_PORT}). "
             "Explicit since 6.0: two producers on one host collide here "
             "even with distinct signalling ports.",
    )
    ap.add_argument(
        "--run-seconds",
        type=float,
        default=0.0,
        help="0 = run forever (producer); >0 = bounded run (test / smoke).",
    )
    return ap


def _kit_args(port, public_ip, media_port=DEFAULT_STREAM_PORT):
    """The Kit argv the Isaac Sim 6.x livestream stack actually reads.

    5.x read `--/app/livestream/port` and `--/app/livestream/
    publicEndpointAddress`; 6.0 moved them under `--/exts/
    omni.kit.livestream.app/primaryStream/`. Kit does not reject an unknown
    setting, so the old spelling is silently inert -- which is why the exact
    paths are checked, not just "some port flag is present".

    `streamType` is the setting that makes `omni.kit.livestream.app` create a
    stream at all ("creates a primary stream at startup if the streamType
    setting is defined"). The extension itself is loaded here too, with
    Kit's own `--enable`, so the stream exists from boot.

    NOT `enable_extension()` after SimulationApp starts, although that is
    what NVIDIA's livestream example does. Measured on the official 6.2.0.1
    image: enabled late, the first browser session got frames that ADVANCED
    but were black, then `Session stopped: SERVER_DISCONNECTED` -- three runs
    out of three, and the warm-up accepts advancing frames, so Tier B failed.
    Enabled at boot, the same runs reached a real picture by the third
    session, twice out of twice. The stock image's own default experience is
    unchanged; only when the extension loads moved.
    """
    args = [
        "--/app/livestream/nvcf/quitOnSessionEnded=false",
        "--/exts/omni.kit.livestream.app/primaryStream/streamType=webrtc",
        "--enable",
        LIVESTREAM_EXTENSION,
        f"--/exts/omni.kit.livestream.app/primaryStream/signalPort={port}",
        f"--/exts/omni.kit.livestream.app/primaryStream/streamPort={media_port}",
    ]
    if public_ip:
        args.append(
            f"--/exts/omni.kit.livestream.app/primaryStream/publicIp={public_ip}"
        )
    return args


def _ready_line(port, public_ip):
    """The line printed once there is something to see (see READY_MARKER)."""
    return f"{READY_MARKER}; port={port} public_ip={public_ip or '(container)'}"


def _build_empty_lit_stage():
    """Author the deterministic empty-but-lit checkerboard stage."""
    import omni.usd
    from pxr import Gf, Sdf, UsdGeom, UsdLux, UsdPhysics, UsdShade

    ctx = omni.usd.get_context()
    ctx.new_stage()
    stage = ctx.get_stage()
    UsdGeom.SetStageUpAxis(stage, UsdGeom.Tokens.z)

    # Gravity scene (harmless; nothing to fall, keeps physics init happy).
    scene = UsdPhysics.Scene.Define(stage, "/physicsScene")
    scene.CreateGravityDirectionAttr().Set((0.0, 0.0, -1.0))
    scene.CreateGravityMagnitudeAttr().Set(9.81)

    # Dome fills the background so the frame is never black; distant key for
    # a bit of shading on the floor.
    dome = UsdLux.DomeLight.Define(stage, "/World/DomeLight")
    dome.CreateIntensityAttr(250.0)
    key = UsdLux.DistantLight.Define(stage, "/World/KeyLight")
    key.CreateIntensityAttr(700.0)
    key.CreateAngleAttr(0.53)
    UsdGeom.Xformable(key.GetPrim()).AddRotateXYZOp().Set(
        Gf.Vec3f(-45.0, 30.0, 0.0)
    )

    # A checkerboard floor (alternating light/dark tiles): a clearly lit
    # reference surface, deterministic, with no external texture asset. Built
    # as an N x N grid of flat tiles bound to two UsdPreviewSurface materials
    # by parity.
    def _mat(path, rgb):
        m = UsdShade.Material.Define(stage, path)
        s = UsdShade.Shader.Define(stage, path + "/Shader")
        s.CreateIdAttr("UsdPreviewSurface")
        s.CreateInput("diffuseColor", Sdf.ValueTypeNames.Color3f).Set(
            Gf.Vec3f(*rgb)
        )
        s.CreateInput("roughness", Sdf.ValueTypeNames.Float).Set(0.7)
        s.CreateInput("metallic", Sdf.ValueTypeNames.Float).Set(0.0)
        m.CreateSurfaceOutput().ConnectToSource(s.ConnectableAPI(), "surface")
        return m

    light_tile = _mat("/World/Looks/TileLight", (0.62, 0.62, 0.64))
    dark_tile = _mat("/World/Looks/TileDark", (0.15, 0.15, 0.17))

    UsdGeom.Xform.Define(stage, "/World/Ground")
    n_tiles = 12
    tile_m = 1.0
    half = n_tiles * tile_m / 2.0
    for i in range(n_tiles):
        for j in range(n_tiles):
            t = UsdGeom.Cube.Define(stage, f"/World/Ground/tile_{i}_{j}")
            t.CreateSizeAttr(1.0)
            tx = UsdGeom.Xformable(t.GetPrim())
            cx = -half + (i + 0.5) * tile_m
            cy = -half + (j + 0.5) * tile_m
            tx.AddTranslateOp().Set(Gf.Vec3d(cx, cy, -0.01))
            tx.AddScaleOp().Set(Gf.Vec3f(tile_m, tile_m, 0.02))
            UsdShade.MaterialBindingAPI.Apply(t.GetPrim()).Bind(
                light_tile if (i + j) % 2 == 0 else dark_tile
            )

    # The known-colour patch (owv#143, see PATCH_RGB). Emissive with no
    # diffuse, so the on-screen colour does not depend on the dome/key light.
    patch_mat = UsdShade.Material.Define(stage, "/World/Looks/ColorPatch")
    patch_shader = UsdShade.Shader.Define(stage, "/World/Looks/ColorPatch/Shader")
    patch_shader.CreateIdAttr("UsdPreviewSurface")
    patch_shader.CreateInput("diffuseColor", Sdf.ValueTypeNames.Color3f).Set(
        Gf.Vec3f(0.0, 0.0, 0.0)
    )
    patch_shader.CreateInput("emissiveColor", Sdf.ValueTypeNames.Color3f).Set(
        Gf.Vec3f(*(c / 255.0 for c in PATCH_RGB))
    )
    patch_mat.CreateSurfaceOutput().ConnectToSource(
        patch_shader.ConnectableAPI(), "surface"
    )
    panel = UsdGeom.Cube.Define(stage, "/World/ColorPatch")
    panel.CreateSizeAttr(1.0)
    panel_xf = UsdGeom.Xformable(panel.GetPrim())
    panel_xf.AddTranslateOp().Set(Gf.Vec3d(*PATCH_CENTER_M))
    panel_xf.AddRotateZOp().Set(PATCH_YAW_DEG)
    panel_xf.AddScaleOp().Set(
        Gf.Vec3f(PATCH_SIZE_M[0], 0.05, PATCH_SIZE_M[1])
    )
    UsdShade.MaterialBindingAPI.Apply(panel.GetPrim()).Bind(patch_mat)


def _frame_camera():
    """Pull the default perspective camera back and up to frame the floor."""
    try:
        from isaacsim.core.utils.viewports import set_camera_view
    except Exception:  # noqa: BLE001 -- older module path
        from omni.isaac.core.utils.viewports import set_camera_view
    set_camera_view(
        eye=[15.0, -15.0, 11.0],
        target=[0.0, 0.0, 0.0],
        camera_prim_path="/OmniverseKit_Persp",
    )


def main():
    print(START_MARKER, flush=True)

    # parse_known_args (not parse_args) so any Kit `--/app/...` args a caller
    # already put on the command line are ignored by argparse rather than
    # erroring out.
    args, _ = _build_arg_parser().parse_known_args()

    # Kit args must be in sys.argv before SimulationApp() reads them.
    # Appended as a whole, not de-duplicated one token at a time: `--enable`
    # and the extension name are a PAIR, and skipping an `--enable` that is
    # already present would leave the name dangling. A setting given twice
    # with the same value is harmless.
    sys.argv += _kit_args(args.port, args.public_ip, args.media_port)

    from isaacsim import SimulationApp

    # The DEFAULT experience of the stock image -- no custom experience file.
    # The stream itself comes from `--enable omni.kit.livestream.app` in
    # _kit_args, i.e. it exists from Kit's boot (see that function for why
    # not enable_extension() afterwards).
    app = SimulationApp({"headless": True})
    print(APP_READY_MARKER, flush=True)
    try:
        import carb
        import omni.timeline

        # Auto-exposure off, so the lit stage reads true instead of washed out.
        carb.settings.get_settings().set("/rtx/post/histogram/enabled", False)

        _build_empty_lit_stage()

        timeline = omni.timeline.get_timeline_interface()
        timeline.play()
        for _ in range(60):
            app.update()

        try:
            _frame_camera()
            for _ in range(15):
                app.update()
        except Exception as cam_exc:  # noqa: BLE001 -- a default view still streams
            print(f"[PRODUCER] camera framing skipped: {cam_exc}", flush=True)

        print(_ready_line(args.port, args.public_ip), flush=True)

        if args.run_seconds > 0:
            t_end = time.monotonic() + args.run_seconds
            while time.monotonic() < t_end:
                app.update()
        else:
            while True:
                app.update()
        print("[EXIT CLEAN]", flush=True)
    except Exception as exc:  # noqa: BLE001 -- log it, then re-raise
        import traceback
        print(f"[RAISED] {type(exc).__name__}: {exc}", flush=True)
        print("[TRACEBACK]\n" + traceback.format_exc(), flush=True)
        raise
    finally:
        app.close()


if __name__ == "__main__":
    main()
