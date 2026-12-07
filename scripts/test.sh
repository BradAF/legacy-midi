#!/bin/zsh
# Runs every automated test: C++ protocol and fixture tests, then the Swift package tests.
# No signing, driver or hardware needed. Hardware tests are separate: Tests/Hardware/README.md.
set -euo pipefail
cd "$(dirname "$0")/.."

echo "== C++ tests (driver code) =="
make -C Tests

echo "\n== Swift tests (app code) =="
swift test --package-path Packages/LegacyMIDICore
