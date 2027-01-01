# Android TV UI decisions: Guide rail/PiP, focus, Menu/details, Review footer and completion

Drafted by Opus on October 25, 2026; maintainer decisions recorded October 26, 2026.

Approved items are listed under Maintainer decisions; this document is the single TV UI contract. The specimen contract in `opus-specimens/spec.md` is superseded except where noted here.

The maintainer adopted the October 26 reconciliation (local evidence, not tracked), including item 7: no-change Review Back returns to Configure. Provisional override approvals yield to that reconciliation. Historical diagnoses, options and specimen evidence below retain their original source attribution; the approved rules and revised acceptance requirements govern current implementation.

## November 13–14 visual-system assessment

UX assessment decision, 2026-11-13/14 (N20–N22, D8, N6). The Guide opens on
**Set up channels** when the lineup is empty. Its content area shows one
centered empty-state block with neither navigation controls for the schedule
nor the idle picture prompt. The empty Manage channels directory focuses
**Generate lineup…** first and offers **Add a custom channel** as a secondary
action. Studio inventory and Diagnostics recent events also use the shared
empty state. The Diagnostics idle playback summary stays inline.

UX assessment decision, 2026-11-13/14 (N14, maintainer visual gate).
Meaning-bearing text has a 20 px floor at 1920×1080 and 1.0 text scale, with
measured exceptions where the existing geometry cannot accommodate it at 1.0
or 1.3. The measured fits include Guide episode codes, the setup action and
the Mini Guide clock, hint and header actions,
the full Player reader hints, Settings rail, detail selectors and account and
support actions,
selected Manage channels, Libraries, setup completion, Studio and onboarding
actions, and Diagnostics
copy action, recording status, event row text and footer notices. The settled
Studio sweep also found room for the schedule loading label and selected
actions, filter results and match count.
PIN Back and Cancel, scan and restore actions, the setup applying count,
Lineup menu destinations, and Licenses navigation and index rows fit.
The episode code still yields to the title in tight cells.

Profile names and badges retain their sizes because larger sizes ellipsize
names or move profile rows. Guide toolbar context and Mini Guide column
headings retain their sizes because larger sizes truncate the context sooner
or move the schedule rows. The short track popover uses its original hint
size because increasing it enlarges the anchored popover at both scales.
Configure and Review keep their footer label sizes because larger text
disrupts remote focus in their tight 1.3 layouts.
The residual trials also retain the original scan progress text, copy feedback,
long Menu account and tuned details, Subtitle values and options, and Studio
schedule roles where larger type wraps or moves controls. Studio's saved and
draft comparison left this list on 2026-12-29: its labels use the page's
supporting text size and may wrap (UI review item 13).
The settled Studio column also retains the unavailable-program notice size
because the raised text adds a line.

Actions and selectors in the same row use the floor together when it fits.
The Manage channels header, the Libraries footer, and the Studio header
actions fit at 20 px. The Guide schedule controls, Manage channels filter
toolbar and reorder footer, server-picker footer, Studio selection toolbar
and Studio Move dialog footer keep their prior sizes where enlargement moves
adjacent controls or schedule rows.
The Package G evidence records the applied and measured held roles by surface.

UI audit 2 decision, 2026-11-16: omit the channel-identity bullet; keep number,
kind icon, name and optional library tag in order. Plain-text number/name
identities use two spaces. Keep · between metadata items. Use the
bundled [Arimo Regular](../licenses-and-rebuilding.md#arimo-wordmark) for LINEUP.
On an active Player recovery slate, closing the Lineup menu returns remote
focus to the recovery action that opened it.

UI audit 2 decision, 2026-11-16: Player follows Package P's refined type and component
targets, inset timing/progress row, five 84-high Mini Guide rows with inset radius 6 and
inline Watching/library, no Mini Guide or track-picker hints, English language names and
duplicate-only subtitle support, and enlarged number entry with current program/time
left. The standard TV focus fill and overlay setting/opacity remain. Physical Fire TV
must confirm crisp picker edges.

Use a shared right-aligned number column with a 46 reference floor, scaled by platform
text settings and expanded only to the actual largest rendered number extent plus one
pixel when needed; keep type, style and icon/name gaps unchanged (UI audit 2 decision,
2026-11-16; Astra P-D3 measured-fit interpretation, 2026-11-17).

At short window heights, expanded Now Playing reserves the actual resting channel badge
bottom plus at least 8 logical pixels above the header and full Close hit region, using
the same badge text/scaler/padding/safe-inset metrics. Keep bottom anchoring, fixed
controls and timing/progress; reduce only the existing scrolling details allocation when
needed. The constraint is inert where the approved content already fits. UI audit 2
decision, 2026-11-16; Astra P-D4 adaptive-clearance decision, 2026-11-17.

## Maintainer decisions (October 26, 2026)

- **2. Composition: option A (desktop parity) is approved.** A bigger picture is only possible by making the info band taller, and that shortens every Guide row (option B). We stay with desktop.
- **4. Menu/details: M1 is approved, with no chevron.**
  - Menu opens or closes the Lineup menu on every ready screen, including Studio, Settings, Diagnostics and Licenses (UX assessment decision, 2026-11-13/14). An open channel row-action popup closes first. Confirmation dialogs retain input.
  - Select or Down from hidden opens the compact OSD. Down again expands.
  - Info and return from More info still expand directly. The menu's tuned channel/program row returns to the standard Player (UX assessment decision, 2026-11-13/14).
  - A track drawer returns to where it was opened: the compact OSD or expanded details, with its invoking action focused (clarified November 5, 2026).
  - The chevron can be revisited after the couch check.
- **Settings (UX assessment decision, 2026-11-13/14):** Seven sections with a small Settings label and a single section headline. Rows align on the same text edge and leave 16px within the focus fill. After 150ms, focused rail items show their sections; Right enters the section and Select opens it immediately.
- **5. Review footer: R1 is approved.**
  - Right from a read row or disclosure header goes to the footer. Up returns to the remembered row.
  - Hint copy: **"Press right on any channel to jump here"** (maintainer, October 26; replaces "Press ▶ …", because ▶ is the Fire remote's Play/Pause symbol).
  - Codex must still deliver the 184-row key-count proof and a Review render of the hint for Opus to check before integration.
- **6. Completion: approved.**
  - TV result actions are **Open guide** (primary, goes to Guide) and **Add a custom channel** (secondary, goes to Studio, already wired).
  - This holds for first creation and regeneration.
  - No-change Review shows **Open guide**.
  - Completed Back follows Open guide once; no-change Review Back returns to Configure. The no-change primary still opens Home Guide. Desktop is unchanged.
- **1. Rail numbers: approved** (maintainer, October 26).
  - The column fits the widest number in the lineup (§1c).
  - It ships on TV and desktop. The maintainer accepted the recommendation that included desktop; the desktop rail is the same bug.
  - Short-cell truncation is accepted. Revisit only if it becomes a problem in use.
- **3. Focus colours: approved.**
  - Slate & Pine uses pale sage. Mint Noir uses pale mint.
  - Ember & Steel stays cream. Satellite Blue stays yellow.
  - Exact roles are in §3b; the consumer renders are in §3c.

**Approval state:** items 1–6 are agreed. Implementation evidence is still owed under the acceptance matrix. Opus checks the Review hint render and the first integrated Guide/focus renders before the stick.

## Source and evidence attribution

- The G1 evidence baseline is `20763fc7`. These specimens were rendered from `d41df67c`, the current `platform/android-tv` HEAD.
  - Since 20763, the only tracked changes to `lib/guide` are the contextual `onBack` hook and logo alpha validation. Neither affects layout.
- The specimens ran in a disposable local worktree (not tracked).
  - The production patch is gated behind `GuideSpecimen` switches: `specimen.diff`.
  - The probe is `opus_guide_spec_test.dart`, and all 15 cases pass.
  - The specimen is reference only and must never be integrated. Main has no changes.
- Renders: `current/`, `A/` and `B/`, each with matching JSON. Comparison sheets are in `compare/`.
  - Each case is a real production Flutter widget raster at 1920×1080: TV at DPR 2 and 960×540 logical, desktop at DPR 1.
  - Clock is fixed at 06:40, with Ember & Steel, Inter test fonts, Reduce Motion, focus on channel 123, channel 1 selected and channel 999 watched.
  - The picture is a synthetic proxy, not native video.
- Note on the fixture domain: `Channel._validateStructure` limits numbers to **1–1000** (`lib/channels/channel.dart:542`).
  - G1's `1234` and `1400` are therefore outside the domain. The only four-digit number is `1000`.
  - These specimens use 1, 12, 123, 999 and 1000.
  - Names: one realistic long name, one unbreakable 34-character token and one name that overflows.

## 1 + 2. Guide composition (rail numbers and picture size)

**2026-11-13:** The TV Guide adopts the centred information block, 34 em synopsis measure, visible-pixel title art and full-width fallback title line. The TV band, picture and row geometry remain unchanged.

### Diagnosis

- **Picture.**
  - The TV picture width comes from `W − 84 − identitySchema / identityFraction` (568/0.4 = 1420 cu). That reserves 852 cu for a synopsis that uses two lines, which caps the picture at 416×234.
  - The information band is the TV schema's measured height: 299 at 1.0, against 324 on desktop. The 416×234 picture is then centred inside it, with surround bands.
  - Desktop, which the maintainer has accepted as the baseline, shows 576×324 at every scale and keeps five rows (114.4/113.3/112.1 cu).
  - The TV deviation comes from a reservation formula. It is not a hard requirement.
- **Numbers.**
  - The number column is a fixed 48 cu with no explicit gap. Tabular Inter 28 needs 55 cu for `123` and 74 cu for `1000` at 1.0.
  - Desktop shares the defect.

### Options rendered (same content, focus and clock)

| | Picture (raster, TV) at 1.0 / 1.15 / 1.3 | Rows (cu) | Rail (cu) | Synopsis (cu) |
|---|---|---|---|---|
| Current | 416×234 / 505×284 / 442×249 | 119.4 / 121.3 / 114.7 | 300 / 345 / 390 | 852 / 666 / 697 |
| **A: desktop parity (recommended)** | **576×324 at all three** | **114.4 / 113.3 / 112.1 (= desktop)** | 340 / 398 / 456 | 692 / 628 / 564 |
| B: bigger picture | 614×346 at all three (capped by the 32% width limit) | 107.2 / 106.1 / 104.9 | as A | 654 / 588 / 524 |

- In all three variants, every case keeps five complete rows, every number stays on one line, Large Focus leaves the geometry unchanged, and no Flutter exceptions occur.
- **Recommendation: A.**
  - It is literally the desktop composition, consistent with the maintainer's "desktop size is the starting point" decision.
  - Picture area grows +92%. The identity schema is still reserved, so badges never churn.
  - B adds only +7% of picture width, and it costs about 7 cu per row plus a departure from desktop.

### Exact rules for A (TV only)

**Information height.**
- Height = `min(max(H − 1080 + 324, schema.informationHeight, placeholder.minHeight), available − 5·rowFloor)`.
- It is still bounded by the five-row floor.
- At 1920×1080 this is 324 at every linear scale: the schema measures 299/284/311 and fits inside it.

**Picture.**
- Width = `max(GuidePlaybackPlaceholder.minimumSize.width, min(info·16/9, 0.32·W, W − 12 − 40 − 32 − schema.identityWidth − 400·s))`.
- The TV picture-width calculation reserves `400·s` for the synopsis via `_guideSynopsisWidthFloor * textScale`. The picture uses a 324 cu reference height. The lower bound preserves space for the idle/error/Retry placeholder at the approved 1920×1080 geometry.
- The picture is top-aligned exactly like desktop, at (0, 82), with no surround band.
- The native aperture keeps following Flutter geometry.

**Identity and synopsis.**
- When a synopsis exists, identity is at least the measured badge schema and the responsive fraction of the text row. It takes any space left over beyond the synopsis measure.
- The synopsis takes the remainder up to its 34 em measure. It keeps its line clamp and ellipsis. When a listing has no synopsis, identity takes the full details width.
- The band and picture geometry are independent of the focused program.

**Rail number.**
- The column width is the measured width of `1000` in the number style: Inter 28, w500, tabular, scaled. That gives 74/85/96 cu.
- Measure at 28 even when provenance is hidden, so the column never changes.
- Text is right-aligned, `maxLines: 1`, `softWrap: false`.
- An explicit gap of 14·s cu separates it from the name.
- **The rail grows by `numberWidth + gap − 48`, so the name budget is unchanged** (228/273/318 cu). The grid gives up 40/53/66 cu, out of about 1580/1500/1460.

**Name policy.**
- The support line (source or ▸ Watching) is reserved first. "▸ Watching" is never
  cut; a library beside it is shortened, then dropped (final review, 2026-12-29).
- The name gets at most **2** whole-word lines, with an ellipsis at the end of line 2.
- A single token wider than the line breaks at character boundaries. This is unavoidable, and it is the only case where a mid-word break happens.
- The full name stays available in the inspected-identity eyebrow (`123  Name`) when the
  row is focused, and in semantics (UI audit 2 decision, 2026-11-16).
- No marquee and no auto-scroll. Arbitrary input is not promised to fit.
- Fix included: today the support label is dropped whenever the *unbounded* name is taller than the row. The specimen keeps the support line and clamps the name instead.

**Desktop.** The rail fix ships on desktop as approved in §1c. The picture composition change remains TV-only. The information-band timing placement applies to both platforms as recorded below.

### 1b. Effects of the wider number column on the rest of the Guide

Renders: `short-current/` and `short-A/` (15–45-minute programs); comparisons in `compare/short-*`.

| Linear text | Rail (now → fixed `1000`) | Program grid | 30-minute slot |
|---|---|---|---|
| 1.0 | 300 → 340 | 1620 → 1580 (−2.5%) | 405 → 395 |
| 1.15 | 345 → 398 | 1575 → 1522 (−3.4%) | 394 → 381 |
| 1.3 | 390 → 456 | 1530 → 1464 (−4.3%) | 383 → 366 |

**November Guide refinement (UX assessment decision, 2026-11-13/14).**
The channel rail returns surplus enlarged-text width to the timeline while
preserving the real channel number, kind icon, and duplicate-name tag
allocation; the channel-identity bullet is removed (UI audit 2 decision, 2026-11-16). At
1920×1080 with up to two-digit numbers, the matched 1.3-scale
sample narrows from 408 to about 350 canvas pixels. The normal-scale rail is
already narrower than the cap. The information band, picture size, row geometry,
series-title order, and right-aligned episode codes retain their approved bounds.

The toolbar's channel filter shows counts and opens with Select. Back or Right
dismisses the open list; Select applies the highlighted option. At the live
edge, Left retains the existing rail-focus route. The top bar has no close
button on TV. Idle artwork uses the bottom watch prompt and scrim. The title
logo is fitted by its alpha-bearing content within the existing visible slot
and minimum dimensions. An existing decode stays visible during a resize.
After a failed tune, **Next channel** follows the current Guide order and
filter, wrapping to the beginning. From the channel filter, Up reaches the
picture's recovery actions when available. Returning from a failed, ended
program restores the current program when the failed occurrence is still
focused.

UI audit 2 decision, 2026-11-16. The current Guide merges its controls into the 72 px
top bar when they fit and retains the 80 px header plus wrapping controls otherwise. TV
row count is clamp(floor(rowArea / minimumRowHeight), 5, 6), preserving the existing TV
picture/information allocation. The G reference has six rows at 1.0 and 1.3 and five at
1.69. Current cells omit the airing dot, put episode codes 8 px after the title, use a
19 px second line, and mask both now-lines with effective opaque text backings. A
centered h:mm pill suppresses overlapping half-hour labels. These current rules
supersede the earlier fixed five-row and right-aligned-code geometry while historical
evidence retains its original claims.

G-D1, Astra adjudication for UI audit 2 decision, 2026-11-16: in merged TV mode, Up from
the channel filter enters visible unavailable-picture Retry, or its existing Next
channel action when Retry is absent. Recovery Left/Right moves between the actions, Up
returns to the filter and Down returns to the remembered grid selection. This deliberate
wrap shortcut preserves the old filter-Up access without changing first-row Up to the
nearest toolbar control or bar Down to the grid. Fallback, desktop, open menus and text
editing retain their prior ownership.

**What changed in the earlier number-column comparison**
- Every time slot narrows by the same small fraction.
- Titles in short cells truncate about one character earlier: "Coastal Kit…" becomes "Coastal Ki…" at 1.3. 15-minute cells look essentially the same.
- The then-current library filter box follows the rail width, so it gets wider.

**What does not change**
- Row heights, five rows, and the top composition.
- Search, Now, the arrows and the hours control. The toolbar stays on one line, with about 700 cu to spare at 1.3.
- The Mini Guide in Player, which has its own number sizing.
- Desktop top composition and non-Guide surfaces. The approved desktop rail changes follow §1c.

**Sizing alternative to reduce the cost: size to the widest number in this lineup.**
- Sizing uses the whole lineup, never the filtered view, so filtering or browsing never shifts the column.
- Cost per lineup type:
  - lineups up to 99: +3 / +4 / +5 cu;
  - lineups up to 999, which is most of them: +22 / +31 / +42 cu;
  - only lineups that contain channel 1000 pay the full +40 / +53 / +66 cu.
- Numbers also sit closer to the names, with no empty space to the left of short numbers.
- Trade-off: the rail width changes when the lineup gains or loses a digit, for example after generating one with channel 100 or 1000.
- **Updated recommendation: size to the lineup's widest number.**

### 1c. Final number-column rule (approved; TV and desktop)

**Column width**
- The column width is the measured width of `max(99, largest channel number in the whole lineup)` (`LineupController.channels`). The floor is 99, including lineups with only one-digit numbers.
- Measure it in the number style: Inter 28, w500, tabular figures, through the active text scaler.
- Measure at 28 even when the rail hides provenance and draws 22, so the column never changes with provenance.
- Never measure the Guide's filtered or visible channels. Filtering, search and browsing must never move the column.

**Number text**
- Right-aligned, `maxLines: 1`, `softWrap: false`.
- Explicit gap after it of `14 × textScale`.

**Rail growth**
- The rail grows by `columnWidth + gap − previousNumberWidth`, at every base rail width.
- At 1800 cu and wider, the previous number width is 48. On desktop's narrow rails it is 40, below a 180 rail.
- The growth term is intentionally **unclamped**. The name budget `baseRailWidth − previousNumberWidth − 2·inset` is the invariant, independent of numbering. Growth may be slightly negative at text scales below 1; do not add `max(0, …)`.
- At 1920 canvas width the name budget is 228/273/318 cu at scales 1/1.15/1.3.

Resulting rail widths at 1920:

| Lineup | 1.0 | 1.15 | 1.3 |
|---|---|---|---|
| ≤ 99 | 303 | 349 | 395 |
| ≤ 999 | 322 | 377 | 432 |
| contains 1000 | 340 | 398 | 456 |

**Names**
- The support line is reserved first. Names get at most 2 whole-word lines, ending in an ellipsis.
- Over-long single tokens break at characters.

**When the column changes**
- The measurement cache key includes the whole-lineup number set, the active TextScaler, text direction and base style. Recompute only when one of those inputs changes.
- Provenance is deliberately absent from the cache key: the number is measured at 28 even when it is drawn at 22. Focus, scroll, filter and search do not invalidate the measurement or move the column.

**Evidence**
- `final-999/` and `final-1000/`: every number on one line, picture 576×324, five rows, on TV at 1/1.15/1.3 Large and desktop at 1/1.3.
- `current-999/`: the baseline, where 123 and 999 wrap.

### UI audit decision, 2026-11-26

- Airtime and remaining time stay pinned directly above the progress bar on TV and in desktop bands with room for the timing group. At enlarged desktop text, airtime may wrap. It grows upward and its last line stays directly above the bar. In short desktop bands, airtime and the bar scroll with the other program details. The bar's space remains reserved for listings outside the current airtime.
- In dense mode at standard text size (`dense && !enlarged`), facts are spoken once, with airtime after the synopsis.
- The TV synopsis uses the 20 px TV text floor at the existing 34 em measure. At 1920 × 1080 and 1.0×, that gives a 680 px column starting at approximately x1221.
- The band height, picture, rows and rail retain their existing dimensions.

## 3. Focus and highlight per theme

**Recommendation: confirm the current contract and make no palette change.** Evidence: the G1 runtime theme cycle, N3's 16-state Audio fixture, and the per-theme review below.

- **Focus colour by theme.**
  - Cream `#E9DCC3` with ink text in Ember & Steel, Slate & Pine and Mint Noir. Yellow `#FFCC00` with ink text in Satellite Blue.
  - This is the approved UX-F/UX-13 exception, and both colours read clearly as "you are here" against their themes.
  - Satellite Blue's yellow matches that theme's broadcast-guide identity, where cream would look foreign. Keep it.
- **Guide cells under Large Focus.**
  - A filled program cell (about 1150×110 cu) is already the largest possible focus signal. A 3 cu frame adds nothing.
  - **Recommendation: record this explicitly as an intended filled-cell exception**, together with the focused channel rail.
- **Selected, watched and focused stay distinct.**
  - Selected uses `elevatedSurface` tint. Watched uses the "▸ Watching" label. Focused uses the fill.
  - Selected is subtle in Ember and Mint Noir. That is acceptable, because on TV focus and selection only diverge while focus is in the toolbar or rail. Flagged for the couch check, not as a defect.
- **No change** for disabled controls (the alpha .22/.45 branch) or the O1 dark More info reader.
- **Unchecked checkboxes and off switches (2026-12-30).** The outline has at least 3:1 against its
  surface and the off thumb at least 3:1 against its track, in all four themes. At rest both take the
  muted text color. On a focus fill both take the fill's ink and the off track takes the inset color,
  also where the row owns the focus and not the control. Checked, indeterminate and disabled controls are
  unchanged.
- **Still unverified, and owned by N1–N4 audits rather than settled here:**
  - live theme apply in Settings while a control stays focused, including preview, cancel and restart;
  - disabled rows;
  - track and Sleep readers.
  - The acceptance matrix below lists them.

### Profile tile exception (Q6)

UX assessment decision, 2026-11-13/14. The maintainer approved the TV profile
ring with one change in the Wave 1 review on November 14. The 3 px avatar
ring uses the active theme's TV focus fill color from §3b, with a 4 px canvas
gap. Large focus indicators use a 5 px ring. The avatar grows 8% over 100 ms, with no growth under Reduce Motion.
The focused name uses primary text. Other avatars and names dim to 80% while
a profile has visible focus. The avatar slot reserves the maximum ring size
and gives the name at least 16 px of clearance. Desktop profile focus retains
the approved desktop treatment.

### 3b. Maintainer feedback: cream looks off on some themes

**Approved focused support ink.** On the TV rail, Watching text and its icon use `focusSecondaryText`; provenance uses `focusMutedText`. This preserves the unfocused secondary/muted hierarchy. The approved per-theme tints and Large borders below carry forward unchanged.

**Channel filter menu** (final review, 2026-12-29). The focused row's label and
count take the row's focused primary ink, selected or not. Other rows keep
`secondaryText`.

- Desktop already uses a different focus colour per theme. The TV-only override forced cream onto Slate & Pine and Mint Noir, whose palettes are cool green and black.
- Renders: `focus/` and `compare/focus-*`. They show the A layout at 1.0 and at 1.3 Large.
- Each proposed tint keeps the TV fill model (light fill, ink text, no ring) and is derived from the theme's own accent.

| Theme | Fill | Ink contrast | Inset | Secondary / muted ink | Large-frame border |
|---|---|---|---|---|---|
| Ember & Steel | `#E9DCC3` cream (unchanged) | 14.8:1 | `#D7C7A8` | `#3B3226` / `#5B5141` | `#F0D39A` |
| Slate & Pine | **`#D3DECF` pale sage** | 14.4:1 | `#C1CFBC` | `#2F3B30` (8.5:1) / `#4A574B` (5.5:1) | `#A8C49E` |
| Mint Noir | **`#C6EEDB` pale mint** (alternative: `#E6EAE8` neutral white) | 15.9:1 (white 16.5:1) | `#B0E0C8` (white `#D2D8D5`) | `#22372D` / `#41554B` (white `#2E3330` / `#4B514E`) | `#6EE7B7` (white `#FFFFFF`) |
| Satellite Blue | `#FFCC00` yellow (unchanged) | 13.2:1 | as today | as today | `#FFCC00` (**corrected October 26:** the TV build previously used cream `#F0D39A` here; yellow is intended so the Large frame matches its fill) |

- **Recommendation:** pale sage for Slate & Pine and pale mint for Mint Noir.
  - Each matches its theme the way cream matches Ember's amber.
  - Each stays clearly lighter than that theme's accent, so focus never reads as a primary button.
- Neutral white is the alternative for Mint Noir, for a crisper Swiss look.
- Before Codex implements, Opus renders the chosen tints on the rest of the focus consumers:
  - buttons and menu rows;
  - Settings rows, including selected+focused;
  - disabled states;
  - the Player OSD action row.

### 3c. Approved tints on other focus consumers

**Renders**
- Folder: `focus-surfaces/<theme>-<current|tint>/<tv-1.0|tv-1.3-large>/`.
- Comparison sheets: `compare/focus-surfaces-slatePine-current-vs-tint.png` and `…-swiss-…`.
- Surfaces covered: Settings (every category, plus the Player overlays menu), Player OSD at three transparency levels, the profile PIN keypad, and all Configure sections.
- They come from the margin-review surface harness, with a forced theme plus a specimen focus map. The harness copy is at `opus-guide-spec/capture/r7/focus_capture_test.dart`.

**Results**
- The rail, keypad and Configure section focus read cleanly in both themes.

**Relationship to the primary accent**
- Focus is a pale tint; primary is the saturated accent: sage `#809A79` and mint `#34D399`.
- This is the same relationship as cream versus amber in Ember & Steel. Lightness separates them strongly: luminance 0.71 vs 0.31 for sage, and 0.78 vs 0.50 for mint.
- The couch check should still confirm that a focused primary button, such as Review channels or Create lineup, is unmistakable.

**The Settings Player overlays menu**
- In the render, this menu was opened by a tap, so it correctly shows no remote focus fill. This is not a defect.

**Implementation**
- Implement as per-theme TV focus roles in `LineupTheme.forName`, using the §3b table: fill, inset, secondary ink, muted ink and border.
- These replace the forced cream for Slate & Pine and Mint Noir only.
- Desktop roles are unchanged.
- The approved O1 More info dark reader stays dark. Its focused edge bar and scroll thumb already use `focusedSurface` (`player_view.dart` around 3766/3777), so they pick up each theme's tint automatically.

## 4. Menu, Info and expanded details on Player

**Key fact:** the Fire TV Stick 4K Max remote has **no Info key**. Its keys are D-pad, Select, Back, Home, Menu ≡, ⏪ ⏯ ⏩ and voice. On Fire, therefore, Menu is the only spare key, and Down is the only details gesture.

UX assessment decision, 2026-11-13/14: Mini Guide uses a show title with
an episode and time support line; movie rows keep their existing layout. The
TV focus fill is unchanged. On a failed tune, **Choose another channel** opens
Mini Guide on plain canvas; Back restores the failure slate. **Details**
opens Diagnostics and Back returns to Player. Diagnostics opened from
Settings returns to Support.

UX assessment decision, 2026-11-13/14: track lists with at most six choices
(including subtitle Off) use the same anchored popover as Sleep. Longer track
lists retain the side panel. The selected choice takes focus in either form,
and closing returns focus to the invoking OSD action. The Sleep popover
measures its choices, heading and Close button, up to 720 canvas pixels.

Player polish, approved 2026-12-29 (shared with desktop):

- The episode line reads "S3 E3 — Rota". Expanded details speak the season and
  episode once, in full.
- The Sleep menu shows "42m left", left-aligned with its title.
- The Mini Guide's "On now" heading starts where its column's text starts.
- When Subtitles is unavailable, its "Off" takes the disabled color with the
  label. An available Off, selected values and focused ink are unchanged.
- Long track side panels open, and end, with the first visible row starting on a
  measured row edge and the selected or focused row whole. Blank space after the
  last row makes the end land there. Scrolling between them stays free.
- In Now playing, **More info** starts its text where the synopsis and the cast
  start. Only its focus and hover shape reaches further left.
- When the actions take more than one row, the short track and Sleep popovers open
  above all rows over their action. Where they don't fit there, they stay right
  above their action and the actions of each row they cover are hidden until they
  close. One row is unchanged (TV only).

### Option M1 (recommended): one meaning per key

| Key | Hidden Player | Compact OSD visible | Expanded details | No current program |
|---|---|---|---|---|
| Select | compact OSD | activate focused action | activate focused action | compact OSD |
| Down | **compact OSD** | **expand details** (from the bottom of the OSD focus order) | move within details | compact OSD; second Down does nothing |
| Up | Mini Guide (unchanged) | unchanged | unchanged | unchanged |
| Info (if the remote has one) | expanded details | expanded details | collapse to compact | compact OSD |
| Menu ≡ | **Lineup menu** | Lineup menu | Lineup menu | Lineup menu |
| Back | unchanged leaf-first policy | hide OSD | collapse to compact | — |

- Every ordinary reveal (Select or Down) is compact, so an explicit minimize is respected automatically, with no hidden state and no new setting. Details are always one more Down away.
- Info and return from More info expand directly. The tuned channel/program
  row in the Lineup menu returns to the Player (UX assessment decision,
  2026-11-13/14).
- More info is offered when the synopsis is cut, measured in the style it is
  drawn with, bold text included, as on desktop (December 30).
- **Track-drawer return** (clarified November 5, 2026, maintainer decision, replacing "track-drawer return" in the list above): closing a drawer returns to the presentation it was opened from, with its invoking action focused. A drawer opened from the compact OSD returns compact, which keeps an explicit minimize; one opened from expanded details returns expanded.
- **Discoverability:** an optional quiet "▾ Details" chevron on the compact OSD's bottom edge remains unapproved.
  - The chevron is a **change to the protected OSD layout**, so it would need its own render and approval. It is not in M1 by default.
- Menu → Lineup menu is consistent with Guide (UX-B) and replaces UX-A's Player Menu → Now Playing.

### Option M2: per-session memory

- Reveal shows whichever state the viewer last chose during this Player session.
- This respects a preference in both directions, but the reveal looks different depending on hidden state, which reads as inconsistency on a remote.

### Open choices for the maintainer

- M1 or M2.
- Whether the details chevron is wanted.

### First-run server selection and Back

UX assessment decision, 2026-11-13/14 (N9, N10). A sole reachable server skips
the picker on unresolved first run. When the picker opens, a failed probe
shows one alert-colored “Unreachable” status directly before “Retry” on
its server row (UI audit 2 decision, 2026-11-16). Contextual
Back from the first Libraries step goes to Profiles or Plex sign-in according
to where setup began. Back during a running library scan still cancels that
scan first. After the first Libraries step, setup uses its usual Back order.

### Setup source rows and channel identity

UX assessment decision, 2026-11-13/14 (Q1b, N12, N13/D10, D11, change 13).
Choose channels keeps the existing focus fill with at least 16 px between the
fill boundary and source text. Review channels keeps its roster and footer
navigation. The Guide, Mini Guide and Player identity keep their existing
surface widths and heights. Number and media-kind icon remain visible as
a long channel name truncates or ticks. The November 14 Wave 1 review
approved the TV, Movie and Video library icons. Measure the name column
after that prefix. Guide and Mini Guide can use a spare line for the library
tag, and support lines start at the name. The UI audit 2 decision on November 16,
2026 supersedes that allowance for Mini Guide, where the tag stays inline.
Guide retains the spare-line allowance.

UI audit 2 decision, 2026-11-16. Unusable libraries and empty source kinds
display unchecked, muted and disabled without changing their underlying saved
choices. Available source kinds precede empty kinds in the existing relative
order. Updating Review shows nonempty Added, Removed, Updated and Unchanged
tabs in that order, scopes search to the selected tab, and omits its Change
column and separate roster count. Consent, missing-source choices and roster/
footer remote navigation remain.

### Manage channels and Studio

UX assessment decision, 2026-11-13/14 (Q5, N17, N18, D3, D4, D9, D12).
Select on a Manage channels row opens Studio. Right then Select on the ellipsis,
or holding Select on the row, opens the row menu with Watch focused. Back closes
it and restores row focus. The remote Menu button opens the Lineup menu. UI audit 2
decision, 2026-11-16. Channel order keeps a one-line Source;
Channel cells show the name, applicable plain library label, outlined Custom
tag and filled accent favourite star without increasing the existing row
height. Long names ellipsize within that row capacity; the roughly nine-row target at
1080p and 1.3 remains. Grouped by source is an
optional session view: Custom first/open, remaining source groups collapsed
in lineup source order. Select toggles a header, Up/Down travels headers and
rows, and rows show current program/time left instead of Source. Existing
recovery text preserves its state-dependent height. Add a custom channel is primary and Update lineup… secondary
for populated lineups. When empty, Generate lineup… is primary and Add a
custom channel is secondary.

New custom drafts begin with focus on the Programming source choice. Studio
suggests a source name until the user edits it.

UI audit 2 decision, 2026-11-16. Studio shows one outlined Draft, Unsaved changes
or Saved tag beside the channel name. Filter values apply as they are chosen and
stay when the picker closes; an open picker never blocks Save or Tune in. The
schedule preview starts with the ON NOW row and shows the detail block only for a
later program the user selects. Its list scrolls inside a bounded panel whose
footer stays visible; when too little height remains below the fields, the panel
takes one viewport height and the page scrolls to it. Program rows show small
artwork with a neutral placeholder.

UI review decision, 2026-12-29 (item 14). Matching programs, in the Library editor
and on a generated channel's page, take focus one row at a time. Down from the
last shown program reaches Show more; Select reveals 25 more and moves focus to
the first of them. Right reaches the schedule preview from any row.

UI review decision, 2026-12-30 (J7). A mixed channel lists its sources, and each takes
focus one row at a time, as Matching programs do. Down from the last reaches Replace
source. Select opens the source choices and moves focus to Library; Keep the mix is
one press up and returns focus to Replace source.

UI review decision, 2026-12-30 (J14). A source choice, or Before and After for a
hand-picked program, keeps the focus fill after Select chooses it.

UI review decision, 2026-12-30 (J15). Every row of Studio that takes the focus has the
focus fill, its ink and the large focus frame, without moving at rest. A switch, checkbox
or radio stands for its row. Add, and the buttons of a channel program, are filled alone
while they have the focus. The Mini-marathons explanation shows the focus too. Choose a
filter starts on its first filter. A playlist's other channels are no stops; Open channel is.
An applied filter's chip and its remove icon are each filled alone, in their round shape.

## 5. Review Channels: getting between the roster and the footer

### Recommendation R1

**Moving to the footer.**
- **Right** from any ordinary read row, or from a disclosure header, moves to the footer.
- Focus lands on the footer's enabled primary (Create / Update / Replace / Add as new). If that is disabled during consent or recalculation, it lands on **Back to configure**.
- **Down** from the last row also reaches the footer (existing behaviour).
- One press from any row.

**Returning to the roster.**
- **Up** from either footer button returns to the remembered row, identified by stable entry ID, and reveals it.
- Reveal that exact remembered row even if its lazy widget has been disposed; attachment is not a reason to choose another row.
- Fallback when the row was filtered out or removed:
  1. the nearest surviving row in the original order, with equal-distance ties choosing the preceding row;
  2. Search, if the filtered list is empty.

**Leaves keep their own keys.**
- Search/IME editing, segmented build-method and radio controls, and removal controls all keep their existing semantics. Right is only a region key on read rows and disclosure headers.

**Return-state rules (normative).**
- Right and Up act on KeyDown only. Consume KeyRepeat without remembering again, changing focus again or re-revealing a row.
- Up from the footer with no remembered row keeps normal traversal toward the last row. It must not jump to the first visible entry.
- Clear remembered row identity/order after a return, when focus leaves the footer by any other path, and when Review is rebuilt for a new review. Left/Right move between the footer's enabled buttons. A sideways press outward does nothing, held or during recalculation: the page's neighbor can be out of view (joint review J16).
- On every entries change, prune and dispose per-row focus state (`_rowScopes`) for IDs absent from the current `review.entries`.
- Right targets the enabled primary only if it is attached and focusable; otherwise try Back to configure. Skip detached or non-focusable targets.

**Guards.**
- Region moves never apply, toggle consent, save, recalculate, or clear the query or filter.

**Hint (TV only).**
- One `bodyMedium` / `mutedText` line in the footer summary slot at its leading edge, visible only while focus is in the roster. While only the removal confirmation is missing, another line takes its place (joint review, December 30).
- Copy: "Press right on any channel to jump here" (superseded the ▶ wording on October 26).

**Why not the alternatives.**
- **Back-first-to-footer:** a common TV list convention, but it rewrites the accepted Review Back → Configure model. Rejected unless the maintainer wants it.
- **⏩/⏪ as page keys:** not discoverable, and still not one step.
- **Focus starting on the footer:** fixes entry but not the return trip.

**Before adoption:** a real Review render plus a key-count proof with a 184-row virtualized roster. Not produced in this pass; it follows once the mapping and hint copy are agreed.

## 6. Post-generation destination (TV only; desktop View lineup → Channels unchanged)

| Context | Primary label | Destination | Back | Secondary |
|---|---|---|---|---|
| First creation | **Open guide** | Home Guide | Completed Back follows Open guide once | Add a custom channel → Studio (unchanged, already wired) |
| Regeneration (from Channels or origin) | **Open guide** | Home Guide | Completed Back follows Open guide once | same |
| No-change Review | **Open guide** | Home Guide | Review → Configure | — |

- The TV primary intent is **Open guide → Home Guide** for first creation, regeneration and no-change Review.
- No-change Review is still an editable Review step, not a completion: Back returns to Configure, preserving mode, search, filter and consent with zero saves. Completed Back follows Open guide once.
- Channel management stays one menu step away.
- Alternative: regeneration returns to its origin with the label **Back to channels**. More "correct" for a management task, but it gives two rules.
- Opening Guide never tunes, reloads, re-saves or undoes anything. Guide entry focus follows its existing policy. Applying stays non-cancellable, and the stale-review and zero-save guards stay as they are.

## Acceptance matrix for Codex after reconciliation

The reconciliation §5 (local evidence, not tracked) is the revised acceptance matrix; its rules are summarized below. Item 7 is adopted, so every conditional no-change Back requirement there now means Review → Configure. Its acceptance scope supplements and supersedes the earlier checklist below where they differ.

- Guide: prove constant name budget for lineups up to 99, up to 999 and containing 1000; stable column across provenance/focus/scroll/filter/search; the placeholder-minimum bound at a constrained size; and unchanged reference geometry at 1/1.15/1.3 × Large.
- Desktop Guide: compare full-frame d41/final pairs at 1/1.15/1.3 in all four themes. Allowed differences are rail width, right-aligned nonwrapping numbers, 14·s gap, name start, two-line name clamp with reserved support, time-header/grid offsets, slot widths/cell truncation and library-filter width. Top composition (picture, identity, synopsis), the toolbar right group, desktop focus roles and every non-Guide surface must remain equal.
- TV focus: verify the approved fill/inset/ink/Large-border roles, including a live focused theme switch and Watching secondary text/icon versus muted provenance.
- Review: add no-memory Up, inert repeats, consumed/cleared memory and pruning after recalculation to the existing 184-row, filter, disclosure, consent and zero-save proofs.
- Completion: no-change Back returns to Configure with retained state and zero saves; its primary still opens Home Guide once. First/regeneration completion, Completed Back once and Add custom → Studio remain required.
- Final renders compare against refreshed `integrated-renders/guide` and `final-renders/review`, not the superseded specimen render sets.
- Final-APK API34 retakes include hidden Player Menu82 after OSD teardown, a track reader and More info; progressive Down; Guide 1.15 Large aperture within 1 px/five rows/opaque corners; Review Right/Up with held keys; real first-creation/regeneration Generate → Open guide and no-change Back → Configure. Prior native observations retain their exact source attribution.
- No signed build, stick install, physical-device, account/PIN action or publication is authorized by this contract amendment.

**Earlier acceptance checklist with reconciled corrections.**

**Guide (A).**
- Portable positive proofs:
  - 1/12/123/999/1000 on one line at 1/1.15/1.3 × Large off/on;
  - name ≤ 2 lines, with the support line present;
  - unbreakable-token and overflow names;
  - picture 576×324;
  - rows equal to desktop;
  - five complete rows;
  - stable geometry through focus moves across rich/minimal/logo/fallback/no-schedule and idle/error/Retry (extend `guide_allocation_test.dart:804`).
- Baseline-negative proof: on current source, `123` and `1000` wrap and the picture is 416 wide.
- Desktop full-frame pairs equal d41 except the explicitly allowed rail-driven regions above.
- Full-bleed/aperture alpha (`guide_opacity_test`).
- Four themes, including a live switch on the mounted Guide.

**Native (API 34 emulator).**
- Retake the aperture at 576×324.
- Nonlinear font 1.3 with five rows.
- Full-bleed corners.

**Couch.** Five rows readable from the seat, plus the rail and picture proportion. Proxy pixels prove neither native video nor device responsiveness.

**Menu/details (M1).**
- Resolver tests per key and state in the table above, including the no-program case.
- Tests that explicit expanded entries still expand.
- Zero transport commands for navigation keys.
- Native observation of the Fire Menu keycode.

**Review (R1).**
- Bounded key count from the first, middle and last rows (virtualized, 184 rows), including filtered-empty, an expanded row, disabled Apply and recalculation.
- Return to the remembered row, with consent, save count and query unchanged.
- Baseline negative on current source.

**Completion.**
- Every TV primary in the table reaches Home Guide with zero tune/load/save; Completed Back follows that intent once. No-change Review Back returns to Configure with mode, search, filter and consent preserved and zero saves.
- Add custom observes actual Studio `createCustom` state.

**Standing.** A1/B2 deferred; B3, O1–O5 and the O5 Studio exclusion keep their dispositions.

**December 22 review leftovers (approved December 29, 2026).** The TV changes to
Manage channels, Review, sign-in, Libraries, Diagnostics and Subtitles are recorded with
their desktop versions in [the desktop second pass](../desktop-ui-second-pass.md),
[the desktop spec](../desktop-ui-design-spec.md) and
[the subtitle record](subtitle-ui-decisions.md).

**Final review, December 29, 2026 (R7).** A focused event in Diagnostics has the
normal focus fill, ink and large-focus frame, collapsed and expanded. The fill covers the
event's line and reaches 12 units past its text on both sides; the details stay on the page.

**Joint review, December 30, 2026.** Agreed by Claude and both Astra reviewers.

- **One focus in the Guide (J8).** The inspected program, or the channel rail cell when it
  stands for the grid's cursor, has the focus fill only while the grid or a control in its rows
  has the focus. While the top bar, a menu or the search field has it, the cell has the selected
  treatment (`elevatedSurface`, normal ink). The inspected program, the selection, Watching and
  the band above don't change.
- **Manage channels (J10).** A channel's row has the focus fill only while the row itself has
  the focus. While its menu button has it, only the button is filled and the row takes the
  selected treatment (`elevatedSurface`, normal ink). On the fill the favorite star takes the
  fill's ink and the menu icon the ink of the row's supporting text. Without it both keep their
  normal colors. Back from the row's menu returns to the row, which has its fill again. This
  holds in channel order and grouped by source.
- **Reorder (J11).** The toolbar says how many channel numbers will change, as on desktop.
- **Diagnostics (J5).** One Recording settings button: in the message while recording is off,
  in the events header while it is on. If recording changes while that button has the focus,
  the focus moves to the other one.
- **Review (J6).** Missing sources and the removal confirmation stand after the overview and
  before the tabs, search and rows, missing sources first, as on desktop. Everything stays one
  scrolling list, and the remote visits the controls in that order. Search keeps the entry
  focus and is brought into view with the confirmation right above it. From Search the
  confirmation is reached through the tabs. After the last row, Down goes to the footer.
  While only the confirmation is missing, the footer line reads "Confirm the removals above to
  continue", wherever the focus is. At all other times the "Press right" hint of section 5
  applies unchanged, and so do the rules for Right, Up, Down and consent.
- **Review's arrows (J9).** The arrow of a focused row that opens has the ink of the focus
  fill, open and closed.
- **Sign-in (J12).** On every platform the footer has no dot and no status while the code is
  expired or sign-in has failed; see [the desktop second pass](../desktop-ui-second-pass.md).
- **Something visible always has the focus (J16).**
  - *Guide search without a match.* The small picture and the empty grid are no stops. The
    search field, Clear search, the top bar and a visible Retry or Next channel are. Whatever
    asks for the grid then, such as coming back to the Guide, gets Clear search. A pointer
    still opens the Player from the picture.
  - *Opening the Guide.* It keeps the remembered position if the cursor's row is whole in view
    there. Otherwise it moves by as few whole rows as that takes. Rows scrolled later are never
    pulled back to the cursor.
  - *Reorder channels* starts on the first row's first usable move control, or on Cancel with
    fewer than two channels. The moved row stays whole in view. The pressed arrow keeps focus
    until it becomes unavailable, then the other arrow takes focus and waits for a new press.
    After *Move to…*, focus returns to that button on the moved row.
  - *Select in Manage channels* starts on the first channel row that is whole in view, else on the
    first group heading in view, else on Cancel. The list keeps its position.
  - *Manage channels.* A row's fill belongs to its channel and leaves with it.
  - *Arrow keys.* After an arrow has moved the focus, the control that has it is whole in view:
    as little scrolling as needed, none if it already is, from its top if it is taller than the
    view. One action in `LineupFocusScope` does this for every page and dialog. Rows that reveal
    themselves go first. The Guide's grid, the Mini Guide and the Player place their own cursor.
    The arrows of a Retry in the Guide's rows belong to the grid too: they go on from that row.
  - *A held Select or Enter* acts only on the control it was pressed on, until it is released.
    When the press moves the focus, in the page or into a dialog, the repeats do nothing there.
    The same holds for Space, numpad Enter and a gamepad's A, on every platform. Repeats on the
    same control go on working, such as moving a channel with an arrow in Reorder channels. A
    button that means the opposite after its press, such as Keep the mix, acts once.
  - *Review.* Remove and Keep keep the focus and the choice in view when "No changes needed." goes
    or comes back above them.
  - *A filter in Studio.* What gets the focus when it opens or closes is whole in view: its search
    field, its first criterion, or the control that opened it.
  - *Studio's two dialogs about a newer saved version* start on the choice that changes nothing,
    Keep my draft or Keep my draft open.
