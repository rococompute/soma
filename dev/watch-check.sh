#!/bin/sh
# Exercise the public watch packager with and without a complication.
set -eu
root=$(CDPATH='' cd -- "$(dirname -- "$0")/.." && pwd)
soma=${SOMA:-"$root/_build/install/default/bin/soma"}
work=$(mktemp -d)
trap 'rm -r "$work"' EXIT
examples=$root/examples/example_files
"$soma" watch "$examples/mobile_counter/mobile_counter.soma" --output "$work/plain.app"
test ! -d "$work/plain.app/PlugIns"
"$soma" watch "$examples/watch_counter/watch_counter.soma" --output "$work/face.app"
widget=$work/face.app/PlugIns/SomaWidget.appex
test -x "$widget/SomaWidget"
for bundle in "$work/face.app" "$widget"; do
    group=$(plutil -extract SomaAppGroup raw "$bundle/Info.plist")
    test "$group" = group.org.soma.watch-counter
done
point=$(plutil -extract NSExtension.NSExtensionPointIdentifier raw "$widget/Info.plist")
test "$point" = com.apple.widgetkit-extension
echo 'Watch app and optional complication packaging checks passed'
