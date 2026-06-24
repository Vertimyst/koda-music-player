# Kōda — KDE Plasma YouTube Music Widget

## Project Overview

Kōda is a native KDE Plasma widget (Plasmoid) that acts as a full-featured frontend for YouTube Music — no browser required. It surfaces in three forms simultaneously from a single codebase:

- **Panel widget** — compact now-playing strip docked to the Plasma taskbar
- **Desktop widget** — album art + controls floating on the wallpaper
- **Windowed / expanded view** — full search, browse, and queue UI (3-column layout)

**Out of scope for v1:** video playback, YouTube (non-Music) content, social/sharing, lyrics (v1.1), glassmorphism skin (v1.1).

---

## Architecture

Two runtime processes communicate over DBus:

| Component | Responsibility |
|---|---|
| **Plasmoid (QML)** | UI layer inside Plasma shell. All three views defined here. Never touches the network — calls daemon over DBus only. |
| **koda-daemon (Python)** | Background service. Manages auth, search, library, queue state, audio playback. Exposes `net.koda.Player` and `org.mpris.MediaPlayer2.Player` DBus interfaces. |

### Technology Stack

| Layer | Technology |
|---|---|
| UI | QML + JavaScript (Plasma 6 / Qt 6.x) |
| IPC | DBus (Qt DBus) |
| Playback controls | MPRIS2 over DBus |
| YT Music API | Python `ytmusicapi` |
| Audio engine | `mpv` + `yt-dlp` |
| Audio routing | PipeWire / PulseAudio |
| Auth | OAuth2 via ytmusicapi, stored in system keyring (`secretstorage`) |
| Persistence | SQLite (Python) |
| Packaging | KDE Plasma package format (`plasmapkg2` / KNewStuff) |

### DBus Interfaces

**`net.koda.Player`** — application-specific:

| Method | Returns | Description |
|---|---|---|
| `Search(query, type)` | `JSON[]` | Search songs/albums/podcasts |
| `GetQueue()` | `JSON[]` | Current queue |
| `AddToQueue(videoId)` | void | Append track |
| `RemoveFromQueue(pos)` | void | Remove by position |
| `ReorderQueue(from, to)` | void | Drag-to-reorder |
| `GetLibrary(section)` | `JSON[]` | liked, playlists, subscriptions |
| `GetNowPlaying()` | JSON | Current track metadata + art URL |
| `SetVolume(0.0–1.0)` | void | Volume control |
| `GetAuthStatus()` | bool | Is daemon authenticated? |
| `BeginAuth()` | string | Returns auth URL for browser |

**`org.mpris.MediaPlayer2.Player`** — standard MPRIS2 (see Phase 3 for full spec).

---

## Repository & File Structure

```
koda/
├── plasmoid/                  # KDE Plasma package
│   ├── metadata.json          # Plasmoid manifest
│   ├── contents/
│   │   ├── ui/
│   │   │   ├── main.qml
│   │   │   ├── CompactView.qml
│   │   │   ├── FullView.qml
│   │   │   ├── NowPlaying.qml
│   │   │   ├── SearchView.qml
│   │   │   ├── QueueView.qml
│   │   │   ├── LibraryView.qml
│   │   │   └── components/
│   │   │       ├── TrackCard.qml
│   │   │       ├── AlbumArt.qml
│   │   │       ├── SeekBar.qml
│   │   │       ├── PlayButton.qml
│   │   │       ├── VolumeKnob.qml
│   │   │       └── Theme.qml      # Color/typography singleton
│   │   ├── config/
│   │   │   └── main.xml
│   │   └── icons/
│   │       └── koda.svg
├── daemon/
│   ├── koda_daemon.py         # Entry point, DBus service
│   ├── ytmusic_client.py      # ytmusicapi wrapper
│   ├── player.py              # mpv subprocess management
│   ├── queue_manager.py       # Queue state + SQLite persistence
│   ├── mpris.py               # MPRIS2 DBus interface
│   ├── auth.py                # OAuth + keyring integration
│   └── cache.py               # Art and metadata caching
├── install.sh
├── koda-daemon.service        # systemd user service unit
├── requirements.txt
└── README.md
```

---

## Development Phases

Implement **strictly in order**. Do not start a phase until the previous milestone is verified.

### Phase 1 — Project Scaffold & Daemon Skeleton
- `plasmoid/metadata.json`: `KPlugin.Id: net.koda.plasmoid`, `KPlugin.Name: Kōda`, `X-Plasma-API-Minimum-Version: 2.0`, `X-Plasma-MainScript: ui/main.qml`, `KPlugin.Category: Multimedia`
- `main.qml`: `Plasmoid.compactRepresentation` → `CompactView.qml`; `Plasmoid.fullRepresentation` → `FullView.qml` (placeholders OK)
- `koda_daemon.py`: GLib main loop, register `net.koda.Player` on session DBus, log "Kōda daemon ready", handle SIGTERM
- `koda-daemon.service`: systemd user service, `Restart=on-failure`
- `install.sh`: pip deps → plasmapkg2 install → systemd enable → print auth next steps

**Milestone 1:** Widget appears in Add Widgets browser; daemon starts and registers on DBus.

### Phase 2 — Authentication
- `auth.py`: ytmusicapi OAuth flow. `BeginAuth()` returns URL; QML opens it via `Qt.openUrlExternally()`. Store token in system keyring (`secretstorage`); fall back to `~/.config/koda/auth.json` with warning.
- `FullView.qml`: detect unauthenticated state on startup, show auth prompt card with "Connect YouTube Music" button.
- Emit `AuthComplete` signal after successful auth. Catch `AuthenticationError` → emit `AuthRequired`.

**Milestone 2:** Fresh install → Connect → browser → auth → widget shows "Connected" without restart.

### Phase 3 — Playback Engine
- `player.py`: Spawn `mpv --no-video --input-ipc-server=/run/user/{uid}/koda-mpv.sock`. Communicate via JSON IPC socket (not stdin). Use `yt-dlp` to resolve stream URLs. Cache resolved URLs for 1 hour. Detect EOF → advance queue.
- `queue_manager.py`: In-memory queue + SQLite at `~/.local/share/koda/queue.db`. Restore on startup. Expose `GetQueue`, `AddToQueue`, `RemoveFromQueue`, `ReorderQueue`, `Next`, `Previous`.
- `mpris.py`: Register `org.mpris.MediaPlayer2` and `org.mpris.MediaPlayer2.Player`. Implement `PlaybackStatus`, `Metadata` (mpris:trackid, xesam:title, xesam:artist, mpris:artUrl, mpris:length), `Volume`, `Position`, `Play`, `Pause`, `PlayPause`, `Next`, `Previous`, `Seek`, `SetPosition`, `Seeked` signal, `PropertiesChanged` signal.

**Milestone 3:** Play hardcoded track; KDE media keys work; OSD shows title and art.

### Phase 4 — Search & Library
- `ytmusic_client.py`: Wrap ytmusicapi. All methods return plain JSON-serializable dicts. Implement `search`, `get_song`, `get_album`, `get_playlist`, `get_library_songs`, `get_library_playlists`, `get_podcast_episodes`, `get_home`.
- Daemon `Search(query, type)`: in-process cache keyed by (query, type), TTL 5 minutes. Never fire more than one concurrent ytmusicapi call.
- `SearchView.qml`: TextField with 300ms debounce, filter tabs (All / Songs / Albums / Podcasts), results `ListView` with `TrackCard.qml`, loading spinner.
- `TrackCard.qml`: album art thumbnail, title, artist/show, duration, Add to Queue button.
- `LibraryView.qml`: top tab row — Liked Songs, Playlists, Podcasts.

**Milestone 4:** Search → Add to Queue → track appears in queue. Liked songs browseable.

### Phase 5 — Now Playing & Queue UI
- `NowPlaying.qml`: `AlbumArt.qml` (300ms fade on track change), track title/artist/album, `SeekBar.qml` (polls `GetNowPlaying()` every 500ms when playing), transport controls, `VolumeKnob.qml`, heart/like button.
- `QueueView.qml`: numbered list with art thumb, drag-to-reorder (`ReorderQueue`), swipe/X to remove (`RemoveFromQueue`), "Clear queue", tap to jump.
- `CompactView.qml`: fits 48px panel — 40×40px art, scrolling marquee for long titles, Play/Pause, Next. Click opens full popover.
- Desktop widget: `FullView.qml` renders directly. Default 380×600px. NowPlaying top half, QueueView below, search icon toggles SearchView.

**Milestone 5:** Full end-to-end flow. Search → queue → now playing → seek bar → compact panel shows track.

### Phase 6 — Polish, Error Handling & Settings
- Error states: not authenticated (auth prompt), daemon not running (retry button + DBus activation auto-start), no internet (toast + 30s retry), track unavailable (skip + notification), mpv/yt-dlp not installed (install instructions card).
- `config/main.xml` + `ConfigPage.qml`: audio quality (low/medium/high → yt-dlp format), autoplay on/off, crossfade 0–5s, cache art on/off, show in panel on/off, Sign Out.
- Theming: **all colors must reference Plasma theme tokens** (`PlasmaCore.Theme.textColor` etc.). No hardcoded hex in component files — define in `Theme.qml` singleton. Must look correct in Breeze Light and Breeze Dark.
- `cache.py`: download art to `~/.cache/koda/art/<hash>.jpg`. Serve local path from `GetNowPlaying()`. Expire after 7 days. Cap at 200MB.

**Milestone 6:** Edge cases handled gracefully. Correct in light + dark themes. Settings functional.

### Phase 7 — Packaging & Distribution
- `.plasmoid` package: `zip -r koda.plasmoid plasmoid/`
- AUR `PKGBUILD` (optional)
- `README.md`: prerequisites, one-command install, first-time auth walkthrough, known limitations.

**Milestone 7:** User with zero prior knowledge can install and authenticate using only the README.

---

## Key Implementation Rules

### Identifiers & Naming
Use `koda` (lowercase, no accent) for all identifiers, filenames, DBus names, and package names.

### DBus Activation
Add `/usr/share/dbus-1/services/net.koda.Player.service` so the daemon auto-starts when the Plasmoid first calls any method.

### mpv IPC
Use `--input-ipc-server` Unix socket at `/run/user/{uid}/koda-mpv.sock`. Open with Python's `socket` module, send/receive newline-delimited JSON.

### Rate Limiting
- Debounce search input: **300ms minimum**
- Cache search results per (query, type): **5-minute TTL**
- Cache stream URLs: **1 hour** (they expire)
- Cache metadata (title, art): indefinitely until cleared
- **Never fire more than one concurrent ytmusicapi call**

### QML ↔ DBus Pattern
- Use `DBusInterface` component in QML
- Use a `Timer` in QML for polling (e.g., position every 500ms) — don't use daemon signals for this
- Use daemon signals (`PropertiesChanged`) only for event-driven updates: track change, pause state, queue mutation

### Target Platform
Plasma 6 (Qt 6, KF6) only. Do not add Plasma 5 backward compat. Use Kirigami 2 imports only if needed.

### Architectural Changes
**Ask before** making significant architectural changes (replacing DBus with HTTP, replacing mpv, etc.). Minor implementation choices within a phase are at your discretion.

---

## UI Design Tokens

All colors must be defined in `Theme.qml` — never hardcoded in component files.

```qml
pragma Singleton
import QtQuick 2.15

QtObject {
  readonly property color accent:       "#3DAEE9"
  readonly property color accentGlow:   Qt.rgba(0.239, 0.682, 0.914, 0.42)
  readonly property color accentTint:   Qt.rgba(0.239, 0.682, 0.914, 0.1)
  readonly property color accentBorder: Qt.rgba(0.239, 0.682, 0.914, 0.28)

  readonly property color surfaceCard: "#2D3136"
  readonly property color surfaceDeep: "#1A1D20"
  readonly property color surfaceApp:  "#232629"
  readonly property color surfaceAlt:  "#1E2225"

  readonly property color textPrimary:  "#EFF0F1"
  readonly property color textSecond:   "#A0A5AB"
  readonly property color textMuted:    "#7F8C8D"
  readonly property color textDisabled: "#5D6268"
  readonly property color textFaint:    "#4A5058"
  readonly property color textHairline: "#3D4248"

  readonly property color divider:    Qt.rgba(1, 1, 1, 0.04)
  readonly property color dividerAlt: Qt.rgba(1, 1, 1, 0.06)
  readonly property color cardBorder: Qt.rgba(1, 1, 1, 0.07)

  readonly property string fontFamily: "Noto Sans"
}
```

### Typography
Use `font.pixelSize` (not `font.pointSize`) for 1:1 fidelity with the design.

| Size | Weight | Usage |
|---|---|---|
| 22px | 700 | App name header |
| 15px | 600 | Track title (desktop widget) |
| 13px | 700 | App name compact, active nav, window title |
| 13px | 500 | Track title (bottom player), nav items, search results |
| 12px | 400 | Window title bar center text |
| 11px | 500–600 | Panel widget track name, section headers |
| 11px | 400 | Artist name (desktop widget, bottom player) |
| 10px | 400 | Panel widget artist, timestamps |
| 10px | 700 | Section category labels (UPPERCASE, letter-spacing: 0.12em) |

---

## View Specs

### View A — Desktop Widget (428px wide)
- Background `#2D3136`, border-radius 12px, box-shadow `0 20px 60px rgba(0,0,0,.72), 0 0 0 1px rgba(255,255,255,.07)`
- Top accent bar: 2px, gradient transparent → `#3DAEE9` → transparent
- Album art: 74×74px, border-radius 7px, 14px padding from edge, 14px gap to track info
- Track title: 15px/600, artist: 11px `#7F8C8D`, heart icon 15×15px right-aligned
- Seek bar: 3px height, `#3D4248` track, `#3DAEE9` fill, time labels 10px `#5D6268`
- Transport: Shuffle (15px `#5D6268`), Prev (21px `#A0A5AB`), **Play/Pause (44×44px circle `#3DAEE9`, shadow `0 4px 16px rgba(61,174,233,.42)`)**, Next (21px), Repeat (15px), Volume slider ~80px
- Button hover: `rgba(255,255,255,.06)` background, border-radius 6px; gap between buttons: 2px

### View B — Panel Widget (38px height)
- Background `#2D3136`, border-radius 6px, border `1px solid rgba(61,174,233,.28)` when playing
- Layout (L→R): 28×28px thumb | 138px track info (11px/600 title, 10px artist, ellipsis) | 52×3px mini progress | 14px Prev | 28×28px Play circle | 14px Next
- Padding: 5px top/bottom, 8px left, 12px right
- Clicking outside buttons opens full popup above panel

### View C — Windowed App (700px+ wide, 580px+ tall)
- **Title bar** (32px): `#1A1D20`, 12px center text `#7F8C8D`, window buttons (14×14px circles)
- **Left sidebar** (200px): `#1A1D20`, 8px padding, nav items with 6px border-radius; active: `rgba(61,174,233,.1)` bg + 3px left border `#3DAEE9`; inactive: `#7F8C8D`
- **Main content** (flex 1): `#232629`, search bar 36–40px height, card grid gap 12px
- **Right panel** (240px): `#1E2225`, 120×120px art, controls, "Up next" queue list
- **Bottom player bar** (72px): `#1A1D20`, left (44×44px thumb + title + artist + heart), center (transport + progress bar), right (volume)
- Play button: 38×38px circle `#3DAEE9`, shadow `0 4px 14px rgba(61,174,233,.35)`

---

## UI Component Priority

| Priority | Component |
|---|---|
| P1 | `SeekBar.qml`, `PlayButton.qml` — build and test independently |
| P1 | Panel Widget (View B) — simplest layout, DBus sanity check |
| P1 | Desktop Widget (View A) — main showcase |
| P2 | `Theme.qml` singleton — extract all colors before windowed view |
| P2 | Windowed view layout scaffold (3-column shell) |
| P2 | Left sidebar with nav |
| P2 | Now playing right panel |
| P3 | Bottom player bar |
| P3 | Search view |
| P3 | Library view |
| P4 | Home view |
| P4 | Hover/interaction states |
| v1.1 | Glassmorphism/Immersive variant |

---

## Interaction States

| State | Visual |
|---|---|
| Button hover | `rgba(255,255,255,.06)` bg, border-radius 6px (all icon buttons except Play circle) |
| Button press | `rgba(255,255,255,.1)` bg, scale 0.96 |
| Play button hover | brightness 1.1 |
| Progress bar hover | Show 10px white thumb knob |
| Album card hover | `rgba(255,255,255,.04)` bg + play icon overlay |
| Active queue item | 2px left border `#3DAEE9` + `rgba(61,174,233,.05)` bg |
| Panel widget (playing) | `1px solid rgba(61,174,233,.28)` border + `0 0 0 3px rgba(61,174,233,.06)` glow |

### Animation Timings
- Album art cross-fade: 300ms ease-in-out
- Button hover in: 80ms | hover out: 150ms
- Progress bar: no animation (direct binding, updated every 500ms)
- Panel widget appear: 200ms slide from edge
- Full view open: 250ms Plasma default

---

## Icons

Prefer Breeze icons from `PlasmaCore.IconItem` / `Kirigami.Icon`. Use bundled SVG only where no Breeze equivalent exists.

| Icon | Breeze Name |
|---|---|
| Home | `user-home` |
| Search | `system-search` |
| Library | `view-media-playlist` |
| Shuffle | `media-playlist-shuffle` |
| Previous | `media-skip-backward` |
| Play | `media-playback-start` |
| Pause | `media-playback-pause` |
| Next | `media-skip-forward` |
| Repeat | `media-playlist-repeat` |
| Volume | `audio-volume-high` |
| Queue | `view-list-text` |
| Heart | bundle SVG (no standard Breeze equivalent) |

---

## Data Model

Every track from DBus (search, queue, now-playing) must conform to:

```json
{
  "videoId":     "dQw4w9WgXcQ",
  "title":       "Never Gonna Give You Up",
  "artist":      "Rick Astley",
  "album":       "Whenever You Need Somebody",
  "duration":    213,
  "artUrl":      "/path/to/cached.jpg",
  "artUrlRemote": "https://...",
  "type":        "song",
  "explicit":    false,
  "liked":       false
}
```

Queue items are Track Objects plus a `"position"` integer (0-indexed). Current track tracked by a separate `currentPosition` integer in the daemon.

---

## Dependencies

### System (must be pre-installed)
- `mpv` >= 0.35
- `yt-dlp` (latest)
- `python3` >= 3.10
- `python3-dbus`
- `plasma-framework` (Plasma 6 / KF6)
- `qt6-declarative`

### Python (`requirements.txt`)
- `ytmusicapi` >= 1.5.0
- `dbus-python`
- `secretstorage`
- `aiohttp`
- `Pillow`

### QML Imports
- `org.kde.plasma.plasmoid 2.0`
- `org.kde.plasma.components 3.0`
- `org.kde.plasma.core 2.0`
- `QtQuick 2.15`
- `QtQuick.Layouts 1.15`
- `Qt.labs.platform 1.0`

---

## Testing Checklist

### Daemon
- [ ] Starts and registers on DBus without error
- [ ] `GetAuthStatus()` returns false on fresh install
- [ ] `BeginAuth()` returns a valid URL
- [ ] After auth, `GetAuthStatus()` returns true
- [ ] `Search("coldplay", "songs")` returns ≥5 results
- [ ] `AddToQueue(videoId)` → `GetQueue()` shows the track
- [ ] Play → mpv spawns and audio is heard
- [ ] Pause/Resume works
- [ ] `Next()` advances the queue
- [ ] Seek works and `GetNowPlaying()` reflects new position
- [ ] Daemon restart restores queue from SQLite
- [ ] Daemon exits cleanly on SIGTERM

### MPRIS2
- [ ] `playerctl status` returns "Playing" or "Paused" correctly
- [ ] `playerctl metadata` shows title and artist
- [ ] KDE media keys (`XF86AudioPlay`, `XF86AudioNext`) work
- [ ] KDE media OSD appears with track info and art

### Plasmoid
- [ ] Widget appears in "Add Widgets" browser
- [ ] Can be added to panel and to desktop
- [ ] Compact view shows in panel at correct height
- [ ] Full view opens on click from panel
- [ ] Search returns and renders results
- [ ] Add to Queue updates queue view
- [ ] Seek bar updates continuously during playback
- [ ] Volume slider works
- [ ] Looks correct in Breeze Light
- [ ] Looks correct in Breeze Dark
- [ ] Auth prompt appears when daemon is not authenticated

---

## Open Questions (Deferred)

| Question | Status |
|---|---|
| Podcast progress sync | v1 or v1.1? |
| Gapless playback | Complexity vs. value tradeoff |
| EQ / audio effects | Deferred to v1.2 |
| Multiple accounts | Out of scope v1 |
| Offline / download mode | Deferred |
| Lyrics | Planned v1.1 |
| Mini player window | Nice to have |
