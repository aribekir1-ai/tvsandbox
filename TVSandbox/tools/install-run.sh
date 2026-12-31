#!/usr/bin/env bash
# Waits for a GitHub Actions run, downloads its IPA, pushes it to the Apple TV
# through the sandbox server, and confirms the device record moved.
# Usage: install-run.sh <run_id>
set -uo pipefail

RUN_ID="${1:?run id required}"
REPO="aribekir1-ai/tvsandbox"
SERVER="http://127.0.0.1:5099"
ATVLOADLY="http://127.0.0.1:5533"
WORK="$(cd "$(dirname "$0")/../.." && pwd)/_t/art/run-$RUN_ID"

TOKEN=$(printf 'protocol=https\nhost=github.com\n\n' | git credential fill | sed -n 's/^password=//p')
if [ -z "$TOKEN" ]; then echo "no github token"; exit 1; fi

api() { curl -s -H "Authorization: token $TOKEN" -H "Accept: application/vnd.github+json" "$@"; }

echo "waiting for run $RUN_ID"
for i in $(seq 1 120); do
  LINE=$(api "https://api.github.com/repos/$REPO/actions/runs/$RUN_ID" \
    | python -c "import json,sys;d=json.load(sys.stdin);print(d['status'],d['conclusion'])" 2>/dev/null)
  echo "  $i: $LINE"
  case "$LINE" in
    "completed success") break ;;
    "completed "*) echo "run did not succeed: $LINE"; exit 1 ;;
  esac
  sleep 20
done

echo "downloading artifact"
mkdir -p "$WORK"
ART=$(api "https://api.github.com/repos/$REPO/actions/runs/$RUN_ID/artifacts" \
  | python -c "import json,sys;d=json.load(sys.stdin);print([a['id'] for a in d['artifacts'] if a['name']=='TVSandbox-ipa'][0])")
api -L "https://api.github.com/repos/$REPO/actions/artifacts/$ART/zip" -o "$WORK/ipa.zip"
unzip -o -q "$WORK/ipa.zip" -d "$WORK"
IPA="$WORK/TVSandbox.ipa"
test -f "$IPA" || { echo "no ipa in artifact"; exit 1; }
echo "ipa $(stat -c %s "$IPA") bytes sha $(sha256sum "$IPA" | cut -c1-16)"

echo "uploading to the server"
RESP=$(curl -s -X POST -F "ipa=@$IPA" -F "bundleId=com.example.tvsandbox" "$SERVER/api/ipa")
ID=$(echo "$RESP" | python -c "import json,sys;print(json.load(sys.stdin)['id'])" 2>/dev/null)
test -n "$ID" || { echo "upload failed: $RESP"; exit 1; }
echo "ipa id $ID"

echo "pushing to the apple tv"
curl -s -X POST "$SERVER/api/ipa/$ID/push" -o /dev/null -w "  push -> %{http_code}\n"
for i in $(seq 1 60); do
  ST=$(curl -s "$SERVER/api/push/$ID" | python -c "import json,sys;d=json.load(sys.stdin);print(d['status'],d['attempts'])" 2>/dev/null)
  echo "  $i: $ST"
  case "$ST" in
    installed*) break ;;
    failed*) echo "push failed"; exit 1 ;;
  esac
  sleep 5
done

echo "device record"
curl -s "$ATVLOADLY/api/apps" | python -c "
import json,sys
d=json.load(sys.stdin)
for a in d.get('data') or []:
    if a.get('bundle_identifier')=='com.example.tvsandbox':
        print('  name',a.get('ipa_name'),'version',a.get('version'))
        print('  refreshed',a.get('refreshed_date'))
        print('  expires',a.get('expiration_date'))
        print('  udid',a.get('udid'))
"
