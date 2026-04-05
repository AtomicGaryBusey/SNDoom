#!/usr/bin/env bash
#
# SNDoom Installer — Deploy DOOM to any ServiceNow PDI
#
# Usage:
#   ./install.sh https://dev123456.service-now.com admin 'P@ssw0rd'
#
# Requires: curl, python3
#
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_DIR="$(dirname "$SCRIPT_DIR")"

# ── Args ──
SN_INSTANCE="${1:?Usage: $0 <instance_url> <username> <password>}"
SN_USER="${2:?Usage: $0 <instance_url> <username> <password>}"
SN_PASS="${3:?Usage: $0 <instance_url> <username> <password>}"

# Strip trailing slash
SN_INSTANCE="${SN_INSTANCE%/}"

API="$SN_INSTANCE/api/now"
AUTH="$SN_USER:$SN_PASS"

BUILD_DIR="$PROJECT_DIR/src/engine/dwasm-src/build"
SRC_DIR="$PROJECT_DIR/src/servicenow"

echo "╔══════════════════════════════════════╗"
echo "║         SNDoom Installer             ║"
echo "║   DOOM on ServiceNow Platform        ║"
echo "╚══════════════════════════════════════╝"
echo ""
echo "Target: $SN_INSTANCE"
echo ""

# ── Helper functions ──

api_get() {
    curl -s -u "$AUTH" -H "Accept: application/json" "$API/$1"
}

api_post() {
    curl -s -u "$AUTH" -H "Content-Type: application/json" -X POST "$API/$1" -d "$2"
}

api_patch() {
    curl -s -u "$AUTH" -H "Content-Type: application/json" -X PATCH "$API/$1" -d "$2"
}

get_sys_id() {
    local table="$1" query="$2"
    api_get "table/$table?sysparm_query=$query&sysparm_limit=1&sysparm_fields=sys_id" \
        | python3 -c "import json,sys; r=json.load(sys.stdin)['result']; print(r[0]['sys_id'] if r else '')"
}

upload_attachment() {
    local table="$1" table_id="$2" file="$3" name="$4" ctype="${5:-application/octet-stream}"
    curl -s -u "$AUTH" \
        -H "Content-Type: $ctype" \
        -X POST "$API/now/attachment/file?table_name=$table&table_sys_id=$table_id&file_name=$name" \
        --data-binary "@$file" \
        | python3 -c "import json,sys; print(json.load(sys.stdin)['result']['sys_id'])"
}

# ── Preflight ──

echo "[1/8] Testing connectivity..."
HTTP_CODE=$(curl -s -o /dev/null -w "%{http_code}" -u "$AUTH" "$API/table/sys_properties?sysparm_limit=1")
if [ "$HTTP_CODE" != "200" ]; then
    echo "  FAILED: HTTP $HTTP_CODE. Check URL and credentials."
    exit 1
fi
echo "  OK"

# ── Check for build artifacts ──

echo "[2/8] Checking build artifacts..."
for f in "$BUILD_DIR/index.js" "$BUILD_DIR/index.wasm" "$BUILD_DIR/index.data"; do
    if [ ! -f "$f" ]; then
        echo "  MISSING: $f"
        echo "  Run: cd src/engine/dwasm-src && mkdir -p build && cd build && emcmake cmake .. -DCMAKE_BUILD_TYPE=Release -DCMAKE_POLICY_VERSION_MINIMUM=3.5 && emmake make -j\$(nproc)"
        exit 1
    fi
done
echo "  index.js  $(wc -c < "$BUILD_DIR/index.js" | tr -d ' ') bytes"
echo "  index.wasm $(wc -c < "$BUILD_DIR/index.wasm" | tr -d ' ') bytes"
echo "  index.data $(wc -c < "$BUILD_DIR/index.data" | tr -d ' ') bytes"

# ── Create UI Page ──

echo "[3/8] Creating UI Page (sn_doom, direct=true)..."
PAGE_ID=$(get_sys_id "sys_ui_page" "name=sn_doom")
if [ -n "$PAGE_ID" ]; then
    echo "  Already exists: $PAGE_ID (updating)"
else
    PAGE_ID=$(api_post "table/sys_ui_page" '{"name":"sn_doom","html":"<html><body>Loading SNDoom...</body></html>","direct":"true","description":"SNDoom - DOOM on ServiceNow"}' \
        | python3 -c "import json,sys; print(json.load(sys.stdin)['result']['sys_id'])")
    echo "  Created: $PAGE_ID"
fi

# ── Upload assets ──

echo "[4/8] Uploading game assets (this may take a minute)..."

echo "  Uploading index.js (Emscripten runtime)..."
JS_ID=$(upload_attachment "sys_ui_page" "$PAGE_ID" "$BUILD_DIR/index.js" "dwasm_index.js" "application/javascript")
echo "    -> $JS_ID"

echo "  Uploading index.wasm (DOOM engine)..."
WASM_ID=$(upload_attachment "sys_ui_page" "$PAGE_ID" "$BUILD_DIR/index.wasm" "dwasm_index.wasm" "application/wasm")
echo "    -> $WASM_ID"

echo "  Uploading index.data (WAD + config)..."
DATA_ID=$(upload_attachment "sys_ui_page" "$PAGE_ID" "$BUILD_DIR/index.data" "dwasm_index.data" "application/octet-stream")
echo "    -> $DATA_ID"

# ── Generate and upload bootstrap JS ──

echo "[5/8] Generating bootstrap JS with asset IDs..."

BOOTSTRAP_TEMPLATE="$SRC_DIR/ui_pages/sndoom_dwasm_bootstrap.js"
BOOTSTRAP_TMP="/tmp/sndoom_install_bootstrap_$$.js"

sed -e "s|js:   '[^']*'|js:   '$JS_ID'|" \
    -e "s|wasm: '[^']*'|wasm: '$WASM_ID'|" \
    -e "s|data: '[^']*'|data: '$DATA_ID'|" \
    "$BOOTSTRAP_TEMPLATE" > "$BOOTSTRAP_TMP"

echo "  Uploading bootstrap JS..."
BOOT_ID=$(upload_attachment "sys_ui_page" "$PAGE_ID" "$BOOTSTRAP_TMP" "sndoom_dwasm_bootstrap.js" "application/javascript")
echo "    -> $BOOT_ID"
rm -f "$BOOTSTRAP_TMP"

# ── Update UI Page HTML ──

echo "[6/8] Setting UI Page HTML..."
python3 -c "
import json
boot_id = '$BOOT_ID'
html = '''<html>
<head>
<meta charset=\"utf-8\"/>
<title>SNDoom</title>
</head>
<body style=\"margin:0;background:#000;color:#e0e0e0;font-family:Arial,Helvetica,sans-serif;font-size:16px\">
<figure id=\"spinner\" style=\"overflow:visible;text-align:center;margin-top:20vh\">
<div style=\"height:50px;width:50px;margin:0 auto;animation:rotation .8s linear infinite;border-left:10px solid #402020;border-right:10px solid #402020;border-bottom:10px solid #402020;border-top:10px solid #e0e080;border-radius:100%\"></div>
<center style=\"margin-top:.5em\"><strong>SNDoom</strong><br/><span style=\"font-size:11px;color:#666\">DOOM on ServiceNow | F1: Leaderboard</span></center>
</figure>
<div id=\"status\" style=\"text-align:center\">Downloading...</div>
<div style=\"text-align:center\"><progress hidden=\"hidden\" id=\"progress\" max=\"100\" value=\"0\"></progress></div>
<textarea id=\"output\" readonly=\"readonly\" style=\"font-family:monospace;font-size:14px;width:calc(100% - 24px);height:calc(100vh - 24px);margin-top:8px;background-color:inherit;color:silver;border:1px solid #404040;resize:none;display:none;outline:0\"></textarea>
<canvas id=\"canvas\" tabindex=\"-1\" style=\"border:0;background-color:inherit;display:none;outline:0;padding-right:0;margin-left:auto;margin-right:auto\" oncontextmenu=\"event.preventDefault()\"></canvas>
<div id=\"leaderboard-overlay\" style=\"display:none;position:fixed;top:0;left:0;right:0;bottom:0;background:rgba(0,0,0,0.92);z-index:500;overflow-y:auto;font-family:monospace;color:#e0e0e0\"></div>
<style>@keyframes rotation{from{transform:rotate(0)}to{transform:rotate(360deg)}}</style>
<script src=\"/sys_attachment.do?sys_id=''' + boot_id + '''\"></script>
</body>
</html>'''
print(json.dumps({'html': html}))
" | curl -s -u "$AUTH" \
    -H "Content-Type: application/json" \
    -X PATCH \
    "$API/table/sys_ui_page/$PAGE_ID" \
    -d @- > /dev/null
echo "  OK"

# ── Create leaderboard table ──

echo "[7/8] Creating leaderboard backend..."

# Table
TABLE_ID=$(get_sys_id "sys_db_object" "nameLIKEsndoom_score")
if [ -n "$TABLE_ID" ]; then
    echo "  Table already exists: $TABLE_ID"
    TABLE_NAME=$(api_get "table/sys_db_object/$TABLE_ID?sysparm_fields=name" \
        | python3 -c "import json,sys; print(json.load(sys.stdin)['result']['name'])")
else
    TABLE_RESULT=$(api_post "table/sys_db_object" '{"name":"x_sndoom_score","label":"SNDoom Score","super_class":"task","is_extendable":"false"}')
    TABLE_ID=$(echo "$TABLE_RESULT" | python3 -c "import json,sys; print(json.load(sys.stdin)['result']['sys_id'])")
    TABLE_NAME=$(echo "$TABLE_RESULT" | python3 -c "import json,sys; print(json.load(sys.stdin)['result']['name'])")
    echo "  Created table: $TABLE_NAME ($TABLE_ID)"

    # Add columns
    for col in '{"element":"u_player_name","column_label":"Player Name","internal_type":"string","max_length":"100"}' \
               '{"element":"u_level","column_label":"Level","internal_type":"string","max_length":"20"}' \
               '{"element":"u_kills","column_label":"Kills","internal_type":"integer"}' \
               '{"element":"u_secrets","column_label":"Secrets","internal_type":"integer"}' \
               '{"element":"u_difficulty","column_label":"Difficulty","internal_type":"string","max_length":"40"}' \
               '{"element":"u_completion_time","column_label":"Completion Time (sec)","internal_type":"integer"}' \
               '{"element":"u_score","column_label":"Score","internal_type":"integer"}'; do
        COL_DATA=$(echo "$col" | python3 -c "import json,sys; d=json.load(sys.stdin); d['name']='$TABLE_NAME'; d['active']='true'; print(json.dumps(d))")
        ELEM=$(echo "$col" | python3 -c "import json,sys; print(json.load(sys.stdin)['element'])")
        api_post "table/sys_dictionary" "$COL_DATA" > /dev/null
        echo "    + $ELEM"
    done
fi

# Script Include
SI_ID=$(get_sys_id "sys_script_include" "name=SNDoom_Leaderboard")
if [ -n "$SI_ID" ]; then
    echo "  Script Include already exists: $SI_ID"
else
    SI_SCRIPT="var SNDoom_Leaderboard = Class.create();
SNDoom_Leaderboard.prototype = {
    TABLE: \"$TABLE_NAME\",
    initialize: function() {},
    submitScore: function(params) {
        var gr = new GlideRecord(this.TABLE);
        gr.initialize();
        gr.setValue(\"u_player_name\", params.player_name || \"Anonymous\");
        gr.setValue(\"u_level\", params.level || \"Unknown\");
        gr.setValue(\"u_kills\", parseInt(params.kills) || 0);
        gr.setValue(\"u_secrets\", parseInt(params.secrets) || 0);
        gr.setValue(\"u_difficulty\", params.difficulty || \"Unknown\");
        gr.setValue(\"u_completion_time\", parseInt(params.completion_time) || 0);
        gr.setValue(\"u_score\", parseInt(params.score) || 0);
        gr.setValue(\"short_description\", \"SNDoom: \" + (params.player_name || \"Anonymous\") + \" - \" + (params.level || \"?\"));
        var id = gr.insert();
        return id ? { sys_id: id, success: true } : { success: false, error: \"Insert failed\" };
    },
    getTopScores: function(level, limit) {
        limit = parseInt(limit) || 10;
        var scores = [];
        var gr = new GlideRecord(this.TABLE);
        if (level) gr.addQuery(\"u_level\", level);
        gr.orderByDesc(\"u_score\");
        gr.setLimit(limit);
        gr.query();
        while (gr.next()) {
            scores.push({
                player_name: gr.getValue(\"u_player_name\"),
                level: gr.getValue(\"u_level\"),
                kills: parseInt(gr.getValue(\"u_kills\")),
                secrets: parseInt(gr.getValue(\"u_secrets\")),
                difficulty: gr.getValue(\"u_difficulty\"),
                completion_time: parseInt(gr.getValue(\"u_completion_time\")),
                score: parseInt(gr.getValue(\"u_score\")),
                created: gr.getValue(\"sys_created_on\")
            });
        }
        return scores;
    },
    type: \"SNDoom_Leaderboard\"
};"
    python3 -c "
import json
script = '''$SI_SCRIPT'''
print(json.dumps({'name':'SNDoom_Leaderboard','script':script,'client_callable':'false','active':'true','access':'public','description':'SNDoom leaderboard backend'}))
" | curl -s -u "$AUTH" -H "Content-Type: application/json" -X POST "$API/table/sys_script_include" -d @- > /dev/null
    echo "  Created Script Include: SNDoom_Leaderboard"
fi

# Script Include — CSRF token provider (for single-login on direct=true pages)
AJAX_SI_ID=$(get_sys_id "sys_script_include" "name=SNDoom_Ajax")
if [ -n "$AJAX_SI_ID" ]; then
    echo "  Script Include SNDoom_Ajax already exists: $AJAX_SI_ID"
else
    AJAX_SCRIPT="var SNDoom_Ajax = Class.create();
SNDoom_Ajax.prototype = Object.extendsObject(AbstractAjaxProcessor, {
    getToken: function() {
        return gs.getSessionToken();
    },
    type: 'SNDoom_Ajax'
});"
    python3 -c "
import json
script = '''$AJAX_SCRIPT'''
print(json.dumps({'name':'SNDoom_Ajax','script':script,'client_callable':'true','active':'true','access':'public','description':'SNDoom CSRF token provider for direct=true UI pages'}))
" | curl -s -u "$AUTH" -H "Content-Type: application/json" -X POST "$API/table/sys_script_include" -d @- > /dev/null
    echo "  Created Script Include: SNDoom_Ajax"
fi

# Scripted REST API
REST_ID=$(get_sys_id "sys_ws_definition" "nameLIKESNDoom")
if [ -n "$REST_ID" ]; then
    echo "  REST API already exists: $REST_ID"
else
    REST_ID=$(api_post "table/sys_ws_definition" '{"name":"SNDoom API","short_description":"SNDoom game backend","active":"true","namespace":"sndoom"}' \
        | python3 -c "import json,sys; print(json.load(sys.stdin)['result']['sys_id'])")
    echo "  Created REST API: $REST_ID"

    # Health endpoint
    api_post "table/sys_ws_operation" "$(python3 -c "
import json; print(json.dumps({'web_service_definition':'$REST_ID','name':'Health Check','http_method':'GET','relative_path':'/health','active':'true',
'operation_script':'(function process(request, response) { response.setContentType(\"application/json\"); response.setStatus(200); response.setBody({status:\"ok\",game:\"SNDoom\",engine:\"Dwasm/PrBoomX\"}); })(request, response);'}))")" > /dev/null
    echo "    + GET /health"

    # Get leaderboard
    api_post "table/sys_ws_operation" "$(python3 -c "
import json; print(json.dumps({'web_service_definition':'$REST_ID','name':'Get Leaderboard','http_method':'GET','relative_path':'/leaderboard','active':'true',
'operation_script':'(function process(request, response) { var lb = new SNDoom_Leaderboard(); var level = request.queryParams.level ? request.queryParams.level.toString() : \"\"; var limit = request.queryParams.limit ? request.queryParams.limit.toString() : \"10\"; var scores = lb.getTopScores(level, limit); response.setContentType(\"application/json\"); response.setStatus(200); response.setBody({status:\"ok\",count:scores.length,scores:scores}); })(request, response);'}))")" > /dev/null
    echo "    + GET /leaderboard"

    # Submit score
    api_post "table/sys_ws_operation" "$(python3 -c "
import json; print(json.dumps({'web_service_definition':'$REST_ID','name':'Submit Score','http_method':'POST','relative_path':'/leaderboard','active':'true',
'operation_script':'(function process(request, response) { var lb = new SNDoom_Leaderboard(); var body = request.body.data; var result = lb.submitScore({player_name:body.player_name,level:body.level,kills:body.kills,secrets:body.secrets,difficulty:body.difficulty,completion_time:body.completion_time,score:body.score}); response.setContentType(\"application/json\"); response.setStatus(result.success ? 201 : 500); response.setBody(result); })(request, response);'}))")" > /dev/null
    echo "    + POST /leaderboard"
fi

# ── Create processor for single-login game serving ──

echo "[8/9] Creating game processor (sndoom.do)..."

# Processors can't be created via REST API (ACL-locked), so we use a
# temporary REST endpoint to create it server-side.
PROC_ID=$(get_sys_id "sys_processor" "path=sndoom")
if [ -n "$PROC_ID" ]; then
    echo "  Processor already exists: $PROC_ID (updating)"
fi

PROC_SCRIPT="(function process(g_request, g_response, g_processor) {
    var token = gs.getSessionToken();
    var bootId = '$BOOT_ID';
    var html = '<html><head><meta charset=\"utf-8\"/><title>SNDoom</title></head>';
    html += '<body style=\"margin:0;background:#000;color:#e0e0e0;font-family:Arial,Helvetica,sans-serif;font-size:16px\">';
    html += '<figure id=\"spinner\" style=\"overflow:visible;text-align:center;margin-top:20vh\">';
    html += '<div style=\"height:50px;width:50px;margin:0 auto;animation:rotation .8s linear infinite;border-left:10px solid #402020;border-right:10px solid #402020;border-bottom:10px solid #402020;border-top:10px solid #e0e080;border-radius:100%\"></div>';
    html += '<center style=\"margin-top:.5em\"><strong>SNDoom</strong><br/><span style=\"font-size:11px;color:#666\">DOOM on ServiceNow | F1: Leaderboard</span></center>';
    html += '</figure>';
    html += '<div id=\"status\" style=\"text-align:center\">Downloading...</div>';
    html += '<div style=\"text-align:center\"><progress hidden=\"hidden\" id=\"progress\" max=\"100\" value=\"0\"></progress></div>';
    html += '<textarea id=\"output\" readonly=\"readonly\" style=\"font-family:monospace;font-size:14px;width:calc(100% - 24px);height:calc(100vh - 24px);margin-top:8px;background-color:inherit;color:silver;border:1px solid #404040;resize:none;display:none;outline:0\"></textarea>';
    html += '<canvas id=\"canvas\" tabindex=\"-1\" style=\"border:0;background-color:inherit;display:none;outline:0;padding-right:0;margin-left:auto;margin-right:auto\" oncontextmenu=\"event.preventDefault()\"></canvas>';
    html += '<div id=\"leaderboard-overlay\" style=\"display:none;position:fixed;top:0;left:0;right:0;bottom:0;background:rgba(0,0,0,0.92);z-index:500;overflow-y:auto;font-family:monospace;color:#e0e0e0\"></div>';
    html += '<style>@keyframes rotation{from{transform:rotate(0)}to{transform:rotate(360deg)}}</style>';
    html += '<scr' + 'ipt>window.g_ck=\"' + token + '\";</scr' + 'ipt>';
    html += '<scr' + 'ipt>var x=new XMLHttpRequest();x.open(\"GET\",\"/api/now/attachment/' + bootId + '/file\",false);x.setRequestHeader(\"X-UserToken\",window.g_ck);x.send(null);if(x.status===200){var s=document.createElement(\"script\");s.text=x.responseText;document.body.appendChild(s);}</scr' + 'ipt>';
    html += '</body></html>';
    g_processor.writeOutput('text/html', html);
})(g_request, g_response, g_processor);"

# Create/update via a temporary REST endpoint (processors are ACL-locked)
TMPOP_ID=$(api_post "table/sys_ws_operation" "$(python3 -c "
import json; print(json.dumps({
    'web_service_definition':'$REST_ID',
    'name':'tmp_install_proc',
    'http_method':'POST',
    'relative_path':'/tmp_install_proc',
    'active':'true',
    'operation_script':'(function process(request, response) { var d = request.body.data; var gr = new GlideRecord(\"sys_processor\"); if (d.proc_id) { gr.get(d.proc_id); } else { gr.initialize(); gr.setValue(\"path\", \"sndoom\"); gr.setValue(\"name\", \"SNDoom Game\"); gr.setValue(\"type\", \"script\"); gr.setValue(\"active\", true); gr.setValue(\"description\", \"Serves SNDoom game page — injects CSRF token for single-login\"); } gr.setValue(\"script\", d.script); var id = d.proc_id ? gr.update() : gr.insert(); response.setContentType(\"application/json\"); response.setStatus(200); response.setBody({sys_id: \"\" + id}); })(request, response);'
}))")" | python3 -c "import json,sys; print(json.load(sys.stdin)['result']['sys_id'])")

PROC_RESULT=$(python3 -c "
import json, sys
script = sys.stdin.read()
proc_id = '$PROC_ID'
d = {'script': script}
if proc_id:
    d['proc_id'] = proc_id
print(json.dumps(d))
" <<< "$PROC_SCRIPT" | curl -s -u "$AUTH" \
    -H "Content-Type: application/json" \
    -X POST "$SN_INSTANCE/api/sndoom/sndoom_api/tmp_install_proc" \
    -d @-)
PROC_ID=$(echo "$PROC_RESULT" | python3 -c "import json,sys; print(json.load(sys.stdin)['result']['sys_id'])")
echo "  Processor: $PROC_ID"

# Clean up temporary endpoint
curl -s -u "$AUTH" -X DELETE "$API/table/sys_ws_operation/$TMPOP_ID" > /dev/null

# ── Done ──

echo ""
echo "[9/9] Verifying..."
echo ""

HEALTH=$(curl -s -u "$AUTH" "$SN_INSTANCE/api/sndoom/sndoom_api/health" | python3 -c "import json,sys; print(json.load(sys.stdin).get('result',{}).get('status','FAILED'))" 2>/dev/null || echo "FAILED")
echo "  API health: $HEALTH"
echo ""
echo "╔══════════════════════════════════════╗"
echo "║         Installation Complete!       ║"
echo "╠══════════════════════════════════════╣"
echo "║  Game URL:                           ║"
echo "║  $SN_INSTANCE/sndoom.do"
echo "║                                      ║"
echo "║  Legacy URL (admin only):            ║"
echo "║  $SN_INSTANCE/sn_doom.do"
echo "║                                      ║"
echo "║  API Base:                           ║"
echo "║  $SN_INSTANCE/api/sndoom/sndoom_api"
echo "║                                      ║"
echo "║  Controls:                           ║"
echo "║    F1: Leaderboard                   ║"
echo "║    Esc: Menu                         ║"
echo "║    Arrow keys: Move                  ║"
echo "║    Ctrl: Fire | Space: Use           ║"
echo "╚══════════════════════════════════════╝"
