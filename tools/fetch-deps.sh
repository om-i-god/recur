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
# SDL3 for the game controller (macOS arm64; Windows CI builds the same tag in its own cached step):
# a static library with only the joystick/gamepad/HIDAPI subsystems, linked into the plugin, so nothing
# new to install. Delete deps/sdl3 to rebuild (e.g. after changing SDL_TAG).
SDL_TAG="${SDL_TAG:-release-3.2.30}"
if [ "$(uname)" = "Darwin" ] && [ ! -d deps/sdl3 ]; then
  if [ ! -d deps/SDL3-src ]; then
    git clone -q --depth 1 --branch "$SDL_TAG" https://github.com/libsdl-org/SDL.git deps/SDL3-src
  fi
  # SDL 3.2 on macOS without video has no tray backend (Cocoa's needs video, the dummy skips macOS):
  # let the dummy cover macOS when the Cocoa video driver is off
  sed -i '' 's/^#ifndef SDL_PLATFORM_MACOS$/#if !defined(SDL_PLATFORM_MACOS) || !defined(SDL_VIDEO_DRIVER_COCOA)/' \
    deps/SDL3-src/src/tray/dummy/SDL_tray.c
  rm -rf deps/SDL3-build
  cmake -S deps/SDL3-src -B deps/SDL3-build -DCMAKE_BUILD_TYPE=Release \
    -DCMAKE_OSX_ARCHITECTURES=arm64 -DCMAKE_OSX_DEPLOYMENT_TARGET=12.0 \
    -DCMAKE_INSTALL_PREFIX="$PWD/deps/sdl3-tmp" \
    -DSDL_VIDEO=OFF -DSDL_AUDIO=OFF -DSDL_RENDER=OFF -DSDL_GPU=OFF -DSDL_CAMERA=OFF \
    -DSDL_JOYSTICK=ON -DSDL_HIDAPI=ON -DSDL_HAPTIC=OFF -DSDL_SENSOR=OFF -DSDL_POWER=OFF \
    -DSDL_DIALOG=OFF -DSDL_TEST_LIBRARY=OFF -DSDL_TESTS=OFF -DSDL_SHARED=OFF -DSDL_STATIC=ON >/dev/null
  cmake --build deps/SDL3-build -j4 >/dev/null
  rm -rf deps/sdl3-tmp
  cmake --install deps/SDL3-build >/dev/null
  mv deps/sdl3-tmp deps/sdl3
  rm -rf deps/SDL3-build
fi
echo "deps ready (obs-studio $OBS_VERSION headers + frontend api + Qt 6.11.1 headers + simde + SDL3 $SDL_TAG)"
