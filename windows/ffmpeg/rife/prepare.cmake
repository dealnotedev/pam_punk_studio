# Runs inside prepare-runtime.cmake, using its private work tree and logs.
message(STATUS "Building the RIFE 4.26 Vulkan inference library")
set(ncnn "${work}/ncnn-20261020")
set(glslang_revision "780b6a209132dc74e99458f62ebe5fa7e57c41cf")
set(model "${work}/rife-v4.26")
set(model_repo "styler00dollar/VapourSynth-RIFE-ncnn-Vulkan")
set(model_revision "c3ec6aabc07c8fa37a4f58d7fed9e2ad1fc1b13f")
set(model_path "models/rife-v4.26_ensembleFalse")

unpack("https://codeload.github.com/Tencent/ncnn/tar.gz/refs/tags/20261020"
  "ncnn-20261020.tar.gz" "968d8d8e65ccadc803322f8238736176e0f9c929fcf484895f58a63e6b227127")
# The ncnn source archive omits the contents of its glslang submodule.
unpack("https://codeload.github.com/nihui/glslang/tar.gz/${glslang_revision}"
  "glslang-${glslang_revision}.tar.gz" "9c80e985ae0ea5c7b6a0d59b99de3058ba170fcc0589a913023d12c3473a3617")
file(COPY "${work}/glslang-${glslang_revision}/" DESTINATION "${ncnn}/glslang")

# Download only the selected model, without the other upstream variants.
function(rife_resource repo revision path name sha256)
  set(output "${model}/${name}")
  if(EXISTS "${output}")
    file(SHA256 "${output}" actual)
    if(actual STREQUAL sha256)
      return()
    endif()
  endif()
  file(DOWNLOAD
    "https://api.github.com/repos/${repo}/contents/${path}?ref=${revision}"
    "${output}" TLS_VERIFY ON TIMEOUT 180 EXPECTED_HASH "SHA256=${sha256}"
    HTTPHEADER "Accept: application/vnd.github.raw+json"
    HTTPHEADER "User-Agent: Pam-Punk-Studio")
endfunction()

file(MAKE_DIRECTORY "${model}")
rife_resource("${model_repo}" "${model_revision}" "${model_path}/flownet.param" "flownet.param"
  "79f16c28903f93f8308f0c4c947f8c7e0c17d99a57b85473e5f298dd578d137b")
rife_resource("${model_repo}" "${model_revision}" "${model_path}/flownet.bin" "flownet.bin"
  "94d58e30b75d7c7609cfa6f3bdad524deddd14f5f75e85c36d2f827ef5c64731")
rife_resource("${model_repo}" "${model_revision}" "LICENSE" "rife-ncnn-vulkan.txt"
  "d37437f9a9276c5b5f966a4a314c8b08128b06d3fa5b7b5716b8db489dc4136a")
rife_resource("hzwer/Practical-RIFE" "bbfd2ea90910789a860ea3e2b32a240cd577b75e"
  "LICENSE" "practical-rife.txt"
  "7932fb49341512b959b1744a6d9cbb39e5a1ec89da438a34d0454d5d8df9fecd")

set(bridge "${work}/rife-build")
run("rife-configure.log" "${CMAKE_COMMAND}" -S "${CMAKE_CURRENT_LIST_DIR}" -B "${bridge}"
  -A x64 "-DNCNN_SOURCE:PATH=${ncnn}" "-DMODEL_DIR:PATH=${model}")
run("rife-compile.log" "${CMAKE_COMMAND}" --build "${bridge}"
  --config Release --target pam_rife --parallel 4)
run("rife-install.log" "${CMAKE_COMMAND}" --install "${bridge}"
  --config Release --prefix "${work}/install")

set(notices "${work}/install/licenses/rife")
configure_file("${ncnn}/LICENSE.txt" "${notices}/ncnn.txt" COPYONLY)
configure_file("${ncnn}/glslang/LICENSE.txt" "${notices}/glslang.txt" COPYONLY)
file(COPY "${model}/rife-ncnn-vulkan.txt" "${model}/practical-rife.txt" DESTINATION "${notices}")
