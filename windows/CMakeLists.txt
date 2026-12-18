# Project-level configuration.
cmake_minimum_required(VERSION 3.14)
project(pam_punk_studio LANGUAGES CXX)

# The name of the executable created for the application. Change this to change
# the on-disk name of your application.
set(BINARY_NAME "pam_punk_studio")

# Explicitly opt in to modern CMake behaviors to avoid warnings with recent
# versions of CMake.
cmake_policy(VERSION 3.14...3.25)

# Define build configuration option.
get_property(IS_MULTICONFIG GLOBAL PROPERTY GENERATOR_IS_MULTI_CONFIG)
if(IS_MULTICONFIG)
  set(CMAKE_CONFIGURATION_TYPES "Debug;Profile;Release"
    CACHE STRING "" FORCE)
else()
  if(NOT CMAKE_BUILD_TYPE AND NOT CMAKE_CONFIGURATION_TYPES)
    set(CMAKE_BUILD_TYPE "Debug" CACHE
      STRING "Flutter build mode" FORCE)
    set_property(CACHE CMAKE_BUILD_TYPE PROPERTY STRINGS
      "Debug" "Profile" "Release")
  endif()
endif()
# Define settings for the Profile build mode.
set(CMAKE_EXE_LINKER_FLAGS_PROFILE "${CMAKE_EXE_LINKER_FLAGS_RELEASE}")
set(CMAKE_SHARED_LINKER_FLAGS_PROFILE "${CMAKE_SHARED_LINKER_FLAGS_RELEASE}")
set(CMAKE_C_FLAGS_PROFILE "${CMAKE_C_FLAGS_RELEASE}")
set(CMAKE_CXX_FLAGS_PROFILE "${CMAKE_CXX_FLAGS_RELEASE}")

# Use Unicode for all projects.
add_definitions(-DUNICODE -D_UNICODE)

# Compilation settings that should be applied to most targets.
#
# Be cautious about adding new options here, as plugins use this function by
# default. In most cases, you should add new options to specific targets instead
# of modifying this function.
function(APPLY_STANDARD_SETTINGS TARGET)
  target_compile_features(${TARGET} PUBLIC cxx_std_17)
  target_compile_options(${TARGET} PRIVATE /W4 /WX /wd"4100")
  target_compile_options(${TARGET} PRIVATE /EHsc)
  target_compile_definitions(${TARGET} PRIVATE "_HAS_EXCEPTIONS=0")
  target_compile_definitions(${TARGET} PRIVATE "$<$<CONFIG:Debug>:_DEBUG>")
endfunction()

# Flutter library and tool build rules.
set(FLUTTER_MANAGED_DIR "${CMAKE_CURRENT_SOURCE_DIR}/flutter")
add_subdirectory(${FLUTTER_MANAGED_DIR})

# Application build; see runner/CMakeLists.txt.
add_subdirectory("runner")


# Generated plugin build rules, which manage building the plugins and adding
# them to the application.
include(flutter/generated_plugins.cmake)

# === Installation ===
# Support files are copied into place next to the executable, so that it can
# run in place. This is done instead of making a separate bundle (as on Linux)
# so that building and running from within Visual Studio will work.
set(BUILD_BUNDLE_DIR "$<TARGET_FILE_DIR:${BINARY_NAME}>")
# Make the "install" step default, as it's required to run.
set(CMAKE_VS_INCLUDE_INSTALL_TO_DEFAULT_BUILD 1)
# The cached bundle directory can still refer to a target that was renamed.
if(CMAKE_INSTALL_PREFIX MATCHES "^[$]<TARGET_FILE_DIR:([^>]+)>$")
  set(CACHED_BUNDLE_TARGET "${CMAKE_MATCH_1}")
endif()
if(CMAKE_INSTALL_PREFIX_INITIALIZED_TO_DEFAULT OR
    (DEFINED CACHED_BUNDLE_TARGET AND NOT TARGET "${CACHED_BUNDLE_TARGET}"))
  set(CMAKE_INSTALL_PREFIX "${BUILD_BUNDLE_DIR}" CACHE PATH "..." FORCE)
endif()

set(INSTALL_BUNDLE_DATA_DIR "${CMAKE_INSTALL_PREFIX}/data")
set(INSTALL_BUNDLE_LIB_DIR "${CMAKE_INSTALL_PREFIX}")

install(TARGETS ${BINARY_NAME} RUNTIME DESTINATION "${CMAKE_INSTALL_PREFIX}"
  COMPONENT Runtime)

install(FILES "${CMAKE_CURRENT_SOURCE_DIR}/../packages/pam_punk_webrtc/THIRD_PARTY_NOTICES.md"
  DESTINATION "${INSTALL_BUNDLE_LIB_DIR}/licenses/pam_punk_webrtc" COMPONENT Runtime)

# Build the Windows FFmpeg runtime once per profile and install a clean copy.
# The install directory may still contain an older FFmpeg distribution.
set(FFMPEG_CACHE_DIR "${CMAKE_CURRENT_BINARY_DIR}/ffmpeg-runtime")
install(CODE "
  execute_process(
    COMMAND \"${CMAKE_COMMAND}\" \"-DFFMPEG_CACHE_DIR=${FFMPEG_CACHE_DIR}\"
      -P \"${CMAKE_CURRENT_SOURCE_DIR}/ffmpeg/prepare-runtime.cmake\"
    RESULT_VARIABLE ffmpeg_result)
  if(NOT ffmpeg_result STREQUAL \"0\")
    message(FATAL_ERROR \"Could not prepare the FFmpeg runtime\")
  endif()
  file(REMOVE_RECURSE \"\$ENV{DESTDIR}${INSTALL_BUNDLE_LIB_DIR}/ffmpeg\")
  file(REMOVE_RECURSE
    \"${CMAKE_CURRENT_BINARY_DIR}/_deps/ffmpeg_dist-src\"
    \"${CMAKE_CURRENT_BINARY_DIR}/_deps/ffmpeg_dist-build\"
    \"${CMAKE_CURRENT_BINARY_DIR}/_deps/ffmpeg_dist-subbuild\")
  " COMPONENT Runtime)
install(DIRECTORY "${FFMPEG_CACHE_DIR}/runtime/"
  DESTINATION "${INSTALL_BUNDLE_LIB_DIR}/ffmpeg" COMPONENT Runtime)

# Incremental builds retain files from removed plugins. Only remove the ANGLE
# bundle when its old plugin is present, before installing current plugins.
install(CODE "
  set(bundle \"\$ENV{DESTDIR}${INSTALL_BUNDLE_LIB_DIR}\")
  if(EXISTS \"\${bundle}/media_kit_libs_windows_video_plugin.dll\")
    foreach(dll d3dcompiler_47 libEGL libGLESv2 vk_swiftshader vulkan-1 zlib)
      file(REMOVE \"\${bundle}/\${dll}.dll\")
    endforeach()
  endif()
  file(REMOVE
    \"\${bundle}/media_kit_libs_windows_video_plugin.dll\"
    \"\${bundle}/media_kit_video_plugin.dll\"
    \"\${bundle}/libmpv-2.dll\")
  if(NOT IS_SYMLINK \"\${bundle}/licenses\")
    file(REMOVE_RECURSE \"\${bundle}/licenses/libmpv\")
  endif()
  " COMPONENT Runtime)

install(FILES "${FLUTTER_ICU_DATA_FILE}" DESTINATION "${INSTALL_BUNDLE_DATA_DIR}"
  COMPONENT Runtime)

install(FILES "${FLUTTER_LIBRARY}" DESTINATION "${INSTALL_BUNDLE_LIB_DIR}"
  COMPONENT Runtime)

if(PLUGIN_BUNDLED_LIBRARIES)
  install(FILES "${PLUGIN_BUNDLED_LIBRARIES}"
    DESTINATION "${INSTALL_BUNDLE_LIB_DIR}"
    COMPONENT Runtime)
endif()

# Copy the native assets provided by the build.dart from all packages.
set(NATIVE_ASSETS_DIR "${PROJECT_BUILD_DIR}native_assets/windows/")
install(DIRECTORY "${NATIVE_ASSETS_DIR}"
   DESTINATION "${INSTALL_BUNDLE_LIB_DIR}"
   COMPONENT Runtime)

# Fully re-copy the assets directory on each build to avoid having stale files
# from a previous install.
set(FLUTTER_ASSET_DIR_NAME "flutter_assets")
install(CODE "
  file(REMOVE_RECURSE \"${INSTALL_BUNDLE_DATA_DIR}/${FLUTTER_ASSET_DIR_NAME}\")
  " COMPONENT Runtime)
# Flutter can leave the old icon font in the intermediate asset directory.
install(DIRECTORY "${PROJECT_BUILD_DIR}/${FLUTTER_ASSET_DIR_NAME}"
  DESTINATION "${INSTALL_BUNDLE_DATA_DIR}" COMPONENT Runtime
  PATTERN "fonts/MaterialIcons-Regular.otf" EXCLUDE)

# Install the AOT library on non-Debug builds only.
install(FILES "${AOT_LIBRARY}" DESTINATION "${INSTALL_BUNDLE_DATA_DIR}"
  CONFIGURATIONS Profile;Release
  COMPONENT Runtime)
