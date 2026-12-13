# Developer-only launcher. Do not include this or the backend in Release.zip.
[CmdletBinding()]
param([switch]$Check)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
$project = Split-Path -Parent $PSScriptRoot
$backend = Join-Path $project 'build\tiktok\pam-tiktok.exe'
$studio = Join-Path $project 'build\windows\x64\runner\Profile\pam_punk_studio.exe'
$port = 18080
$base = "http://127.0.0.1:$port"
$state = Join-Path $env:LOCALAPPDATA 'Pam Punk Studio\TikTok Sandbox'
if ($Check) {
    $state = Join-Path ([System.IO.Path]::GetTempPath()) ('pam-tiktok-' + [Guid]::NewGuid().ToString('N'))
}

function Get-StorageKey([string] $Directory) {
    # ConvertFrom-SecureString without a supplied key uses Windows DPAPI.
    $file = Join-Path $Directory 'storage.dpapi'
    if (-not (Test-Path -LiteralPath $file)) {
        $buffer = New-Object byte[] 32
        $rng = [System.Security.Cryptography.RandomNumberGenerator]::Create()
        try { $rng.GetBytes($buffer) } finally { $rng.Dispose() }
        $secret = ConvertTo-SecureString -AsPlainText -Force -String ([Convert]::ToBase64String($buffer))
        $encoded = ConvertFrom-SecureString -SecureString $secret
        [System.IO.File]::WriteAllText($file, $encoded)
    }
    $value = ConvertTo-SecureString -String ([System.IO.File]::ReadAllText($file))
    return [System.Net.NetworkCredential]::new('', $value).Password
}

$worker = $null
try {
    foreach ($binary in @($backend, $studio)) {
        if (-not (Test-Path -LiteralPath $binary -PathType Leaf)) { throw "Missing $binary. See backend/README.md for build instructions." }
    }
    & $backend -check -port $port
    if ($LASTEXITCODE -ne 0) { throw "Backend preflight failed. Check that port $port is available." }
    if ($Check) {
        $key = 'local-check'
        $secret = ConvertTo-SecureString -String 'local-check' -AsPlainText -Force
    } else {
        Write-Host 'Pam Punk Studio | Windows Direct Post - Sandbox only'
        Write-Host 'Use the Client key and Client secret from the Windows Direct Post Sandbox.'
        Write-Host 'They are kept in memory for this run. Keep this window open while testing.'
        $key = (Read-Host -Prompt 'Sandbox client key').Trim()
        $secret = Read-Host -Prompt 'Sandbox client secret (hidden)' -AsSecureString
        if (-not $key -or $secret.Length -eq 0) { throw 'Both Sandbox credentials are required.' }
    }

    New-Item -ItemType Directory -Force -Path $state | Out-Null
    $run = New-Object System.Diagnostics.ProcessStartInfo
    $run.FileName = $backend
    $run.WorkingDirectory = $state
    $run.Arguments = "-port $port -data . -watch-stdin"
    $run.UseShellExecute = $false
    $run.CreateNoWindow = $true
    $run.RedirectStandardInput = $true
    $run.EnvironmentVariables['PAM_STORAGE_KEY'] = Get-StorageKey $state
    $run.EnvironmentVariables['PAM_TIKTOK_AUDITED'] = 'false'
    $run.EnvironmentVariables['TIKTOK_CLIENT_KEY'] = $key
    $run.EnvironmentVariables['TIKTOK_CLIENT_SECRET'] = [System.Net.NetworkCredential]::new('', $secret).Password.Trim()
    $worker = [System.Diagnostics.Process]::Start($run)
    $run.EnvironmentVariables.Clear()
    $secret.Dispose()
    $ready = $false
    for ($i = 0; $i -lt 40; $i++) {
        if ($worker.HasExited) { break }
        try {
            $actual = Invoke-RestMethod -Uri "$base/v1/config" -TimeoutSec 2
            $ready = $actual.client_key -ceq $key -and -not $worker.HasExited
        } catch { $ready = $false }
        if ($ready) { break }
        Start-Sleep -Milliseconds 100
    }
    if (-not $ready) { throw 'The local backend did not start. Close other Sandbox windows and retry.' }
    if ($Check) {
        $status = 0
        try { Invoke-RestMethod -Uri "$base/v1/creator" -TimeoutSec 3 | Out-Null }
        catch { $status = [int]$_.Exception.Response.StatusCode }
        if ($status -ne 401) { throw 'Expected the creator endpoint to require login.' }
        Write-Host 'Sandbox launcher OK. Startup and session checks passed without contacting TikTok.'
    } else {
        Write-Host 'Ready. Open Export, select TikTok and connect your private test account.'
        $app = Start-Process -FilePath $studio -WorkingDirectory (Split-Path -Parent $studio) -PassThru
        $app.WaitForExit()
    }
} finally {
    if ($null -ne $worker) {
        if (-not $worker.HasExited) {
            $worker.StandardInput.Close()
            if (-not $worker.WaitForExit(35000)) {
                $worker.Kill()
                $worker.WaitForExit()
            }
        }
        $worker.Dispose()
    }
    if ($Check -and (Test-Path -LiteralPath $state)) {
        # Only the known files in the unique check directory belong to this run.
        foreach ($name in @('pam.sqlite', 'pam.sqlite-journal', 'storage.dpapi')) {
            $path = Join-Path $state $name
            if (Test-Path -LiteralPath $path) { Remove-Item -LiteralPath $path }
        }
        [System.IO.Directory]::Delete($state)
    }
}
