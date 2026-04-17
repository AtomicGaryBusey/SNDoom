# SNDoom — DOOM on ServiceNow

## Mission

Build a fully playable version of DOOM that runs entirely within a ServiceNow PDI (Personal Developer Instance), using only native ServiceNow platform objects. The game executes in the browser, served from and persisted by the NOW platform.

## Current State

**Fully working.** DOOM runs with audio on `https://<instance>/sn_doom.do` with:
- Dwasm/PrBoomX engine (WebAssembly + OPL2 audio via SDL2_mixer)
- Leaderboard with server-side persistence (Scripted REST API + custom table)
- One-command deployment to any PDI via `tools/install.sh`
- ServiceNow-themed Easter eggs in browser console

## Architecture

**Processor** (`sndoom.do`) serves the game as raw HTML outside the SN framework. It injects the session's CSRF token (`g_ck`) server-side, then uses an inline XHR to load the bootstrap JS with `X-UserToken` header. This eliminates the double-login problem that plagues `direct=true` UI pages.

**UI Page (`direct=true`, `sn_doom.do`)** is the legacy entry point — still works for admin users but non-admin users get caught by the Polaris/UI16 navigator. The processor at `sndoom.do` is the primary game URL.

**4 attachments** on the UI Page record:
- `sndoom_dwasm_bootstrap.js` (15KB) — Module setup, leaderboard UI, keepalive, XHR monkey-patch for CSRF
- `dwasm_index.js` (198KB) — Emscripten runtime with preload manifest
- `dwasm_index.wasm` (1.9MB) — PrBoomX DOOM engine
- `dwasm_index.data` (4.5MB) — doom1.wad + prboomx.wad + config

**Scripted REST API** at `/api/sndoom/sndoom_api`:
- `GET /health` — session keepalive
- `GET /leaderboard` — top scores from `u_x_sndoom_score` table
- `POST /leaderboard` — submit score

**Script Include** `SNDoom_Leaderboard` — server-side CRUD for scores.

## PDI Policy

- Do not connect to, query, or modify any unrelated PDIs you may have access to.
- SNDoom uses its own dedicated PDI. Credentials in `.env` (gitignored).

## Key Technical Rules

### NEVER Inline JavaScript in UI Pages
Even with `direct=true`, SN XML-parses the HTML field. `<`, `&&`, template literals in inline `<script>` blocks cause a **silent blank white page**. Always load JS from attachments via `<script src="/api/now/attachment/<id>/file">`.

### Processor Serves the Game, Not the UI Page Directly
Non-admin users can't access `sn_doom.do` without the Polaris/UI16 navigator intercepting clicks and redirecting. The `sndoom.do` processor bypasses the framework entirely by serving raw `text/html` with `g_processor.writeOutput()`. It also injects `gs.getSessionToken()` into the page so the bootstrap can authenticate REST API calls (attachments, leaderboard) via `X-UserToken` header. Processors are ACL-locked for creation — `install.sh` uses a temporary REST endpoint to create them server-side.

### Emscripten Preload Manifest Lives in index.js
When rebuilding Dwasm with changed `wasm/fs/` contents, both `index.js` AND `index.data` must be re-uploaded. The JS contains the file manifest (names, offsets, sizes). The data file is just raw concatenated bytes.

### Building prboomx.wad Requires Native Pre-Build
Dwasm's `data/` subdirectory is skipped for Emscripten builds. Must build `rdatawad` natively first, generate `prboomx.wad`, copy to `wasm/fs/`, then do the Emscripten build.

### Attachment IDs Are Instance-Specific
The bootstrap JS contains hardcoded attachment sys_ids. When deploying to a new PDI, `tools/install.sh` generates a fresh bootstrap with the correct IDs for that instance.

## File Structure

```
SNDoom/
├── README.md              # User-facing docs
├── CLAUDE.md              # This file (agent context)
├── .env                   # PDI credentials (gitignored)
├── RFI/                   # Cross-agent information requests + responses
├── docs/architecture.md   # Detailed technical design
├── src/
│   ├── servicenow/
│   │   └── ui_pages/
│   │       ├── sn_doom.html                  # UI Page HTML shell
│   │       ├── sndoom_dwasm_bootstrap.js     # Bootstrap + leaderboard + Easter eggs
│   │       └── sndoom_engine.js              # v1 engine (retired, no audio)
│   └── engine/
│       ├── doom.wasm                         # v1 binary (retired)
│       └── dwasm-src/                        # Dwasm source
│           ├── build/                        # Emscripten output (index.js/wasm/data)
│           ├── build-native/                 # Native build (rdatawad, prboomx.wad)
│           └── wasm/fs/                      # Preloaded filesystem (WADs + config)
└── tools/
    ├── install.sh         # One-command PDI deployment
    └── deploy.sh          # Granular deployment helpers
```

## Quick Reference

```bash
# Deploy to a PDI
./tools/install.sh https://<instance>.service-now.com admin 'password'

# Rebuild engine after changes
cd src/engine/dwasm-src/build
emcmake cmake .. -DCMAKE_BUILD_TYPE=Release -DCMAKE_POLICY_VERSION_MINIMUM=3.5
emmake make -j$(sysctl -n hw.ncpu)

# Flush SN cache during development
# Browse to: https://<instance>.service-now.com/cache.do

# Test leaderboard API
curl -u admin:pass https://<instance>/api/sndoom/sndoom_api/leaderboard
```
