cmake_minimum_required(VERSION 3.14)
project(gstreamer_flutter LANGUAGES CXX)
set(PLUGIN_NAME gstreamer_flutter_plugin)
file(TO_CMAKE_PATH "$ENV{GSTREAMER_1_0_ROOT_MSVC_X86_64}" GST_ROOT)
if(NOT EXISTS "${GST_ROOT}/include/gstreamer-1.0/gst/codecparsers/gsth264parser.h"
    OR NOT EXISTS "${GST_ROOT}/lib/gstcodecparsers-1.0.lib")
  message(FATAL_ERROR "Set GSTREAMER_1_0_ROOT_MSVC_X86_64 to the MSVC runtime + development SDK.")
endif()
add_library(${PLUGIN_NAME} SHARED plugin.cpp ../native/player.cc)
target_include_directories(${PLUGIN_NAME} PUBLIC include)
target_link_libraries(${PLUGIN_NAME} PRIVATE flutter flutter_wrapper_plugin)

# Inspect the mapped pixels without adding a pixel-reading API to the app.
# Only the Windows playback test builds this executable.
add_executable(gstreamer_color_test EXCLUDE_FROM_ALL
  ../test/native/color_range_test.cc ../native/player.cc)
set_target_properties(gstreamer_color_test PROPERTIES
  RUNTIME_OUTPUT_DIRECTORY "${CMAKE_BINARY_DIR}/native-tests")
foreach(target IN ITEMS ${PLUGIN_NAME} gstreamer_color_test)
  apply_standard_settings(${target})
  target_include_directories(${target} PRIVATE ../native)
  target_include_directories(${target} SYSTEM PRIVATE
    "${GST_ROOT}/include/gstreamer-1.0" "${GST_ROOT}/include/glib-2.0"
    "${GST_ROOT}/lib/glib-2.0/include")
  target_link_directories(${target} PRIVATE "${GST_ROOT}/lib")
  target_link_libraries(${target} PRIVATE gstapp-1.0 gstvideo-1.0
    gstcodecparsers-1.0 gstreamer-1.0 gobject-2.0 glib-2.0)
endforeach()
set(gstreamer_flutter_bundled_libraries "" PARENT_SCOPE)
