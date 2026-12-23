cmake_minimum_required(VERSION 3.15)
project(pam_rife LANGUAGES C CXX RC)

# The filter loads just this DLL. Keep ncnn, glslang and the matching pair
# of model resources together so an update cannot mix two model versions.
set(CMAKE_MSVC_RUNTIME_LIBRARY MultiThreaded)
set(CMAKE_POLICY_VERSION_MINIMUM 3.10)
set(NCNN_VERSION 20261020)
set(NCNN_VULKAN ON CACHE BOOL "")
set(NCNN_SIMPLEVK ON CACHE BOOL "")
set(NCNN_BUILD_WITH_STATIC_CRT ON CACHE BOOL "")
foreach(option BUILD_TOOLS BUILD_EXAMPLES BUILD_BENCHMARK INSTALL_SDK
               OPENMP RUNTIME_CPU AVX C_API INT8 BF16)
  set(NCNN_${option} OFF CACHE BOOL "")
endforeach()
if(MSVC)
  add_compile_options("$<$<COMPILE_LANGUAGE:CXX>:/MP8>")
endif()
add_subdirectory("${NCNN_SOURCE}" ncnn EXCLUDE_FROM_ALL)

configure_file(model.rc.in model.rc @ONLY)
add_library(pam_rife SHARED pam_rife.cpp "${CMAKE_CURRENT_BINARY_DIR}/model.rc")
target_compile_features(pam_rife PRIVATE cxx_std_17)
target_compile_definitions(pam_rife PRIVATE PAM_RIFE_BUILD NOMINMAX)
target_link_libraries(pam_rife PRIVATE ncnn)
install(TARGETS pam_rife RUNTIME DESTINATION bin)
