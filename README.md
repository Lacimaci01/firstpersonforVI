# True First Person Head Camera

A VISE Luau script for GTA VI 1.0.2.1, single-player only. The camera sits at the character's eyes and follows the animated head bone, while the mouse keeps full control of where you look.

Written against VISE 0.9.10. No native code is needed. Also works on new VISE versions

## WARNING: This mod has only been tested on Larp More Better with NVIDIA RTX 5060 Ti GPU, on seperate runtimes, or GPUs the installation process and compatibility might be different

## Install

Copy the files into the `scripts` folder next to `vise.ini`. In PowerShell, from this folder:

```powershell
Copy-Item .\scripts\head_camera.luau "$env:LOCALAPPDATA\larp-more-better\bin\scripts\"
```

```powershell
Copy-Item .\scripts\lib\head_camera_*.luau "$env:LOCALAPPDATA\larp-more-better\bin\scripts\lib\"
```

The second command also replaces an installed `head_camera_config.luau`, so back it up if you changed it.

Start the game. `vise.log` should contain `head-camera: ready, press F9 to toggle`.

**Uninstall:** delete the three `head_camera*.luau` files from `scripts` and `scripts\lib`.

## Controls

| Key | Action |
| --- | --- |
| F9 | First person on / off |

Don't run it together with VISE Menu's own First-Person or Freecam: they also take over the camera.

## Settings

Edit `scripts\lib\head_camera_config.luau`. If a change doesn't show up in-game, re-save `head_camera.luau` too, or restart the game. After a reload, press F9 again.

| Setting | Default | Meaning |
| --- | --- | --- |
| `toggle_key` | `"F9"` | On/off key |
| `forward_offset` | `0.12` | Metres ahead of the head bone |
| `vertical_offset` | `0.08` | Metres above the head bone |
| `smoothing_ms` | `40` | Head-bob smoothing, 0 = off. Mouse look is never smoothed |
| `fov` | `70` | Field of view, 0 = the game's own, including aim zoom |
| `near_clip` | `0.08` | Metres in front of the camera that are not drawn |
| `hide_head`, `head_scale` | `true`, `0.01` | Shrinks the head bone only |
| `enable_in_vehicles` | `true` | Keep first person in vehicles |
| `wall_probe`, `wall_probe_flags` | `true`, `17` | Pulls the eye back from walls |
| `lead_frames` | `0` | Compensates if the camera trails the body |
| `look_source`, `axes_sensitivity` | `"gameplay"`, `3.0` | Fallback if the view doesn't turn |

## How it works

Every script tick it reads the world position of `SKEL_Head`, smooths it relative to the body, adds the eye offset and moves a scripted camera there. The rotation is copied from the game's own camera. Turning it off, reloading or removing the script, dying, or a screen fade destroys the camera and shows the head again. After dying or a fade it comes back by itself.

## What has been tested

**Offline**
- 29 behaviour tests that run the mod's files in LuaJIT against a fake game: `python tests\run_tests.py` (uses the `lua51.dll` from OBS Studio, or pass a path to another one).
- VISE's `validate-luau-scripts.py --strict`: 0 errors, 0 warnings. It checks native names and known hazards, not Luau syntax.

**Not tested: anything in the game, or in VISE's own Luau runtime.** Check these first:

| Check | If it fails |
| --- | --- |
| The script loads | Look for a `head_camera` error in `vise.log` |
| The mouse turns the view | Set `look_source = "axes"` (walking direction may then not match the view) |
| Face and hair are gone, body still visible | Raise `near_clip` or `forward_offset`. VISE doesn't document whether shrinking a bone also shrinks the face bones attached to it |
| The camera stays with the head while sprinting | Set `lead_frames = 1` |
| `wall probe works` appears in `vise.log` near a wall | Try other `wall_probe_flags`, or set `wall_probe = false`. No VISE script uses these natives, so their signatures come from the vi-natives database |

## Known limits

- **Aiming:** shots still follow the game's third-person camera, so they can land slightly off-centre.
- **Cutscenes:** turn it off with F9. The script can't detect them.
- **Offsets use world up**, so the eye is a few centimetres off when the character lies down or tumbles.
