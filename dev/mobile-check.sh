#!/bin/sh
# Check Swift generation independently of the iOS SDK.
set -eu
root=$(CDPATH='' cd -- "$(dirname -- "$0")/.." && pwd)
soma=${SOMA:-"$root/_build/install/default/bin/soma"}
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
cp "$root"/examples/example_files/mobile_counter/mobile_counter.soma "$root"/examples/example_files/mobile_counter/mobile_counter.ext "$work"
cd "$work"
build() { "$soma" build mobile_counter.soma -o "$1/mobile_counter.vo"; }
mkdir first second plain invalid
build first
build second
cmp first/mobile_counter.swift second/mobile_counter.swift
# Replace the macro invocation with the exact list of controls it denotes.
sed 's/(column (Label (to_string n)) (Button "Add one" Add) (Button "Reset" Reset))/[Label (to_string n), Button "Add one" Add, Button "Reset" Reset]/' mobile_counter.soma > plain.soma
mv plain.soma mobile_counter.soma
build plain
cmp first/mobile_counter.swift plain/mobile_counter.swift
sed 's/\[0, 1, 2, 3\]/[0, 1]/' mobile_counter.soma > invalid.soma
mv invalid.soma mobile_counter.soma
if build invalid > invalid.log 2>&1; then
    echo 'accepted a button targeting a missing model' >&2; exit 1
fi
grep -q 'omits an initial or reachable button state' invalid.log
test ! -f invalid/mobile_counter.swift
cp "$root/examples/example_files/mobile_text/mobile_text.soma" .
"$soma" build mobile_text.soma -o first/mobile_text.vo
"$soma" build mobile_text.soma -o second/mobile_text.vo
cmp first/mobile_text.swift second/mobile_text.swift
# Change the reducer body alone. The generated open operation must change.
sed 's/message (prefix old) typed/message typed (prefix old)/' mobile_text.soma > edited.soma
mv edited.soma mobile_text.soma
"$soma" build mobile_text.soma -o plain/mobile_text.vo
grep -Fq '(state.soma_prefix + input)' first/mobile_text.swift
grep -Fq '(input + state.soma_prefix)' plain/mobile_text.swift
sed 's/message typed (prefix old)/String.substring 0 1 typed/' mobile_text.soma > edited.soma
mv edited.soma mobile_text.soma
if "$soma" build mobile_text.soma -o invalid/mobile_text.vo > invalid.log 2>&1; then
    echo 'accepted an unsupported runtime expression' >&2; exit 1
fi
grep -q 'unsupported runtime expression' invalid.log
test ! -f invalid/mobile_text.swift
cp "$root/examples/example_files/mobile_feed/mobile_feed.soma" .
"$soma" build mobile_feed.soma -o first/mobile_feed.vo
"$soma" build mobile_feed.soma -o second/mobile_feed.vo
cmp first/mobile_feed.swift second/mobile_feed.swift
cp "$root/examples/example_files/mobile_catalog/mobile_catalog.soma" .
"$soma" build mobile_catalog.soma -o first/mobile_catalog.vo
"$soma" build mobile_catalog.soma -o second/mobile_catalog.vo
cmp first/mobile_catalog.swift second/mobile_catalog.swift
python3 "$root/dev/mobile-privacy-check.py" "$root" first/mobile_catalog.swift
echo 'SwiftUI lowering checks passed'
