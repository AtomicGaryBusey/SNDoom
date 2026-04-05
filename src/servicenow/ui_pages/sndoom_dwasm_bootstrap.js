(function() {
  'use strict';

  // Dwasm asset attachment IDs on ServiceNow
  var ASSETS = {
    js:   'PLACEHOLDER_JS_SYS_ID',
    wasm: 'PLACEHOLDER_WASM_SYS_ID',
    data: 'PLACEHOLDER_DATA_SYS_ID'
  };

  var API_BASE = window.location.origin + '/api/sndoom/sndoom_api';
  var origin = window.location.origin;

  function attachUrl(id) { return origin + '/api/now/attachment/' + id + '/file'; }

  // ================================================================
  // CSRF Token — injected server-side by the processor into window.g_ck
  // ================================================================
  function snHeaders(extra) {
    var h = extra || {};
    if (window.g_ck) h['X-UserToken'] = window.g_ck;
    return h;
  }

  // Patch XHR so Emscripten's asset loads include the CSRF token
  (function() {
    var _origOpen = XMLHttpRequest.prototype.open;
    XMLHttpRequest.prototype.open = function() {
      this._sndUrl = arguments[1];
      return _origOpen.apply(this, arguments);
    };
    var _origSend = XMLHttpRequest.prototype.send;
    XMLHttpRequest.prototype.send = function() {
      if (this._sndUrl && this._sndUrl.indexOf('/api/') !== -1 && window.g_ck) {
        try { this.setRequestHeader('X-UserToken', window.g_ck); } catch(e) {}
      }
      return _origSend.apply(this, arguments);
    };
  })();

  var statusElement = document.getElementById('status');
  var progressElement = document.getElementById('progress');
  var spinnerElement = document.getElementById('spinner');
  var canvasElement = document.getElementById('canvas');
  var outputElement = document.getElementById('output');

  outputElement.value = '';

  // ================================================================
  // Leaderboard Overlay
  // ================================================================
  var leaderboardVisible = false;
  var leaderboardEl = document.getElementById('leaderboard-overlay');

  function fetchLeaderboard() {
    return fetch(API_BASE + '/leaderboard?limit=10', {
      credentials: 'same-origin',
      headers: snHeaders()
    }).then(function(r) { return r.json(); })
    .then(function(data) {
      return (data.result && data.result.scores) ? data.result.scores : [];
    })['catch'](function() { return []; });
  }

  function submitScore(params) {
    return fetch(API_BASE + '/leaderboard', {
      method: 'POST',
      credentials: 'same-origin',
      headers: snHeaders({ 'Content-Type': 'application/json' }),
      body: JSON.stringify(params)
    }).then(function(r) { return r.json(); })
    ['catch'](function() { return { result: { success: false } }; });
  }

  function formatTime(sec) {
    var m = Math.floor(sec / 60);
    var s = sec % 60;
    return m + ':' + (s < 10 ? '0' : '') + s;
  }

  function renderLeaderboard(scores) {
    var html = '<div style="max-width:600px;margin:0 auto;padding:20px">';
    html += '<h1 style="text-align:center;color:#b30000;font-size:32px;text-shadow:0 0 15px #800;margin-bottom:5px">SNDOOM LEADERBOARD</h1>';
    html += '<div style="text-align:center;color:#666;font-size:11px;margin-bottom:20px">Powered by ServiceNow Scripted REST API</div>';

    if (scores.length === 0) {
      html += '<p style="text-align:center;color:#888">No scores yet. Be the first to rip and tear!</p>';
    } else {
      html += '<table style="width:100%;border-collapse:collapse;font-size:14px">';
      html += '<tr style="color:#b30000;border-bottom:1px solid #333">';
      html += '<th style="padding:6px;text-align:left">#</th>';
      html += '<th style="padding:6px;text-align:left">Player</th>';
      html += '<th style="padding:6px;text-align:left">Level</th>';
      html += '<th style="padding:6px;text-align:right">Score</th>';
      html += '<th style="padding:6px;text-align:right">Kills</th>';
      html += '<th style="padding:6px;text-align:right">Time</th>';
      html += '<th style="padding:6px;text-align:left">Difficulty</th>';
      html += '</tr>';
      for (var i = 0; i < scores.length; i++) {
        var s = scores[i];
        var rowColor = i === 0 ? '#e0c040' : (i < 3 ? '#c0c0c0' : '#888');
        html += '<tr style="color:' + rowColor + ';border-bottom:1px solid #222">';
        html += '<td style="padding:6px">' + (i + 1) + '</td>';
        html += '<td style="padding:6px">' + (s.player_name || 'Anonymous') + '</td>';
        html += '<td style="padding:6px">' + (s.level || '?') + '</td>';
        html += '<td style="padding:6px;text-align:right">' + (s.score || 0) + '</td>';
        html += '<td style="padding:6px;text-align:right">' + (s.kills || 0) + '</td>';
        html += '<td style="padding:6px;text-align:right">' + formatTime(s.completion_time || 0) + '</td>';
        html += '<td style="padding:6px;font-size:12px">' + (s.difficulty || '?') + '</td>';
        html += '</tr>';
      }
      html += '</table>';
    }

    // Submit score form
    html += '<div style="margin-top:20px;border-top:1px solid #333;padding-top:15px">';
    html += '<h3 style="color:#b30000;margin-bottom:10px">Submit Score</h3>';
    html += '<div style="display:flex;flex-wrap:wrap;gap:8px">';
    html += '<input id="lb-name" placeholder="Player Name" value="' + (localStorage.getItem('sndoom_player_name') || '') + '" style="flex:1;min-width:120px;padding:6px;background:#111;color:#e0e0e0;border:1px solid #444;font-family:monospace"/>';
    html += '<input id="lb-level" placeholder="Level (E1M1)" style="width:80px;padding:6px;background:#111;color:#e0e0e0;border:1px solid #444;font-family:monospace"/>';
    html += '<input id="lb-kills" placeholder="Kills" type="number" style="width:60px;padding:6px;background:#111;color:#e0e0e0;border:1px solid #444;font-family:monospace"/>';
    html += '<input id="lb-secrets" placeholder="Secrets" type="number" style="width:70px;padding:6px;background:#111;color:#e0e0e0;border:1px solid #444;font-family:monospace"/>';
    html += '<input id="lb-time" placeholder="Time (sec)" type="number" style="width:80px;padding:6px;background:#111;color:#e0e0e0;border:1px solid #444;font-family:monospace"/>';
    html += '<select id="lb-diff" style="padding:6px;background:#111;color:#e0e0e0;border:1px solid #444;font-family:monospace">';
    html += '<option>I\'m Too Young to Die</option><option>Hey, Not Too Rough</option><option selected>Hurt Me Plenty</option><option>Ultra-Violence</option><option>Nightmare!</option>';
    html += '</select>';
    html += '<button id="lb-submit" style="padding:6px 16px;background:#b30000;color:#fff;border:none;cursor:pointer;font-family:monospace;font-weight:bold">SUBMIT</button>';
    html += '</div>';
    html += '<div id="lb-msg" style="color:#888;font-size:12px;margin-top:8px"></div>';
    html += '</div>';

    html += '<div style="text-align:center;margin-top:15px;color:#444;font-size:11px">Press F1 to close | Scores stored in ServiceNow table u_x_sndoom_score</div>';
    html += '</div>';

    leaderboardEl.innerHTML = html;

    // Wire up submit button
    document.getElementById('lb-submit').addEventListener('click', function() {
      var name = document.getElementById('lb-name').value || 'Anonymous';
      localStorage.setItem('sndoom_player_name', name);
      var kills = parseInt(document.getElementById('lb-kills').value) || 0;
      var secrets = parseInt(document.getElementById('lb-secrets').value) || 0;
      var time = parseInt(document.getElementById('lb-time').value) || 0;
      var score = kills * 100 + secrets * 500 - time * 2;
      if (score < 0) score = 0;

      document.getElementById('lb-msg').textContent = 'Submitting to ServiceNow...';
      submitScore({
        player_name: name,
        level: document.getElementById('lb-level').value || 'E1M1',
        kills: kills,
        secrets: secrets,
        difficulty: document.getElementById('lb-diff').value,
        completion_time: time,
        score: score
      }).then(function(resp) {
        if (resp.result && resp.result.success) {
          document.getElementById('lb-msg').textContent = 'Score submitted! (sys_id: ' + resp.result.sys_id + ')';
          // Refresh leaderboard
          fetchLeaderboard().then(function(s) { renderLeaderboard(s); });
        } else {
          document.getElementById('lb-msg').textContent = 'Submit failed.';
        }
      });
    });
  }

  function toggleLeaderboard() {
    leaderboardVisible = !leaderboardVisible;
    if (leaderboardVisible) {
      leaderboardEl.style.display = 'block';
      document.exitPointerLock();
      fetchLeaderboard().then(function(scores) {
        renderLeaderboard(scores);
      });
    } else {
      leaderboardEl.style.display = 'none';
      canvasElement.focus();
    }
  }

  // Capture all keyboard events on the overlay so they don't reach Emscripten
  leaderboardEl.addEventListener('keydown', function(e) {
    if (e.key === 'F1') {
      toggleLeaderboard();
    }
    e.stopPropagation();
  }, true);
  leaderboardEl.addEventListener('keyup', function(e) {
    e.stopPropagation();
  }, true);
  leaderboardEl.addEventListener('keypress', function(e) {
    e.stopPropagation();
  }, true);

  // F1 toggles leaderboard (global, for opening when overlay is hidden)
  document.addEventListener('keydown', function(e) {
    if (e.key === 'F1') {
      e.preventDefault();
      e.stopPropagation();
      toggleLeaderboard();
    }
  }, true);

  // ================================================================
  // Easter Eggs — ServiceNow flavor
  // ================================================================
  var SN_MOTD = [
    'INCIDENT RESOLVED: All demons eliminated.',
    'Change Request CR0001337: Deploy BFG 9000 to production.',
    'SLA BREACH: Demon response time exceeded 0.5s.',
    'ASSIGNMENT: Doomguy (Combat Operations)',
    'CMDB updated: 1 Cyberdemon decommissioned.',
    'Knowledge Article: How to clear a room with a shotgun.',
    'Welcome to ServiceNow. Please categorize your demons.',
    'Auto-routing ticket to Hell Desk...',
    'Priority 1 - UAT environment overrun by Imps.',
    'Workflow: Demon Onboarding -> Shotgun -> Resolved.'
  ];

  // ================================================================
  // Emscripten Module
  // ================================================================
  window.Module = {
    _canLockPointer: true,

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
      // Easter egg: show a random SN MOTD in the console
      var motd = SN_MOTD[Math.floor(Math.random() * SN_MOTD.length)];
      console.log('%c[ServiceNow] ' + motd, 'color: #81b5a1; font-style: italic;');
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
      console.log('%c╔══════════════════════════════════════╗', 'color: #b30000');
      console.log('%c║          S N D O O M                 ║', 'color: #b30000; font-weight: bold');
      console.log('%c║   DOOM on ServiceNow Platform        ║', 'color: #b30000');
      console.log('%c║   Engine: Dwasm/PrBoomX + OPL2       ║', 'color: #b30000');
      console.log('%c║   F1: Leaderboard  | Esc: Menu       ║', 'color: #b30000');
      console.log('%c║   Scores: /api/sndoom/sndoom_api     ║', 'color: #b30000');
      console.log('%c╚══════════════════════════════════════╝', 'color: #b30000');
      console.log('%c' + SN_MOTD[Math.floor(Math.random() * SN_MOTD.length)], 'color: #81b5a1; font-style: italic');
    },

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

  // Session keepalive via SNDoom REST API
  setInterval(function() {
    fetch(API_BASE + '/health', { credentials: 'same-origin', headers: snHeaders() })['catch'](function() {});
  }, 15 * 60 * 1000);

  // Load the Emscripten runtime
  var script = document.createElement('script');
  script.async = true;
  script.src = attachUrl(ASSETS.js);
  script.onerror = function() {
    Module.setStatus('Failed to load Emscripten runtime.');
  };
  document.body.appendChild(script);

})();
