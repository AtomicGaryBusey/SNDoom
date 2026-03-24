# SNDoom

DOOM running entirely on the ServiceNow platform. All game assets, logic, and UI are stored in and served from native ServiceNow objects on a Personal Developer Instance (PDI).

## Quick Start

### Prerequisites

- A ServiceNow PDI (free at [developer.servicenow.com](https://developer.servicenow.com))
- [Emscripten](https://emscripten.org/) (`brew install emscripten`)
- CMake (`brew install cmake`)
- curl, python3

### Build

```bash
# Build the engine (one-time)
cd src/engine/dwasm-src
cp build-native/prboomx.wad wasm/fs/  # if not already present
mkdir -p build && cd build
emcmake cmake .. -DCMAKE_BUILD_TYPE=Release -DCMAKE_POLICY_VERSION_MINIMUM=3.5
emmake make -j$(sysctl -n hw.ncpu)
```

The shareware DOOM1.WAD must be in `wasm/fs/doom1.wad` before building. Download it:

```bash
curl -o src/engine/dwasm-src/wasm/fs/doom1.wad https://distro.ibiblio.org/slitaz/sources/packages/d/doom1.wad
```

The native `prboomx.wad` must also be built first (engine resource WAD):

```bash
cd src/engine/dwasm-src && mkdir -p build-native && cd build-native
cmake .. -DCMAKE_BUILD_TYPE=Release -DCMAKE_POLICY_VERSION_MINIMUM=3.5
make prboomwad -j$(sysctl -n hw.ncpu)
cp prboomx.wad ../wasm/fs/
```

### Deploy

```bash
./tools/install.sh https://devXXXXXX.service-now.com admin 'your_password'
```

Then open `https://devXXXXXX.service-now.com/sn_doom.do` in your browser (logged in).

## Architecture

```
Browser                          ServiceNow PDI
┌─────────────────────┐          ┌──────────────────────────────┐
│  UI Page (direct)   │◄────────►│  sys_ui_page (sn_doom)       │
│  ┌───────────────┐  │          │                              │
│  │ HTML5 Canvas  │  │          │  Attachments:                │
│  │ DOOM @ 35 FPS │  │  fetch() │   • dwasm_index.wasm (1.9MB) │
│  └───────────────┘  │◄────────►│   • dwasm_index.data (4.5MB) │
│  ┌───────────────┐  │          │   • dwasm_index.js   (198KB) │
│  │ OPL2 Audio    │  │          │   • bootstrap.js     (15KB)  │
│  │ WebAudio API  │  │          │                              │
│  └───────────────┘  │          │  Scripted REST API:          │
│  ┌───────────────┐  │  fetch() │   GET  /health               │
│  │ Leaderboard   │  │◄────────►│   GET  /leaderboard          │
│  │ Overlay (F1)  │  │          │   POST /leaderboard          │
│  └───────────────┘  │          │                              │
│  Session Keepalive  │          │  Script Include:             │
│  (15 min interval)  │          │   SNDoom_Leaderboard         │
└─────────────────────┘          │                              │
                                 │  Table: u_x_sndoom_score     │
                                 └──────────────────────────────┘
```

### ServiceNow Objects

| Object | Table | Purpose |
|---|---|---|
| UI Page (`sn_doom`, direct=true) | `sys_ui_page` | Game HTML shell — no Jelly, no SN framework |
| Bootstrap JS | `sys_attachment` | Module setup, leaderboard UI, Easter eggs |
| Emscripten Runtime | `sys_attachment` | WASM loader + preload manifest |
| DOOM Engine | `sys_attachment` | PrBoomX compiled to WebAssembly |
| Game Data | `sys_attachment` | doom1.wad + prboomx.wad + config |
| SNDoom API | `sys_ws_definition` | Scripted REST API at `/api/sndoom/sndoom_api` |
| API Endpoints (3) | `sys_ws_operation` | health, GET leaderboard, POST leaderboard |
| SNDoom_Leaderboard | `sys_script_include` | Server-side score CRUD |
| Score Table | `sys_db_object` | `u_x_sndoom_score` with 7 custom columns |

### Key Design Decision: `direct=true`

ServiceNow UI Pages with `direct=true` serve raw HTML without the Jelly template engine or SN framework (jQuery, Prototype.js, AMB polling, keyboard hotkeys). This gives us a clean browser environment identical to a standalone web app.

**Critical caveat:** Even with `direct=true`, SN still XML-parses the HTML field. Inline JavaScript with `<`, `&&`, or other XML-unsafe characters silently breaks to a blank white page. All JS must be loaded externally via `<script src>` from attachments.

## Controls

| Key | Action |
|---|---|
| Arrow keys | Move / turn |
| Ctrl | Fire |
| Space | Use / open doors |
| Shift | Run |
| 1-7 | Select weapon |
| Tab | Automap |
| Escape | Menu |
| F1 | **Leaderboard** (SNDoom addition) |

## Engine

[Dwasm](https://github.com/GMH-Code/Dwasm) (PrBoomX) compiled to WebAssembly via Emscripten. Includes:

- Full DOOM gameplay (shareware episode)
- OPL2 synthesized music and sound effects via SDL2_mixer
- Save/load via Emscripten IDBFS (browser IndexedDB)
- Mouse capture with pointer lock
- Widescreen support, 60+ FPS capable

## API

Base URL: `https://<instance>/api/sndoom/sndoom_api`

### GET /health

Session keepalive and health check.

### GET /leaderboard

Query params: `?level=E1M1&limit=10`

Returns top scores sorted by score descending.

### POST /leaderboard

```json
{
  "player_name": "Doomguy",
  "level": "E1M1",
  "kills": 42,
  "secrets": 3,
  "difficulty": "Hurt Me Plenty",
  "completion_time": 180,
  "score": 5700
}
```

## Project Structure

```
SNDoom/
├── README.md
├── CLAUDE.md                          # Agent context
├── .env                               # PDI credentials (gitignored)
├── RFI/                               # Cross-agent information requests
├── docs/architecture.md               # Detailed technical design
├── src/
│   ├── servicenow/
│   │   └── ui_pages/
│   │       ├── sn_doom.html           # UI Page HTML shell
│   │       ├── sndoom_dwasm_bootstrap.js  # Module setup + leaderboard + Easter eggs
│   │       └── sndoom_engine.js       # v1 engine (jacobenget/doom.wasm, no audio)
│   └── engine/
│       ├── doom.wasm                  # v1 WASM binary (gitignored)
│       └── dwasm-src/                 # Dwasm source (git submodule)
│           └── build/                 # Emscripten output (index.js/wasm/data)
└── tools/
    ├── install.sh                     # One-command PDI deployment
    └── deploy.sh                      # Granular deployment helpers
```

## License

DOOM source code is GPL-2.0 (id Software). Dwasm is GPL-2.0 (GMH-Code). DOOM1.WAD (shareware) is freely distributable.
