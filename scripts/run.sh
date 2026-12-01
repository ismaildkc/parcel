#!/bin/zsh
# Build, quit the running Parcel, open the new build.
# Usage: scripts/run.sh            (Debug)
#        scripts/run.sh Release    (Release build, for performance checks)
set -e
cd "$(dirname "$0")/.."
CONFIG="${1:-Debug}"
xcodebuild -project Parcel.xcodeproj -scheme Parcel -configuration "$CONFIG" build 2>&1 | grep -E "error:|\*\* BUILD" || true
test -d "build/$CONFIG/Parcel.app" || { echo "build failed"; exit 1; }
pkill -x Parcel 2>/dev/null || true
sleep 0.5
open "build/$CONFIG/Parcel.app"
echo "Parcel ($CONFIG) launched."
