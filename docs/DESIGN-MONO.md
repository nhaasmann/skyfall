# Monochrome design

Tokens live in `swift/Sources/SkyfallTheme/Mono.swift`. Dark only. White is the
accent; red stays only for errors and "may act in every app".
Values below are points (the design image is 0.976 px per point).

## Bar
- 600 wide (more only if its content needs it), 66 high, radius 24, `surface` fill, 1 pt hairline.
- Left padding 20, waveform 92 x 34, gap 18, so the status starts at 130. No divider, no orb, no spinner.
- While someone speaks or Skyfall speaks, the waveform widens to 205 and the status moves right with it (status at 243). It animates; Reduce Motion switches at once. The typing field always uses the narrow layout.
- Status 14 pt regular. During a request: 240 x 2 progress line 7 pt under it, white on `track`, square-ish round caps.
- Right: target chip (height 36, radius 13, `raised`; outline `macwindow` symbol, name in 14 pt medium, thin `arrow.up.right`), gap 16, 35 pt round `raised` mic button (`mic` / `mic.slash`, outline), right padding 14. No thumbnail, no app icon in color.
- Microphone off: flat line, status, and mic symbol in `secondary`.

## Waveform
- Five to seven translucent white ribbons between two sines, pinched to a point at both ends, thin bright edge lines, darker where they do not overlap. Waiting: an almost flat line. Listening quietly: small. Working: medium, a steady drift. Stopping: small and dimmer. Muted: a flat gray line, no animation.
- It follows the microphone like the mark did (fast attack, slow release), 30 fps, paused when nothing moves.

## Folded
- A pill 83 x 48, fully round ends, `surface`, hairline, with the 58 pt flat line in it.

## Card
- 600 wide, radius 24, padding 24 left and right, 22 top, 18 bottom. `surface`, hairline, no arrow, no dividers.
- Quote in 20 pt regular, no icon tile. "Asked by Claude Code" 12.5 pt `secondary` above it. Close: 32 pt round `raised` button, thin `xmark`.
- Strips (confirm, permission, question): `raised`, radius 16, padding 18; outline symbol, title 14 pt semibold, detail 12.5 pt `secondary`; buttons in their own row at the bottom right.
- Buttons 36 high, radius 13, 14 pt semibold, 16 side padding: main one white with black text, secondary `control` with white text, quiet one plain `secondary` text. "Just Show Me" is quiet, at the left.
- Steps: equal segments with 8 pt gaps; a 2 pt line on top (white when done, half white when current, `track` when upcoming), title 12.5 pt left-aligned 10 pt below; the current one white semibold, others `secondary`.
- Footer: undo (`arrow.uturn.backward`, 14 pt; `secondary` without an offer, white with one), "Action time 00:00" 12.5 pt `secondary`, right: outline lock and "Local model" 12.5 pt `secondary` without a capsule, then Stop (`raised` button, no symbol, no red).

## Settings
- 540 wide window, `surface`, transparent title bar, title in gray.
- Tabs: one hairline group (radius 18) with nine equal tabs, symbol over 10.5 pt medium label, the chosen one on `selected`, radius 14.
- Groups: hairline, radius 18, no fill, `divider` between rows; headers 13 pt medium `secondary` outside, inset with the rows.
- Switches: 54 x 25 capsule on `track`, white capsule knob 34 x 21; on = right, off = left on a darker track. Menus: `control` capsule with up/down chevrons.
- Choice cards: chosen on `selected` with a 1.5 pt white outline, others on `well` without one, radius 14.
- Symbols in rows: white on a `raised`/`control` 27 pt tile, radius 7. No blue, purple, green or traffic-light colors.
