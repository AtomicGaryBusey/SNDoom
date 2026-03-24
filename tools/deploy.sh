#!/usr/bin/env bash
# SNDoom deployment script — pushes SN objects to PDI via Table API
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_DIR="$(dirname "$SCRIPT_DIR")"

# Load credentials
if [[ -f "$PROJECT_DIR/.env" ]]; then
    source "$PROJECT_DIR/.env"
else
    echo "ERROR: .env file not found. Copy .env.example and fill in credentials."
    exit 1
fi

# Validate required vars
: "${SN_INSTANCE:?Set SN_INSTANCE in .env}"
: "${SN_USER:?Set SN_USER in .env}"
: "${SN_PASS:?Set SN_PASS in .env}"

API="$SN_INSTANCE/api/now"
AUTH="-u $SN_USER:$SN_PASS"

# Helper: create or update a record
upsert_record() {
    local table="$1"
    local query="$2"
    local data="$3"
    local desc="${4:-record}"

    # Check if record exists
    local existing
    existing=$(curl -s $AUTH -H "Accept: application/json" \
        "$API/table/$table?sysparm_query=$query&sysparm_limit=1&sysparm_fields=sys_id" \
        | python3 -c "import json,sys; r=json.load(sys.stdin)['result']; print(r[0]['sys_id'] if r else '')")

    if [[ -n "$existing" ]]; then
        echo "  Updating $desc (sys_id: $existing)..."
        curl -s $AUTH \
            -H "Content-Type: application/json" \
            -X PATCH \
            "$API/table/$table/$existing" \
            -d "$data" | python3 -c "import json,sys; r=json.load(sys.stdin)['result']; print('  -> OK:', r.get('name', r.get('sys_id')))"
    else
        echo "  Creating $desc..."
        curl -s $AUTH \
            -H "Content-Type: application/json" \
            -X POST \
            "$API/table/$table" \
            -d "$data" | python3 -c "import json,sys; r=json.load(sys.stdin)['result']; print('  -> Created:', r.get('sys_id'))"
    fi
}

# Helper: upload attachment
upload_attachment() {
    local table="$1"
    local table_sys_id="$2"
    local file_path="$3"
    local file_name="$4"
    local content_type="${5:-application/octet-stream}"

    echo "  Uploading attachment: $file_name..."
    curl -s $AUTH \
        -H "Content-Type: $content_type" \
        -X POST \
        "$API/now/attachment/file?table_name=$table&table_sys_id=$table_sys_id&file_name=$file_name" \
        --data-binary "@$file_path" \
        | python3 -c "import json,sys; r=json.load(sys.stdin)['result']; print('  -> Attachment sys_id:', r.get('sys_id'))"
}

# Helper: get sys_id of a record
get_sys_id() {
    local table="$1"
    local query="$2"
    curl -s $AUTH -H "Accept: application/json" \
        "$API/table/$table?sysparm_query=$query&sysparm_limit=1&sysparm_fields=sys_id" \
        | python3 -c "import json,sys; r=json.load(sys.stdin)['result']; print(r[0]['sys_id'] if r else '')"
}

# ─── Deployment Actions ───

case "${1:-all}" in
    ui-page)
        echo "=== Deploying UI Page ==="
        PAGE_HTML=$(cat "$PROJECT_DIR/src/servicenow/ui_pages/sn_doom.html")
        DATA=$(python3 -c "
import json, sys
html = open('$PROJECT_DIR/src/servicenow/ui_pages/sn_doom.html').read()
print(json.dumps({'name': 'sn_doom', 'html': html, 'direct': 'true', 'description': 'SNDoom - DOOM on ServiceNow'}))
")
        upsert_record "sys_ui_page" "name=sn_doom" "$DATA" "sn_doom UI Page"
        ;;

    wad)
        echo "=== Uploading DOOM1.WAD ==="
        PAGE_ID=$(get_sys_id "sys_ui_page" "name=sn_doom")
        if [[ -z "$PAGE_ID" ]]; then
            echo "ERROR: sn_doom UI Page not found. Deploy it first."
            exit 1
        fi
        upload_attachment "sys_ui_page" "$PAGE_ID" "$PROJECT_DIR/src/engine/DOOM1.WAD" "DOOM1.WAD" "application/octet-stream"
        ;;

    wasm)
        echo "=== Uploading doom.wasm ==="
        PAGE_ID=$(get_sys_id "sys_ui_page" "name=sn_doom")
        if [[ -z "$PAGE_ID" ]]; then
            echo "ERROR: sn_doom UI Page not found. Deploy it first."
            exit 1
        fi
        upload_attachment "sys_ui_page" "$PAGE_ID" "$PROJECT_DIR/src/engine/doom.wasm" "doom.wasm" "application/wasm"
        ;;

    script-include)
        echo "=== Deploying Script Includes ==="
        for f in "$PROJECT_DIR"/src/servicenow/script_includes/*.js; do
            [[ -f "$f" ]] || continue
            NAME=$(basename "$f" .js)
            SCRIPT=$(cat "$f")
            DATA=$(python3 -c "
import json
script = open('$f').read()
print(json.dumps({'name': '$NAME', 'script': script, 'client_callable': 'false', 'active': 'true', 'description': 'SNDoom: $NAME'}))
")
            upsert_record "sys_script_include" "name=$NAME" "$DATA" "$NAME Script Include"
        done
        ;;

    status)
        echo "=== SNDoom Deployment Status ==="
        echo ""
        echo "UI Page:"
        curl -s $AUTH "$API/table/sys_ui_page?sysparm_query=nameLIKEsn_doom&sysparm_fields=name,sys_id,direct,sys_updated_on" \
            | python3 -c "
import json, sys
for r in json.load(sys.stdin)['result']:
    print(f\"  {r['name']} (direct={r['direct']}) - updated {r['sys_updated_on']} - {r['sys_id']}\")
"
        echo ""
        echo "Attachments:"
        PAGE_ID=$(get_sys_id "sys_ui_page" "name=sn_doom")
        if [[ -n "$PAGE_ID" ]]; then
            curl -s $AUTH "$API/table/sys_attachment?sysparm_query=table_sys_id=$PAGE_ID&sysparm_fields=file_name,size_bytes,sys_id" \
                | python3 -c "
import json, sys
for r in json.load(sys.stdin)['result']:
    size = int(r.get('size_bytes', 0))
    print(f\"  {r['file_name']} ({size:,} bytes) - {r['sys_id']}\")
" 2>/dev/null || echo "  (none)"
        fi
        echo ""
        echo "Script Includes:"
        curl -s $AUTH "$API/table/sys_script_include?sysparm_query=nameLIKESNDoom&sysparm_fields=name,sys_id,active" \
            | python3 -c "
import json, sys
for r in json.load(sys.stdin)['result']:
    print(f\"  {r['name']} (active={r['active']}) - {r['sys_id']}\")
" 2>/dev/null || echo "  (none)"
        ;;

    all)
        echo "=== Full SNDoom Deployment ==="
        "$0" ui-page
        "$0" wasm
        "$0" wad
        "$0" script-include
        "$0" status
        ;;

    *)
        echo "Usage: $0 {ui-page|wad|wasm|script-include|status|all}"
        exit 1
        ;;
esac

echo ""
echo "Done. Game URL: $SN_INSTANCE/sn_doom.do"
