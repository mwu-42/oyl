#!/bin/bash
# Builds Oyl's test harness (Sources/ but App.swift, which is the app's @main, and Tests/) and runs
# one of its modes: Tests/run.sh desktops [a folder for its pictures]. Modes: see Tests/Harness.swift.
# Nothing in it moves windows, posts events, or touches tod's or toyl's real data.
set -e
cd "$(dirname "$0")/.."
out="${TMPDIR:-/tmp}/oyl-tests"
mkdir -p "$out"
swiftc -swift-version 5 -Onone -parse-as-library -target "$(uname -m)-apple-macos14.2" \
    $(ls Sources/*.swift | grep -v '/App.swift') Tests/*.swift -o "$out/run"
"$out/run" "$@"
