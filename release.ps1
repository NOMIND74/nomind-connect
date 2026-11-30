#requires -Version 5.1
<#
Publishes a signed NOMIND Connect release.

Steps:
  1. build the installer (build-installer.ps1) with the version from version.txt;
  2. compute SHA-256 of the installer;
  3. sign the manifest payload with the ECDSA P-256 private key (DPAPI);
  4. commit version.txt + version.json through publish.ps1;
  5. create a GitHub release and upload the installer and version.json.

The private key must exist:
  powershell -NoProfile -ExecutionPolicy Bypass -File .\tools\update-keygen.ps1

Examples:
  .\release.ps1 -Notes "Faster ping, shutdown fix"
  .\release.ps1 -Version 1.0.2 -Notes "..." -Draft
#>
param(
    [string]$Version,
    [string]$Notes,
    [string]$NotesFile,
    [switch]$Draft,
    [switch]$SkipBuild,
    [switch]$SkipCommit
)

$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Security
$root = $PSScriptRoot
$setup = Join-Path $root 'NOMIND-Connect-Setup.exe'
$update = Join-Path $root 'NOMIND-Connect-Update.exe'
$manifestFile = Join-Path $root 'version.json'
$keyFile = Join-Path $env:USERPROFILE '.config\nomind\update-signing-key.bin'

function Fail([string]$text) { throw ('release: ' + $text) }

if (!$Version) {
    $Version = ([IO.File]::ReadAllText((Join-Path $root 'version.txt'))).Trim()
}
if ($Version -notmatch '^\d{1,3}\.\d{1,3}\.\d{1,3}$') { Fail ('bad version: ' + $Version) }

# Notes from a file are read as UTF-8 explicitly: a .ps1 or console with a
# non-UTF-8 code page would otherwise turn Russian text into mojibake.
if ($NotesFile) {
    $nf = (Resolve-Path -LiteralPath $NotesFile -ErrorAction Stop).Path
    $Notes = [IO.File]::ReadAllText($nf, [Text.Encoding]::UTF8)
}
if (!$Notes) { $Notes = '' }

# --- repository ---
$gh = 'gh'
$env:Path = [Environment]::GetEnvironmentVariable('Path', 'Machine') + ';' + [Environment]::GetEnvironmentVariable('Path', 'User')
$repo = ''
try { $repo = (& $gh repo view --json nameWithOwner --jq .nameWithOwner 2>$null | Out-String).Trim() } catch { }
if (!$repo -or $repo -notmatch '^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$') { Fail 'cannot detect GitHub repository (run gh auth login first)' }

$updater = Join-Path $root 'updater.ps1'
$up = [IO.File]::ReadAllText($updater)
if ($up -match "\`$script:UpdateRepo\s*=\s*'OWNER/") {
    Fail ("set `$script:UpdateRepo = '" + $repo + "' in updater.ps1 before releasing")
}
# Single source of truth for the signed payloads: the updater owns the format
# and release.ps1 must sign exactly the same text.
. $updater

# --- build ---
# version.txt pishem DO sborki: build-installer.ps1 beret versiyu imenno ottuda.
# Inache manifest podpisyvaetsya kak 1.0.5, a vnutri ustanovshchika ostaetsya 1.0.4.
$versionFile = Join-Path $root 'version.txt'
$prevVersion = ''
if (Test-Path -LiteralPath $versionFile) { $prevVersion = ([IO.File]::ReadAllText($versionFile)).Trim() }
if (!$SkipBuild) {
    [IO.File]::WriteAllText($versionFile, ($Version + "`r`n"), (New-Object Text.UTF8Encoding($false)))
    try {
        & (Join-Path $root 'build-installer.ps1')
        if ($LASTEXITCODE -ne 0) { throw 'build failed' }
        $builtFile = Join-Path $root 'dist\NOMIND Connect\version.txt'
        if (!(Test-Path -LiteralPath $builtFile)) { throw 'built package has no version.txt' }
        $built = ([IO.File]::ReadAllText($builtFile)).Trim()
        if ($built -ne $Version) { throw ('installer version mismatch: built ' + $built + ', expected ' + $Version) }
    } catch {
        if ($prevVersion) {
            [IO.File]::WriteAllText($versionFile, ($prevVersion + "`r`n"), (New-Object Text.UTF8Encoding($false)))
        }
        throw
    }
}
if (!(Test-Path -LiteralPath $setup)) { Fail ('installer not found: ' + $setup) }
if (!(Test-Path -LiteralPath $update)) { Fail ('update package not found: ' + $update) }

$sha = (Get-FileHash -LiteralPath $setup -Algorithm SHA256).Hash.ToLower()
$url = 'https://github.com/' + $repo + '/releases/download/v' + $Version + '/NOMIND-Connect-Setup.exe'
$updSha = (Get-FileHash -LiteralPath $update -Algorithm SHA256).Hash.ToLower()
$updUrl = 'https://github.com/' + $repo + '/releases/download/v' + $Version + '/NOMIND-Connect-Update.exe'
$published = Get-Date -Format 'yyyy-MM-dd'
if (!$Notes) { $Notes = 'NOMIND Connect ' + $Version }

# --- sign (payload must match Get-UpdatePayload in updater.ps1) ---
if (!(Test-Path -LiteralPath $keyFile)) {
    Fail ('signing key not found: ' + $keyFile + '  (run tools\update-keygen.ps1)')
}
$enc = [IO.File]::ReadAllBytes($keyFile)
$json = [Text.Encoding]::UTF8.GetString([System.Security.Cryptography.ProtectedData]::Unprotect($enc, $null, 'CurrentUser'))
$k = $json | ConvertFrom-Json

$cp = New-Object System.Security.Cryptography.ECParameters
$cp.Curve = [System.Security.Cryptography.ECCurve+NamedCurves]::nistP256
$pt = New-Object System.Security.Cryptography.ECPoint
$pt.X = [Convert]::FromBase64String([string]$k.x)
$pt.Y = [Convert]::FromBase64String([string]$k.y)
$cp.Q = $pt
$cp.D = [Convert]::FromBase64String([string]$k.d)

$ec = [System.Security.Cryptography.ECDsa]::Create()
try {
    $ec.ImportParameters($cp)
    $payload = Get-UpdatePayload ([pscustomobject]@{ version = $Version; sha256 = $sha; url = $url; published = $published })
    $sig = $ec.SignData([Text.Encoding]::UTF8.GetBytes($payload), [System.Security.Cryptography.HashAlgorithmName]::SHA256)
    # Second signature covers only the in-place package, so the installer
    # payload above stays byte-identical for clients built before 1.0.6.
    $updPayload = Get-UpdatePackagePayload ([pscustomobject]@{ version = $Version; updSha256 = $updSha; updUrl = $updUrl; published = $published })
    $updSig = $ec.SignData([Text.Encoding]::UTF8.GetBytes($updPayload), [System.Security.Cryptography.HashAlgorithmName]::SHA256)
} finally { $ec.Dispose() }

$manifest = [ordered]@{
    version      = $Version
    url          = $url
    sha256       = $sha
    published    = $published
    notes        = $Notes
    signature    = [Convert]::ToBase64String($sig)
    updUrl       = $updUrl
    updSha256    = $updSha
    updSignature = [Convert]::ToBase64String($updSig)
}
[IO.File]::WriteAllText($manifestFile, ($manifest | ConvertTo-Json -Depth 4), (New-Object Text.UTF8Encoding($false)))
[IO.File]::WriteAllText((Join-Path $root 'version.txt'), ($Version + "`r`n"), (New-Object Text.UTF8Encoding($false)))
Write-Host ('release: ' + $Version + '  sha256=' + $sha)
Write-Host ('release: update package sha256=' + $updSha)

# --- commit the manifest and version ---
if (!$SkipCommit) {
    & (Join-Path $root 'publish.ps1') -Message ('release: v' + $Version) -Push
    if ($LASTEXITCODE -ne 0) { Fail 'publish failed' }
}

# --- GitHub release ---
# Notes go through a UTF-8 file: native argument encoding on Windows is not
# reliable for non-ASCII text (the release page would get mojibake).
$notesFile = Join-Path $env:TEMP ('nomind-release-notes-' + $Version + '.md')
[IO.File]::WriteAllText($notesFile, $Notes, (New-Object Text.UTF8Encoding($false)))
$relArgs = @('release', 'create', ('v' + $Version), $setup, $update, $manifestFile,
             '--title', ('NOMIND Connect ' + $Version), '--notes-file', $notesFile)
if ($Draft) { $relArgs += '--draft' }
& $gh @relArgs
if ($LASTEXITCODE -ne 0) { Fail 'gh release create failed' }
Remove-Item -LiteralPath $notesFile -Force -ErrorAction SilentlyContinue

Write-Host ('release: published v' + $Version + ' to ' + $repo) -ForegroundColor Green
