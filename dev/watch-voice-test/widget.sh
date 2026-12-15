#!/bin/sh
# Mobile.VoiceInput in a watch simulator against the stand-in endpoint: one
# recording and one transcript per take, rapid taps while sending, a second
# tap at the recording limit, leaving the screen, a refusing or vanished
# endpoint and a denied microphone. Pass a booted Apple Watch simulator UDID.
set -eu
here=$(CDPATH='' cd -- "$(dirname -- "$0")" && pwd)
root=$(cd "$here/../.." && pwd)
sim=${1:?pass a booted Apple Watch simulator UDID}
id=org.soma.test-voice-input-$(uuidgen | tr '[:upper:]' '[:lower:]')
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
variant=${2:-widget}
case $variant in widget|turn) ;; *) exit 2 ;; esac
cp "$here/$variant.soma" widget.soma
"${SOMA:-$root/_build/install/default/bin/soma}" watch widget.soma --bundle-id "$id" \
    --voice-url "https://127.0.0.1:$(port voice)/voice" \
    --voice-pin "$(cat pin)" --voice-key-file key --device-project project
cd project
# The runtime and the key stay out of the complication.
test -f App/Voice.swift
! grep -rq SomaVoice Face
mkdir Tests
cp "$here/Widget.swift" Tests/
python3 - "$id" <<'PY'
import json, pathlib, sys
p = pathlib.Path("project.json")
s = json.loads(p.read_text())
app = s["targets"]["SomaWatch"]["info"]["properties"]
assert app["NSMicrophoneUsageDescription"] == "Record what you say after you tap the microphone.", app
assert "SomaVoiceKey" in app and "SomaVoiceKey" not in s["targets"]["SomaWidget"]["info"]["properties"]
app["SomaVoiceLimit"] = 3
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
        -only-testing:"UITests/Widget/test$1" test || {
        xcrun xcresulttool get test-results test-details --test-id "Widget/test$1()" --path "$bundle"
        return 1
    }
    test "$(requests)" = "$3" || { echo "after $1: $(requests) recordings, expected $3" >&2; exit 1; }
}
if [ "$variant" = turn ]; then
    action TwoWay stages 3
    python3 -c 'import json,sys; assert all(json.loads(l)["path"] == "/voice?speak=0" for l in open(sys.argv[1]))' "$work/requests.log"
    echo 'Two-sided watch turn and failure callbacks passed'
    exit
fi
action Transcript transcript 1
action RapidTaps slow 2
action Limit slow 5
action LimitAlone transcript 6
action Leave transcript 7
action Refused refuse 8
action Down down 8
xcrun simctl privacy "$sim" revoke microphone "$id"
action Denied transcript 8
python3 - "$work/requests.log" <<'PY'
import json, sys
for line in open(sys.argv[1]):
    r = json.loads(line)
    assert r == {"path": "/voice?speak=0", "type": "audio/mp4", "authorized": True, "bytes": r["bytes"], "ftyp": True}, r
    assert r["bytes"] > 1000, r
PY
echo 'Watch voice input checks passed'
