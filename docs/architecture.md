# SNDoom Architecture

## System Diagram

```
┌─────────────────────────────────────────────────────────┐
│                    Browser (Client)                      │
│                                                          │
│  ┌────────────────────────────────────────────────────┐  │
│  │         UI Page (direct=true) — sn_doom.do         │  │
│  │                                                     │  │
│  │  ┌──────────┐  ┌──────────┐  ┌─────────────────┐  │  │
│  │  │  <canvas> │  │  WASM    │  │  Game Loop      │  │  │
│  │  │  320x200  │  │  Engine  │  │  (rAF-based)    │  │  │
│  │  │  (scaled) │  │  doom.wasm│ │                  │  │  │
│  │  └──────────┘  └──────────┘  └─────────────────┘  │  │
│  │                                                     │  │
│  │  ┌──────────┐  ┌──────────┐  ┌─────────────────┐  │  │
│  │  │  Input   │  │  Audio   │  │  Session        │  │  │
│  │  │  Handler │  │  WebAudio│  │  Keepalive      │  │  │
│  │  │  (keybd) │  │  API     │  │  (15min ping)   │  │  │
│  │  └──────────┘  └──────────┘  └─────────────────┘  │  │
│  └────────────────────────────────────────────────────┘  │
│              │                            │               │
│         fetch()                      fetch()              │
│         + credentials:               + credentials:       │
│           same-origin                  same-origin        │
└─────────┬────────────────────────────┬───────────────────┘
          │                            │
          ▼                            ▼
┌─────────────────────┐  ┌─────────────────────────────────┐
│   Attachment API     │  │      Scripted REST API          │
│                      │  │      /api/x/.../sn_doom/        │
│  /api/now/attachment │  │                                  │
│  /<id>/file          │  │  GET  /state/{save_id}          │
│                      │  │  POST /state                     │
│  Returns: DOOM1.WAD  │  │  GET  /leaderboard              │
│  (binary, ~4MB)      │  │  POST /leaderboard              │
│                      │  │  GET  /health  (keepalive)      │
└─────────────────────┘  └──────────┬───────────────────────┘
                                    │
                                    ▼
                         ┌──────────────────────┐
                         │   Script Includes     │
                         │                       │
                         │  SNDoom_GameState     │
                         │  SNDoom_Leaderboard   │
                         │  SNDoom_Config        │
                         └──────────┬────────────┘
                                    │
                                    ▼
                         ┌──────────────────────┐
                         │   Custom Tables       │
                         │                       │
                         │  x_*_sn_doom_save     │
                         │  x_*_sn_doom_score    │
                         │  x_*_sn_doom_config   │
                         └───────────────────────┘
```

## Component Design

### 1. UI Page: `sn_doom` (direct=true)

The game's entry point. A single HTML page containing:

- **Inline `<style>`**: Fullscreen canvas styling, loading screen CSS
- **Inline `<script>`**: Bootstrap code that:
  1. Shows a loading screen
  2. Fetches the WASM module (or loads JS fallback)
  3. Fetches DOOM1.WAD from Attachment API
  4. Initializes the engine
  5. Starts the game loop
  6. Starts the session keepalive timer

Because `direct=true` serves raw HTML, we have zero SN framework overhead. The page is indistinguishable from a standalone web app, but served from and authenticated by ServiceNow.

**Access URL:** `https://<instance>.service-now.com/sn_doom.do`

#### Why direct=true (RFI-001 findings)

| Concern | Without direct=true | With direct=true |
|---|---|---|
| Jelly `${}` / `$[]` | Evaluates JS template literals | No Jelly processing |
| SN frameworks | jQuery, Prototype.js, AMB loaded | Nothing loaded |
| Keyboard events | SN hotkeys intercept | Raw browser events |
| Nav frame | Header + sidebar rendered | Full viewport |
| Performance | AMB heartbeat polling | Zero background traffic |

### 2. WASM Engine Loading

```
Phase 0: CSP Check
├── If 'unsafe-eval' in CSP script-src → load doom.wasm directly
├── If WASM blocked → try Scripted REST API delivery (custom CSP header)
└── If still blocked → fall back to pure JS engine (doom-js)

Phase 1: Asset Loading
├── fetch('/api/now/attachment/<wasm_id>/file') → WebAssembly.instantiate()
└── fetch('/api/now/attachment/<wad_id>/file')  → ArrayBuffer → engine.loadWAD()

Phase 2: Engine Init
├── initGame(wadBuffer)
├── Create <canvas>, get 2D context
├── Register keyboard event listeners
└── Start requestAnimationFrame loop

Phase 3: Game Loop (per frame)
├── tickGame() → engine processes frame
├── Read framebuffer → putImageData on canvas
└── Process audio callbacks → WebAudio API
```

### 3. Scripted REST API: `/api/x/<scope>/sn_doom`

All server communication goes through this API since GlideAjax is unavailable on direct pages.

#### Endpoints

| Method | Path | Purpose | Auth |
|---|---|---|---|
| `GET` | `/health` | Keepalive ping (prevents session timeout) | Session |
| `GET` | `/state/{id}` | Load saved game state | Session |
| `POST` | `/state` | Save game state | Session |
| `DELETE` | `/state/{id}` | Delete a save | Session |
| `GET` | `/leaderboard` | Get top scores | Session |
| `POST` | `/leaderboard` | Submit score | Session |
| `GET` | `/config` | Get game configuration | Session |

#### Response Format

```json
{
  "status": "ok",
  "data": { ... }
}
```

### 4. Script Includes

**`SNDoom_GameState`** — Save/load game state
- `saveState(userId, stateJSON)` → inserts/updates `x_*_sn_doom_save`
- `loadState(userId, saveId)` → retrieves save record
- `listStates(userId)` → lists user's saves
- Uses `GlideRecordSecure` — users can only access their own saves

**`SNDoom_Leaderboard`** — High score management
- `submitScore(userId, level, time, kills)` → inserts to `x_*_sn_doom_score`
- `getTopScores(level, limit)` → sorted query
- Uses `GlideRecordSecure` — all users can read, only write own scores

**`SNDoom_Config`** — Game configuration
- `getConfig()` → reads system properties for resolution, controls, audio defaults

### 5. Custom Tables

**`x_*_sn_doom_save`** — Save game slots
| Field | Type | Purpose |
|---|---|---|
| `player` | Reference (sys_user) | Who saved |
| `slot_name` | String | Display name ("Quicksave", "E1M3 checkpoint") |
| `game_state` | Large text | JSON-serialized engine state |
| `level` | String | Current level (E1M1, etc.) |
| `created` | DateTime | When saved |

**`x_*_sn_doom_score`** — Leaderboard
| Field | Type | Purpose |
|---|---|---|
| `player` | Reference (sys_user) | Who scored |
| `level` | String | Level completed |
| `completion_time` | Integer | Seconds to complete |
| `kills` | Integer | Enemy kill count |
| `secrets` | Integer | Secrets found |
| `difficulty` | Choice | Skill level |

### 6. Session Keepalive

```javascript
// Ping every 15 minutes to prevent 60-min session timeout
const KEEPALIVE_MS = 15 * 60 * 1000;
setInterval(() => {
    fetch('/api/x/<scope>/sn_doom/health', {
        credentials: 'same-origin'
    }).catch(() => {
        // Session expired — show re-login prompt
        showSessionExpiredOverlay();
    });
}, KEEPALIVE_MS);
```

## CSP Decision Tree

```
PDI provisioned
│
├── Check CSP: DevTools → Network → Content-Security-Policy header
│
├── 'unsafe-eval' in script-src?
│   ├── YES → WASM works on UI Page. Ship it.
│   └── NO →
│       ├── Can we add 'wasm-unsafe-eval' via sys_properties?
│       │   ├── YES → Add it, WASM works. Ship it.
│       │   └── NO →
│       │       ├── Serve game HTML from Scripted REST API
│       │       │   (full control over Content-Security-Policy header)
│       │       │   ├── WASM works? → Ship via REST API endpoint
│       │       │   └── Still blocked? →
│       │       │       └── Fall back to pure JS engine (doom-js)
│       │       └── (doom-js has zero CSP issues — it's just JavaScript)
```

## Deployment Pipeline

### Development (Table API)

```bash
# Create/update UI Page
curl -X POST "$SN_URL/api/now/table/sys_ui_page" \
  -u "$SN_USER:$SN_PASS" \
  -H "Content-Type: application/json" \
  -d @src/servicenow/ui_pages/sn_doom.json

# Upload WAD attachment
curl -X POST "$SN_URL/api/now/attachment/file?table_name=sys_ui_page&table_sys_id=$PAGE_ID&file_name=DOOM1.WAD" \
  -u "$SN_USER:$SN_PASS" \
  -H "Content-Type: application/octet-stream" \
  --data-binary @DOOM1.WAD

# Upload WASM module as attachment
curl -X POST "$SN_URL/api/now/attachment/file?table_name=sys_ui_page&table_sys_id=$PAGE_ID&file_name=doom.wasm" \
  -u "$SN_USER:$SN_PASS" \
  -H "Content-Type: application/wasm" \
  --data-binary @src/engine/doom.wasm
```

### Distribution (Update Set)

Export scoped app as Update Set XML for portability across PDIs.

## Open Questions

1. **WASM on PDI** — Does `'unsafe-eval'` actually allow `WebAssembly.instantiate()`? Needs empirical test.
2. **WASM module delivery** — Can we store doom.wasm as an attachment and fetch it with correct MIME type, or does `WebAssembly.instantiateStreaming()` require `application/wasm`?
3. **Audio** — DOOM's audio is MUS format. Need a MUS→MIDI or MUS→WebAudio converter in JS.
4. **Save state size** — How large is a serialized DOOM engine state? Fits in a GlideRecord large text field?
5. **Scoped app vendor prefix** — What prefix does our new PDI get? Determines all table/API paths.
