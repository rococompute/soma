#!/bin/sh
# Tap-to-talk on a Mobile.GraphVoice app in a watch simulator, against a
# stand-in endpoint: recording, pinned TLS, reply display, refusal, a wrong
# certificate and two quick taps. Pass a booted Apple Watch simulator UDID.
# With --fallback the configured feed and voice addresses are unreachable and
# the same servers are reached through the fallback addresses instead. A third
# argument serves them on that address instead of 127.0.0.1: give a Tailscale
# (100.64/10) address of this Mac to check that a VPN fallback, which the
# system doesn't treat as local, is still allowed.
set -eu
here=$(CDPATH='' cd -- "$(dirname -- "$0")" && pwd)
root=$(cd "$here/../.." && pwd)
sim=${1:?pass a booted Apple Watch simulator UDID}
fallback=${2:-}
host=${3:-127.0.0.1}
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
python3 -u "$here/server.py" "$work" "$host" >ports 2>server.log &
server=$!
while [ ! -s ports ]; do kill -0 "$server"; sleep 0.1; done
port() { python3 -c 'import json,sys; print(json.load(open("ports"))[sys.argv[1]])' "$1"; }
printf 'Require Import Mobile.\nmain := GraphVoice (GraphApp "Voice" "workers" "Workers" false negb).\n' > voice.soma
feed="http://$host:$(port feed)/graph"
voice="https://$host:$(port voice)/voice"
if [ "$fallback" = --fallback ]; then
    # 192.0.2.0/24 is reserved for documentation: nothing answers there.
    set -- --feed-fallback-url "$feed" --voice-fallback-url "$voice"
    feed=http://192.0.2.1:9/graph voice=https://192.0.2.1:9/voice
else
    set --
fi
"${SOMA:-$root/_build/install/default/bin/soma}" watch voice.soma --bundle-id "$id" \
    --feed-url "$feed" --voice-url "$voice" "$@" \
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
action NoSpeech no-speech
test "$(requests)" = 3
action WrongCertificate wrong-cert
test "$(requests)" = 3  # The app refused the handshake before sending anything.
action QuickTaps reply
test "$(requests)" = 3
python3 - "$work/requests.log" <<'PY'
import json, sys
for line in open(sys.argv[1]):
    r = json.loads(line)
    assert r == {"path": "/voice", "type": "audio/mp4", "authorized": True, "bytes": r["bytes"], "ftyp": True}, r
    assert r["bytes"] > 1000, r
PY
echo 'Watch tap-to-talk checks passed'
