# SNDoom Architecture

## System Overview

SNDoom runs DOOM in the browser, served entirely from ServiceNow platform objects. The architecture has two halves: a client-side game engine (WebAssembly + JavaScript) and a server-side backend (ServiceNow APIs + database).

```
+-------------------------------------------------------------+
|                    Browser (Client)                          |
|                                                              |
|  +--------------------------------------------------------+  |
|  |         Processor Response -- sndoom.do                 |  |
|  |                                                         |  |
|  |  +------------+  +---------------+  +---------------+   |  |
|  |  |  <canvas>  |  | Dwasm/PrBoomX |  |  Emscripten   |   |  |
|  |  |  (scaled)  |  | index.wasm    |  |  index.js     |   |  |
|  |  +------------+  +---------------+  +---------------+   |  |
|  |                                                         |  |
|  |  +------------+  +------------+  +-------------------+  |  |
|  |  |  Input     |  |  OPL2      |  |  Leaderboard      |  |  |
|  |  |  Keybd +   |  |  Audio     |  |  Overlay (F1)     |  |  |
|  |  |  Mouse     |  |  SDL2      |  |                   |  |  |
|  |  +------------+  +------------+  +-------------------+  |  |
|  |                                                         |  |
|  |  +--------------------------------------------------+   |  |
|  |  |  Bootstrap JS: Module setup, locateFile,          |   |  |
|  |  |  XHR CSRF patch, leaderboard UI, Easter eggs,     |   |  |
|  |  |  session keepalive                                |   |  |
|  |  +--------------------------------------------------+   |  |
|  +--------------------------------------------------------+  |
|              |                            |                   |
|         fetch()                      fetch()                  |
|         + X-UserToken                + X-UserToken            |
+---------+----------------------------+------------------------+
          |                            |
          v                            v
+-----------------------+  +-----------------------------------+
|   Attachment API      |  |      Scripted REST API            |
|                       |  |      /api/sndoom/sndoom_api       |
|  /api/now/attachment  |  |                                    |
|  /<id>/file           |  |  GET  /health   (keepalive)       |
|                       |  |  GET  /leaderboard                |
|  Serves:              |  |  POST /leaderboard                |
|  - index.wasm 1.9MB   |  +------------+----------------------+
|  - index.data 4.5MB   |               |
|  - index.js   198KB   |               v
|  - bootstrap  15KB    |  +------------------------+
+-----------------------+  |   SNDoom_Leaderboard    |
                           |   (Script Include)      |
                           +------------+-----------+
                                        |
                                        v
                           +------------------------+
                           |  u_x_sndoom_score       |
                           |  (Custom Table)         |
                           |                         |
                           |  u_player_name          |
                           |  u_level                |
                           |  u_kills                |
                           |  u_secrets              |
                           |  u_difficulty           |
                           |  u_completion_time      |
                           |  u_score                |
                           +-------------------------+
```

## Component Deep Dive

### 1. Processor: `sndoom.do`

The primary game entry point. A `sys_processor` record at path `sndoom` that serves raw HTML via `g_processor.writeOutput('text/html', html)`.

**Why a processor instead of a UI Page?**

| Concern | UI Page (direct=true) | Processor |
|---------|----------------------|-----------|
| Non-admin access | Blocked by Polaris/UI16 navigator | Works for all authenticated users |
| CSRF token | Not available (no server-side rendering) | Injected via `gs.getSessionToken()` |
| Framework overhead | Minimal (XML parsing still occurs) | Zero -- raw HTTP response |
| ACL for creation | Open via Table API | Locked -- requires server-side workaround |

The processor builds the entire HTML page in a server-side JavaScript string, including:
- The game's DOM structure (canvas, overlays, status elements)
- An inline `<script>` setting `window.g_ck` to the session's CSRF token
- An inline XHR that loads the bootstrap JS from an attachment with the `X-UserToken` header

**Processor creation workaround:** Processor records (`sys_processor`) are ACL-locked and can't be created via the Table API. The installer creates a temporary Scripted REST API endpoint that creates the processor server-side via `GlideRecord`, then deletes the temporary endpoint.

### 2. UI Page: `sn_doom` (direct=true)

The legacy entry point and attachment host. A `sys_ui_page` record with `direct=true` set.

**Why it still exists:** All four game attachments (bootstrap JS, Emscripten runtime, WASM engine, game data) are attached to this record. The processor references these attachments by sys_id.

**Why direct=true matters:**

| Concern | Without direct=true | With direct=true |
|---------|-------------------|------------------|
| Jelly `${}` / `$[]` | Evaluates JS template literals | No Jelly processing |
| SN frameworks | jQuery, Prototype.js, AMB loaded | Nothing loaded |
| Keyboard events | SN hotkeys intercept game input | Raw browser events |
| Nav frame | Header + sidebar rendered | Full viewport |
| Performance | AMB heartbeat polling | Zero background traffic |

**The XML parsing caveat:** Even with `direct=true`, ServiceNow XML-parses the HTML field before serving. Characters like `<` (in comparisons), `&&`, and template literals inside inline `<script>` blocks cause a **silent blank white page** with no console errors. This is the platform's most disorienting failure mode. Solution: never inline JavaScript in UI Pages. Load all JS from attachments via `<script src>`.

### 3. Bootstrap JS (`sndoom_dwasm_bootstrap.js`, 15KB)

The first JavaScript to execute. Loaded from an attachment by the processor's inline XHR.

Responsibilities:

1. **XHR monkey-patch** -- Wraps `XMLHttpRequest.prototype.open/send` to inject the `X-UserToken` header on all requests to `/api/` paths. This ensures Emscripten's internal XHR calls for `.wasm` and `.data` files include CSRF authentication.

2. **`window.Module` definition** -- Emscripten's configuration object, which must exist before `index.js` loads. Key property: `locateFile(path)` which redirects `.wasm` and `.data` fetches to ServiceNow Attachment API URLs.

3. **Leaderboard overlay** -- F1 toggle, fetches top 10 scores from the REST API, renders an HTML table, provides a score submission form with difficulty selector and score calculation.

4. **Keyboard event isolation** -- Captures all keydown/keyup/keypress events on the leaderboard overlay to prevent them from reaching Emscripten while the overlay is open.

5. **Easter eggs** -- Logs ServiceNow-themed MOTD messages to the browser console on startup and whenever the game's console view is hidden (e.g., "INCIDENT RESOLVED: All demons eliminated.").

6. **Session keepalive** -- Pings `/api/sndoom/sndoom_api/health` every 15 minutes to prevent the 60-90 minute session timeout.

7. **Dynamic script load** -- Creates a `<script>` element to load the Emscripten runtime from an attachment.

**Attachment ID templating:** The bootstrap contains hardcoded attachment sys_ids for the three Emscripten artifacts. These IDs are instance-specific. The installer uses `sed` to replace them when generating the bootstrap for a new deployment.

### 4. Emscripten Runtime (`index.js`, 198KB)

Auto-generated by the Emscripten build. Contains:

- WASM module loader and compiler
- **Preload file manifest** -- maps filenames to byte offsets and sizes in `index.data`. This is why `index.js` and `index.data` must always be uploaded together.
- SDL2 bindings for audio, video, and input
- Virtual filesystem (MEMFS for runtime, IDBFS for persistent saves)
- Uses `Module.locateFile()` to resolve `.wasm` and `.data` file URLs

### 5. DOOM Engine (`index.wasm`, 1.9MB)

PrBoomX compiled to WebAssembly via Emscripten. This is a full Boom-compatible DOOM engine with:

- Complete DOOM gameplay (shareware episode via embedded `doom1.wad`)
- OPL2 synthesized music via the DBOPL emulation library
- Sound effects via SDL2_mixer
- Mouse look with pointer lock
- Save/load via Emscripten IDBFS (persisted to browser IndexedDB)
- Widescreen rendering, configurable resolution (default 1366x768)

### 6. Game Data (`index.data`, 4.5MB)

Emscripten preloaded virtual filesystem, a raw concatenation of:

| File | Size | Purpose |
|------|------|---------|
| `doom1.wad` | 4.2MB | Shareware DOOM IWAD -- all episode 1 levels, textures, sprites, sounds |
| `prboomx.wad` | 470KB | PrBoomX engine resources -- HUD, fonts, status bar graphics |
| `defaults/prboomX.cfg` | ~2KB | Default config -- OPL2 audio enabled, 1366x768 resolution |

### 7. Scripted REST API

Three endpoints at `/api/sndoom/sndoom_api`:

| Method | Path | Purpose | Script |
|--------|------|---------|--------|
| GET | `/health` | Session keepalive | Returns `{status: "ok"}` |
| GET | `/leaderboard` | Fetch scores | Calls `SNDoom_Leaderboard.getTopScores()` |
| POST | `/leaderboard` | Submit score | Calls `SNDoom_Leaderboard.submitScore()` |

All endpoints accept same-origin requests with session cookie or `X-UserToken` header.

### 8. Script Includes

**SNDoom_Leaderboard:** Server-side score management:
- `submitScore(params)` -- Inserts a new `GlideRecord` into `u_x_sndoom_score`
- `getTopScores(level, limit)` -- Queries scores sorted by `u_score` descending, optionally filtered by level

**SNDoom_Ajax:** Extends `AbstractAjaxProcessor`. Provides `getToken()` which returns `gs.getSessionToken()`. Used during development for the `direct=true` UI Page path before the processor pattern was discovered.

### 9. Custom Table: `u_x_sndoom_score`

Extends the `task` base class (inherits `sys_created_on`, `sys_updated_on`, `sys_created_by`, etc.).

| Column | Type | Max Length | Purpose |
|--------|------|-----------|---------|
| `u_player_name` | String | 100 | Display name |
| `u_level` | String | 20 | Level identifier (E1M1, E1M2, ...) |
| `u_kills` | Integer | -- | Enemy kill count |
| `u_secrets` | Integer | -- | Secrets found |
| `u_difficulty` | String | 40 | Skill level name |
| `u_completion_time` | Integer | -- | Seconds to complete level |
| `u_score` | Integer | -- | Computed: `kills*100 + secrets*500 - time*2` |

## Authentication Flow

```
1. User navigates to https://<instance>/sndoom.do
2. ServiceNow authenticates via session cookie (standard login)
3. Processor executes server-side:
   a. Reads session token via gs.getSessionToken()
   b. Builds HTML with token embedded as window.g_ck
   c. Writes raw HTML response
4. Browser receives HTML, executes inline script:
   a. Sets window.g_ck from processor-injected value
   b. XHR loads bootstrap JS with X-UserToken header
5. Bootstrap patches XMLHttpRequest to include X-UserToken on /api/ calls
6. All subsequent fetches (WASM, data, leaderboard) are authenticated
```

This single-login flow means the user authenticates once (standard SN login) and all game resources load without additional auth prompts.
