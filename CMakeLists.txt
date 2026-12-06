cmake_minimum_required(VERSION 3.20)
project(recur VERSION 0.1.0 LANGUAGES C CXX)

set(CMAKE_C_STANDARD 11)
set(CMAKE_C_STANDARD_REQUIRED ON)
set(CMAKE_CXX_STANDARD 17)
set(CMAKE_CXX_STANDARD_REQUIRED ON)
if(NOT CMAKE_BUILD_TYPE)
  set(CMAKE_BUILD_TYPE Release)
endif()
if(APPLE)
  set(CMAKE_OSX_DEPLOYMENT_TARGET "12.0" CACHE STRING "")
endif()

option(RECUR_BUILD_PLUGIN "Build the OBS plugin (needs deps/obs-studio headers + OBS.app)" ON)
# The Qt control dock: the only place the knobs live. Needs Qt 6 headers matching OBS's own Qt
# (macOS: deps/qt6 from tools/fetch-deps.sh; Windows: QT_DIR, an obs-deps windows-deps-qt6 tree).
option(RECUR_BUILD_DOCK "Build the Qt dock into the OBS plugin" ON)

file(GLOB RC_CORE_SRC CONFIGURE_DEPENDS "${CMAKE_SOURCE_DIR}/src/core/*.c")
add_library(rc_core STATIC ${RC_CORE_SRC})
target_include_directories(rc_core PUBLIC src)
set_target_properties(rc_core PROPERTIES POSITION_INDEPENDENT_CODE ON)
if(MSVC)
  # C4013: implicit function declaration — an error everywhere else, only a warning in MSVC C
  target_compile_options(rc_core PRIVATE /W3 /we4013)
  target_compile_definitions(rc_core PUBLIC _CRT_SECURE_NO_WARNINGS _USE_MATH_DEFINES)
else()
  target_compile_options(rc_core PRIVATE -Wall -Wextra -Wno-unused-parameter -Wno-missing-field-initializers)
  target_link_libraries(rc_core PUBLIC m)
endif()
find_package(Threads REQUIRED)
target_link_libraries(rc_core PUBLIC Threads::Threads)

enable_testing()
# rc_test(<name>): tests/test_<name>.c -> rc_<name>_tests, registered with ctest.
function(rc_test name)
  add_executable(rc_${name}_tests tests/test_${name}.c)
  target_link_libraries(rc_${name}_tests PRIVATE rc_core)
  target_include_directories(rc_${name}_tests PRIVATE tests)
  target_compile_definitions(rc_${name}_tests PRIVATE RC_DATA_DIR="${CMAKE_SOURCE_DIR}/data")
  add_test(NAME ${name} COMMAND rc_${name}_tests)
endfunction()

rc_test(str)
rc_test(annot)
rc_test(shim)
rc_test(controls)
rc_test(patch)
rc_test(preset)
rc_test(presetio)
rc_test(lfo)
rc_test(pad)
rc_test(sim)
rc_test(audio)

# rc_obs_module(<target> <data dir> <sources...>): an OBS plugin module linked against rc_core.
# macOS: <target>.plugin bundle with <data dir> in Contents/Resources. Windows: <target>.dll staged as
# build/stage/<target>/{<target>.dll,data} (OBS 33's layout of C:/ProgramData/obs-studio/plugins/<target>).
function(rc_obs_module name datadir)
  add_library(${name} MODULE ${ARGN})
  target_include_directories(${name} PRIVATE "${OBS_SRC}/libobs" "${GEN_INC}" "${CMAKE_SOURCE_DIR}/deps/simde" src)
  if(APPLE)
    target_link_libraries(${name} PRIVATE rc_core "-F${OBS_APP}/Contents/Frameworks" "-framework libobs")
    target_compile_options(${name} PRIVATE -Wall -Wno-unused-parameter -Wno-deprecated-declarations)
    set_target_properties(${name} PROPERTIES
      BUNDLE TRUE
      BUNDLE_EXTENSION plugin
      OUTPUT_NAME ${name}
      MACOSX_BUNDLE_INFO_PLIST "${CMAKE_SOURCE_DIR}/src/obs/Info.plist.in"
      MACOSX_BUNDLE_GUI_IDENTIFIER "wtf.omigod.${name}"
      MACOSX_BUNDLE_BUNDLE_NAME ${name}
      MACOSX_BUNDLE_BUNDLE_VERSION "${PROJECT_VERSION}"
      MACOSX_BUNDLE_SHORT_VERSION_STRING "${PROJECT_VERSION}"
      BUILD_WITH_INSTALL_RPATH TRUE
      INSTALL_RPATH "@executable_path/../Frameworks")
    file(GLOB_RECURSE DATA_FILES RELATIVE "${CMAKE_SOURCE_DIR}/${datadir}" "${CMAKE_SOURCE_DIR}/${datadir}/*")
    foreach(f ${DATA_FILES})
      get_filename_component(d "${f}" DIRECTORY)
      target_sources(${name} PRIVATE "${datadir}/${f}")
      set_source_files_properties("${datadir}/${f}" PROPERTIES MACOSX_PACKAGE_LOCATION "Resources/${d}")
    endforeach()
  else()
    target_include_directories(${name} PRIVATE "${OBS_SRC}/deps/w32-pthreads")
    target_link_libraries(${name} PRIVATE rc_core "${OBS_LIB}" "${PTHREADS_LIB}")
    target_compile_definitions(${name} PRIVATE _CRT_SECURE_NO_WARNINGS)
    target_compile_options(${name} PRIVATE "$<$<COMPILE_LANGUAGE:C>:/W3>" "$<$<COMPILE_LANGUAGE:C>:/we4013>")
    set_target_properties(${name} PROPERTIES OUTPUT_NAME ${name} PREFIX "")
    set(STAGE "${CMAKE_BINARY_DIR}/stage/${name}")
    add_custom_command(TARGET ${name} POST_BUILD
      COMMAND ${CMAKE_COMMAND} -E make_directory "${STAGE}"
      COMMAND ${CMAKE_COMMAND} -E copy "$<TARGET_FILE:${name}>" "${STAGE}/"
      COMMAND ${CMAKE_COMMAND} -E copy_directory "${CMAKE_SOURCE_DIR}/${datadir}" "${STAGE}/data")
  endif()
endfunction()

set(RC_OBS_OK OFF)
if(RECUR_BUILD_PLUGIN AND APPLE)
  set(OBS_SRC "${CMAKE_SOURCE_DIR}/deps/obs-studio" CACHE PATH "obs-studio source (headers)")
  set(OBS_APP "/Applications/OBS.app" CACHE PATH "OBS.app to link against")
  if(EXISTS "${OBS_SRC}/libobs/obs-module.h")
    set(GEN_INC "${CMAKE_BINARY_DIR}/generated")
    file(WRITE "${GEN_INC}/obsconfig.h"
      "#pragma once\n#define OBS_DATA_PATH \"../Resources\"\n#define OBS_PLUGIN_PATH \"../PlugIns\"\n#define OBS_PLUGIN_DESTINATION \"PlugIns\"\n#define OBS_RELEASE_CANDIDATE 0\n#define OBS_BETA 0\n#define OBS_INSTALL_PREFIX \"\"\n")
    set(RC_OBS_OK ON)
  else()
    message(WARNING "deps/obs-studio not found — skipping OBS plugin. Run tools/fetch-deps.sh")
  endif()
endif()

# Windows: build the dll against libobs headers + import libraries for OBS's own dlls
# (tools/make-obs-lib.ps1 makes each from an installed OBS's bin/64bit/<name>.dll):
# OBS_LIB = obs.lib, PTHREADS_LIB = w32-pthreads.lib, FRONTEND_LIB = obs-frontend-api.lib (dock).
if(RECUR_BUILD_PLUGIN AND WIN32)
  set(OBS_SRC "${CMAKE_SOURCE_DIR}/deps/obs-studio" CACHE PATH "obs-studio source (headers)")
  set(OBS_LIB "" CACHE FILEPATH "import library for obs.dll")
  set(PTHREADS_LIB "" CACHE FILEPATH "import library for w32-pthreads.dll")
  set(FRONTEND_LIB "" CACHE FILEPATH "import library for obs-frontend-api.dll")
  set(QT_DIR "" CACHE PATH "obs-deps Qt 6 tree for Windows (include/, lib/Qt6*.lib), the Qt OBS ships")
  if(EXISTS "${OBS_SRC}/libobs/obs-module.h" AND EXISTS "${OBS_LIB}" AND EXISTS "${PTHREADS_LIB}")
    set(GEN_INC "${CMAKE_BINARY_DIR}/generated")
    file(WRITE "${GEN_INC}/obsconfig.h"
      "#pragma once\n#define OBS_DATA_PATH \"../../data\"\n#define OBS_PLUGIN_PATH \"../../obs-plugins/64bit\"\n#define OBS_PLUGIN_DESTINATION \"obs-plugins/64bit\"\n#define OBS_RELEASE_CANDIDATE 0\n#define OBS_BETA 0\n#define OBS_INSTALL_PREFIX \"\"\n")
    set(RC_OBS_OK ON)
  else()
    message(WARNING "Windows plugin needs deps/obs-studio (tools/fetch-deps.sh), -DOBS_LIB=<obs.lib> and "
      "-DPTHREADS_LIB=<w32-pthreads.lib> — skipping plugin")
  endif()
endif()

# rc_use_qt(<target> <Qt modules...>): Qt headers from obs-deps, linked against the Qt that ships inside OBS.
# macOS: deps/qt6/lib/*.framework headers (-iframework), OBS.app's frameworks. Windows: QT_DIR include/ and
# lib/Qt6*.lib import libraries; OBS's own Qt6*.dll load at runtime.
function(rc_use_qt target)
  if(APPLE)
    target_compile_options(${target} PRIVATE "$<$<COMPILE_LANGUAGE:CXX>:-iframework${QT_INC}>"
      "$<$<COMPILE_LANGUAGE:CXX>:-Wall>" "$<$<COMPILE_LANGUAGE:CXX>:-Wno-deprecated-declarations>")
    target_link_libraries(${target} PRIVATE "-F${OBS_APP}/Contents/Frameworks")
    foreach(m ${ARGN})
      target_link_libraries(${target} PRIVATE "-framework Qt${m}")
    endforeach()
  else()
    target_include_directories(${target} PRIVATE "${QT_DIR}/include")
    foreach(m ${ARGN})
      target_include_directories(${target} PRIVATE "${QT_DIR}/include/Qt${m}")
      target_link_libraries(${target} PRIVATE "${QT_DIR}/lib/Qt6${m}.lib")
    endforeach()
    # Qt 6 needs a conforming __cplusplus and standard two-phase lookup; UTF-8 for the dock's symbols
    target_compile_options(${target} PRIVATE "$<$<COMPILE_LANGUAGE:CXX>:/Zc:__cplusplus>"
      "$<$<COMPILE_LANGUAGE:CXX>:/permissive->" "$<$<COMPILE_LANGUAGE:CXX>:/EHsc>" "$<$<COMPILE_LANGUAGE:CXX>:/utf-8>")
    target_compile_definitions(${target} PRIVATE NOMINMAX _CRT_SECURE_NO_WARNINGS)
  endif()
endfunction()

# rc_qt_tool(<name> <test args or "">  <sources...>): an offscreen Qt test tool (plain Qt, no libobs).
# ctest runs it on Qt's offscreen platform (macOS: OBS.app's plugin; Windows: CI runs it from OBS's bin/64bit).
function(rc_qt_tool name modules)
  add_executable(${name} ${ARGN})
  target_include_directories(${name} PRIVATE src)
  rc_use_qt(${name} ${modules})
  if(APPLE)
    target_compile_options(${name} PRIVATE -Wextra)
    target_link_libraries(${name} PRIVATE "-Wl,-rpath,${OBS_APP}/Contents/Frameworks")
  endif()
endfunction()

if(RC_OBS_OK)
  rc_obs_module(recur data src/obs/recur_module.c src/obs/recur_source.c src/obs/recur_presets.c
    src/obs/recur_listen.c)
  if(RECUR_BUILD_DOCK)
    set(RC_QT_OK OFF)
    if(APPLE)
      set(QT_INC "${CMAKE_SOURCE_DIR}/deps/qt6/lib" CACHE PATH "Qt 6 framework headers (tools/fetch-deps.sh)")
      set(FRONTEND_LIB "${OBS_APP}/Contents/Frameworks/obs-frontend-api.dylib")
      if(EXISTS "${QT_INC}/QtWidgets.framework/Headers" AND EXISTS "${OBS_SRC}/frontend/api/obs-frontend-api.h")
        set(RC_QT_OK ON)
      endif()
    elseif(EXISTS "${QT_DIR}/lib/Qt6Widgets.lib" AND EXISTS "${QT_DIR}/include/QtWidgets"
           AND EXISTS "${FRONTEND_LIB}" AND EXISTS "${OBS_SRC}/frontend/api/obs-frontend-api.h")
      set(RC_QT_OK ON)
    endif()
    if(NOT RC_QT_OK)
      # the dock is the only place the knobs live: a plugin without it cannot be played
      message(FATAL_ERROR "The Recur dock needs Qt 6 headers (macOS: ${QT_INC}/QtWidgets.framework from "
        "tools/fetch-deps.sh; Windows: -DQT_DIR=<obs-deps windows qt6 tree>), the obs-frontend-api header "
        "(${OBS_SRC}/frontend/api) and on Windows -DFRONTEND_LIB=<obs-frontend-api.lib>. Configure with "
        "-DRECUR_BUILD_DOCK=OFF to build a plugin without the dock (no knobs).")
    endif()
    file(GLOB RC_DOCK_SRC CONFIGURE_DEPENDS "${CMAKE_SOURCE_DIR}/src/dock/*.cpp")
    target_sources(recur PRIVATE ${RC_DOCK_SRC})
    target_compile_definitions(recur PRIVATE RECUR_DOCK=1)
    target_include_directories(recur PRIVATE "${OBS_SRC}/frontend/api")
    rc_use_qt(recur Core Gui Widgets)
    target_link_libraries(recur PRIVATE "${FRONTEND_LIB}")
    if(APPLE)
      set(RC_QPA "QT_QPA_PLATFORM=offscreen;QT_QPA_PLATFORM_PLUGIN_PATH=${OBS_APP}/Contents/PlugIns/platforms")
    else()
      set(RC_QPA "QT_QPA_PLATFORM=offscreen")
    endif()
    # dock_preview: the panel from canned recur_state JSON, offscreen -> PNGs + synthetic input checks
    rc_qt_tool(dock_preview "Core;Gui;Widgets" tools/dock_preview.cpp src/dock/rc_panel.cpp src/dock/rc_handheld.cpp
      src/dock/rc_knob.cpp src/dock/rc_pixel.cpp)
    target_link_libraries(dock_preview PRIVATE rc_core)
    # code_preview: the code editor widget offscreen (typing, echo-safe sync, errors, highlighting) -> PNGs
    rc_qt_tool(code_preview "Core;Gui;Widgets" tools/code_preview.cpp src/dock/rc_code.cpp)
    # pixel_test: the pixel kit (palette, bitmap fonts, sprites, integer scale) and the panel's animation
    # economy (LFO routes); writes pixel_test_png/fonts.png
    rc_qt_tool(pixel_test "Core;Gui;Widgets" tools/pixel_test.cpp src/dock/rc_panel.cpp src/dock/rc_handheld.cpp
      src/dock/rc_knob.cpp src/dock/rc_pixel.cpp)
    target_link_libraries(pixel_test PRIVATE rc_core)
    # Windows: the tools need OBS's Qt dlls beside them (CI runs them from OBS's bin/64bit), so ctest skips them
    if(APPLE)
      add_test(NAME dock_preview COMMAND dock_preview "${CMAKE_SOURCE_DIR}/tools/dock_fixtures" "${CMAKE_BINARY_DIR}/dock_preview_png")
      add_test(NAME code_preview COMMAND code_preview "${CMAKE_SOURCE_DIR}/data/patches/cells.glsl" "${CMAKE_BINARY_DIR}/code_preview_png")
      add_test(NAME pixel_test COMMAND pixel_test "${CMAKE_BINARY_DIR}/pixel_test_png" "${CMAKE_SOURCE_DIR}/tools/dock_fixtures")
      set_tests_properties(dock_preview code_preview pixel_test PROPERTIES ENVIRONMENT "${RC_QPA}")
    endif()
  endif()
endif()

# Game controller: SDL3 (gamepad/joystick/HIDAPI only), linked statically into the plugin. macOS: deps/sdl3
# from tools/fetch-deps.sh; Windows: -DSDL3_DIR=<sdl3 install>/cmake (CI builds it). Without it there is no pad.
option(RECUR_GAMEPAD "Game controller support (static SDL3)" ON)
set(RC_SDL_OK OFF)
if(RECUR_GAMEPAD)
  # an explicit -DSDL3_DIR wins over the search path
  find_package(SDL3 CONFIG COMPONENTS SDL3-static PATHS "${CMAKE_SOURCE_DIR}/deps/sdl3" NO_DEFAULT_PATH)
  if(SDL3_FOUND AND TARGET SDL3::SDL3-static)
    set(RC_SDL_OK ON)
    message(STATUS "Recur: game controller on (SDL ${SDL3_VERSION}, static)")
  else()
    message(STATUS "Recur: SDL3 not found (run tools/fetch-deps.sh, or -DSDL3_DIR=...) — building without game controller")
  endif()
else()
  message(STATUS "Recur: game controller off (RECUR_GAMEPAD=OFF)")
endif()
if(RC_SDL_OK)
  if(TARGET recur AND RECUR_BUILD_DOCK)
    # the pad glue lives in src/dock/ (compiled into the plugin)
    target_compile_definitions(recur PRIVATE RECUR_HAVE_SDL=1)
    target_link_libraries(recur PRIVATE SDL3::SDL3-static)
  endif()
  # pad_probe: prints the pads SDL sees and their button/axis events (diagnostics, no OBS)
  add_executable(pad_probe tools/pad_probe.c)
  target_link_libraries(pad_probe PRIVATE SDL3::SDL3-static)
endif()

# headless OBS test: loads the source into the real libobs with a throwaway config and renders frames
if(TARGET recur)
  add_executable(recur_host_test tools/recur_host_test.c)
  target_include_directories(recur_host_test PRIVATE "${OBS_SRC}/libobs" "${GEN_INC}" "${CMAKE_SOURCE_DIR}/deps/simde")
  if(APPLE)
    target_link_libraries(recur_host_test PRIVATE "-F${OBS_APP}/Contents/Frameworks" "-framework libobs" "-Wl,-rpath,${OBS_APP}/Contents/Frameworks")
    target_compile_options(recur_host_test PRIVATE -Wno-deprecated-declarations)
  else()
    target_include_directories(recur_host_test PRIVATE "${OBS_SRC}/deps/w32-pthreads")
    target_link_libraries(recur_host_test PRIVATE "${OBS_LIB}" "${PTHREADS_LIB}")
    target_compile_definitions(recur_host_test PRIVATE _CRT_SECURE_NO_WARNINGS)
  endif()
  target_compile_definitions(recur_host_test PRIVATE RECUR_FIXTURES="${CMAKE_SOURCE_DIR}/tools/sim_fixtures")
  add_dependencies(recur_host_test recur)
endif()
