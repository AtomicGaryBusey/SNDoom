# SNDoom Development Guide

## Build System

SNDoom uses two build targets from the Dwasm/PrBoomX source:

1. **Native build** -- Compiles the `rdatawad` tool which generates `prboomx.wad` (engine resource file)
2. **Emscripten build** -- Compiles the full PrBoomX engine to WebAssembly

Both use CMake. The native build must run first because `prboomx.wad` is embedded in the Emscripten output.

### Prerequisites

| Tool | Version | Install | Purpose |
|------|---------|---------|---------|
| Emscripten | 3.x+ | `brew install emscripten` | WASM compiler toolchain |
| CMake | 3.5+ | `brew install cmake` | Build system |
| Make | Any | Pre-installed | Build execution |
| curl | Any | Pre-installed | Deployment scripts |
| python3 | 3.6+ | Pre-installed | JSON processing in install.sh |

### Full Build from Scratch

```bash
# 1. Get the shareware WAD
curl -o src/engine/dwasm-src/wasm/fs/doom1.wad \
  https://distro.ibiblio.org/slitaz/sources/packages/d/doom1.wad

# 2. Native pre-build (generates prboomx.wad)
cd src/engine/dwasm-src
mkdir -p build-native && cd build-native
cmake .. -DCMAKE_BUILD_TYPE=Release -DCMAKE_POLICY_VERSION_MINIMUM=3.5
make prboomwad -j$(sysctl -n hw.ncpu)
cp prboomx.wad ../wasm/fs/

# 3. Emscripten build (compiles engine to WASM)
cd ../
mkdir -p build && cd build
emcmake cmake .. -DCMAKE_BUILD_TYPE=Release -DCMAKE_POLICY_VERSION_MINIMUM=3.5
emmake make -j$(sysctl -n hw.ncpu)

# 4. Verify outputs
ls -la index.js index.wasm index.data
```

### Rebuild After Source Changes

If you modify the PrBoomX C source (in `src/engine/dwasm-src/src/`):

```bash
cd src/engine/dwasm-src/build
emmake make -j$(sysctl -n hw.ncpu)
```

If you modify files in `wasm/fs/` (WADs, config files), you must rebuild from the Emscripten step because the preload manifest in `index.js` contains byte offsets:

```bash
cd src/engine/dwasm-src/build
emmake make -j$(sysctl -n hw.ncpu)
# Both index.js AND index.data must be re-uploaded
```

If you modify the `data/` subdirectory (resource definitions for prboomx.wad), you must rebuild from the native step:

```bash
cd src/engine/dwasm-src/build-native
make prboomwad -j$(sysctl -n hw.ncpu)
cp prboomx.wad ../wasm/fs/
cd ../build
emmake make -j$(sysctl -n hw.ncpu)
```

### Build Outputs

| File | Size | Contains |
|------|------|----------|
| `index.js` | 198KB | Emscripten runtime + preload manifest + SDL2 bindings |
| `index.wasm` | 1.9MB | Compiled PrBoomX DOOM engine |
| `index.data` | 4.5MB | Concatenated filesystem: doom1.wad + prboomx.wad + config |

All three files are required. `index.js` contains the manifest that maps filenames to byte offsets in `index.data`, so they must always be uploaded as a matched set.

## Development Workflow

### Modifying the Bootstrap JS

The bootstrap (`src/servicenow/ui_pages/sndoom_dwasm_bootstrap.js`) is the main file you'll edit for gameplay features, UI changes, or leaderboard modifications.

After editing:

```bash
# Re-deploy just the bootstrap (install.sh re-uploads everything)
./tools/install.sh https://devXXXXXX.service-now.com admin 'password'
```

The installer generates a fresh copy with the correct attachment IDs via `sed` substitution.

**Important:** The attachment sys_ids in the source file are from the most recent deployment. They're replaced at install time -- don't worry about keeping them current in git.

### Modifying the UI Page HTML

The UI Page HTML shell (`src/servicenow/ui_pages/sn_doom.html`) is the legacy `direct=true` entry point. The processor generates its own HTML inline, so changes to `sn_doom.html` only affect the legacy admin-only path.

To update the processor's HTML, edit the `PROC_SCRIPT` variable in `tools/install.sh` (around line 313).

### Testing Locally

There's no local development server -- the game requires ServiceNow's Attachment API and REST API. The development loop is:

1. Edit source files
2. Run `./tools/install.sh` to deploy
3. Refresh `sndoom.do` in the browser
4. Check browser DevTools console for errors

**Cache busting:** ServiceNow aggressively caches attachments. After deploying, flush the cache:

```
https://<instance>.service-now.com/cache.do
```

### Testing the API

```bash
# Health check
curl -u admin:pass https://<instance>/api/sndoom/sndoom_api/health

# Get leaderboard
curl -u admin:pass https://<instance>/api/sndoom/sndoom_api/leaderboard

# Get leaderboard for specific level
curl -u admin:pass "https://<instance>/api/sndoom/sndoom_api/leaderboard?level=E1M1&limit=5"

# Submit a score
curl -u admin:pass \
  -H "Content-Type: application/json" \
  -X POST https://<instance>/api/sndoom/sndoom_api/leaderboard \
  -d '{"player_name":"Test","level":"E1M1","kills":10,"secrets":1,"difficulty":"Hurt Me Plenty","completion_time":120,"score":1760}'
```

## Engine Source Trees

### doom-wasm-src (v1, retired)

Source: [jacobenget/doom.wasm](https://github.com/jacobenget/doom.wasm)

A minimal WASM port of DOOM with a deliberately small interface surface (14 functions total). No audio support. Used for the initial proof of concept. The v1 binary (`src/engine/doom.wasm`) and its HTML shell (`sn_doom.html` + `sndoom_engine.js`) are preserved for reference.

### dwasm-src (v2, current)

Source: [GMH-Code/Dwasm](https://github.com/GMH-Code/Dwasm)

Full-featured PrBoomX port with:
- OPL2 synthesized music (DBOPL library)
- Sound effects (SDL2_mixer)
- Mouse capture (pointer lock API)
- Save/load (Emscripten IDBFS -> browser IndexedDB)
- Widescreen rendering, configurable resolution
- DEH/BEX patch support
- Timidity music support (optional)

Key directories:
- `src/` -- PrBoomX C source code
- `data/` -- Resource definitions (used by native build to generate prboomx.wad)
- `wasm/fs/` -- Files that get preloaded into Emscripten's virtual filesystem
- `wasm/shell.html` -- Default Emscripten HTML wrapper (not used by SNDoom)
- `build/` -- Emscripten build output
- `build-native/` -- Native build output (rdatawad tool, prboomx.wad)
- `doc/` -- DOOM/Boom/PrBoom documentation
- `tests/` -- Python test harness

## Gotchas and Troubleshooting

### Blank white page after deploy

The UI Page HTML was XML-parsed and something broke. Check for inline JavaScript containing `<`, `&&`, or template literals. The fix is always: don't inline JS, load from attachments.

### 403 on attachment loads

The CSRF token (`g_ck`) is missing or expired. Verify the processor is injecting `gs.getSessionToken()`. Check that the XHR monkey-patch in the bootstrap is running.

### WASM fails to compile

CSP might be blocking `WebAssembly.instantiate()`. Check the browser console for CSP violation errors. If CSP is enforced, the fallback is serving the game page via a Scripted REST API endpoint with a custom `Content-Security-Policy` header that includes `'unsafe-eval'`.

### Session expires during gameplay

The keepalive interval might be too long. The default is 15 minutes. Reduce it in the bootstrap JS (the `setInterval` near the bottom). Check the instance's session timeout via `glide.ui.session_timeout` in sys_properties.

### Audio doesn't play

Browsers require a user gesture before allowing `AudioContext`. Click the game canvas or press a key. The Emscripten SDL2 layer handles this automatically in most cases.

### Leaderboard shows "No scores yet" after submitting

The score table name might differ between deployments (`u_x_sndoom_score` vs `x_sndoom_score` depending on whether the table was created in a scoped app context). Check which table name the Script Include is targeting.

### Attachments load old versions after re-deploy

ServiceNow caches aggressively. Navigate to `https://<instance>/cache.do` to flush, then hard-refresh the browser.
