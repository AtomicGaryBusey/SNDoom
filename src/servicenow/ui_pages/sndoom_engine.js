(function() {
  'use strict';

  var CONFIG = {
    wasmAttachmentId: 'PLACEHOLDER_WASM_SYS_ID',
    apiBase: window.location.origin,
    keepaliveInterval: 15 * 60 * 1000,
    targetFps: 35
  };

  var loadingBar = document.getElementById('loading-bar');
  var loadingStatus = document.getElementById('loading-status');
  var loadingError = document.getElementById('loading-error');
  var loadingScreen = document.getElementById('loading-screen');
  var canvas = document.getElementById('DoomGame');

  function setProgress(pct, msg) {
    loadingBar.style.width = pct + '%';
    if (msg) loadingStatus.textContent = msg;
  }

  function showError(msg) {
    loadingError.textContent = msg;
    loadingError.style.display = 'block';
    loadingStatus.textContent = 'Failed to load.';
  }

  function scaleCanvas(gameWidth, gameHeight) {
    var windowW = window.innerWidth;
    var windowH = window.innerHeight;
    var scale = Math.min(windowW / gameWidth, windowH / gameHeight);
    canvas.style.width = Math.floor(gameWidth * scale) + 'px';
    canvas.style.height = Math.floor(gameHeight * scale) + 'px';
  }

  function startKeepalive() {
    setInterval(function() {
      fetch(CONFIG.apiBase + '/api/now/table/sys_properties?sysparm_limit=1', {
        credentials: 'same-origin'
      }).then(function(resp) {
        if (!resp.ok) {
          document.getElementById('session-overlay').style.display = 'flex';
        }
      })['catch'](function() {
        document.getElementById('session-overlay').style.display = 'flex';
      });
    }, CONFIG.keepaliveInterval);
  }

  function saveGameWrite(gameSaveId, data) {
    try {
      var key = 'sndoom_save_' + gameSaveId;
      var b64 = btoa(String.fromCharCode.apply(null, data));
      localStorage.setItem(key, b64);
      return data.length;
    } catch (e) {
      return 0;
    }
  }

  function saveGameRead(gameSaveId) {
    try {
      var key = 'sndoom_save_' + gameSaveId;
      var b64 = localStorage.getItem(key);
      if (!b64) return null;
      var raw = atob(b64);
      var arr = new Uint8Array(raw.length);
      for (var i = 0; i < raw.length; i++) arr[i] = raw.charCodeAt(i);
      return arr;
    } catch (e) {
      return null;
    }
  }

  function saveGameSize(gameSaveId) {
    var key = 'sndoom_save_' + gameSaveId;
    var b64 = localStorage.getItem(key);
    if (!b64) return 0;
    return Math.floor(b64.length * 3 / 4);
  }

  function boot() {
    setProgress(5, 'Loading WebAssembly engine...');

    var wasmUrl = CONFIG.apiBase + '/api/now/attachment/' + CONFIG.wasmAttachmentId + '/file';
    setProgress(10, 'Fetching doom.wasm...');

    fetch(wasmUrl, { credentials: 'same-origin' }).then(function(resp) {
      if (!resp.ok) throw new Error('doom.wasm: HTTP ' + resp.status);
      return resp.arrayBuffer();
    }).then(function(wasmBytes) {
      setProgress(50, 'WASM loaded (' + wasmBytes.byteLength + ' bytes). Compiling...');

      var moduleMemory = null;
      var ctx = canvas.getContext('2d');
      var scratchImageData = null;

      function onGameInit(width, height) {
        canvas.width = width;
        canvas.height = height;
        scratchImageData = ctx.createImageData(width, height);
        scaleCanvas(width, height);
        window.addEventListener('resize', function() { scaleCanvas(width, height); });
      }

      function drawFrame(screenBufferPtr) {
        var fb = new Uint8Array(moduleMemory.buffer, screenBufferPtr, canvas.width * canvas.height * 4);
        var pixels = scratchImageData.data;
        var len = pixels.length;
        for (var i = 0; i < len; i += 4) {
          pixels[i]     = fb[i + 2];
          pixels[i + 1] = fb[i + 1];
          pixels[i + 2] = fb[i];
          pixels[i + 3] = 255;
        }
        ctx.putImageData(scratchImageData, 0, 0);
      }

      function timeInMilliseconds() {
        return BigInt(Math.trunc(performance.now()));
      }

      function readMemString(ptr, len) {
        var bytes = new Uint8Array(moduleMemory.buffer, ptr, len);
        return new TextDecoder('utf-8', { fatal: false }).decode(bytes);
      }

      var imports = {
        loading: {
          onGameInit: onGameInit,
          wadSizes: function() {},
          readWads: function() {}
        },
        ui: {
          drawFrame: drawFrame
        },
        runtimeControl: {
          timeInMilliseconds: timeInMilliseconds
        },
        console: {
          onInfoMessage: function(ptr, len) { console.log('[DOOM] ' + readMemString(ptr, len)); },
          onErrorMessage: function(ptr, len) { console.error('[DOOM] ' + readMemString(ptr, len)); }
        },
        gameSaving: {
          sizeOfSaveGame: function(id) { return saveGameSize(id); },
          readSaveGame: function(id, destPtr) {
            var data = saveGameRead(id);
            if (!data) return 0;
            var dest = new Uint8Array(moduleMemory.buffer, destPtr, data.length);
            dest.set(data);
            return data.length;
          },
          writeSaveGame: function(id, dataPtr, length) {
            var data = new Uint8Array(moduleMemory.buffer, dataPtr, length);
            return saveGameWrite(id, data);
          }
        }
      };

      setProgress(60, 'Instantiating DOOM engine...');

      return WebAssembly.instantiate(wasmBytes, imports).then(function(result) {
        var wasm = result.instance.exports;
        moduleMemory = wasm.memory;

        setProgress(75, 'Building key map...');

        var doomKeyMap = {
          'ArrowLeft':  wasm.KEY_LEFTARROW.value,
          'ArrowRight': wasm.KEY_RIGHTARROW.value,
          'ArrowUp':    wasm.KEY_UPARROW.value,
          'ArrowDown':  wasm.KEY_DOWNARROW.value,
          ',':          wasm.KEY_STRAFE_L.value,
          '.':          wasm.KEY_STRAFE_R.value,
          'Control':    wasm.KEY_FIRE.value,
          ' ':          wasm.KEY_USE.value,
          'Shift':      wasm.KEY_SHIFT.value,
          'Tab':        wasm.KEY_TAB.value,
          'Escape':     wasm.KEY_ESCAPE.value,
          'Enter':      wasm.KEY_ENTER.value,
          'Backspace':  wasm.KEY_BACKSPACE.value,
          'Alt':        wasm.KEY_ALT.value
        };

        function toDoomKey(event) {
          if (doomKeyMap.hasOwnProperty(event.key)) {
            event.preventDefault();
            event.stopPropagation();
            return doomKeyMap[event.key];
          }
          if (event.key.length === 1) {
            event.preventDefault();
            event.stopPropagation();
            return event.key.charCodeAt(0);
          }
          return null;
        }

        document.addEventListener('keydown', function(e) {
          var k = toDoomKey(e);
          if (k !== null) wasm.reportKeyDown(k);
        });
        document.addEventListener('keyup', function(e) {
          var k = toDoomKey(e);
          if (k !== null) wasm.reportKeyUp(k);
        });

        setProgress(85, 'Initializing DOOM...');
        wasm.initGame();
        setProgress(100, 'Ready. Rip and tear!');

        setTimeout(function() {
          loadingScreen.style.display = 'none';
          canvas.focus();
        }, 300);

        setInterval(wasm.tickGame, 1000 / CONFIG.targetFps);
        startKeepalive();
        console.log('[SNDoom] Engine running.');
      });

    })['catch'](function(err) {
      console.error('[SNDoom] Boot failed:', err);
      showError('Failed to start: ' + err.message);
    });
  }

  boot();
})();
