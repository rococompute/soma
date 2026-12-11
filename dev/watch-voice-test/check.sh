#!/bin/sh
# Hold-to-talk on a Mobile.GraphVoice app in a watch simulator, against a
# stand-in endpoint: recording, pinned TLS, reply display, refusal, a wrong
# certificate and a tap-length press. Pass a booted Apple Watch simulator UDID.
set -eu
here=$(CDPATH='' cd -- "$(dirname -- "$0")" && pwd)
root=$(cd "$here/../.." && pwd)
sim=${1:?pass a booted Apple Watch simulator UDID}
id=org.soma.test-voice-$(uuidgen | tr '[:upper:]' '[:lower:]')
work=$(mktemp -d)
cleanup() {
    xcrun simctl uninstall "$sim" "$id.tests.xctrunner" >/dev/null 2>&1 || true
    xcrun simctl uninstall "$sim" "$id" >/dev/null 2>&1 || true
    if [ -n "${server:-}" ]; then
        kill "$server" 2>/dev/null || true
        wait "$server" 2>/dev/null || true
    fi
    rm -r "$work"
}
trap cleanup EXIT
cd "$work"
python3 -u "$here/server.py" "$work" >ports 2>server.log &
server=$!
while [ ! -s ports ]; do kill -0 "$server"; sleep 0.1; done
port() { python3 -c 'import json,sys; print(json.load(open("ports"))[sys.argv[1]])' "$1"; }
printf 'Require Import Mobile.\nmain := GraphVoice (GraphApp "Voice" "workers" "Workers" false negb).\n' > voice.soma
"${SOMA:-$root/_build/install/default/bin/soma}" watch voice.soma --bundle-id "$id" \
    --feed-url "http://127.0.0.1:$(port feed)/graph" --voice-url "https://127.0.0.1:$(port voice)/voice" \
    --voice-pin "$(cat pin)" --voice-key-file key --device-project project
cd project
mkdir Tests
cp "$here/Voice.swift" Tests/
python3 - "$id" <<'PY'
import json, pathlib, sys
p = pathlib.Path("project.json")
s = json.loads(p.read_text())
s["targets"]["UITests"] = dict(type="bundle.ui-testing", platform="watchOS", deploymentTarget="10.0",
    sources=["Tests"], settings={"base":{"GENERATE_INFOPLIST_FILE":"YES", "PRODUCT_BUNDLE_IDENTIFIER":sys.argv[1]+".tests"}})
s["schemes"]["Check"] = {"build":{"targets":{"UITests":["test"]}},
    "test":{"targets":["UITests"], "environmentVariables":{"SOMA_TEST_HOST":sys.argv[1]}}}
p.write_text(json.dumps(s))
PY
xcodegen generate --spec project.json >/dev/null
build() {
    xcodebuild -quiet -destination "id=$sim" -derivedDataPath "$work/build" "$@"
}
build -scheme SomaWatch build
xcrun simctl install "$sim" "$work/build/Build/Products/Debug-watchsimulator/SomaWatch.app"
xcrun simctl privacy "$sim" grant microphone "$id"
requests() { wc -l < "$work/requests.log" 2>/dev/null | tr -d ' ' || echo 0; }
action() {
    printf '%s' "$2" > "$work/mode"
    bundle="$work/$1-$(uuidgen).xcresult"
    build -scheme Check -parallel-testing-enabled NO -resultBundlePath "$bundle" \
        -only-testing:"UITests/Voice/test$1" test || {
        xcrun xcresulttool get test-results test-details --test-id "Voice/test$1()" --path "$bundle"
        return 1
    }
}
action Reply reply
action Refused refuse
test "$(requests)" = 2
action WrongCertificate wrong-cert
test "$(requests)" = 2  # The app refused the handshake before sending anything.
action ShortPress reply
test "$(requests)" = 2
python3 - "$work/requests.log" <<'PY'
import json, sys
for line in open(sys.argv[1]):
    r = json.loads(line)
    assert r == {"path": "/voice", "type": "audio/mp4", "authorized": True, "bytes": r["bytes"], "ftyp": True}, r
    assert r["bytes"] > 1000, r
PY
echo 'Watch hold-to-talk checks passed'
