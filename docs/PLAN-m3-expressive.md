# Material 3 Expressive theme: audit, inventory, plan

Status: Phase 1 (no UI code written). Branch `feat/m3-expressive-ui`, from `perf/motion-120fps` at 23b2a53.
Numbers marked [spec] are from the Apache-2.0 androidx Material3 source, read 2026-12-30.

## 1. Recommendation

Keep both themes. Liquid Glass stays as it is; the Material You theme is **rebuilt from scratch** as M3 Expressive in a
new `lib/m3/`, and the 33 old `material_you_*` files (10,186 lines) are deleted as each is replaced.
The switch, its saved setting and the `Themed*` wrappers exist already, so nothing about glass has to move.

Not recommended: evolving the old files (nothing in them is worth keeping, see 2), or replacing glass (it is the
default, tuned and approved).

## 2. Audit of the current Material You theme

Screens: `images/m3-audit/before.jpg` (home, player, lyrics, queue, library, search; emulator, 2026-12-30).

| Finding | Evidence |
|---|---|
| **No tonal colour.** It runs on `GlassTheme.build`: a hand-made dark scheme, black surface, one accent | `main.dart:364` |
| Three unrelated accents on one screen: the glass accent (peach), hard-coded `0xFF00B4D8`, album gold | screenshots; 26 literal colours, 39 `Colors.*` |
| "Dynamic colours" is a switch that changes nothing: only settings rows read it | `appearance_items.dart:83`, `material_you_settings_screen.dart:78` |
| Dark only; no light theme anywhere in the app | `glass_theme.dart` |
| **Mini player covers the navigation bar** and half the search button on every tab | screenshots |
| Queue covers were still spinners 2 s after opening | screenshot; cause not looked into |
| Lyrics sit behind the bottom bar, line sync only | `material_you_lyrics_screen.dart` |
| No M3 motion: one fixed 260 ms `easeOutBack`, the rest framework defaults | `main.dart:849` |
| The wave runs on `AnimationController.repeat()` and seeks in whole seconds | `wavy_progress_bar.dart`; breaks invariant 18 |
| Player buttons have no names for screen readers | `uiautomator` listed only artist, Devices, Up Next |
| Its own Settings screen misses pages glass has | `material_you_settings_screen.dart` vs `settings_registry.dart` |

**Missing against glass:** sleep timer, AutoMix chip and handover, loading state, animated covers, lo-fi, device volume,
audio output sheet, word-by-word lyrics and translation, lyric source picker in place, song code, sort and select, Replay,
separate album page (it reuses the playlist page).

**Reused as is (no copies):** `MusicProvider` and all services, `LyricClock` and the lyric line renderer (new style only),
`settings_registry.dart` (new rows, same entries), panel gesture logic in `global_music_overlay.dart`, `ArtHold`,
`NativeHandoffView`, `ThermalService`, `AmbientClock`, `PerfTrace`, sheet plans (`song_sheet_plan.dart`).

## 3. Rules this theme needs changed (owner's decision)

- **Invariant 12**, Material You files are frozen: lifted for this branch.
- **Invariant 16 / P4**, no overshoot: M3 spatial springs overshoot by design. Allowed **only in `lib/m3/`**, and only for
  position, size, shape and rotation. Glass keeps the rule. A test will fail if glass imports `lib/m3/`.
- Unchanged and binding: 18 (no `repeat()`), 21 (transform and paint, never layout, in a morph), 23, 24.
  The button group widens at paint time to respect 21: fixed layout slots, spring-driven rectangles inside them.

## 4. Build inventory

### Tokens: `lib/m3/tokens/`
- **Colour.** `ColorScheme.fromSeed` in Flutter 3.47 (all roles, contrast level, `expressive`/`tonalSpot` variants).
  Three seeds: album art (default in player), wallpaper, or a chosen accent. Two scopes: the app scheme, and a nested
  `M3AlbumTheme` for player, mini player, lyrics and queue.
  - Seed: the existing `PaletteService` result, re-scored for hue; greyscale covers use the `monochrome` variant.
  - Scheme is computed once per song; the change is one Effects spring over the roles, no rebuild of the page.
  - **Wallpaper:** read Android 12+ `system_accent*` through our own `AppChannel`. Not `dynamic_color`: 2.x returns the new
    `material_ui` types, which are not Flutter's own; 1.9 is the last that fits.
  - Light, dark, follow system, and pure black (surface black, containers stay tonal).
- **Type.** 15 baseline + 15 emphasized styles. Follows the font setting; option: add Google Sans Flex (OFL, 3.9 MB,
  variable width, weight and roundness) as this theme's default face.
- **Shape.** Corners 0/4/8/12/16/20/28/32/48/full [spec]. All 35 Material shapes and morphing.
- **Motion.** `M3Motion`, damping / stiffness [spec]:

| | Fast | Default | Slow |
|---|---|---|---|
| Expressive spatial | 0.6 / 800 | 0.8 / 380 | 0.8 / 200 |
| Standard spatial | 0.9 / 1400 | 0.9 / 700 | 0.9 / 300 |
| Effects (both) | 1.0 / 3800 | 1.0 / 1600 | 1.0 / 800 |

  Every spring takes a start velocity and can be retargeted mid-flight. Reduced motion: spatial springs become a short
  Effects fade, the wave is flat, the loader pulses in place.
- **Haptics.** Four named feelings (tap, toggle, step, commit) through one class; silent when the phone's setting is off.

### Components: `lib/m3/components/`

| Component | Specification |
|---|---|
| `M3PlayPause` | 96 dp; circle paused, 28 dp corners playing; tighter while pressed; the loading ring replaces the glyph after 200 ms |
| `M3ButtonGroup` | pressed button widens 15 % [spec], neighbours give it up; previous / play / next |
| `M3ConnectedGroup` | 8 dp inner corners, 4 dp pressed, full when selected [spec]; Player / Lyrics / Queue, shuffle / repeat / like, library filters |
| `M3WavySeekBar` | 4 dp line, 40 dp wavelength, 4 dp stop dot [spec]; flattens on pause and on touch; sub-second seeking; AutoMix mark; drawn from `AmbientClock` (1 dp per step) |
| `M3LoadingIndicator` | 38 dp in 48 dp, seven shapes, one morph per 650 ms [spec]; only for waits past 200 ms |
| `M3Slider` | 16 dp track, 4 x 44 dp handle [spec]; centred version for equalizer bands |
| `M3Carousel` | on Flutter's `CarouselView`; hero, multi-browse, uncontained; covers parallax inside the mask |
| `M3NavBar` + search | tonal bar with a spring indicator; the mini player sits **above** it as one stack |
| `M3Toolbar`, `M3SplitButton`, `M3FabMenu` | album, playlist and library actions |
| `M3Sheet`, `M3Snack`, `M3Dialog`, `M3Switch`, `M3Chip`, `M3TrackRow` | rows group with 4 dp gaps and large outer corners; playing row changes shape and colour |
| `M3Press` | shared press: shape and scale spring, state layer, haptic |

### Screens and transitions
- **Mini player to player**: one container; cover, title and play button travel; drag 1:1, velocity kept, reversible.
  Uses the panel controller that exists, with a `spatialSlow` spring and new geometry.
- **Now Playing**: solid album-tonal surface, no gradient or blur; cover morphs shape on play and pause; contrasting centre button.
- **Lyrics**: word-by-word on the tonal surface; split bottom control (play + wave); connected Synced / Static switch.
- **Queue**: swipe to remove with neighbours reacting, spring reorder, undo, a small shape burst on removal.
- **Home**: hero carousel, 4-row quick picks, shaped artist portraits, mood chips. **Not** the browse grid (removed by owner).
- **Explore, Search, Library, Album, Artist, Playlist, Liked, Downloads, Local, Recents, Trending, Genre, Import.**
- **Settings** from the shared registry, plus colour source, light/dark and contrast. **Equalizer, transitions, Replay,
  account, sign-in, update, song code**: today glass in both themes; must be restyled or light mode breaks.
- Page changes: container transform for cards to album or artist, shared axis for tabs and settings, predictive back.
- The native lock screen player is out of scope: it stays as it is.

### Packages

| Need | Choice |
|---|---|
| Rounded polygons, morph maths, 35 shapes | vendor a small permissive port: BunPod `expressive_shapes` (Apache-2.0) or `material_new_shapes` (MIT); pick in A after a paint-cost test |
| Springs | Flutter `SpringSimulation`; no `motor` |
| Everything else | ours. `material_3_expressive` (MIT) brings `material_ui`, a second Material library: no |
| PixelPlayer, SuvMusic, Metrolist, Rhythm, Lune | looks only, no code (GPL) |

## 5. Phases

Solo writer on shared files (`main.dart`, `global_music_overlay.dart`, `theme_provider.dart`): the lead.
Others work in their own folders and worktrees; merges in batches of at most three. H/M = Sonnet 5.6 high/medium.

### Who does what

T3 lists GPT-6.3 Astra (`codex`) as ready to delegate to, but shows no remaining quota for any provider. So Astra gets a fixed
ceiling: **four tasks**, no bulk code, and none is retried without the lead's decision.

| Model | Work |
|---|---|
| Opus 5.6 medium (lead) | briefs, shared files, merges, every diff read, emulator checks |
| Sonnet 5.6 high / medium | all implementation, as marked H / M below |
| Astra high, 1 | A3: shape and morph maths, choice of port, paint-cost test |
| Astra high, 2 | B1: push-pull geometry of the button group at paint time, retargeting mid-flight |
| Astra high, 3 | C1: independent review of the container transform (gesture, velocity, reversal) |
| Astra medium, 4 | E: final review of the whole diff for bugs |
| Gemini 4 Neon | picture and motion critic at every gate; design critique of the gallery in B |

If Astra runs out, its task goes to Sonnet high with a second Sonnet as reviewer; the plan does not wait for it.

| Phase | Parallel work | Gate |
|---|---|---|
| **A Foundations** | A1 colour + wallpaper channel (H). A2 motion + haptics + press (H). A3 shapes + morph (Astra). A4 type + `M3Theme.build` (M) | contrast tests on 200 random seeds, light and dark; spring values equal the closed-form curve; morph under 1 ms raster p90 |
| **B Components** | B1 play/pause, groups (H, geometry by Astra). B2 wave, sliders (H). B3 loader, carousel (H). B4 nav, rows, sheets, chips (M) + a debug gallery page | gallery screenshots light/dark/black; frame strips of each morph; **stop: owner looks at the gallery** |
| **C Player** | C1 container transform (H, reviewed by lead and Astra). C2 Now Playing (H). C3 lyrics (H). C4 queue (H) | release mid-drag, reverse mid-flight, song change mid-flight, AutoMix handover; **stop: owner tries the APK** |
| **D Screens** | D1 home + explore (H). D2 album, artist, playlist (M). D3 library, search, downloads (M). D4 settings, equalizer, rest (M) | feature parity list ticked against glass, item by item |
| **E Polish** | page transitions, predictive back, reduced motion, TalkBack, large text; delete `material_you_*` | full pass below |

**Every gate:** `flutter analyze` no worse than 112; full `flutter test`; glass screens pixel-identical before and after;
emulator screenshots of each screen in light, dark and black at 360 dp and text x1.3; 60 fps captures cut into
frame strips; a separate critic (Gemini 4 Neon, or a fresh Sonnet) who sees pictures and the brief, not the code. Defects fixed or listed.

**Performance:** no live blur in this theme. Build p90 <= 6 ms and raster p90 <= 7 ms in transitions
(`docs/PERF-HARNESS.md`); idle player with the wave repaints only the wave. Emulator numbers compare before and after;
120 fps can only be claimed on the owner's phone.

## 6. Risks
- **Light mode reaches everything.** The app has only ever been dark; shared widgets assume white text. D4 carries this.
- Shape clips on many covers cost raster time: shapes only on featured items, paths cached by size.
- Two themes to keep in step: features live in shared logic, screens only draw them.

## 7. Decisions for the owner
1. Rebuild beside glass, glass stays the default? (recommended: yes)
2. Lift the freeze, and allow overshoot in this theme only? (needed)
3. Light mode included now? (recommended: yes, follows the system)
4. Google Sans Flex as this theme's default font, +3.9 MB? (recommended: yes)
5. Default colour outside the player: wallpaper, or album art everywhere? (recommended: wallpaper; player follows the art)
