cmake_minimum_required(VERSION 3.14)
project(gstreamer_flutter LANGUAGES CXX)
set(PLUGIN_NAME gstreamer_flutter_plugin)
find_package(PkgConfig REQUIRED)
pkg_check_modules(GST REQUIRED IMPORTED_TARGET gstreamer-1.0>=1.22
  gstreamer-app-1.0 gstreamer-video-1.0 gstreamer-codecparsers-1.0>=1.22)
add_library(${PLUGIN_NAME} SHARED plugin.cc ../native/player.cc)
target_include_directories(${PLUGIN_NAME} PUBLIC include)
target_link_libraries(${PLUGIN_NAME} PRIVATE flutter PkgConfig::GTK)

add_executable(gstreamer_color_test EXCLUDE_FROM_ALL
  ../test/native/color_range_test.cc ../native/player.cc)
set_target_properties(gstreamer_color_test PROPERTIES
  RUNTIME_OUTPUT_DIRECTORY "${CMAKE_BINARY_DIR}/native-tests")
foreach(target IN ITEMS ${PLUGIN_NAME} gstreamer_color_test)
  apply_standard_settings(${target})
  target_include_directories(${target} PRIVATE ../native)
  target_link_libraries(${target} PRIVATE PkgConfig::GST)
endforeach()
set(gstreamer_flutter_bundled_libraries "" PARENT_SCOPE)
