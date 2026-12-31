#!/bin/bash
set -eu
cd "$(dirname "$0")/.."
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
swiftc -O -parse-as-library Sources/{PreferenceSync,PhoneInbox,History,HistoryCipher,Queue,MediaInspector,Social,LibrarySnapshot}.swift Tests/LibraryPerformance.swift -o "$tmp/benchmark"
"$tmp/benchmark"
