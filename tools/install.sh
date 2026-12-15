#!/bin/sh
# Build Recur and install it for the current user (macOS).
# Restart OBS afterwards (Cmd+Q, then reopen), then: Sources > + > Recur.
set -e
cd "$(dirname "$0")/.."
{ [ -d deps/obs-studio ] && [ -d deps/sdl3 ]; } || sh tools/fetch-deps.sh
cmake -S . -B build -DCMAKE_BUILD_TYPE=Release >/dev/null
cmake --build build -j --target recur
# the bundle copies data files but never removes ones deleted from data/ (a cut patch, a renamed preset)
rsync -a --delete data/ build/recur.plugin/Contents/Resources/
DEST="$HOME/Library/Application Support/obs-studio/plugins"
mkdir -p "$DEST"
rm -rf "$DEST/recur.plugin"
cp -R build/recur.plugin "$DEST/"
codesign --force --deep --sign - "$DEST/recur.plugin" >/dev/null 2>&1 || true
echo "installed -> $DEST/recur.plugin  (restart OBS, then Sources > + > Recur)"
