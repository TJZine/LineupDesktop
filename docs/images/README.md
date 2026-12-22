# Documentation screenshots

Captured on 2026-12-14 and 2026-12-15 from the maintainer's own Plex library
with the maintainer's approval. Every image is 1920×1080 (16:9) WebP, window
content only, Ember & Steel theme, default text size. No account, profile or
server names, link codes, diagnostics or personal media appear in any image.

This file is excluded from the site build.

| File | Platform | Build | Screen and state |
| --- | --- | --- | --- |
| `home-guide.webp` | macOS 27, Apple Silicon | Release build of `687797e36` (Flutter 3.50.1), 2026-12-15 | Guide, channels 1–5; channel 1 tuned and playing in the corner; its airing program focused |
| `guide-live.webp` | macOS 27, Apple Silicon | Same build, 2026-12-15 | Same Guide with channel 1 still playing ("Watching") and focus on an airing program on channel 4 |
| `home-mini-guide.webp` | macOS 27, Apple Silicon | Release build of `79fa5dfce` (Flutter 3.50.1), 2026-12-14 | Player with the Mini Guide open, focus on the channel above the tuned one |
| `home-osd.webp` | macOS 27, Apple Silicon | Same build, 2026-12-14 | Player with the compact on-screen controls |
| `home-now-playing.webp` | macOS 27, Apple Silicon | Same build, 2026-12-14 | Player with Now Playing expanded and the cast loaded |
| `home-air-check.webp` | macOS 27, Apple Silicon | Same build, 2026-12-14 | Channel Studio, unsaved custom draft "Animation Matinee" (discarded after capture) with the schedule preview |
| `home-tv-guide.webp` | Android TV emulator (`lineup_tv_media`, API 31, 1920×1080, font scale 1.0) | Debug build of `687797e36` (Flutter 3.50.1), 2026-12-15 | Guide with the information band, channels 7–12, focus on an airing program, preview artwork in the corner (no playback: the emulator cannot decode this library's HEVC/Dolby Vision video or EAC3/AC3 audio) |

The macOS captures come from a 16:9 window (1600×900 points of content) taken
at 3200×1800 and scaled to 1920×1080. Lineup lays out a fixed 1920×1080 design
canvas, so these match what any 16:9 display shows. The TV capture is the
emulator's native 1920×1080 frame.

`docs/assets/brand/social-card.jpg` (1200×630) is the link preview image. It
combines the logo, the home page headline and `home-guide.webp`, so remake it
when that screenshot changes.
