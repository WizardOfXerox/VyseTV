# The Flutter tooling requires that developers have CMake 3.10 or later
# installed. You should not increase this version, as doing so will cause
# the plugin to fail to compile for some customers of the plugin.
cmake_minimum_required(VERSION 3.10)

# Project-level configuration.
set(PROJECT_NAME "vyse_browser")
project(${PROJECT_NAME} LANGUAGES CXX)

# This value is used when generating builds using this plugin, so it must
# not be changed.
set(PLUGIN_NAME "vyse_browser_plugin")

# WebKitGTK for GTK 3, the toolkit Flutter's Linux embedder uses. Only the library below that is
# opened when a page is wanted needs it; built without it, the app has no page to open.
pkg_check_modules(WEBKIT IMPORTED_TARGET webkit2gtk-4.1)

list(APPEND PLUGIN_SOURCES
  "vyse_browser_plugin.cc"
)

# Define the plugin library target. Its name must not be changed (see comment
# on PLUGIN_NAME above).
add_library(${PLUGIN_NAME} SHARED
  ${PLUGIN_SOURCES}
)

# Apply a standard set of build settings that are configured in the
# application-level CMakeLists.txt. This can be removed for plugins that want
# full control over build settings.
apply_standard_settings(${PLUGIN_NAME})

# Symbols are hidden by default to reduce the chance of accidental conflicts
# between plugins. This should not be removed; any symbols that should be
# exported should be explicitly exported with the FLUTTER_PLUGIN_EXPORT macro.
set_target_properties(${PLUGIN_NAME} PROPERTIES
  CXX_VISIBILITY_PRESET hidden)
target_compile_definitions(${PLUGIN_NAME} PRIVATE FLUTTER_PLUGIN_IMPL)

# Source include directories and library dependencies.
target_include_directories(${PLUGIN_NAME} INTERFACE
  "${CMAKE_CURRENT_SOURCE_DIR}/include")
target_link_libraries(${PLUGIN_NAME} PRIVATE flutter)
target_link_libraries(${PLUGIN_NAME} PRIVATE PkgConfig::GTK ${CMAKE_DL_LIBS})

# List of absolute paths to libraries that should be bundled with the plugin.
# This list could contain prebuilt libraries, or libraries created by an
# external build triggered from this build file.
set(vyse_browser_bundled_libraries "")
if(WEBKIT_FOUND)
  add_library(vyse_browser_webkit MODULE "webkit.cc" "messages.g.cc" "page.cc")
  apply_standard_settings(vyse_browser_webkit)
  set_target_properties(vyse_browser_webkit PROPERTIES CXX_VISIBILITY_PRESET hidden)
  target_link_libraries(vyse_browser_webkit PRIVATE flutter PkgConfig::GTK PkgConfig::WEBKIT)
  add_dependencies(${PLUGIN_NAME} vyse_browser_webkit)
  set(vyse_browser_bundled_libraries "$<TARGET_FILE:vyse_browser_webkit>")
else()
  message(STATUS "vyse_browser: webkit2gtk-4.1 isn't there, so this build opens no pages")
endif()
set(vyse_browser_bundled_libraries "${vyse_browser_bundled_libraries}" PARENT_SCOPE)
