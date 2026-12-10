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

# Use libmpv with direct D3D11VA-to-ANGLE interop. Copying decoded frames back
# to system memory stalls 4K60 previews when resuming at double speed.
include(FetchContent)
FetchContent_Declare(preview_libmpv
  URL https://github.com/immuch360/libmpv-builds/releases/download/libmpv-windows-20261110-1/mpv-dev-x86_64-20261110-git-0b7ed67.7z
  URL_HASH SHA256=f97a1e31c697ad4f4eb15c51d2d451154268c31a39dae1085418debc2e918da4
)
FetchContent_MakeAvailable(preview_libmpv)
list(FILTER PLUGIN_BUNDLED_LIBRARIES EXCLUDE REGEX "/libmpv-2[.]dll$")
list(APPEND PLUGIN_BUNDLED_LIBRARIES "${preview_libmpv_SOURCE_DIR}/libmpv-2.dll")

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

install(FILES "${FLUTTER_ICU_DATA_FILE}" DESTINATION "${INSTALL_BUNDLE_DATA_DIR}"
  COMPONENT Runtime)

install(FILES "${FLUTTER_LIBRARY}" DESTINATION "${INSTALL_BUNDLE_LIB_DIR}"
  COMPONENT Runtime)

if(PLUGIN_BUNDLED_LIBRARIES)
  install(FILES "${PLUGIN_BUNDLED_LIBRARIES}"
    DESTINATION "${INSTALL_BUNDLE_LIB_DIR}"
    COMPONENT Runtime)
endif()

install(FILES "${preview_libmpv_SOURCE_DIR}/BUILDINFO.txt"
    "${CMAKE_CURRENT_SOURCE_DIR}/mpv-notice.txt"
  DESTINATION "${INSTALL_BUNDLE_LIB_DIR}/licenses/libmpv" COMPONENT Runtime)
install(DIRECTORY "${preview_libmpv_SOURCE_DIR}/licenses/"
  DESTINATION "${INSTALL_BUNDLE_LIB_DIR}/licenses/libmpv" COMPONENT Runtime)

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
