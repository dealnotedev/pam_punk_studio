# One-time provisioning for the hosted Production service.
# Pin the server's SSH public key independently of the network connection.
[CmdletBinding()]
param(
    [Parameter(Mandatory=$true)][ipaddress]$Server,
    [Parameter(Mandatory=$true)][ValidatePattern('^[A-Za-z0-9+/]{68}$')][string]$HostPublicKey,
    [switch]$Check
)
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
if ($Server.AddressFamily -ne [System.Net.Sockets.AddressFamily]::InterNetwork) {
    throw 'Expected an IPv4 address.'
}
$ssh = Join-Path $env:SystemRoot 'System32\OpenSSH\ssh.exe'
$identity = Join-Path $env:USERPROFILE '.ssh\id_ed25519'
$known = Join-Path ([System.IO.Path]::GetTempPath()) ('pam-host-' + [Guid]::NewGuid().ToString('N'))
$pin = "$Server ssh-ed25519 $HostPublicKey"
[System.IO.File]::WriteAllText($known, $pin + [Environment]::NewLine, [Text.Encoding]::ASCII)
try {
    $options = @('-T','-F','none','-o','BatchMode=yes','-o','IdentitiesOnly=yes',
        '-o','PreferredAuthentications=publickey','-o','ConnectTimeout=10',
        '-o','StrictHostKeyChecking=yes','-o','UpdateHostKeys=no','-o','GlobalKnownHostsFile=none',
        '-o','HostKeyAlgorithms=ssh-ed25519','-o',('UserKnownHostsFile="' + $known.Replace('\','/') + '"'),
        '-i',$identity,"pamdeploy@$Server")
    $state = & $ssh @options 'cd "$HOME/pam-tiktok" && test -x ./configure-oauth.sh && test -s backend.env && systemctl --user is-active --quiet pam-tiktok.service && if test -e oauth.env; then echo configured; else echo waiting; fi'
    if ($LASTEXITCODE -ne 0) { throw 'The SSH connection or service check failed.' }
    if ($state -eq 'configured') {
        Write-Host 'This service already has credentials. No changes made.'
        return
    }
    if ($state -ne 'waiting') { throw 'Unexpected response from the server.' }
    Write-Host "Pam Punk Studio | Windows Direct Post | Production backend on $Server"
    if ($Check) {
        Write-Host 'Pinned SSH connection verified. The service is waiting for credentials.'
        return
    }

    Write-Host 'Use the credentials from TikTok for Developers > Production > Live, never your password.'
    Write-Host 'They will be sent over SSH to pamdeploy and stored in a private server file.'
    $clientKey = (Read-Host -Prompt 'Production client key').Trim()
    $secret = Read-Host -Prompt 'Production client secret (hidden)' -AsSecureString
    try {
        if ($clientKey -notmatch '^[A-Za-z0-9._~+/-]{6,256}={0,2}$' -or $secret.Length -lt 6) {
            throw 'Both Production credentials are required.'
        }
        # Send only via stdin. Neither value appears in command arguments.
        @($clientKey, [System.Net.NetworkCredential]::new('', $secret).Password.Trim()) |
            & $ssh @options 'exec "$HOME/pam-tiktok/configure-oauth.sh"'
        if ($LASTEXITCODE -ne 0) { throw 'The server did not confirm configuration.' }
    } finally {
        $secret.Dispose()
    }
} finally {
    Remove-Item -LiteralPath $known -Force
}
