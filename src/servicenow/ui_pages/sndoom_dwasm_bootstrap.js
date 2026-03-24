(function() {
  'use strict';

  // Dwasm asset attachment IDs on ServiceNow
  var ASSETS = {
    js:   'PLACEHOLDER_JS_SYS_ID',
    wasm: 'PLACEHOLDER_WASM_SYS_ID',
    data: 'PLACEHOLDER_DATA_SYS_ID'
  };

  var origin = window.location.origin;
  function attachUrl(id) { return origin + '/api/now/attachment/' + id + '/file'; }

  var statusElement = document.getElementById('status');
  var progressElement = document.getElementById('progress');
  var spinnerElement = document.getElementById('spinner');
  var canvasElement = document.getElementById('canvas');
  var outputElement = document.getElementById('output');

  outputElement.value = '';

  // Define the Emscripten Module object BEFORE index.js loads
  window.Module = {
    _canLockPointer: true,

    // Tell Emscripten where to find .wasm and .data files
    locateFile: function(path) {
      if (path.endsWith('.wasm')) return attachUrl(ASSETS.wasm);
      if (path.endsWith('.data')) return attachUrl(ASSETS.data);
      return path;
    },

    print: function() {
      var args = Array.prototype.slice.call(arguments);
      var text = args.join(' ');
      console.log(text);
      outputElement.value += text + '\n';
      outputElement.scrollTop = outputElement.scrollHeight;
    },

    canvas: (function() {
      canvasElement.addEventListener('webglcontextlost', function(e) {
        alert('WebGL context lost. You will need to reload the page.');
        e.preventDefault();
      }, false);
      return canvasElement;
    })(),

    setStatus: function(text) {
      if (!Module.setStatus.last) {
        Module.setStatus.last = { time: Date.now(), text: '' };
      }
      if (text === Module.setStatus.last.text) return;

      var m = text.match(/([^(]+)\((\d+(\.\d+)?)\/(\d+)\)/);
      var now = Date.now();
      if (m && now - Module.setStatus.last.time < 30) return;

      Module.setStatus.last.time = now;
      Module.setStatus.last.text = text;

      if (m) {
        text = m[1];
        progressElement.value = 100 * parseInt(m[2]);
        progressElement.max = 100 * parseInt(m[4]);
        progressElement.hidden = false;
        spinnerElement.hidden = false;
      } else {
        progressElement.value = null;
        progressElement.max = null;
        progressElement.hidden = true;
        if (!text) spinnerElement.hidden = true;
      }
      statusElement.innerHTML = text;
    },

    hideConsole: function() {
      outputElement.style.display = 'none';
      canvasElement.style.display = 'block';
      canvasElement.focus();
    },

    showConsole: function() {
      canvasElement.style.display = 'none';
      outputElement.style.display = 'block';
      outputElement.scrollTop = outputElement.scrollHeight;
      outputElement.focus();
    },

    winResized: function() {
      console.info('Detected window resize: ' + canvasElement.width + 'x' + canvasElement.height);
    },

    captureMouse: function() {
      if (Module._canLockPointer && !Module._attemptPointerLock()) {
        Module._canLockPointer = false;
        console.info('Delayed pointer lock requested.');
        document.addEventListener('keydown', Module._lockPointerOnKey);
      }
    },

    _attemptPointerLock: function() {
      if (document.pointerLockElement === null) {
        canvasElement.requestPointerLock();
      }
      return document.pointerLockElement !== null;
    },

    _lockPointerOnKey: function(e) {
      if (e.key === 'Escape' || Module._attemptPointerLock()) {
        document.removeEventListener('keydown', Module._lockPointerOnKey);
        console.info('Delayed pointer lock complete.');
        Module._canLockPointer = true;
      }
    },

    totalDependencies: 0,
    monitorRunDependencies: function(left) {
      this.totalDependencies = Math.max(this.totalDependencies, left);
      Module.setStatus(left
        ? 'Preparing... (' + (this.totalDependencies - left) + '/' + this.totalDependencies + ')'
        : 'All downloads complete.');
    },

    onRuntimeInitialized: function() {
      outputElement.style.display = 'block';
    },

    // Pass URL query params as command-line args (for custom WADs, settings)
    arguments: window.location.search.length > 1
      ? window.location.search.substr(1).split('&')
      : []
  };

  Module.setStatus('Downloading...');

  window.onerror = function() {
    Module.setStatus('Exception thrown, see JavaScript console');
    spinnerElement.style.display = 'none';
    Module.setStatus = function(text) {
      if (text) console.error('[post-exception status] ' + text);
    };
  };

  // Session keepalive — ping every 15 min to prevent SN session timeout
  setInterval(function() {
    fetch(origin + '/api/now/table/sys_properties?sysparm_limit=1', {
      credentials: 'same-origin'
    })['catch'](function() {});
  }, 15 * 60 * 1000);

  // Now dynamically load the Emscripten runtime
  var script = document.createElement('script');
  script.async = true;
  script.src = attachUrl(ASSETS.js);
  script.onerror = function() {
    Module.setStatus('Failed to load Emscripten runtime.');
  };
  document.body.appendChild(script);

})();
