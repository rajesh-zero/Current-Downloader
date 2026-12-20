#!/bin/bash
set -euo pipefail
swiftc -parse-as-library Sources/Social.swift Tests/Profile.swift -o .build/test-profile
suite=$(uuidgen)
for action in write read cleared; do .build/test-profile "$suite" "$action"; done
