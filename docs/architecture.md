# SNDoom Architecture

## System Diagram

```
┌─────────────────────────────────────────────────────────┐
│                    Browser (Client)                      │
│                                                          │
│  ┌────────────────────────────────────────────────────┐  │
│  │         UI Page (direct=true) — sn_doom.do         │  │
│  │                                                     │  │
│  │  ┌──────────┐  ┌───────────────┐  ┌─────────────┐  │  │
│  │  │  <canvas> │  │  Dwasm/PrBoomX│  │  Emscripten │  │  │
│  │  │  (scaled) │  │  index.wasm   │  │  index.js   │  │  │
│  │  └──────────┘  └───────────────┘  └─────────────┘  │  │
│  │                                                     │  │
│  │  ┌──────────┐  ┌──────────┐  ┌─────────────────┐  │  │
│  │  │  Input   │  │  OPL2    │  │  Leaderboard    │  │  │
│  │  │  Keybd + │  │  Audio   │  │  Overlay (F1)   │  │  │
│  │  │  Mouse   │  │  SDL2    │  │                  │  │  │
│  │  └──────────┘  └──────────┘  └─────────────────┘  │  │
│  │                                                     │  │
│  │  ┌──────────────────────────────────────────────┐  │  │
│  │  │  Bootstrap JS: Module setup, locateFile,     │  │  │
│  │  │  leaderboard UI, Easter eggs, keepalive      │  │  │
│  │  └──────────────────────────────────────────────┘  │  │
│  └────────────────────────────────────────────────────┘  │
│              │                            │               │
│         fetch()                      fetch()              │
│         credentials:                 credentials:         │
│         same-origin                  same-origin          │
└─────────┬────────────────────────────┬───────────────────┘
          │                            │
          ▼                            ▼
┌─────────────────────┐  ┌─────────────────────────────────┐
│   Attachment API     │  │      Scripted REST API          │
│                      │  │      /api/sndoom/sndoom_api     │
│  /api/now/attachment │  │                                  │
│  /<id>/file          │  │  GET  /health   (keepalive)     │
│                      │  │  GET  /leaderboard              │
│  Serves:             │  │  POST /leaderboard              │
│  • index.wasm 1.9MB  │  └──────────┬───────────────────────┘
│  • index.data 4.5MB  │             │
│  • index.js   198KB  │             ▼
│  • bootstrap  15KB   │  ┌──────────────────────┐
└─────────────────────┘  │   SNDoom_Leaderboard   │
                         │   (Script Include)     │
                         └──────────┬─────────────┘
                                    │
                                    ▼
                         ┌──────────────────────┐
                         │  u_x_sndoom_score     │
                         │  (Custom Table)       │
                         │                       │
                         │  u_player_name        │
                         │  u_level              │
                         │  u_kills              │
                         │  u_secrets            │
                         │  u_difficulty          │
                         │  u_completion_time     │
                         │  u_score              │
                         └───────────────────────┘
```

## Component Design

### 1. UI Page: `sn_doom` (direct=true)

A minimal HTML shell with inline styles only. Zero JavaScript inline — all JS is loaded externally from attachments via `<script src>`.

Contains:
- Loading spinner and status elements
- `<canvas>` for game rendering
- `<textarea>` for engine console output
- Leaderboard overlay `<div>` (hidden by default)
- Single `<script src="/api/now/attachment/<bootstrap_id>/file">` tag

**Access URL:** `https://<instance>.service-now.com/sn_doom.do`

#### Why direct=true

| Concern | Without direct=true | With direct=true |
|---|---|---|
| Jelly `${}` / `$[]` | Evaluates JS template literals | No Jelly processing |
| SN frameworks | jQuery, Prototype.js, AMB loaded | Nothing loaded |
| Keyboard events | SN hotkeys intercept | Raw browser events |
| Nav frame | Header + sidebar rendered | Full viewport |
| Performance | AMB heartbeat polling | Zero background traffic |

#### Critical: XML Parsing Still Applies

Even with `direct=true`, ServiceNow XML-parses the HTML field before serving. Any XML-unsafe characters in inline `<script>` or `<style>` blocks (`<`, `&&`, template literals) cause a **silent blank white page** with zero console output.

**Solution:** Never inline JavaScript. Load all JS from attachments via `<script src>`.

### 2. Bootstrap JS (sndoom_dwasm_bootstrap.js)

Loaded first. Responsibilities:

1. **Define `window.Module`** — Emscripten's configuration object, must exist before index.js loads
2. **`locateFile()`** — Redirects Emscripten's .wasm and .data fetches to SN Attachment API URLs
3. **Leaderboard overlay** — F1 toggle, fetch scores from REST API, submit form with score calculation
4. **Easter eggs** — ServiceNow-themed MOTD messages in browser console
5. **Session keepalive** — Pings `/api/sndoom/sndoom_api/health` every 15 minutes
6. **Dynamic script load** — Creates `<script>` element to load Emscripten runtime from attachment

### 3. Emscripten Runtime (index.js, 198KB)

Auto-generated by Emscripten build. Contains:
- WASM module loader and compiler
- Preload file manifest (maps filenames to byte offsets in index.data)
- SDL2 bindings for audio/video/input
- Virtual filesystem (MEMFS + IDBFS for save persistence)
- Uses `Module.locateFile()` to find .wasm and .data files

### 4. DOOM Engine (index.wasm, 1.9MB)

PrBoomX compiled to WebAssembly. Features:
- Full DOOM gameplay (shareware episode via embedded doom1.wad)
- OPL2 synthesized music via DBOPL library
- Sound effects via SDL2_mixer
- Mouse look with pointer lock
- Save/load via Emscripten IDBFS (browser IndexedDB)

### 5. Game Data (index.data, 4.5MB)

Emscripten preloaded virtual filesystem containing:
- `doom1.wad` — Shareware DOOM IWAD (4.2MB)
- `prboomx.wad` — PrBoomX engine resources (470KB)
- `defaults/prboomX.cfg` — Default configuration (OPL2 audio, 1366x768)

### 6. Scripted REST API: `/api/sndoom/sndoom_api`

All server communication uses `fetch()` with `{credentials: 'same-origin'}`.

| Method | Path | Purpose |
|---|---|---|
| `GET` | `/health` | Keepalive ping (prevents 90-min session timeout) |
| `GET` | `/leaderboard` | Get top scores, optional `?level=E1M1&limit=10` |
| `POST` | `/leaderboard` | Submit score (JSON body) |

### 7. Script Include: `SNDoom_Leaderboard`

Server-side score management using `GlideRecord`:
- `submitScore(params)` — Insert to `u_x_sndoom_score`
- `getTopScores(level, limit)` — Query sorted by score descending

### 8. Custom Table: `u_x_sndoom_score`

| Column | Type | Purpose |
|---|---|---|
| `u_player_name` | String(100) | Display name |
| `u_level` | String(20) | Level identifier (E1M1, etc.) |
| `u_kills` | Integer | Enemy kill count |
| `u_secrets` | Integer | Secrets found |
| `u_difficulty` | String(40) | Skill level name |
| `u_completion_time` | Integer | Seconds to complete |
| `u_score` | Integer | Computed: kills*100 + secrets*500 - time*2 |

Extends `task` (inherits sys_created_on, sys_updated_on, etc.)

## Asset Loading Flow

```
Browser loads sn_doom.do
  │
  ├── SN serves HTML (direct=true, XML-parsed, no Jelly)
  │
  ├── HTML has <script src="/api/now/attachment/<bootstrap_id>/file">
  │     │
  │     └── Bootstrap JS executes:
  │           ├── Defines window.Module with locateFile()
  │           ├── Sets up leaderboard, keepalive, Easter eggs
  │           └── Creates <script src="/api/now/attachment/<js_id>/file">
  │                 │
  │                 └── Emscripten runtime (index.js) executes:
  │                       ├── Calls Module.locateFile('index.wasm')
  │                       │     └── fetch('/api/now/attachment/<wasm_id>/file')
  │                       │           └── WebAssembly.instantiate()
  │                       ├── Calls Module.locateFile('index.data')
  │                       │     └── fetch('/api/now/attachment/<data_id>/file')
  │                       │           └── Unpack to virtual filesystem
  │                       ├── Mount IDBFS at /dwasm/ for save persistence
  │                       └── Start DOOM main loop
  │
  └── Game running, all assets served from SN Attachment API
```

## Deployment

### One-Command Install

```bash
./tools/install.sh https://devXXXXXX.service-now.com admin 'password'
```

Creates all objects, uploads all assets, generates bootstrap with correct attachment IDs. Idempotent.

### Build Prerequisites

Dwasm build artifacts in `src/engine/dwasm-src/build/`:
- `index.js` — Emscripten runtime
- `index.wasm` — DOOM engine
- `index.data` — Preloaded filesystem

Built via Emscripten + CMake (see README.md for instructions).
