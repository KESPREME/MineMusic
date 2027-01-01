# Round 1.3.0: welcome, moments, new picture

Settled from two independent reviews, checked against the code. Binding: CONTEXT.md invariants, docs/PRINCIPLES.md.

## 1. Welcome (first run)

**One character:** the glass ribbon from the logo, drawn in code. It is never swapped for another picture; it changes pose.
No Rive or Lottie: nothing to license, nothing to download, and it takes the theme's colours and the finger.

| Page | Says | The ribbon | To touch |
|---|---|---|---|
| 1 Hello | Mine Music. Your music, your way. | draws itself into the M, then rests | pluck it |
| 2 AutoMix | Every song flows into the next. | two ribbons, two songs, join into one | drag the crossfader |
| 3 Lyrics | Lyrics that move with the voice. | becomes the line being sung | drag through the line |
| 4 Look | Two looks. Pick yours. | runs behind both phones | Liquid Glass or Material You, applied live; light, dark, black |
| 5 Ready | Ready when you are. | settles into the navigation bar | sign in (optional), updates arrive in the app |

- Skip is always there. Nothing advances on its own. Back goes one page back.
- One clock. At rest it schedules no frames. Reduced motion: still pictures and cross-fades.
- Shown only on a truly fresh install. Decided before anything is written; any doubt means not shown.
- "See the introduction again" in Settings > About.
- Code: `lib/services/welcome/` (who sees it), `lib/presentation/welcome/` (ribbon, pages), no glass import in `lib/m3`.

## 2. Extras: built

1. Your year: pick a year, kept for good per year, pictures to share, one dismissible card on Home.
2. Moments: New Year, Holi, Diwali, Christmas and a few more, as one slim dismissible card, one switch.
3. Backup and restore to a file (library and settings, never sign-in data).
4. Queue: undo a removal in Liquid Glass too.
5. Sleep timer: add ten minutes while it runs.
6. Music on the phone: ask for access only when asked for.
7. Downloads say why they failed and offer a retry.
8. Lyric cards: share a line as a picture.

## 3. Picture

One ribbon, two worlds: the ribbon runs behind and around a Liquid Glass phone and a Material You phone with real
screens. Obsidian to sapphire, no purple. Made by a committed renderer, same bytes in docs and release.
