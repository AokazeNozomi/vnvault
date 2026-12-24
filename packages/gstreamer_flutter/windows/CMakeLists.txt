cmake_minimum_required(VERSION 3.14)
project(gstreamer_flutter LANGUAGES CXX)
set(PLUGIN_NAME gstreamer_flutter_plugin)
file(TO_CMAKE_PATH "$ENV{GSTREAMER_1_0_ROOT_MSVC_X86_64}" GST_ROOT)
if(NOT EXISTS "${GST_ROOT}/include/gstreamer-1.0/gst/gst.h")
  message(FATAL_ERROR "Set GSTREAMER_1_0_ROOT_MSVC_X86_64 to the MSVC runtime + development SDK.")
endif()
add_library(${PLUGIN_NAME} SHARED plugin.cpp ../native/player.cc)
apply_standard_settings(${PLUGIN_NAME})
target_include_directories(${PLUGIN_NAME} PUBLIC include PRIVATE ../native)
target_include_directories(${PLUGIN_NAME} SYSTEM PRIVATE
  "${GST_ROOT}/include/gstreamer-1.0" "${GST_ROOT}/include/glib-2.0"
  "${GST_ROOT}/lib/glib-2.0/include")
target_link_directories(${PLUGIN_NAME} PRIVATE "${GST_ROOT}/lib")
target_link_libraries(${PLUGIN_NAME} PRIVATE flutter flutter_wrapper_plugin
  gstapp-1.0 gstvideo-1.0 gstreamer-1.0 gobject-2.0 glib-2.0)
set(gstreamer_flutter_bundled_libraries "" PARENT_SCOPE)
