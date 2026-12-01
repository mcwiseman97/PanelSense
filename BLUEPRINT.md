# Product & Architecture Blueprint: Tactile Screen-Edge Fidget Drawer

## 1. Product Vision & Core Philosophy
A native macOS edge-docked tactile instrument designed to intercept restless phone checking during calls, loading screens, and deep thinking blocks. Rather than functioning as a cluttered mini-game collection, it behaves like a milled hardware faceplate bolted to the monitor bezel—delivering immediate physical gratification through synchronized haptics, procedural foley audio, and 120Hz spring physics while never stealing focus from active work.

### Design Principles
* **Zero-Friction Peripheral Presence:** Sits flush on the left or right display edge without occupying window real estate or requiring app switching.
* **Hardware-Agnostic Tactility:** Delivers rich sensory feedback on standard mice, keyboards, and external monitors—not just Force Touch trackpads—via velocity-mapped procedural audio and sub-pixel visual recoil.
* **Single Active Faceplate:** Displays one cohesive surface at a time inside a unified chassis rather than stacking unrelated widgets.
* **Zero Gamification:** No streaks, scores, notifications, or timers demanding attention.

---

## 2. Two-Stage Spatial Architecture

| Stage | Dimensions | Behavior & Purpose |
| :--- | :--- | :--- |
| **Stage 1: Edge Bezel ("Worry Stone")** | `14px – 18px` wide, `280px – 420px` tall | Always accessible along the chosen screen edge. Renders as a contoured groove (obsidian, brushed brass, or frosted glass). Rubbing the cursor vertically produces continuous friction audio, subtle specular sheen, and micro-haptic ticks without opening the drawer. |
| **Stage 2: Expanded Deck** | `200px` wide, `460px` tall | Triggered by clicking the bezel, pushing past the edge velocity threshold, or pressing a global hotkey. Slides out smoothly with spring damping (`response: 0.28, dampingFraction: 0.82`). Auto-retracts 2.5 seconds after the cursor exits unless pinned. |

---

## 3. Modular Faceplate Suite
Users switch between **four unified faceplates** using an engraved rotary mode selector or pill switcher anchored at the top bezel. Every control snaps to an `8pt` grid with identical corner radii (`10pt`) and recessed shadow depth.

### Faceplate 01: The Switchboard (Discrete Controls)
A customizable vertical rack of heavy mechanical switches engineered for crisp, repeatable actuation:
* **Guarded Toggle Switch:** Flip-up safety cover paired with a weighted metal toggle.
* **Detented Rotary Encoder:** Infinite-spin dial with magnetic step detents; responds to vertical drag and mouse scroll-wheel ratcheting.
* **Mechanical Keycap Matrix:** 2x2 grid of swappable switch profiles (Clicky, Tactile, Linear) with realistic key travel and spring return.
* **Damped Linear Fader:** Weighted studio slider with subtle center-notch resistance.
* **Keyboard Pass-Through Mode:** Optional toggle allowing physical keyboard presses (`1–4` or `Space`) to actuate switches when focused.

### Faceplate 02: The Fluid & Particle Chamber (Continuous Physics)
A single recessed glass vessel housing three swappable physics simulations:
* **Ferrofluid & Magnetic Beads:** Metallic droplets suspended in clear fluid; cursor proximity acts as a neodymium magnet that pulls, clumps, and snaps beads with soft collision clicks.
* **Kinetic Sand Hourglass:** Gravity-fed particles that pile naturally; scrolling or clicking a bezel flip-button inverts the chamber smoothly.
* **Refractive Water Pond:** Calm liquid surface where cursor movement generates real-time ripples and soft harmonic droplet tones.

### Faceplate 03: The Silicone Dome Grid (Pressure & Release)
A regenerating 3x6 array of soft-touch silicone domes:
* Deforms visually under cursor hover and mouse-down pressure.
* Snaps cleanly upon reaching a Force Touch threshold (or crisp click on standard mice) with a low-frequency pop transient.
* Smoothly reinflates individually after a 3-second cooldown.

### Faceplate 04: The Breath & Rhythm Pacer (Somatic Reset)
A calm, non-numeric visual guide for 30-second nervous system resets:
* **Liquid-Glass Lung / Weighted Pendulum:** Expands smoothly while holding down click, Force Touch, or Spacebar, accompanied by rising harmonic resonance; exhales gently on release.
* Supports Box Breathing (`4-4-4-4`), `4-7-8` Calm, and Free-Flow pacing without ticking clock text.

---

## 4. Multisensory Engine (Trackpad + Mouse Parity)

### A. Trackpad Haptics (`NSHapticFeedbackManager`)
* Maps `.alignment` to rotary dial detents and linear fader center notches.
* Maps `.levelChange` to toggle switch throws and bubble pops.
* Maps `.generic` to ferrofluid bead collisions and worry-stone friction intervals.

### B. Procedural Foley Audio (`AVAudioEngine`)
* **Real-Time Velocity Mapping:** Instead of static sound playback, pitch, low-pass filter cutoff, and gain modulate dynamically based on cursor velocity and scroll speed.
* **Two-Stage Transients:** Discrete switches trigger separate attack (spring release) and decay (housing bottom-out) micro-samples.
* **Smart Audio Ducking:** Automatically lowers gain by 75% or shifts to *Whisper Profile* when macOS detects an active microphone input (Zoom, FaceTime, Meet).

### C. Visual Recoil & Unified Lighting
* **Chassis Impulse:** Actuating heavy switches triggers a `1.5px` spring displacement across the faceplate housing to simulate physical mass.
* **Single Light Source:** Fixed `45°` top-left lighting governs all bevel highlights, inner well shadows, and dynamic cursor-tracking specular reflections.

---

## 5. Sensory Material Themes (85 / 10 / 5 Color Rule)
Each theme unifies surface shaders, physics damping, and foley acoustics:

| Theme Name | 85% Chassis Surface | 10% Recessed Wells | 5% Accent Pip | Acoustic Profile |
| :--- | :--- | :--- | :--- | :--- |
| **Braun Studio** | Matte warm off-white & light anodized aluminum | Charcoal ABS plastic | International Orange | Crisp mechanical clicks, dry ceramic detents |
| **Smoked Liquid Glass** | Translucent macOS native blur material | Frosted dark tint wells | Soft Cyan / Ice Blue | Muted glass taps, deep resonant water tones |
| **Machined Titanium** | Brushed dark gunmetal aluminum | Bead-blasted slate recesses | Phosphor Amber | Heavy metallic clacks, magnetic bearing hum |
| **Walnut & Brass** | Dark oiled walnut grain texture | Matte black anodized wells | Warm Brushed Brass | Warm wooden thuds, soft mechanical ticks |

---

## 6. macOS Technical Architecture (Swift / AppKit / SwiftUI)

### Window & Focus Management
* **`NSPanel` Subclass:** Configured with `.nonactivatingPanel` style mask so clicking or dragging inside the drawer never steals focus from the user's active document, browser, or video call.
* **Window Level & Spaces:** Set `level = .floating` (or `.statusBar` when needed) and `collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]` so the edge bezel remains accessible over full-screen apps and Stage Manager spaces.
* **Oversized Transparent Frame:** Host the SwiftUI view inside a slightly wider transparent `NSPanel` (`240px` wide) to allow spring overshoot animations and chassis recoil without window clipping, overriding `hitTest(_:)` to pass clicks outside the visible drawer directly to underlying apps.

### Edge Detection & Multi-Monitor Support
* **Dynamic `NSScreen` Geometry:** Track `NSScreen.screens` and `visibleFrame` changes to anchor cleanly to the outer left or right edge of the user's chosen display, avoiding menu bar overlap and macOS Hot Corners (`40px` top/bottom safe zones).
* **Hover & Gesture Tracking:** Use `NSTrackingArea` with `.mouseEnteredAndExited`, `.mouseMoved`, and `.activeAlways` to drive worry-stone rubbing and hover-peek expansion smoothly.

### Rendering & Audio Stack
* **UI & Shaders:** SwiftUI `Canvas`, `TimelineView(.animation)` for 120Hz ProMotion physics, and custom Metal shaders (`.colorEffect` / `.distortionEffect`) for ferrofluid metaballs and water ripples.
* **Physics Engine:** Lightweight custom 2D Verlet / spring-damper solver for sand particles, magnetic beads, and rotary momentum.
* **Audio Engine:** `AVAudioEngine` with a pool of `AVAudioPlayerNode` buffers routed through `AVAudioUnitVarispeed` and `AVAudioUnitEQ` for zero-latency pitch and filter modulation.

---

## 7. Phased Implementation Roadmap

1. **Phase 1: The Edge Shell & Worry Stone**
   * Build the non-activating `NSPanel`, multi-monitor edge anchoring, hot-corner safe zones, and smooth two-stage slide animation.
   * Ship the Stage 1 Worry Stone strip with `NSHapticFeedbackManager` + `AVAudioEngine` velocity-mapped friction audio.
2. **Phase 2: Switchboard Faceplate & Material Themes**
   * Implement the `8pt` modular grid, Guarded Toggle, Rotary Encoder (with scroll-wheel ratcheting), Keycap Matrix, and Linear Fader.
   * Add chassis visual recoil and the four unified material/audio themes.
3. **Phase 3: Fluid Chamber & Silicone Dome Grid**
   * Build the 120Hz Ferrofluid/Magnetic Bead solver, Kinetic Sand hourglass, and regenerating Silicone Dome Grid with Force Touch pressure curves.
4. **Phase 4: Breath Pacer & Polish**
   * Add the Somatic Breath Pacer, automatic call/microphone audio ducking, global hotkey toggle, and lightweight preferences popover for edge selection and pin behavior.