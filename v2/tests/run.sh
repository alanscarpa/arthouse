#!/bin/sh
# Checks the parts of the app that are only sums and words, without Xcode's test runner. Needs only `swiftc`.
set -eu
cd "$(dirname "$0")/.."
out="$(mktemp -d)"
trap 'rm -rf "$out"' EXIT
swiftc -swift-version 5 Arthouse/LogText.swift Arthouse/TrackWords.swift Arthouse/SupportText.swift Arthouse/PhotoFit.swift Arthouse/Catalog.swift Arthouse/Art.swift Arthouse/Shade.swift \
  Arthouse/Taste.swift Arthouse/ArtSearch.swift Arthouse/SetLayout.swift tests/main.swift -o "$out/tests"
"$out/tests" tests/art.json Arthouse/Starter/starter.json
