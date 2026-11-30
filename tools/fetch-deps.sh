#!/bin/sh
# Fetch build-time headers for the OBS plugin into deps/ (not committed).
# OBS_VERSION should match the OBS you run (OBS.app > About).
set -e
cd "$(dirname "$0")/.."
OBS_VERSION="${OBS_VERSION:-33.0.1}"
mkdir -p deps
if [ ! -d deps/obs-studio ]; then
  git clone -q --depth 1 --branch "$OBS_VERSION" --filter=blob:none --sparse https://github.com/obsproject/obs-studio.git deps/obs-studio
  git -C deps/obs-studio sparse-checkout set libobs cmake frontend/api deps/w32-pthreads
fi
[ -d deps/simde ] || git clone -q --depth 1 --branch v0.8.2 https://github.com/simd-everywhere/simde.git deps/simde
# obs-frontend-api headers (added after first fetch: extend an existing sparse checkout)
if [ ! -f deps/obs-studio/frontend/api/obs-frontend-api.h ]; then
  if ! git -C deps/obs-studio sparse-checkout add frontend/api; then
    echo "error: could not add frontend/api to deps/obs-studio (delete deps/obs-studio and rerun)" >&2
    exit 1
  fi
fi
if [ ! -f deps/obs-studio/frontend/api/obs-frontend-api.h ]; then
  echo "error: deps/obs-studio lacks frontend/api/obs-frontend-api.h (delete deps/obs-studio and rerun)" >&2
  exit 1
fi
# pthread.h for Windows (libobs's util/threading.h includes it; OBS ships w32-pthreads.dll)
if [ ! -f deps/obs-studio/deps/w32-pthreads/pthread.h ]; then
  if ! git -C deps/obs-studio sparse-checkout add deps/w32-pthreads; then
    echo "error: could not add deps/w32-pthreads to deps/obs-studio (delete deps/obs-studio and rerun)" >&2
    exit 1
  fi
fi
# Qt 6 headers for the dock (macOS; Windows CI downloads windows-deps-qt6 itself). MUST match the major.minor of OBS.app's bundled Qt (OBS 33.0.1 ships 6.11.1);
# the obs-deps qt6 build below is Qt 6.11.1. Only headers are used: the dock links OBS.app's own frameworks.
QT_DEPS_TAG="${QT_DEPS_TAG:-2026-06-25}"
if [ "$(uname)" = "Darwin" ] && [ ! -d deps/qt6/lib/QtCore.framework ]; then
  QT_URL="https://github.com/obsproject/obs-deps/releases/download/$QT_DEPS_TAG/macos-deps-qt6-$QT_DEPS_TAG-arm64.tar.xz"
  QT_TMP="$(mktemp -d)"
  trap 'rm -rf "$QT_TMP"' EXIT
  rm -rf deps/qt6
  if ! curl -fSL --retry 2 -o "$QT_TMP/qt6.tar.xz" "$QT_URL"; then
    echo "error: could not download Qt headers from $QT_URL (check QT_DEPS_TAG=$QT_DEPS_TAG)" >&2
    exit 1
  fi
  mkdir -p "$QT_TMP/x"
  if ! tar -xJf "$QT_TMP/qt6.tar.xz" -C "$QT_TMP/x" || [ ! -d "$QT_TMP/x/lib/QtCore.framework" ]; then
    echo "error: downloaded Qt archive is invalid or lacks lib/QtCore.framework ($QT_URL)" >&2
    exit 1
  fi
  mv "$QT_TMP/x" deps/qt6
fi
echo "deps ready (obs-studio $OBS_VERSION headers + frontend api + Qt 6.11.1 headers + simde)"
