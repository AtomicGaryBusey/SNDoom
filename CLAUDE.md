# SNDoom — DOOM on ServiceNow

## Mission

Build a fully playable version of DOOM that runs entirely within a ServiceNow PDI (Personal Developer Instance), using only native ServiceNow platform objects. The game executes in the browser, served from and persisted by the NOW platform.

## Architecture Overview

SNDoom is a **scoped application** (`x_<prefix>_sn_doom`) deployed to a dedicated PDI. All game assets, logic, and UI live inside ServiceNow-native records.

### The Golden Path (validated by RFI-001)

**UI Page with `direct=true`** is the primary game surface. This gives us:
- Raw HTML served without Jelly template processing (no `${}` / `$[]` interference)
- No SN framework injection (no jQuery, Prototype.js, GlideAjax globals, AMB polling)
- No keyboard handler conflicts (SN hotkeys not registered)
- Clean full-viewport rendering (no navigation frame)
- Standard browser APIs only — exactly what a game engine needs

**Scripted REST API** is the CSP fallback. If CSP blocks WASM on the UI Page, we serve the entire game HTML from a Scripted REST API endpoint where we control all response headers including `Content-Security-Policy`.

### ServiceNow Objects Used

| Object Type | Table | Purpose |
|---|---|---|
| **UI Page** (`direct=true`) | `sys_ui_page` | Main game page — raw HTML5 + Canvas + JS |
| **Scripted REST API** | `sys_ws_operation` | Game backend (save/load/leaderboard) + CSP fallback |
| **Script Include** | `sys_script_include` | Server-side logic for Scripted REST handlers |
| **Attachment** | `sys_attachment` | WAD file storage (DOOM1.WAD, ~4MB) attached to UI Page record |
| **Custom Table** | `x_sndoom_*` | Leaderboard, save games, player profiles |
| **System Property** | `sys_properties` | Game configuration |

**NOT used:** UI Scripts (`sys_ui_script`) — with `direct=true`, `<g:requires>` doesn't work. All JS is inlined or loaded via `<script src>` from attachments/REST endpoints. Service Portal is also out — more restrictive, not less.

### Rendering Approach

**Primary:** WebAssembly (doom.wasm — minimal, no Emscripten dependency)
**Fallback:** Pure JS renderer (doom-js) if WASM blocked by CSP

### Client-Server Communication

On a `direct=true` page, **GlideAjax is NOT available** (no SN client framework loaded). All server communication uses:

- **`fetch()` to Scripted REST API** — save/load game state, leaderboard CRUD
- **`fetch()` to Attachment API** — WAD file retrieval: `GET /api/now/attachment/<id>/file` with `{credentials: 'same-origin'}`
- **Keepalive timer** — `setInterval` every 15 min hitting a lightweight endpoint to prevent 60-min session timeout

## Development Phases

1. **Phase 0 — PDI Setup & CSP Test**: Provision fresh PDI, check CSP headers for `'unsafe-eval'`, test WASM instantiation
2. **Phase 1 — Proof of Concept**: Get DOOM rendering in a `direct=true` UI Page
3. **Phase 2 — Native Integration**: All assets in SN objects, Scripted REST API backend, WAD from attachment
4. **Phase 3 — Polish**: Leaderboards, save states, ServiceNow-themed Easter eggs
5. **Phase 4 — Hardening**: Performance tuning, multi-browser testing, Update Set export

## PDI Policy

- Do not connect to, query, or modify any unrelated PDIs you may have access to.
- SNDoom gets its own dedicated PDI — request a fresh one for this project.
- Credentials for the SNDoom PDI go in `.env` (gitignored).

## Key Technical Constraints

### ServiceNow Platform (confirmed by RFI-001, Researcher)
- **`direct=true` on UI Page** bypasses Jelly but NOT CSP. CSP is set at HTTP layer via `glide.security.use_csp`.
- **CSP typically includes `'unsafe-eval'`** because SN's own framework needs eval. This means WASM *should* work. **Must test empirically on our PDI.**
- **If CSP blocks WASM**, serve game page from Scripted REST API with custom `Content-Security-Policy` header — full control over response headers.
- **Attachment API** max size: 1024 MB (sys_property). WAD (4MB) is trivial. Fetch via `/api/now/attachment/<id>/file` with session cookie.
- **No rate limits on PDI Scripted REST APIs** (confirmed finding F34).
- **Session timeout: 60 min** (`glide.ui.session_timeout`). Need keepalive.
- **`localStorage` available** (5-10MB per origin). Prefix keys with `sndoom_`.
- **`requestAnimationFrame`** works normally, not overridden.
- **`fetch()` not intercepted** on direct pages. No CSRF wrapper.
- **AudioContext/WebAudio** — no SN interference.
- **Web Workers** available. **SharedArrayBuffer** requires custom COOP/COEP headers (Scripted REST API only).
- **ServiceNow caches JS aggressively** — flush via `cache.do` during dev.
- **Deploy via Table API** (Basic Auth) during dev. Export as Update Set for distribution.

### DOOM Engine
- **doom.wasm** (jacobenget/doom.wasm): 4 exports, 10 imports, ~16MB with shareware WAD.
- **DOOM1.WAD** (shareware) is freely distributable.
- Game loop: `initGame()` → per-frame `tickGame()` with input callbacks.
- Rendering target: HTML5 `<canvas>` with 2D context or WebGL.

## File Structure

```
SNDoom/
├── CLAUDE.md              # This file
├── RFI/                   # Requests for information to other agents
├── docs/                  # Architecture docs, design decisions
├── src/
│   ├── servicenow/        # SN-native code
│   │   ├── ui_pages/      # UI Page HTML (direct=true, no Jelly)
│   │   ├── script_includes/ # Server-side logic
│   │   ├── rest_api/      # Scripted REST API definitions
│   │   └── tables/        # Table schemas (XML or JSON)
│   ├── engine/            # DOOM engine (WASM build or JS port)
│   └── assets/            # Non-WAD assets (CSS, images, sounds)
├── tools/                 # Build/deploy scripts
│   ├── deploy.sh          # Push SN objects to PDI via Table API
│   └── pull.sh            # Pull SN objects from PDI for version control
└── tests/                 # Test scripts (CSP probe, WASM smoke test)
```

## Coding Standards

- All server-side code uses `GlideRecordSecure` for user-facing data access.
- Client-side JS: ES6+, zero framework dependencies (direct page = clean environment).
- Script Includes: prefix with `SNDoom_`.
- Custom tables: scoped app prefix (e.g., `x_<prefix>_sn_doom_leaderboard`).
- REST API endpoints: `/api/x/<prefix>/sn_doom/...`

## Quick Reference

```bash
# Deploy a UI Page to PDI via Table API
curl -X POST "https://<instance>.service-now.com/api/now/table/sys_ui_page" \
  -u "admin:<password>" \
  -H "Content-Type: application/json" \
  -d '{"name":"sn_doom","html":"<html>...</html>","direct":true}'

# Upload WAD as attachment to UI Page
curl -X POST "https://<instance>.service-now.com/api/now/attachment/file?table_name=sys_ui_page&table_sys_id=<page_sys_id>&file_name=DOOM1.WAD" \
  -u "admin:<password>" \
  -H "Content-Type: application/octet-stream" \
  --data-binary @DOOM1.WAD

# Flush SN cache during development
# Navigate to: https://<instance>.service-now.com/cache.do

# First test on new PDI: check CSP header
# DevTools → Network → load any page → inspect Content-Security-Policy response header
# Look for 'unsafe-eval' in script-src directive
```
