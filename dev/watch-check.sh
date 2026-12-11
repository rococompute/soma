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
cat > "$work/graph.soma" <<'SOMA'
Require Import Mobile.
main := GraphApp "Network" "workers" "Workers" false negb.
SOMA
if "$soma" watch "$work/graph.soma" --output "$work/graph.app" >"$work/error" 2>&1; then
    echo 'accepted a graph app with no endpoint' >&2; exit 1
fi
grep -q 'supply an HTTP(S) --feed-url' "$work/error"
url=https://example.test/graph
"$soma" watch "$work/graph.soma" --feed-url "$url" --output "$work/graph.app"
for bundle in "$work/graph.app" "$work/graph.app/PlugIns/SomaWidget.appex"; do
    test "$(plutil -extract SomaGraphURL raw "$bundle/Info.plist")" = "$url"
done
printf 'Require Import Mobile.\nmain := GraphVoice (GraphApp "Network" "workers" "Workers" false negb).\n' > "$work/voice.soma"
echo 0123456789abcdef0123456789abcdef > "$work/key"
pin=sha256/TRkYPPfS5N7J9v21//8FDW+/RZ6fO3nLF+HPhAoRtBY=
voice=https://192.168.1.20:18770/voice
if "$soma" watch "$work/voice.soma" --feed-url "$url" --output "$work/voice.app" >"$work/error" 2>&1; then
    echo 'accepted a voice graph with no voice endpoint' >&2; exit 1
fi
grep -q 'needs --voice-url, --voice-pin and --voice-key-file' "$work/error"
if "$soma" watch "$work/voice.soma" --feed-url "$url" --voice-url "http://192.168.1.20/voice" --voice-pin "$pin" \
    --voice-key-file "$work/key" --output "$work/voice.app" >"$work/error" 2>&1; then
    echo 'accepted a plain-HTTP voice endpoint' >&2; exit 1
fi
grep -q 'must be an https:// URL' "$work/error"
if "$soma" watch "$work/graph.soma" --feed-url "$url" --voice-url "$voice" --output "$work/voice.app" >"$work/error" 2>&1; then
    echo 'accepted voice options for a graph without voice' >&2; exit 1
fi
grep -q 'apply only to a Mobile.GraphVoice' "$work/error"
"$soma" watch "$work/voice.soma" --feed-url "$url" --voice-url "$voice" --voice-pin "$pin" \
    --voice-key-file "$work/key" --output "$work/voice.app"
test "$(plutil -extract SomaVoiceURL raw "$work/voice.app/Info.plist")" = "$voice"
# Home-network builds keep ATS, with only local networking allowed.
test "$(plutil -extract NSAppTransportSecurity.NSAllowsLocalNetworking raw "$work/voice.app/Info.plist")" = true
if plutil -extract NSAppTransportSecurity.NSAllowsArbitraryLoads raw "$work/voice.app/Info.plist" >/dev/null 2>&1; then
    echo 'lifted ATS for a home-network build' >&2; exit 1
fi
test "$(plutil -extract SomaVoicePin raw "$work/voice.app/Info.plist")" = "$pin"
test "$(plutil -extract SomaVoiceKey raw "$work/voice.app/Info.plist")" = "$(cat "$work/key")"
plutil -extract NSMicrophoneUsageDescription raw "$work/voice.app/Info.plist" >/dev/null
# The complication never holds the key.
if plutil -extract SomaVoiceKey raw "$work/voice.app/PlugIns/SomaWidget.appex/Info.plist" >/dev/null 2>&1; then
    echo 'copied the voice key into the complication' >&2; exit 1
fi
# Fallback addresses (e.g. over Tailscale away from home): voice must stay HTTPS.
if "$soma" watch "$work/voice.soma" --feed-url "$url" --voice-url "$voice" --voice-pin "$pin" --voice-key-file "$work/key" \
    --voice-fallback-url "http://100.97.1.2:18770/voice" --output "$work/voice.app" >"$work/error" 2>&1; then
    echo 'accepted a plain-HTTP voice fallback' >&2; exit 1
fi
grep -q 'voice-fallback-url must be an https' "$work/error"
if "$soma" watch "$work/graph.soma" --feed-url "$url" --voice-fallback-url "https://100.97.1.2:18770/voice" \
    --output "$work/voice.app" >"$work/error" 2>&1; then
    echo 'accepted a voice fallback for a graph without voice' >&2; exit 1
fi
tailfeed=http://100.97.1.2:18767/graph
"$soma" watch "$work/voice.soma" --feed-url "$url" --feed-fallback-url "$tailfeed" --voice-url "$voice" --voice-pin "$pin" \
    --voice-key-file "$work/key" --voice-fallback-url "https://100.97.1.2:18770/voice" --output "$work/voice.app"
test "$(plutil -extract SomaVoiceFallbackURLs.0 raw "$work/voice.app/Info.plist")" = "https://100.97.1.2:18770/voice"
for plist in "$work/voice.app/Info.plist" "$work/voice.app/PlugIns/SomaWidget.appex/Info.plist"; do
    test "$(plutil -extract SomaGraphFallbackURLs.0 raw "$plist")" = "$tailfeed"
    # A Tailscale address isn't local to ATS, which would refuse it.
    test "$(plutil -extract NSAppTransportSecurity.NSAllowsArbitraryLoads raw "$plist")" = true
    if plutil -extract NSAppTransportSecurity.NSAllowsLocalNetworking raw "$plist" >/dev/null 2>&1; then
        echo 'kept NSAllowsLocalNetworking, which disables NSAllowsArbitraryLoads' >&2; exit 1
    fi
done
# Mobile.VoiceInput derives the microphone and the voice endpoint from its use.
listen=$root/dev/watch-voice-test/widget.soma
if "$soma" watch "$listen" --output "$work/listen.app" >"$work/error" 2>&1; then
    echo 'accepted a voice input with no voice endpoint' >&2; exit 1
fi
grep -q 'Mobile.VoiceInput needs --voice-url, --voice-pin and --voice-key-file' "$work/error"
if "$soma" ios "$listen" --output "$work/listen-ios.app" >"$work/error" 2>&1; then
    echo 'accepted a voice input outside soma watch' >&2; exit 1
fi
grep -q 'Mobile.VoiceInput requires soma watch' "$work/error"
printf 'Require Import Mobile.\nRecord m := M { t : string }.\nmain := PortableApp (M "") None (VoiceInput (fun s _ => M s) (fun x => x) (fun _ x => x)).\n' > "$work/listen_web.soma"
if "$soma" watch "$work/listen_web.soma" --output "$work/listen_web.app" >"$work/error" 2>&1; then
    echo 'accepted a voice input in a browser app' >&2; exit 1
fi
grep -q 'VoiceInput needs a LiveApp built with soma watch' "$work/error"
"$soma" watch "$listen" --voice-url "$voice" --voice-pin "$pin" --voice-key-file "$work/key" \
    --voice-fallback-url "https://100.97.1.2:18770/voice" --output "$work/listen.app"
test "$(plutil -extract SomaVoiceURL raw "$work/listen.app/Info.plist")" = "$voice"
test "$(plutil -extract SomaVoiceFallbackURLs.0 raw "$work/listen.app/Info.plist")" = "https://100.97.1.2:18770/voice"
test "$(plutil -extract NSMicrophoneUsageDescription raw "$work/listen.app/Info.plist")" = "Record what you say after you tap the microphone."
test "$(plutil -extract NSAppTransportSecurity.NSAllowsArbitraryLoads raw "$work/listen.app/Info.plist")" = true
if plutil -extract SomaVoiceKey raw "$work/listen.app/PlugIns/SomaWidget.appex/Info.plist" >/dev/null 2>&1; then
    echo 'copied the voice key into the complication' >&2; exit 1
fi
styles=$examples/watch_styles
for platform in ios watch; do
    "$soma" "$platform" "$styles/watch_styles.soma" --output "$work/styles-$platform.app"
    cmp "$styles/UbuntuMono-B.ttf" "$work/styles-$platform.app"/soma*.ttf
done
mkdir "$work/missing"
cp "$styles"/*.soma "$work/missing"
if "$soma" watch "$work/missing/watch_styles.soma" --output "$work/missing.app" >"$work/error" 2>&1; then
    echo 'accepted a missing bundled font' >&2; exit 1
fi
grep -Fq 'missing font asset: UbuntuMono-B.ttf' "$work/error"
sed -e 's/make_complication_app/make_family_complication_app/' \
    -e 's/(fun n => to_string n)\./(fun n => to_string n) (fun n => FaceLayout (Some "Count") (Some (to_string n)) (Some ("Count", to_string n)))./' \
    "$examples/watch_counter/watch_counter.soma" > "$work/family.soma"
"$soma" watch "$work/family.soma" --output "$work/family.app"
test -x "$work/family.app/PlugIns/SomaWidget.appex/SomaWidget"
echo 'Watch app and optional complication packaging checks passed'
