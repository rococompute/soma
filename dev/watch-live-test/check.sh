#!/bin/sh
# Pass a booted watch simulator UDID. The test uses a fresh application ID.
set -eu
here=$(CDPATH='' cd -- "$(dirname -- "$0")" && pwd)
root=$(cd "$here/../.." && pwd)
sim=${1:?pass a booted Apple Watch simulator UDID}
id=org.soma.test-live-$(uuidgen | tr '[:upper:]' '[:lower:]')
work=$(mktemp -d)
cleanup() {
    xcrun simctl uninstall "$sim" "$id.tests.xctrunner" >/dev/null 2>&1 || true
    xcrun simctl uninstall "$sim" "$id" >/dev/null 2>&1 || true
    rm -r "$work"
}
trap cleanup EXIT
cd "$work"
"${SOMA:-$root/_build/install/default/bin/soma}" watch \
    "$root/examples/example_files/watch_live_face/watch_live_face.soma" --bundle-id "$id" --device-project project
cd project
mkdir Tests
cp "$here/Actions.swift" Tests/
cp "$here/Probe.swift" Face/
# The probe is the extension entry point only in this test project.
sed -i '' 's/@main struct SomaLiveComplication/struct SomaLiveComplication/' Face/Widget.swift
python3 - "$id" <<'PY'
import json, pathlib, sys
p = pathlib.Path("project.json")
s = json.loads(p.read_text())
s["targets"]["SomaWidget"]["settings"]["base"]["LD_ENTRY_POINT"] = "_main"
s["targets"]["SomaWidget"]["settings"]["base"]["ENABLE_DEBUG_DYLIB"] = "NO"
s["targets"]["UITests"] = dict(type="bundle.ui-testing", platform="watchOS", deploymentTarget="10.0",
    sources=["Tests"], settings={"base":{"GENERATE_INFOPLIST_FILE":"YES", "PRODUCT_BUNDLE_IDENTIFIER":sys.argv[1]+".tests"}})
s["schemes"]["Check"] = {"build":{"targets":{"UITests":["test"]}},
    "test":{"targets":["UITests"], "environmentVariables":{"SOMA_TEST_HOST":sys.argv[1]}}}
p.write_text(json.dumps(s))
PY
xcodegen generate --spec project.json
build() {
    xcodebuild -quiet -destination "id=$sim" -derivedDataPath "$work/build" "$@"
}
build -scheme SomaWatch build
app="$work/build/Build/Products/Debug-watchsimulator/SomaWatch.app"
xcrun simctl install "$sim" "$app"
probe() {
    installed=$(xcrun simctl get_app_container "$sim" "$id" app)
    xcrun simctl spawn "$sim" "$installed/PlugIns/SomaWidget.appex/SomaWidget" --verify "$1"
}
action() { build -scheme Check -parallel-testing-enabled NO -only-testing:"UITests/Actions/test$1" test; }
probe initial
snapshot="$(xcrun simctl get_app_container "$sim" "$id" "group.$id")/soma-live-complication.json"
test ! -e "$snapshot"
action Unchanged
original=$(stat -f '%i:%m' "$snapshot")
action Unchanged
test "$(stat -f '%i:%m' "$snapshot")" = "$original"
for phase in Advance Fallback; do
    action "$phase"
    case "$phase" in
        Advance) probe updated ;;
        Fallback) probe fallback ;;
    esac
done
