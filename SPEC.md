# PanelSense — Product Spec (v1)

PanelSense is a macOS app that hides a calming, touchable panel off the edge of the screen. It is invisible 100% of the time. When you push the cursor off the chosen screen edge, a panel slides in showing one immersive "world": leaves you can sweep, water you can ripple, sand you can rake. Each world has detailed visuals, sound and trackpad haptics. It is for people with ADHD, people who fidget, and anyone having a hard day or struggling to focus.

The bar is: **Apple could ship this as its own.** Clean, smooth, restrained, and deeply crafted. No gamification, no scores, no streaks, no timers, no notifications.

The approved visual and interaction reference is the web prototype at `docs/prototype/edge-worlds.html` (open it in a browser and push the cursor to the right edge of the fake desktop). Port its behavior faithfully, then raise the quality well beyond it. `BLUEPRINT.md` is an older, superseded concept (switches and lights); use it only for its technical notes on panels and haptics.

---

## 1. Platform and project

- macOS 14 Sonoma or later, Apple silicon and Intel. Swift 5.9+, SwiftUI + AppKit, Metal where it earns its place.
- Agent app (`LSUIElement = YES`): no Dock icon. Optional menu bar item (on by default) with "Settings…", "Show Panel" and "Quit".
- Must build into a real `.app` bundle so Launch at Login (`SMAppService.mainApp`) and the Info.plist work. Use an Xcode project (XcodeGen `project.yml` is fine) or a Swift package plus a bundling script. Whatever you choose, `./scripts/run.sh` must build and launch the app from the terminal.
- Persistence through `UserDefaults` / `@AppStorage`, wrapped in one `Settings` model.
- Respect Reduce Motion, Reduce Transparency, Increase Contrast, and the system accent color. Give VoiceOver labels to every control.

## 2. The edge panel

**Window**
- An `NSPanel` subclass: `.nonactivatingPanel`, borderless, transparent background, `hasShadow` handled by us. Level `.statusBar`. `collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]`.
- It must never take focus from the user's app. Clicks and drags inside the panel go to the world without activating PanelSense.
- Size: 344 pt wide. Height is the display's `visibleFrame` height minus 12 pt top and bottom. Inset 12 pt from the screen edge. Corner radius 28 pt, continuous corners. A 0.5 pt hairline border at white 28% and a deep soft shadow, like a Stage Manager or Control Center surface.

**Reveal**
- Trigger: the cursor reaches the chosen edge (Right by default; Left is an option) of the chosen display and either stays there for the "push delay" (default 120 ms) or keeps pushing into the edge. Use a global `NSEvent` mouse-moved monitor plus a polling fallback; no Accessibility permission should be needed.
- Ignore the top and bottom 60 pt of the edge (hot corners and the menu bar). Don't trigger while a mouse button is held, so drags to the edge don't open it.
- Optional "Don't open over full-screen apps" setting (off by default).
- Optional global hotkey (default ⌃⌥Space; user-configurable).
- Animation: slide in from beyond the edge with a spring (response 0.42, damping 0.86), a 0.98→1.0 scale and a shadow fade-in. Under Reduce Motion, use a 0.2 s cross-fade instead. Retract with the same spring.
- Retract when the cursor is more than 60 pt away from the panel for 450 ms, unless a pointer button is down. Esc also retracts. If the user switched away mid-interaction, finish the gesture first.
- Multi-monitor: follow `NSApplication.didChangeScreenParametersNotification`. The setting chooses a display: "Display with the cursor" (default) or a specific display by its stable ID.

**Panel chrome** (all overlaid on the full-bleed world)
- Top-left: the world's name (SF Pro Display, 20 pt semibold) and a one-line hint (13 pt, 78% opacity). It fades in on reveal and fades out after 2.6 s. Top and bottom gradient scrims keep text legible.
- Top-right: a small circular sound toggle on a glass material.
- Bottom: the **world switcher**, a floating glass pill (`.ultraThinMaterial`, 0.5 pt inner highlight) with one SF Symbol per enabled world. The selected world gets a soft filled capsule that slides between items with `matchedGeometryEffect`. Swiping horizontally on the trackpad over the world also changes worlds, with a gentle `.alignment` haptic.
- The switcher shows only the worlds enabled in Settings, in the user's chosen order. When only one world is enabled, hide the switcher.
- Remember the last world.

**Performance**
- Render at the display's refresh rate (120 Hz on ProMotion) while visible. When hidden, stop all rendering and audio and release GPU work. Near-zero CPU when idle and hidden.

## 3. Worlds

Each world is a self-contained module behind one protocol:

```swift
protocol World {
  static var id: WorldID { get }
  var title: String { get }
  var hint: String { get }
  var symbol: String { get }          // SF Symbol for the switcher
  func makeView(settings: WorldSettings) -> NSView / some View
  func pointer(_ e: PointerEvent)     // location, velocity, pressure, phase
  func scroll(_ e: ScrollEvent)
  func appear(); func disappear()     // start/stop render + audio
}
```

Visual targets: three worlds are **photoreal** (Leaves, Water, Sand) and three are **sleek and luminous** (Night Tide, Light Harp, Dot Field). Every world:
- Responds to cursor velocity, not just position, so slow movements feel slow and quick sweeps feel energetic.
- Has idle life (a breath of wind, a falling drop, drifting plankton) so it never looks frozen. Keep the idle life very subtle.
- Lights from the top-left, consistent with macOS.
- Supports Force Touch pressure where noted.

### 3.1 Leaf Pile (photoreal)
- 180–260 leaves on a forest floor. They must be noticeably more realistic than the prototype:
  - Generate high-resolution leaf textures procedurally at launch and cache them on disk. Each texture has a branching vein network (a midrib, secondary veins and faint tertiary veins), color gradients from the petiole to the edges, mottling, small spots and blemishes, edge browning, and slight serration. Use real maple, oak, birch and beech silhouettes.
  - Light the leaves with a normal map (veins raised, slight cupping or curl), a little translucent backlight on lifted leaves, and soft shadows whose offset and blur grow with lift height.
  - Render with Metal instanced quads, or Core Animation layers if it stays at 120 Hz.
- The forest floor is a layered texture: dark humus, fine debris, a few pine needles and twigs, slight depth of field at the edges.
- Physics: the sweep pushes leaves along the cursor's velocity, lifts nearby leaves, spins them by the curl of the motion, and settles them with flutter. Touched leaves come to the top of the stacking order. Leaves never pile into unnatural rings. Add a gentle overlap relaxation so they spread naturally.
- Sound: granular dry-leaf rustle. Layer many short band-passed noise grains with crisp transients, with density and brightness following sweep energy, plus a soft low "shuffle" bed. Crunchier at higher speeds.
- Haptics: `.generic` on rustle bursts, rate-limited.
- Settings: **Season** (Early Autumn, Peak Autumn, Late Autumn, Spring Green, Mixed), **Density** (Light, Full, Deep), **Ground** (Forest Floor, Wet Stone, Moss), **Breeze** (Off, Gentle — occasional slow drift), **Rustle volume**.

### 3.2 Still Water (photoreal)
- Port the prototype's approach to Metal: a CPU or compute-shader height-field wave simulation (about 100×190 grid, damped wave equation, two steps per frame) feeding a fragment shader with refraction of the bed, caustics, Fresnel sky reflection, a sharp specular highlight and depth tint. Increase quality: finer grid or bicubic sampling, proper caustics from the surface normal, subtle chromatic dispersion at the strongest ripple crests.
- Drag makes trailing ripples. Click drops a stone (bigger ring and a low "plop"). Force Touch depth scales the drop. Quiet ambient drops fall every 4–9 s.
- Sound: physically modeled water drops (bubble resonance: a short sine with a rising pitch sweep, randomized size → pitch), soft and wet, plus reverb. Faint ambient water bed.
- Haptics: `.alignment` as ripples pass under a resting cursor; `.levelChange` on a drop.
- Settings: **Bed** (River Pebbles, Pale Sand, Dark Slate), **Light** (Morning, Midday, Dusk — changes sky reflection and tint), **Ambient drops** (Off, Rare, Often), **Clarity** (slider: clear to deep green), **Drop sound** (Glass, Soft, Off).

### 3.3 Raked Sand (photoreal)
- A lit height map like the prototype, at native resolution (or 2× via Metal): grain noise with sparkle, low dunes, cavity darkening in furrows, and raised berms beside each furrow. Stones are rendered properly with shading, speckle, contact shadow and a ring of pushed sand. The rake goes around stones, never through them.
- Hold and drag to rake. The rake head stays perpendicular to the motion and smooths its turning so curves look hand-drawn.
- **Smooth** button (glass capsule, top-right under the sound toggle) erases with a short sweeping animation rather than a jump.
- Sound: granular sand hiss with low grit, filtered by speed.
- Haptics: this is the showcase. Emit `.alignment` each time a tine crosses an existing furrow, so you *feel* the texture you made. `.levelChange` when the rake meets a stone's edge.
- Settings: **Sand** (White, Dune, Grey), **Rake** (3, 5 or 7 tines), **Stones** (Classic Three, Single, None), **Smooth after idle** (Never, 1 min, 5 min).

### 3.4 Night Tide (luminous)
- A dark sea with slow light shafts, soft bokeh motes and about 800 plankton with parallax depth. Stirring them makes them glow, and the glow fades over a few seconds. Sweeps leave a softly glowing wake. Use additive blending with a small bloom pass.
- Sound: sparse glassy chimes on a pentatonic scale when glow bursts happen, with long reverb. Underwater ambience at very low level.
- Haptics: very light `.generic` on bursts.
- Settings: **Glow color** (Sea Cyan, Violet, Aurora Green), **Afterglow** (Short, Medium, Long), **Plankton** (Sparse, Normal, Dense), **Chimes** (On/Off).

### 3.5 Light Harp (luminous)
- Strings of light spanning the panel's height, simulated as 1D damped waves (as in the prototype), drawn with a glow layer, a core line and a bright filament. Crossing a string plucks it at the crossing point with an amplitude from the crossing speed. A soft flare blooms at the pluck point.
- Sound: Karplus–Strong or modal plucked strings with a small resonant body and long reverb. Every note is in the chosen scale, so any sweep sounds musical.
- Haptics: `.levelChange` on each pluck, rate-limited to about 30 per second.
- Settings: **Strings** (5, 7, 9), **Scale** (Major Pentatonic, Minor Pentatonic, Lydian, Drone), **Timbre** (Harp, Glass, Felt Piano), **Palette** (Aurora, Ember, Moonlight).

### 3.6 Dot Field (sleek)
- A lattice of dots that magnifies and parts like a lens around the cursor (a Gaussian falloff), with spring physics and a soft glow. Click sends a radial wave. The color follows the system accent by default.
- Sound: tiny, soft ticks as dots swell past a threshold, pitched by row, plus a low warm tone on click.
- Haptics: `.alignment` per tick, rate-limited.
- Settings: **Spacing** (Fine, Regular, Wide), **Lens** (slider), **Color** (System Accent, Aurora, Mono), **Ticks** (On/Off).

## 4. Sound engine

- `AVAudioEngine` with procedural synthesis and no bundled sample packs, unless you synthesize assets offline into the bundle. Quality must sound real and expensive, never "beepy":
  - Band-limited, smoothed parameter changes (no zipper noise). Every gain change is ramped.
  - A shared convolution reverb with a generated, natural-sounding impulse, plus per-world send levels.
  - A master soft limiter so many simultaneous events never clip.
  - Velocity → gain, brightness (filter cutoff) and density mapping for every continuous sound.
- Master volume, per-world volume, and a "Quiet when I'm on a call" option (on by default). It lowers output by about 75% while any app is using the microphone; detect this with `AVCaptureDevice` / Core Audio `kAudioDevicePropertyDeviceIsRunningSomewhere` on the default input.
- Sound starts muted until the panel opens, and fades in over 300 ms when it does.

## 5. Haptics

- `NSHapticFeedbackManager.defaultPerformer`, `performanceTime: .now`. One `Haptics` service, rate-limited (minimum 30 ms between events, with bursts coalesced).
- Settings: **Haptics** (Off, Subtle, Full). Subtle drops `.generic` events and halves the rate.
- Haptics only fire while the cursor is inside the panel.

## 6. Settings window — make it special, keep it calm

It must not look like a stock form or a default `Settings` scene. It must also not be flashy. Think of the care in Apple's Weather and Freeform apps and the Control Center customization sheet: calm, spacious, precise.

- One window about 760 × 540 pt, `.hiddenTitleBar`, full-size content, translucent sidebar-less layout on `NSVisualEffectView` (`.underWindowBackground`). Opened from the menu bar item, ⌘, while the panel is open, or the gear in the panel's long-press menu.
- Two top-level sections chosen with a small centered capsule segmented control in the titlebar area: **Worlds** and **General**.

**Worlds section**
- Left column (about 300 pt): a **live preview** of the selected world, rendered by the real world view at reduced scale in a 28 pt-radius frame identical to the panel, with the switcher pill at its bottom. You can touch the preview; it is fully interactive.
- Right column: at the top, a horizontal **shelf** of all six worlds as small live thumbnail tiles (64 pt, rounded 14 pt). Each tile has a check badge for "in the switcher". Drag to reorder. Order and membership map straight to the panel's switcher, and the preview's pill updates live. Selecting a tile shows that world's options below.
- Options for the selected world, in calm groups with generous spacing (24 pt between groups, 12 pt inside), small uppercase group labels with letter-spacing, and *custom* controls where they say more than a stock control:
  - Palette choices as real swatches (for example, Season shown as five tiny rendered leaves; Bed shown as tiny rendered textures; Glow color as glowing dots).
  - Discrete choices as a custom capsule segmented control with a sliding selection.
  - Sliders with a slim track, a soft knob and detent haptics at meaningful points.
  - Each world has a "Reset to defaults" text button at the bottom, aligned right.
- Changing an option updates the preview immediately, with a soft cross-fade where the world must rebuild.

**General section** (same spacing and type)
- **Edge**: a small diagram of the user's real display arrangement (from `NSScreen`), drawn as rounded rectangles. Click a display's left or right edge to choose where the panel lives. The chosen edge glows in the accent color. Include an "Any display under the cursor" option.
- **Opening**: push delay (slider, 0–400 ms with a "Instant ↔ Deliberate" caption), hotkey recorder, "Don't open over full-screen apps".
- **Feel**: Haptics (Off/Subtle/Full), Master volume, Quiet when I'm on a call.
- **System**: Launch at login, Show in menu bar.
- Footer: app version in tertiary text.

Typography: SF Pro throughout, two weights, a tight type scale (11 / 13 / 15 / 20). Colors come from semantic system colors so light and dark mode both look right. Everything sits on an 8 pt grid.

## 7. Quality bar and checks

- Visual: put each photoreal world next to a photo of the real thing and close the gap. No obvious tiling, no banding, no aliasing on edges (use MSAA or analytic AA), no frame drops at 120 Hz on Apple silicon.
- Feel: the first second after reveal must feel instant and alive.
- Before calling a milestone done: build in Release, run it, open the panel from the edge, exercise every world and every setting, and capture screenshots into `docs/screens/` (`screencapture -l <windowID>`, or `screencapture -R` for the panel's frame).

## 8. Milestones (commit at the end of each)

1. **Shell**: app bundle, menu bar item, edge trigger, panel window with reveal and retract animation, switcher, settings model, empty Settings window skeleton with both sections.
2. **Sand + Water** at full quality, with haptics and sound.
3. **Leaves** at full quality.
4. **Night Tide, Light Harp, Dot Field.**
5. **Settings**: complete Worlds and General sections with live preview, shelf reordering and all per-world options.
6. **Polish pass**: audio mix, haptic tuning, accessibility, performance profiling (Instruments: Time Profiler + Metal System Trace), README with screenshots.
