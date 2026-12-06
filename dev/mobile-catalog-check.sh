#!/bin/sh
# Run against the sample backend. Supply a booted simulator and its reachable URL.
set -eu
: "${SIMULATOR_UDID:?set SIMULATOR_UDID to a booted iPhone simulator}"
: "${CATALOG_URL:?set CATALOG_URL to the sample server /catalog endpoint}"
root=$(CDPATH='' cd -- "$(dirname -- "$0")/.." && pwd)
soma=${SOMA:-"$root/_build/install/default/bin/soma"}
source="$root/examples/example_files/mobile_catalog/mobile_catalog.soma"
bundle=org.soma.mobile-catalog
work=$(mktemp -d)
cleanup() {
  xcrun simctl privacy "$SIMULATOR_UDID" reset microphone "$bundle" || :
  xcrun simctl privacy "$SIMULATOR_UDID" reset camera "$bundle" || :
  rm -rf "$work"
}
trap cleanup EXIT
"$soma" ios "$source" --output "$work/Catalog.app"
"$soma" build "$source" -o "$work/mobile_catalog.vo"
cp -R "$root/dev/mobile-ui/." "$work"
# Compile the generated capture delegate and networking code into XCTest as
# well, so it can supply image pixels and PCM silence without sensor input.
sed '/^@main struct SomaApp:/,$d' "$work/mobile_catalog.swift" > "$work/Tests/CatalogRuntime.swift"
(cd "$work" && xcodegen generate)
xcrun simctl install "$SIMULATOR_UDID" "$work/Catalog.app"
test_cases() {
  xcodebuild test -project "$work/MobileSmoke.xcodeproj" -scheme MobileSmoke \
    -destination "id=$SIMULATOR_UDID" -parallel-testing-enabled NO \
    -derivedDataPath "$work/build" SWIFT_ACTIVE_COMPILATION_CONDITIONS=SOMA_CATALOG_RUNTIME "$@"
}
xcrun simctl privacy "$SIMULATOR_UDID" grant camera "$bundle"
xcrun simctl privacy "$SIMULATOR_UDID" revoke microphone "$bundle"
export TEST_RUNNER_CATALOG_URL="$CATALOG_URL"
test_cases -only-testing:MobileTests/CatalogTests/testCatalogRequestsAndMedia -only-testing:MobileTests/CatalogRuntimeTests
xcrun simctl privacy "$SIMULATOR_UDID" revoke camera "$bundle"
export TEST_RUNNER_CATALOG_DENIED_CAMERA=1
test_cases -only-testing:MobileTests/CatalogTests/testDeniedCamera
