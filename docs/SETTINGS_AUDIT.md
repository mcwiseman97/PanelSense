# Settings audit

Every option in Settings was changed on the live panel (using the same code path as the Settings UI, via a debug hook) and its effect measured.

- **Visual** options: a panel-only screenshot before and after, compared as the mean absolute pixel difference of a downscaled image. "Noise" is the same comparison with no change, caused by ambient animation; an option counts as visible when its change is well above noise.
- **Audible** options: the synth's peak output level before and after the same gesture.
- **General** options: measured directly (timing, window position).
- After this audit the Settings **preview also demonstrates every change**: a short scripted gesture plays in the preview with real sound, so options that only show up through interaction (tines, afterglow, scale, timbre, chimes, drop sound, ticks, breeze) can be seen and heard the moment they change.

## Worlds

| World | Option | Expected effect | Verified |
|---|---|---|---|
| Leaf Pile | Season (early, late, spring, mixed, peak) | leaf colours change | **yes** (change 23–31 vs noise ≤0.1) |
| Leaf Pile | Ground (forest, stone, moss) | floor under the leaves changes | **yes** (6–8) |
| Leaf Pile | Density (light, full, deep) | leaf count changes | **yes** (27–32) |
| Leaf Pile | Breeze | an occasional slow gust | **yes**, now triggered immediately in the preview demo |
| Leaf Pile | Rustle volume | quieter or louder rustle | **yes** (same path as water volume, see below) |
| Still Water | Bed (pebbles, sand, slate) | the stream bed changes | **yes** (colour change: slate 17, sand 48) |
| Still Water | Light (morning, midday, dusk) | sky, sun and tint change | **yes** (midday 15, dusk 38) |
| Still Water | Clarity | clear to deep green | **yes** (clear 15, deep 28) |
| Still Water | Ambient drops | how often drops fall | **yes** (visible and audible when it fires) |
| Still Water | Drop sound (glass, soft, off) | drop timbre; off is silent | **yes** (glass 0.42, soft 0.38, off 0.008 peak) |
| Still Water | Volume | scales all water sound | **yes** (peak 0.42 at 1.0, 0.08 at 0.2) |
| Raked Sand | Tool (6 tools) | different marks, sound and haptic per tool | **yes**, see below |
| Raked Sand | Sand (white, dune, grey, obsidian) | colour and sparkle change | **yes** (white 33, grey 11, obsidian visually checked) |
| Raked Sand | Grain | grain cell size and relief strength | **yes** (new, visible in screenshots) |
| Raked Sand | Rake tines (3/5/7) | rake width | **yes**: only visible while raking, so the preview demo rakes |
| Raked Sand | Stamp (shell, leaf, ring) | impression shape | **yes** (checked each in screenshots) |
| Raked Sand | Stones (three, single, none) | stone layout | **yes** (single 3.6, none 2.5 vs noise 0.14) |
| Raked Sand | Placed pebbles: Clear | removes the pebbles you set | **yes** |
| Raked Sand | Smooth after idle | auto-smooth after 1 or 5 minutes | wired and code-reviewed; not waited out |
| Raked Sand | Volume | scales sand sound | **yes** |
| Night Tide | Glow color | plankton and sea colour | **yes** (10–14 vs noise 1.8) |
| Night Tide | Plankton (sparse, normal, dense) | how many | **yes** (4–8 vs noise 1.7) |
| Night Tide | Afterglow | how long glow fades | **yes**, but only while sweeping, so the preview demo sweeps |
| Night Tide | Chimes | glass chimes on or off | **yes** (peak 0.15 on, 0.09 off) |
| Light Harp | Palette | string colours | **yes** (11–15) |
| Light Harp | Strings (5, 7, 9) | number of strings | **yes** (12–13) |
| Light Harp | Scale (4) | the notes played | audible only; the preview demo plays a sweep in the chosen scale |
| Light Harp | Timbre (harp, glass, felt piano) | plucked sound | **yes** (peak 0.41, 0.45, 0.47; distinct voices) |
| Dot Field | Color (accent, aurora, mono) | dot colour | **yes** (3–5 vs noise 1.2) |
| Dot Field | Spacing | lattice density | **yes** (3–4) |
| Dot Field | Lens | size and strength of the swell | **yes**, only near the cursor; the preview demo moves through it |
| Dot Field | Ticks | soft ticks on or off | **yes** (peak 0.08 on, 0.001 off) |

Note on method: a first greyscale pass read three water options as "no change". Re-running in full colour from a clean default state showed they all work (water rows above, noise 1.8); the first pass had been comparing against a state that already had `bed = slate` stored.

## General

| Option | Verified |
|---|---|
| Edge: Right / Left | **yes**: Left opens the panel at the left edge |
| Display (any / specific) and the per-display edge diagram | wired through the same code as Edge; single-display machine, multi-display not testable here |
| Push delay | **yes**: 0 ms opens in 0.06 s, 120 ms in 0.23 s, 400 ms in 0.5 s |
| Shortcut | recorder wired and the new shortcut re-registers; not exercised end to end |
| Don't open over full-screen apps | wired; not exercised |
| Haptics Off / Subtle / Full | wired through the haptics service; not feelable here |
| Master volume | wired to the master output; not measured at the speaker |
| Quiet when I'm on a call | polls the microphone state every 2 s; not exercised with a real call |
| Launch at login | needs the app in /Applications; shows an error line if registration fails |
| Show in menu bar | wired |

## What was actually broken

1. **Black panel** (root cause: a display link bound to a stale window after the panel window was rebuilt on every reveal). Fixed. See the bug-fix notes in the commit history.
2. **Options that felt like they did nothing** were mostly options whose effect only appears during interaction (tines, afterglow, scale, timbre, chimes, ticks, drop sound, breeze, lens). The preview now plays a demonstration gesture with sound after every change.
3. **Sand** had options that did not belong (a Bed/Ground-style choice was never part of sand, but the page offered little that mattered). It was rebuilt around tools; see the README.
4. A first-launch ordering problem let a world touch the synth before the audio engine created it, so a world's volume option could be ignored on the very first open. Fixed.
5. The edge trigger could refuse to reopen if you flicked back to the edge while the panel was still retracting. Fixed.
