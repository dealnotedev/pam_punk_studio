# Reuse the existing runner and plugin DLLs. Only the lab's AOT entry changes.
# Run from the repository root after building the Windows release with this SDK.
param([switch]$Effects)
$ErrorActionPreference = 'Stop'
$release = 'build/windows/x64/runner/Release'
$lab = 'build/studio_lab/windows'
$entry = 'tools/studio_lab/editor.dart'
$binary = 'OverlayLab.exe'
if ($Effects) {
  $entry = 'tools/studio_lab/effects_preview.dart'
  $binary = 'EffectsLab.exe'
  $lab = 'build/studio_lab/effects'
}
$cache = Join-Path (Split-Path (Get-Command flutter.bat).Source) 'cache'
$dart = Join-Path $cache 'dart-sdk/bin'
$engine = Join-Path $cache 'artifacts/engine'
$registrant = ([uri](Get-Item -LiteralPath '.dart_tool/flutter_build/dart_plugin_registrant.dart').FullName).AbsoluteUri
if (-not (Test-Path -LiteralPath "$release/ffmpeg/bin/ffmpeg.exe")) {
  throw 'Build the Windows release first.'
}
New-Item -ItemType Directory -Force -Path "$lab/data" | Out-Null
& "$dart/dartaotruntime.exe" "$dart/snapshots/frontend_server_aot.dart.snapshot" `
  --sdk-root "$engine/common/flutter_patched_sdk_product/" --target=flutter `
  --no-print-incremental-dependencies '-Ddart.vm.product=true' '-Ddart.vm.profile=false' `
  --aot --tfa --target-os windows --packages .dart_tool/package_config.json `
  --source $registrant --source package:flutter/src/dart_plugin_registrant.dart `
  "-Dflutter.dart_plugin_registrant=$registrant" --verbosity=error `
  --output-dill "$lab/main.dill" $entry
if ($LASTEXITCODE -ne 0) { throw 'Lab kernel compilation failed.' }
& "$engine/windows-x64-release/gen_snapshot.exe" --snapshot_kind=app-aot-elf `
  "--elf=$lab/data/app.so" --strip "$lab/main.dill"
if ($LASTEXITCODE -ne 0) { throw 'Lab AOT compilation failed.' }
Copy-Item -LiteralPath "$release/pam_punk_studio.exe" -Destination "$lab/$binary"
Copy-Item -LiteralPath "$release/native_assets.json" -Destination $lab -Force
Copy-Item -Path "$release/*.dll" -Destination $lab -Force
Copy-Item -LiteralPath "$release/data/icudtl.dat" -Destination "$lab/data"
Copy-Item -LiteralPath "$release/data/flutter_assets" -Destination "$lab/data" -Recurse -Force
Copy-Item -LiteralPath "$release/ffmpeg" -Destination $lab -Recurse -Force
if (Test-Path -LiteralPath "$release/licenses" -PathType Container) {
  Copy-Item -LiteralPath "$release/licenses" -Destination $lab -Recurse -Force
}
Write-Output "Built $lab/$binary"
