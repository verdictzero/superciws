# SUPER CIWS

Retro arcade roguelike. You are a stationary CIWS battery in the desert. The gun never
stops firing; you aim with the stick, intercept drones and missiles, level up Vampire
Survivors style, and loot kills of advanced units through a slot machine.

Built with **Godot 4.5** (GL Compatibility renderer). Renders 3D at 512x384 (4:3) with a chunky 256x192 HUD, then a post shader quantises
everything to a 128-colour SNES-style palette with palette-aware 4x4 Bayer dithering and
by default runs the picture through a CRT (ported from verdictzero/super-mb's four
passes: composite-video signal with colour bleed, dot crawl and light RF noise, phosphor
afterglow, halation blur, and a curved tube with beam scanlines, an aperture-grille mask,
convergence error, glare and a degauss wobble when a credit goes in). C switches to the
original LCD sub-pixel mask. Lit objects use a toon shader with a
vertical colour gradient (dark at the base, bright at the top) and ink outlines, so shading,
gradients, fog and the sunset sky all break into ordered-dither patterns.

## Controls (arcade cabinet: stick + 1 button, optional 2nd button)

| Input                        | Keyboard / mouse                  | Gamepad            |
|------------------------------|-----------------------------------|--------------------|
| Traverse (left / right)      | Left/Right, A/D / mouse X         | Left stick / D-pad |
| Button 1: confirm, hold=beam | Space / Enter / Z / Ctrl / LMB    | A / Start          |
| Button 2: missile salvo      | X / Shift / Alt / RMB             | B / X              |
| Insert coin (`--coin` mode)  | 5 / Insert                        |                    |
| Music on / off               | M                                 |                    |
| CRT / LCD look               | C                                 |                    |
| Fullscreen                   | F11                               |                    |
| Quit (exported build)        | Esc                               |                    |

You only steer the turret left and right. Elevation is automatic: the barrel lays itself
onto the target nearest your heading (missiles and the boss first) and the crosshair shows
exactly where the rounds go; aim assist also drifts your heading onto that target.

The main gun fires automatically and endlessly. Button 1 is context-sensitive: it
starts the game, confirms in menus, picks level-up cards, continues, locks initials, and in play it holds
the directed energy beam once you own it. Missiles auto-launch when ready.

## Arcade mode: attract, credits, high scores

Left alone, the cabinet runs a classic attract loop: **title** (the logo drops in, 1UP /
HI-SCORE strip, PUSH START) → **high scores** (1ST–10TH, rows slide in, the top score
flashes, a fresh entry cycles colours) → **demo play** (about 30 seconds of a real game
steered by the autoaim bot, with missiles, radar and a linked mount, sound turned down)
→ **threat roster** (every enemy turning in 3D with just its name and points, plus the ELITE x5
and ACE x8 tiers) → title. START on any of them, demo included, begins a game.

A real game opens with PLAYER 1 / READY / GO! before the first contact. A top-ten score
goes to initials entry: the stick cycles A–Z, 0–9 and `. ! ?` (left/right or up/down),
FIRE locks the letter (the next one starts on the same character), the missile button
steps back, `<` rubs out and `E` finishes early; after 30 seconds the entry is taken as it
stands. The screen shows where the score will place. Scores live in
`user://highscores.json`.

Credits: **FREE PLAY** by default. Launch with `--coin` and every game and every continue
costs a credit; the coin key (5 / Insert, wire the coin mech to it) adds one, and the
screens show CREDIT n and INSERT COIN / PUSH START to match.

## Music

The three soundtrack pieces (masters in `assets_src/music/`) play as one endless DJ set,
1 → 2 → 3 → 1, from power-on through the attract loop and every game. `tools/mix_music.py`
pre-renders it into `assets/music/soundtrack.ogg` (about 13 minutes, 10 MB):

- every beat of every track is tracked; the tracks drift from about 147 up to 149.8 BPM,
  so each transition follows a smooth tempo curve fitted to the beats around it;
- a transition starts on a bar line of the outgoing track (late, but where its beats are
  still steady, since the endings slow down or stop dead) and the incoming one enters on
  a bar line of its own;
- for 32 beats the shared tempo glides from one track's to the other's, both tracks
  resampled like turntables on a pitch fader (speed and pitch move together, gradually)
  so the kicks stay locked, while the volumes cross over equal-power;
- the last transition lands back in track 1 exactly where the file loops to, so the loop
  has no seam.

`python3 tools/mix_music.py --check` re-tracks each transition: all three hold the two
tracks' beats within about 6–12 ms. It needs `pip install librosa` and ffmpeg.
`--nomusic` starts with the music off.

## Progression

- Enemies attack from a cone in front of the battery: 30 degrees at level 1, 5 degrees
  wider per level, up to the full circle. Traverse is limited to that cone plus a margin.
- Kills drop XP chips that fly to the battery. Level up = pick 1 of 3 cards.
- Aim assist is on from the start: when an enemy is near the crosshair the gun drifts onto
  its lead point (strength `Game.AIM_ASSIST`; AESA Radar levels 4 and 5 make it stronger).
- Weapons (map to addon meshes in `player_ciws.glb`): Vulcan, AESA Radar, Quad Missiles, DEW Laser.
  The DEW Laser mounts on top of the missile pod, so it is only offered once you own Quad Missiles.
- Passives: Armor, Nanites, Hydraulics, Coolant, Optics, Scavenger, Lucky Charm, Tracers.
- Linked Mount (2 levels, takes no weapon or passive slot): adds a 2nd, then 3rd CIWS in a row.
  Wing mounts slave to your aim, converge on the crosshair, fire every weapon you own and
  show the same addons. The camera pulls back to keep the row in frame.
- Max-level weapon + the right passive = evolution, granted by the next loot crate.
- Gold / purple advanced units and UAP bosses drop a parachuted crate that spins a 3-reel slot
  machine: 1 reward, triple (3) or jackpot (5).
- Difficulty ramps with run time and level: enemy HP (shown as THREAT in the HUD, +0.4 a
  minute), speed, contact damage, spawn rate and advanced-unit odds all climb.
- Upgrades thin out as the run goes on: the XP curve outruns the kill rate, only one
  level-up can wait at a time, and every upgrade screen is followed by a guaranteed stretch
  of play (`Game.upgrade_gap()`: ~8 s early, ~25 s at five minutes, ~44 s at ten). A level-up
  earned inside that stretch waits for it to end; a loot crate landing inside it is
  salvaged for points and a 10% repair instead (the UAP's crate always pays out).
- Level-up and loot screens freeze the world.
- 3 lives per credit, continue countdown, combo multiplier scoring, persistent top-10
  high score table with initials entry, attract mode.

## Display: landscape, portrait and arcade cabinets

The game picks its shape from the window, live, whenever the window changes:

- **Landscape** windows get the original 4:3 picture (512x384, HUD 256x192), letterboxed.
- **Portrait** windows (an upright arcade monitor) get a portrait picture that fills them:
  384 wide by 512 to 684 tall, so 3:4 through 9:16 with no bars. The camera widens its
  vertical view (79 degrees on 3:4, up to 90 on 9:16), and every screen re-lays itself
  out: HUD readouts pinned to the edges, level-up cards stacked as wide cards (stick
  up/down or left/right moves between them), the slot cabinet and menus centred, the
  title art re-framed. Touch devices held upright keep 3:4 with the controls underneath.
- **Monitor turned on its side, PC still outputting landscape** (common in cabinets):
  launch with `--rotate=90` or `--rotate=270` (whichever is upright); the game lays out as
  portrait and turns the finished picture, CRT included.

For a cabinet, run the exported build fullscreen, e.g.
`./superciws.x86_64 --fullscreen` (Godot's own flag) or with `-- --rotate=90` added after
the engine flags when the monitor is not rotated in the OS.

## Touch and mobile

Touch controls appear automatically on a touchscreen (or with `--touch`):

- Left half of the screen: floating virtual stick, traverses the turret left/right.
- Right half: FIRE / BEAM button (tap, or hold for the laser). In menus it is OK.
- MSL button: fires a missile salvo early once the pod is owned.
- Menus: tap a card to select it, tap again to take it; swipe to move; tap to confirm.
- The game stays 4:3. Landscape screens get the controls in the side bars (or over the
  edges when the bars are thin). The Android build is locked to landscape (either way up,
  honouring the rotation lock); a portrait browser window on the Web build puts the game
  at the top with the controls underneath. The layout re-flows live when a foldable opens
  or closes.
- Taking damage vibrates the device.

Android (APK, arm64 + armv7, landscape locked, immersive) and Web (no-threads build, works on
plain static hosts and installs as a PWA) presets are included and built by CI.

## The desert (terrain, plants, horizon)

The world is baked offline and committed, so no device ever generates terrain:

- **Terrain**: a 1152 m radius disc of 128 m chunks on mewd-engine's height function
  (sparse hills, ridged crests, micro relief; island coast, cliffs and cloud sea dropped),
  flat around the battery and rolling toward the rim. Each chunk is meshed once at a fixed
  resolution by distance (4 m near the guns down to 32 m at the rim) with skirts, merged
  into 36 meshes (~65k triangles). Tunables: `assets/terrain/desert.json`.
- **Ground**: three nested top-down textures (0.25 / 1.1 / 2.25 m per texel) painted from
  the sand, dirt, asphalt and sandy-asphalt tiles: power-law sand and dirt splats with
  noisy edges, dirt in hollows and on steep faces, the asphalt pad with a sandy-asphalt
  ring and drifted edges, all Bayer-dithered to the palette. The terrain shader dithers
  between the levels on screen.
- **Plants and rocks**: ~62k camera-facing sprites in one MultiMesh (one draw call, one
  atlas), placed as Poisson-spread patches (scrub, saguaro stands, rock outcrops, grass
  swales) whose members fall off from the centre with the biggest in the middle, plus
  singles in between; small things only as far out as they can be seen.
- **Horizon**: mewd-engine's horizon band shader (view-direction sampled, follows the
  camera): two drifting cloud layers and two mountain rings composed from the mountain
  cutouts. The mountain rings are opaque below the horizon, which hides the terrain rim.
- **Ground height**: `Terrain.height_at(x, z)` (baked 4 m grid) is what debris, casings,
  crates, rounds and missiles land on.

### Art pipeline

Originals live untouched in `assets_src/<category>/<set>/originals/` (ignored by Godot,
never shipped). Then:

```
python3 tools/cutout_assets.py     # magenta key -> full-res cutouts/ (lossless WebP masters)
python3 tools/build_assets.py      # cutouts -> assets/<category>/<set>/*.png, in-game size,
                                   # 1-bit alpha, 8x8 Bayer dithered to the 128-colour palette
python3 tools/bake_sky.py          # mountain cutouts -> assets/sky/mountains_{near,far}.png
godot --headless --path . --script res://tools/bake_terrain.gd   # meshes + height grids
python3 tools/bake_ground.py       # ground textures (reads the fine height grid)
python3 tools/bake_vegetation.py   # scatter + atlas
```

Python needs `numpy`, `scipy` and `Pillow`. Colours are matched to the palette in Oklab,
the same as the post shader's lookup table, so hues stay true.

## Building

Exports for Linux and Windows are produced by `.github/workflows/build.yml` on every push
(artifacts) and attached to a GitHub release on `v*` tags.

Locally, with Godot 4.5 and its export templates installed (Android also needs the SDK
build-tools and a debug keystore configured in the editor settings):

```
godot --headless --path . --import
godot --headless --path . --export-release "Linux"   build/linux/superciws.x86_64
godot --headless --path . --export-release "Windows" build/windows/superciws.exe
godot --headless --path . --export-release "Web"     build/web/index.html
godot --headless --path . --export-release "Android" build/android/superciws.apk
```

Debug launch flags (after `--`): `--autostart`, `--fast-forward=120`, `--autoaim`, `--touch`, `--mounts=1..3`,
`--state=levelup|slot|scores|roster|continue|nameentry|destroyed`, `--demo`, `--coin`, `--nomusic`, `--nocrt`, `--rotate=90|180|270`,
`TRACE_STATES=1` in the environment logs every state change, `--bot` (autoaim that also takes every card, crate and continue; logs upgrade pacing; run
headless with `--fixed-fps 30` for a fast pacing test).

## Credits

Explosion sprites from `verdictzero/galvarius`. CRT shaders from `verdictzero/super-mb`. Models and branding by verdictzero.
Font: Press Start 2P (CodeMan38), under the SIL Open Font License, see `assets/fonts/`.
