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
# The Qt control dock (macOS only this round). Needs deps/qt6 headers (tools/fetch-deps.sh) matching OBS.app's Qt.
set(_dock_default OFF)
if(APPLE)
  set(_dock_default ON)
endif()
option(RECUR_BUILD_DOCK "Build the Qt dock into the OBS plugin" ${_dock_default})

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

# rc_obs_module(<target> <data dir> <sources...>): an OBS plugin module linked against rc_core.
# macOS: <target>.plugin bundle with <data dir> in Contents/Resources. Windows: <target>.dll staged as
# build/stage/<target>/{bin/64bit,data} (the layout of C:/ProgramData/obs-studio/plugins/<target>).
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
    target_link_libraries(${name} PRIVATE rc_core "${OBS_LIB}")
    target_compile_definitions(${name} PRIVATE _CRT_SECURE_NO_WARNINGS)
    target_compile_options(${name} PRIVATE /W3 /we4013)
    set_target_properties(${name} PROPERTIES OUTPUT_NAME ${name} PREFIX "")
    set(STAGE "${CMAKE_BINARY_DIR}/stage/${name}")
    add_custom_command(TARGET ${name} POST_BUILD
      COMMAND ${CMAKE_COMMAND} -E make_directory "${STAGE}/bin/64bit"
      COMMAND ${CMAKE_COMMAND} -E copy "$<TARGET_FILE:${name}>" "${STAGE}/bin/64bit/"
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

# Windows: build the dlls against libobs headers + an import library for OBS's obs.dll.
# OBS_LIB: path to obs.lib (tools/make-obs-lib.ps1 makes one from an installed OBS's obs.dll).
if(RECUR_BUILD_PLUGIN AND WIN32)
  set(OBS_SRC "${CMAKE_SOURCE_DIR}/deps/obs-studio" CACHE PATH "obs-studio source (headers)")
  set(OBS_LIB "" CACHE FILEPATH "import library for obs.dll")
  if(EXISTS "${OBS_SRC}/libobs/obs-module.h" AND EXISTS "${OBS_LIB}")
    set(GEN_INC "${CMAKE_BINARY_DIR}/generated")
    file(WRITE "${GEN_INC}/obsconfig.h"
      "#pragma once\n#define OBS_DATA_PATH \"../../data\"\n#define OBS_PLUGIN_PATH \"../../obs-plugins/64bit\"\n#define OBS_PLUGIN_DESTINATION \"obs-plugins/64bit\"\n#define OBS_RELEASE_CANDIDATE 0\n#define OBS_BETA 0\n#define OBS_INSTALL_PREFIX \"\"\n")
    set(RC_OBS_OK ON)
  else()
    message(WARNING "Windows plugin needs deps/obs-studio (tools/fetch-deps.sh) and -DOBS_LIB=<obs.lib> — skipping plugin")
  endif()
endif()

if(RC_OBS_OK)
  rc_obs_module(recur data src/obs/recur_module.c src/obs/recur_source.c src/obs/recur_presets.c)
  if(RECUR_BUILD_DOCK AND APPLE)
    set(QT_INC "${CMAKE_SOURCE_DIR}/deps/qt6/lib" CACHE PATH "Qt 6 framework headers (tools/fetch-deps.sh)")
    if(EXISTS "${QT_INC}/QtWidgets.framework/Headers" AND EXISTS "${OBS_SRC}/frontend/api/obs-frontend-api.h")
      file(GLOB RC_DOCK_SRC CONFIGURE_DEPENDS "${CMAKE_SOURCE_DIR}/src/dock/*.cpp")
      target_sources(recur PRIVATE ${RC_DOCK_SRC})
      target_compile_definitions(recur PRIVATE RECUR_DOCK=1)
      target_include_directories(recur PRIVATE "${OBS_SRC}/frontend/api")
      # headers only from deps/qt6 (-iframework); the link is against OBS.app's own Qt frameworks
      target_compile_options(recur PRIVATE "$<$<COMPILE_LANGUAGE:CXX>:-iframework${QT_INC}>"
        "$<$<COMPILE_LANGUAGE:CXX>:-Wall>" "$<$<COMPILE_LANGUAGE:CXX>:-Wno-deprecated-declarations>")
      target_link_libraries(recur PRIVATE
        "-framework QtCore" "-framework QtGui" "-framework QtWidgets"
        "${OBS_APP}/Contents/Frameworks/obs-frontend-api.dylib")
      # dock_preview: the panel from canned recur_state JSON, offscreen -> PNGs + synthetic input checks.
      # Plain Qt (no libobs); not installed. ctest runs it on Qt's offscreen platform from OBS.app.
      add_executable(dock_preview tools/dock_preview.cpp src/dock/rc_panel.cpp src/dock/rc_handheld.cpp src/dock/rc_knob.cpp
        src/dock/rc_pixel.cpp)
      target_include_directories(dock_preview PRIVATE src)
      target_compile_options(dock_preview PRIVATE "-iframework${QT_INC}" -Wall -Wextra -Wno-deprecated-declarations)
      target_link_libraries(dock_preview PRIVATE "-F${OBS_APP}/Contents/Frameworks"
        "-framework QtCore" "-framework QtGui" "-framework QtWidgets" "-Wl,-rpath,${OBS_APP}/Contents/Frameworks")
      add_test(NAME dock_preview COMMAND dock_preview "${CMAKE_SOURCE_DIR}/tools/dock_fixtures" "${CMAKE_BINARY_DIR}/dock_preview_png")
      set_tests_properties(dock_preview PROPERTIES ENVIRONMENT
        "QT_QPA_PLATFORM=offscreen;QT_QPA_PLATFORM_PLUGIN_PATH=${OBS_APP}/Contents/PlugIns/platforms")
      # code_preview: the code editor widget offscreen (typing, echo-safe sync, errors, highlighting) -> PNGs.
      add_executable(code_preview tools/code_preview.cpp src/dock/rc_code.cpp)
      target_include_directories(code_preview PRIVATE src)
      target_compile_options(code_preview PRIVATE "-iframework${QT_INC}" -Wall -Wextra -Wno-deprecated-declarations)
      target_link_libraries(code_preview PRIVATE "-F${OBS_APP}/Contents/Frameworks"
        "-framework QtCore" "-framework QtGui" "-framework QtWidgets" "-Wl,-rpath,${OBS_APP}/Contents/Frameworks")
      add_test(NAME code_preview COMMAND code_preview "${CMAKE_SOURCE_DIR}/data/patches/cells.glsl" "${CMAKE_BINARY_DIR}/code_preview_png")
      set_tests_properties(code_preview PROPERTIES ENVIRONMENT
        "QT_QPA_PLATFORM=offscreen;QT_QPA_PLATFORM_PLUGIN_PATH=${OBS_APP}/Contents/PlugIns/platforms")
      # pixel_test: the pixel kit (palette, bitmap fonts, sprites, integer scale); writes pixel_test_png/fonts.png
      add_executable(pixel_test tools/pixel_test.cpp src/dock/rc_pixel.cpp)
      target_include_directories(pixel_test PRIVATE src)
      target_compile_options(pixel_test PRIVATE "-iframework${QT_INC}" -Wall -Wextra -Wno-deprecated-declarations)
      target_link_libraries(pixel_test PRIVATE "-F${OBS_APP}/Contents/Frameworks"
        "-framework QtCore" "-framework QtGui" "-Wl,-rpath,${OBS_APP}/Contents/Frameworks")
      add_test(NAME pixel_test COMMAND pixel_test "${CMAKE_BINARY_DIR}/pixel_test_png")
      set_tests_properties(pixel_test PROPERTIES ENVIRONMENT
        "QT_QPA_PLATFORM=offscreen;QT_QPA_PLATFORM_PLUGIN_PATH=${OBS_APP}/Contents/PlugIns/platforms")
    else()
      # the dock is the only place the knobs live: a plugin without it cannot be played
      message(FATAL_ERROR "The Recur dock needs Qt 6 headers (${QT_INC}/QtWidgets.framework) and the "
        "obs-frontend-api header (${OBS_SRC}/frontend/api). Run tools/fetch-deps.sh, or configure with "
        "-DRECUR_BUILD_DOCK=OFF to build a plugin without the dock (no knobs).")
    endif()
  endif()
endif()

# headless OBS test: loads the source into the real libobs with a throwaway config and renders frames
if(TARGET recur)
  add_executable(recur_host_test tools/recur_host_test.c)
  target_include_directories(recur_host_test PRIVATE "${OBS_SRC}/libobs" "${GEN_INC}" "${CMAKE_SOURCE_DIR}/deps/simde")
  if(APPLE)
    target_link_libraries(recur_host_test PRIVATE "-F${OBS_APP}/Contents/Frameworks" "-framework libobs" "-Wl,-rpath,${OBS_APP}/Contents/Frameworks")
    target_compile_options(recur_host_test PRIVATE -Wno-deprecated-declarations)
  else()
    target_link_libraries(recur_host_test PRIVATE "${OBS_LIB}")
    target_compile_definitions(recur_host_test PRIVATE _CRT_SECURE_NO_WARNINGS)
  endif()
  add_dependencies(recur_host_test recur)
endif()
