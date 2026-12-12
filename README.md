# PanelSense

A calming, touchable panel that hides off the edge of your screen. It is invisible until you push the cursor against the edge, then it slides in with one immersive world: leaves to sweep, water to ripple, sand to rake, plankton that glow, strings of light, a lens of dots. Each has detailed visuals, procedural sound and trackpad haptics. No scores, streaks, timers or notifications.

![All six worlds](docs/screens/final-all-worlds.png)

## Run it

Requires macOS 14 or later and the Xcode command line tools.

```bash
./scripts/run.sh
```

That builds a Release `.app` (`build/PanelSense.app`, ad-hoc signed, no Dock icon) and launches it. `UNIVERSAL=1 ./scripts/build.sh` builds arm64 + x86_64.

Push the cursor against the right edge of the screen, or press **⌃⌥Space**. Move the cursor away (or press the shortcut again) to put it back. **⌘,** opens Settings while the panel is open; right-click (or a still half-second press) on the panel shows a Settings / Hide menu.

## The worlds

| World | What it does |
|---|---|
| **Leaf Pile** | 150–310 procedurally veined maple, oak, birch and beech leaves with normal-mapped relief, translucency on lifted leaves and shadows that grow with lift. Sweeps push, lift, spin and flutter them. Granular rustle. |
| **Still Water** | A wave simulation refracting a lit stream bed with caustics, a Fresnel sky reflection, a sun glint and chromatic dispersion at strong crests. Drag to ripple, click to drop a stone (Force Touch scales it). |
| **Raked Sand** | A 2× height map with grain, berms, cavity darkening and a ray-marched self-shadow. Six tools, chosen from a compact glass picker beside Smooth: **Rake** (3, 5 or 7 tines), **Fine comb** (13 thin tines), **Finger** (one soft groove), **Smoother** (presses a band flat), **Stamp** (shell, leaf or ring) and **Pebble** (click to set a stone the tools flow around, click it again to lift it). Four sands (white, dune, volcanic grey, obsidian) and a grain control. Each tool has its own sound and haptic. |
| **Night Tide** | Dark water, light shafts, bokeh and a field of plankton that glow where stirred and fade, with a glowing wake and sparse chimes. |
| **Light Harp** | Strings of light, each a damped wave, plucked where you cross them, tuned to a scale so any sweep is musical. |
| **Dot Field** | A lattice that swells and parts like a lens with spring physics. Click for a radial wave. |

## Settings

Open from the menu bar item (or ⌘, from the panel). Two sections:

- **Worlds** – a live, touchable preview of the real world in a panel-shaped frame, a shelf of all six worlds (real renders as thumbnails) where you choose which appear in the panel's bottom switcher and drag to reorder them, and every option for the selected world with real swatches, sliders with detent haptics, and Reset to defaults.
- **General** – a diagram of your real displays where you click an edge to choose where the panel lives, push delay, shortcut recorder, full-screen behaviour, haptics, volume, "quiet on a call", launch at login, menu bar item.

![Settings](docs/screens/final-settings-worlds.png)

## How it is built

Swift package, SwiftUI + AppKit, Metal. No third-party dependencies.

```
Sources/PanelSense
  App/        entry point, app delegate, menu bar item
  Panel/      NSPanel window, reveal/retract animation, edge trigger, switcher + chrome, input forwarding
  Worlds/     one file per world (+ its shaders), shared Metal surface and bloom chain
  Settings/   settings model, option specs, Settings window (Worlds + General)
  Services/   Synth (real-time synthesis + reverb), audio engine, haptics, hotkeys, thumbnail/swatch renderer
  UI/         custom controls (capsule segmented, slim slider, toggles, swatches, glass)
```

- **Panel**: a non-activating `NSPanel` that never takes focus. Edge detection uses a global mouse-moved monitor plus a slow poll, so no Accessibility permission is needed. The transparent shadow padding is click-through.
- **Rendering**: shaders are compiled from source at runtime. Each world draws through a display link that runs only while the panel is visible and eases to 30 fps when idle. Luminous worlds render into an HDR buffer with a small bloom chain.
- **Sound**: one real-time synth (grains, bubbles, partial tones, Karplus–Strong strings, noise beds) with a feedback-delay-network reverb and a soft limiter. No samples are bundled. Sound fades in over 300 ms when the panel opens and is lowered by about 75% while any app is using the microphone.
- **Haptics**: one rate-limited service; only fires while the cursor is inside the panel; respects Off / Subtle / Full.
- **Accessibility**: Reduce Motion (cross-fade reveal, calmer ambient motion), Reduce Transparency, Increase Contrast, and VoiceOver labels on every control.
- **Cached on disk** (`~/Library/Application Support/PanelSense`): the procedural leaf atlas and the Settings thumbnails.

### Developer helpers

- `scripts/shot.sh <png>` captures only the panel/Settings window.
- `scripts/mouse.swift` posts synthetic mouse events (move, drag, click, wiggle) for testing without hands.
- `PanelSense --show` / `--settings` open the panel or Settings at launch.
- The app icon is an Icon Composer file, `Icon/AppIcon.icon` (SVG layers + `icon.json`). `tools/make_icon.sh` compiles it into `Resources/Assets.car` and `AppIcon.icns` (needs Xcode; `scripts/build.sh` runs it when the icon changes), and `tools/icon_review.sh` renders every look into `/tmp/PanelSense-icon.png`.

## Known gaps

- Sound is verified by level and by construction, not by ear on this machine; mix and timbre deserve a listening pass.
- Real trackpad haptics and Force Touch are implemented but could not be exercised with synthetic input.
- The reverb is an algorithmic feedback-delay network rather than a convolution reverb.
- The water still carries a faint haze at rest, and leaves are flat sprites with faked lift and tilt rather than 3D geometry.
- Not yet profiled in Instruments (Time Profiler / Metal System Trace); CPU figures were measured with `top`.
- Launch at login needs the app to live in /Applications and be signed to register reliably.

## License

PanelSense is open source under the [MIT License](LICENSE).
