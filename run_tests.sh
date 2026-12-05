#!/bin/sh
# Runs the Swift tests, building outside iCloud Drive in ~/Developer/Builds/Monsters/.build.
cd "$(dirname "$0")" || exit 1
exec swift test --scratch-path "${MONSTERS_BUILD_DIR:-$HOME/Developer/Builds/Monsters}/.build" "$@"
