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

## New worlds

### Batch 1

| World | Option | Expected effect | Verified |
|---|---|---|---|
| Candle Flame | Candle (pillar, taper, votive) | candle shape and size | **yes** (votive 11.7; pillar and taper confirmed in crops) |
| Candle Flame | Flame (amber, gold, rose) | flame and glow colour | **yes**, subtle (gold 3.6, rose 5.2 vs noise 2.7) |
| Candle Flame | Room (blue-hour window, warm lights, dark) | out-of-focus background | **yes**, rebuilt (visible in unlit, lit and snuffed shots, docs/screens/candle2-*.png) |
| Candle Flame | Wax (ivory, honey, rose, black) | wax colour and translucency | wired through the wax shader; not yet measured |
| Candle Flame | Wax drips (on, off) | rivulets down the wax | wired |
| Candle Flame | Draft (still, gentle, drafty) | flicker and sway | wired (scales the flicker force); motion only, not measured; the preview demo waves the cursor |
| Candle Flame | Volume | scales fire sound | wired through the shared synth gain (same path verified for water) |
| Window Frost | Behind the glass (city, dawn, room) | scene seen through the glass | **yes** (dawn 51, room 24 vs noise 1.1) |
| Window Frost | Frost (thin, normal, thick) | frost thickness | **yes** (thin 12, thick 9 vs noise 0.9) |
| Window Frost | Regrows (slowly, steadily, quickly) | how fast frost returns | wired (changes the regrowth rate); time-based, not measured |
| Window Frost | Squeak | wipe squeak on or off | wired (silences the squeak bed); not level-measured |
| Window Frost | Volume | scales sound | wired through the shared synth gain |
| Snow Globe | Inside the globe (cabin, lit pine) | scene inside | **yes** (confirmed in crops; small area so whole-panel metric is low) |
| Snow Globe | Light (warm, cool) | window and light colour | **yes**, subtle and local to the globe (confirmed in crops) |
| Snow Globe | Flakes (fine, large) | flake size and count | **yes** (flake count and size change; metric is noisy because flakes move) |
| Snow Globe | Settles (quickly, slowly) | how long the snow swirls | wired (3 s versus 8 s decay of the swirl); time-based, not measured |
| Snow Globe | Music box | notes while settling | wired (7 notes as it settles); not level-measured |
| Snow Globe | Volume | scales sound | wired through the shared synth gain |

### Batch 2

| World | Option | Expected effect | Verified |
|---|---|---|---|
| Smoke | Source (incense, sage, cone) | the thing the smoke rises from | **yes** (sage 5.1, cone 6.6 vs noise 1.6) |
| Smoke | Smoke (silver, amber, violet) | smoke tint | **yes**, subtle on a small area (amber 5.5, violet 4.3 vs noise 3.9) |
| Smoke | Thickness (wisp, normal, thick) | how much smoke | **yes** after a fix: it first read as no change because old smoke lingered; the plume now rebuilds immediately (confirmed in crops) |
| Smoke | Air (still, breeze) | slow sideways drift | wired (constant slow drift); motion only, not measured |
| Smoke | Volume | scales sound | wired through the shared synth gain |
| Mercury | Metal (mercury, gold, copper, blue chrome) | metal tint | **yes** (gold 5.0, copper 7.0 vs noise 2.3) |
| Mercury | Beads (few large, normal, many small) | number and size of beads | **yes** (few 12, many 15 vs noise 1.8) |
| Mercury | Surface tension (loose, normal, sticky) | how readily beads merge | wired (changes the merge distance); only shows when beads are pushed together |
| Mercury | Volume | scales sound | wired through the shared synth gain |
| Pendulum Waves | Palette (aurora, ember, moonlight) | bob colours | **yes** (confirmed in crops; the whole-panel metric is swamped by the motion) |
| Pendulum Waves | Pendulums (9, 15, 21) | how many | **yes** (confirmed in crops) |
| Pendulum Waves | Realign every (30 s, 60 s, 2 min) | pattern period | wired (rebuilds with the new period); time-based, not measured |
| Pendulum Waves | Trails | glowing trails on or off | wired; motion-dependent, not measured |
| Pendulum Waves | Notes | marimba notes on or off | wired (silences the zero-crossing notes); not level-measured |
| Pendulum Waves | Volume | scales sound | wired through the shared synth gain |

### Batch 3

| World | Option | Expected effect | Verified |
|---|---|---|---|
| Moss & Fur | Surface (moss, soft fur, velvet) | strand look | **yes** (fur 35, velvet 51 vs noise 0.7) |
| Moss & Fur | Tone (warm, cool, deep) | colour set | **yes** (cool 29, deep 26 vs noise 0.3) |
| Moss & Fur | Strand length | strand length | **yes** (short 8.5, long 6.5 vs noise 0.3) |
| Moss & Fur | Springs back (slowly, steadily, quickly) | recovery after combing | wired (changes the recovery rate); time-based, not measured |
| Moss & Fur | Volume | scales sound | wired through the shared synth gain |
| Wet Clay | Tool (thumb, palm, wire) | dent, smooth or cut | **yes** (each tool's marks confirmed in a screenshot; also set from the in-panel picker) |
| Wet Clay | Clay (terracotta, stoneware, porcelain, dark) | colour | **yes** (stoneware 48, porcelain 97 vs noise 0.3) |
| Wet Clay | Wetness (matte, damp, wet) | gloss | **yes**, subtle (matte 5.3, damp 2.7) |
| Wet Clay | Fingerprints | ridges in thumb dents | **yes** (ridges visible in the dent screenshot) |
| Wet Clay | Volume | scales sound | wired through the shared synth gain |
| Origami | Paper (coral, indigo, sage, washi) | front colour | **yes** (indigo 12.7, sage 10.6 vs noise 0.3) |
| Origami | Reverse side (white, contrast, gold foil) | back colour | **yes** after a fix: on a flat sheet it did nothing, so the paper now starts with a turned-down corner; the corner and every fold show the choice (gold 1.2, contrast 1.7, a small area) |
| Origami | Paper texture (smooth, washi, handmade) | fibre and crinkle | **yes** after a fix: it was too subtle to see; handmade now clearly differs (0.9 vs 0.0 baseline) |
| Origami | Volume | scales sound | wired through the shared synth gain |
| Rock Pool | Anemones (rose, green, orange, violet) | colour | **yes**, small area (green 6.2, violet 4.9 vs noise 4.2) |
| Rock Pool | How many (few, some, many) | number of anemones | **yes** (few 6.6, many 8.5 vs noise 1.7) |
| Rock Pool | Light (morning, midday, dusk) | sky and sun | **yes** (midday 16, dusk 41 vs noise 2.6) |
| Rock Pool | Clarity | clear to deep green | **yes** (shares the verified water clarity path) |
| Rock Pool | Drop sound | glass, soft, off | **yes** (shares the verified water drop-sound path) |
| Rock Pool | Volume | scales sound | wired through the shared synth gain |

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

## Stress results

| Run | Cycles | Black frames | Failed opens |
|---|---|---|---|
| Original six + black-panel fix | 50 | 0 | 0 |
| Batch 1 worlds included | 40 | 0 | 0 |
| Batch 2 worlds included | 36 | 0 | 0 |
| All 16 worlds | 48 | 0 | 1 (Mercury opened by command; 14 targeted retries then opened 14/14, so most likely interference from real mouse movement while the test ran) |

## Quality pass, batch 2 (Rock Pool, Smoke, Mercury)

- Rock Pool: new options Fish (none/few/shoal), Hermit crab (on/off); default light midday, clarity 0.04. Wired through reloadOptions and layoutAnemones.
- Smoke: now a real fluid simulation; Source, Smoke tone, Thickness and Air options still drive it (Thickness sets the emission rate, Air adds a wandering breeze).
- Mercury: new studio reflection (gridded softbox, strip lights, warm bounce card); Metal tint option unchanged.
- Stress test: see commit message of the batch report.

## Batch 3 (Window Frost, Pendulum Waves) and follow-ups

- Frost: thinner frost in the middle and thicker at the frame, brighter saturated scenes, finer crystal veins. Options unchanged.
- Pendulum Waves: bobs are now polished spheres with studio reflections and wall shadows (24 bobs max in the shader). Options unchanged.
- Smoke: bicubic density sampling and a 136-wide grid. Mercury: opaque metal with a Fresnel-boosted mirror.
- Black-panel hunt: 110 cycles of world switches plus 1-3 option changes while shown (Candle and the new worlds weighted): 0 persistent black, 0 transient dark. Added a post-option-change frame check that restarts the display link and then rebuilds the world.

## Completion pass

- Window Frost: dendritic six-armed ice ferns (growth follows the frost mask), breath droplets that bead and run down leaving a clear trail. Options unchanged. Regrowth is the existing mask creep revealing the ferns, not true crystal-by-crystal growth.
- Pendulum Waves: continuous anti-aliased strings, bobs react to a click (strike), the pattern's alignment brightens the halo and lengthens the notes.
- Smoke re-checked after smoothing: smoother edges, about 60 fps at roughly 40% of one core.
- Moss & Fur: dew lenses and mounds. Origami: linen desk and sagging sheet. Wet Clay: starts as a dome on a plaster bat.

## Finishing pass

- Origami: cylinder-bend folds that follow the drag direction from any point, tightening to a crisp crease on release; per-vertex lighting and a backlit glow where the bend turns from the light. Layers fold together. True alpha see-through between layers is not done.
- Wet Clay: new Natural hands option (default) chosen by speed, pressure and the option key (Option = wire); the old picker stays as an override. Potter's wheel: toggle in the panel pill and a Settings option; the clay turns and finger pressure works a whole ring. Wet slip is concentric glossy throwing rings, not streaks from drags.
- Mercury: wobble, ripple on merge, carry-and-fling with skid, a strand that necks and pinches off, and a darker grazing edge with a thin bright rim.
- Window Frost: a grid growth simulation (anisotropic growth on a square grid) was tried and rejected (it produced a diagonal lattice). Shipped: the analytic ferns grow in as the frost creeps back, with a ceiling so clear glass stays between them; breath droplets run and leave clear trails.
- Moss & Fur: dew rolls down when brushed, merges and swells; "Combing recovers" (Slowly, Steadily, Quickly) controls how fast the pattern recovers.
- Smoke: Style option (Incense ribbon default, Billowing plume), a small diffusion pass to remove stair-stepping.
- Pendulum Waves: strum across the row with a drag set the bobs swinging (checked with a synthetic drag); click strikes a bob; alignment brightens light and lengthens notes.

## Haptics levels

Off, Subtle, Normal, Strong (default; the old Full maps to it), Maximum (experimental, private MultitouchSupport actuator; falls back to Strong if it cannot load). Strong uses the firmest built-in pattern for everything and a three-pulse burst for emphasis events; continuous textures tick about 1.5x denser in Clay, Moss & Fur and Frost. A Test button in Settings plays light, medium and heavy taps. Added touch events: Pendulum Waves (strike and strum ticks) and Smoke (stirring ticks). Nothing here can be felt or measured from the app's side.
