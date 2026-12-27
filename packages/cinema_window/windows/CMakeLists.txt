cmake_minimum_required(VERSION 3.14)
set(PROJECT_NAME "cinema_window")
project(${PROJECT_NAME} LANGUAGES CXX)
set(PLUGIN_NAME "cinema_window_plugin")

add_library(${PLUGIN_NAME} SHARED
  "cinema_window_plugin.cpp"
  "native_fullscreen.h"
  "native_fullscreen_preview.h"
  "native_playback_metrics.h"
  "native_display_modes.h"
  "native_refresh_trial.h"
  "native_tray.h"
  "include/cinema_window/cinema_window_plugin_c_api.h"
)
apply_standard_settings(${PLUGIN_NAME})
set_target_properties(${PLUGIN_NAME} PROPERTIES CXX_VISIBILITY_PRESET hidden)
target_compile_definitions(${PLUGIN_NAME} PRIVATE FLUTTER_PLUGIN_IMPL)
target_include_directories(${PLUGIN_NAME} INTERFACE "${CMAKE_CURRENT_SOURCE_DIR}/include")
target_link_libraries(${PLUGIN_NAME} PRIVATE flutter flutter_wrapper_plugin user32 shell32 comctl32 dwmapi gdi32 pdh)
set(cinema_window_bundled_libraries "" PARENT_SCOPE)

# Build explicitly in CI: exercise the same implementation on a real Win32 HWND.
add_executable(cinema_window_smoke EXCLUDE_FROM_ALL "native_fullscreen_smoke.cpp")
apply_standard_settings(cinema_window_smoke)
target_link_libraries(cinema_window_smoke PRIVATE user32 shell32 comctl32 dwmapi gdi32)
set_target_properties(cinema_window_smoke PROPERTIES
  RUNTIME_OUTPUT_DIRECTORY "${CMAKE_BINARY_DIR}/cinema_window_smoke")
