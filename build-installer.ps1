param(
    [string]$Makensis = (Join-Path $env:TEMP 'opencode\nsis2\nsis-3.11\makensis.exe'),
    [string[]]$SignPath = @()
)

$ErrorActionPreference = 'Stop'
$root = $PSScriptRoot
$dist = Join-Path $root 'dist\NOMIND Connect'
$inst = Join-Path $root 'installer'
$stage = Join-Path $inst 'stage'

# ---------- Authenticode signing (optional) ----------
# SmartScreen shows "unknown publisher" for unsigned installers, and the only
# fix is a real code-signing certificate. Until one is installed the build works
# exactly as before; once it is, the same build signs the launcher and Setup.exe.
#   NOMIND_SIGN_THUMBPRINT    certificate thumbprint (CurrentUser/LocalMachine)
#   NOMIND_SIGN_PFX           path to .pfx (+ NOMIND_SIGN_PFX_PASSWORD)
#   NOMIND_SIGN_TIMESTAMP     timestamp server (default: DigiCert)
#   NOMIND_NO_SIGN=1          build unsigned even if a certificate is present
$script:SignTimestamp = if ($env:NOMIND_SIGN_TIMESTAMP) { $env:NOMIND_SIGN_TIMESTAMP } else { 'http://timestamp.digicert.com' }

function Get-SigningCertificate {
    if ($env:NOMIND_NO_SIGN -eq '1') { return $null }
    if ($env:NOMIND_SIGN_THUMBPRINT) {
        $c = Get-ChildItem Cert:\CurrentUser\My, Cert:\LocalMachine\My -CodeSigningCert -ErrorAction SilentlyContinue |
            Where-Object { $_.Thumbprint -eq $env:NOMIND_SIGN_THUMBPRINT -and $_.HasPrivateKey } | Select-Object -First 1
        if (!$c) { throw ('signing certificate not found: ' + $env:NOMIND_SIGN_THUMBPRINT) }
        return $c
    }
    if ($env:NOMIND_SIGN_PFX) {
        $p = $env:NOMIND_SIGN_PFX
        if (!(Test-Path -LiteralPath $p)) { throw ('pfx file not found: ' + $p) }
        if ($env:NOMIND_SIGN_PFX_PASSWORD) {
            $sec = ConvertTo-SecureString $env:NOMIND_SIGN_PFX_PASSWORD -AsPlainText -Force
            return (Get-PfxCertificate -FilePath $p -Password $sec)
        }
        return (Get-PfxCertificate -FilePath $p)
    }
    $all = @(Get-ChildItem Cert:\CurrentUser\My -CodeSigningCert -ErrorAction SilentlyContinue |
        Where-Object { $_.HasPrivateKey -and $_.NotAfter -gt (Get-Date) })
    if ($all.Count -eq 1) { return $all[0] }
    return $null
}

function Invoke-SignFile([string]$file, $cert) {
    $sig = $null
    try {
        $sig = Set-AuthenticodeSignature -FilePath $file -Certificate $cert -HashAlgorithm SHA256 -TimestampServer $script:SignTimestamp
    } catch {
        # timestamp server unavailable: a signature without a timestamp is still valid
        $sig = Set-AuthenticodeSignature -FilePath $file -Certificate $cert -HashAlgorithm SHA256
    }
    $v = Get-AuthenticodeSignature -FilePath $file
    if ($v.Status -eq 'NotSigned' -or $v.Status -eq 'HashMismatch') {
        throw ('signature was not applied: ' + $file + ' (' + $v.Status + ')')
    }
    $subj = ''
    if ($v.SignerCertificate) { $subj = $v.SignerCertificate.Subject }
    Write-Host ('sign: ' + (Split-Path -Leaf $file) + ' -> ' + $v.Status + '  ' + $subj)
    if ($v.Status -ne 'Valid') {
        Write-Host 'sign: warning: certificate chain is not trusted here (self-signed or root missing)' -ForegroundColor Yellow
    }
    return $v
}

# CLI mode for testing the signing path without a full build:
#   .\build-installer.ps1 -SignPath C:\temp\file.exe
if ($SignPath.Count -gt 0) {
    $signCert = Get-SigningCertificate
    if (!$signCert) { throw 'no code-signing certificate found (set NOMIND_SIGN_THUMBPRINT or NOMIND_SIGN_PFX)' }
    foreach ($f in $SignPath) {
        if (!(Test-Path -LiteralPath $f)) { throw ('file to sign not found: ' + $f) }
        Invoke-SignFile ([IO.Path]::GetFullPath($f)) $signCert | Out-Null
    }
    return
}

if (!(Test-Path $Makensis)) { throw "Не найден makensis.exe: $Makensis" }
# makensis.exe в корне — это лаунчер, ему нужен Bin\makensis.exe
$mkBin = Join-Path (Split-Path -Parent $Makensis) 'Bin\makensis.exe'
if (!(Test-Path $mkBin)) { throw "NSIS распакован не полностью (нет $mkBin). Перекачайте nsis-3.11.zip." }

# 0. Версия из version.txt — единый источник для установщика и приложения
$version = ([IO.File]::ReadAllText((Join-Path $root 'version.txt'))).Trim()
if ($version -notmatch '^\d{1,3}\.\d{1,3}\.\d{1,3}$') { throw "Плохая версия в version.txt: $version" }
$version4 = $version + '.0'

# 1. Свежие скрипты в дистрибутив
Copy-Item (Join-Path $root 'NOMINDConnect.ps1') $dist -Force
Copy-Item (Join-Path $root 'engine.ps1')       $dist -Force
Copy-Item (Join-Path $root 'updater.ps1')      $dist -Force
Copy-Item (Join-Path $root 'NOMINDGuard.ps1')  $dist -Force
Copy-Item (Join-Path $root 'NOMINDStop.ps1')   $dist -Force
Copy-Item (Join-Path $root 'NOMINDConnect.vbs') $dist -Force
Copy-Item (Join-Path $root 'NOMINDGuard.vbs')  $dist -Force
Copy-Item (Join-Path $root 'version.txt')      $dist -Force
Copy-Item (Join-Path $root 'nomind.png')       $dist -Force
Copy-Item (Join-Path $root 'nomind.ico')       $dist -Force

# shrifty (Playfair Display / Manrope / JetBrains Mono) + licenzii OFL
$fontsSrc = Join-Path $root 'fonts'
if (Test-Path $fontsSrc) {
    $fontsDst = Join-Path $dist 'fonts'
    # synchronizaciya, a ne doves: udalennye shrifty ne dolzhny ostat'sya v dist
    if (Test-Path $fontsDst) { Remove-Item $fontsDst -Recurse -Force }
    New-Item -ItemType Directory -Path $fontsDst -Force | Out-Null
    Copy-Item (Join-Path $fontsSrc '*') $fontsDst -Recurse -Force
}

# 1b. Подпись лаунчера (если есть сертификат): ярлык на рабочем столе тоже
# должен показывать издателя, а не «неизвестную программу».
$signCert = Get-SigningCertificate
$launcher = Join-Path $dist 'NOMIND Connect.exe'
if ($signCert) {
    if (Test-Path -LiteralPath $launcher) { Invoke-SignFile $launcher $signCert | Out-Null }
} else {
    Write-Host 'sign: no code-signing certificate, build stays unsigned' -ForegroundColor Yellow
}

# 2. Staging tol'ko po yavnomu allowlist. Katalog dist mozhet soderzhat' lichnye
# dannye (servers.json/settings.json/domains.txt/runtime), i oni ne dolzhny
# popast' v ustanovshchik nikogda - dazhe esli vyklyucheny/krivye prava.
if (Test-Path $stage) { Remove-Item $stage -Recurse -Force }
New-Item -ItemType Directory -Path $stage | Out-Null

$payloadFiles = @(
    'NOMINDConnect.ps1', 'engine.ps1', 'updater.ps1', 'NOMINDGuard.ps1', 'NOMINDStop.ps1',
    'NOMINDConnect.vbs', 'NOMINDGuard.vbs', 'version.txt', 'nomind.png', 'nomind.ico',
    'NOMIND Connect.exe'
)
foreach ($f in $payloadFiles) {
    $src = Join-Path $dist $f
    if (Test-Path -LiteralPath $src) {
        Copy-Item -LiteralPath $src -Destination (Join-Path $stage $f) -Force
    }
}
foreach ($d in @('bin', 'fonts')) {
    $src = Join-Path $dist $d
    if (Test-Path -LiteralPath $src) {
        Copy-Item -LiteralPath $src -Destination (Join-Path $stage $d) -Recurse -Force
    }
}
New-Item -ItemType Directory -Path (Join-Path $stage 'runtime') -Force | Out-Null
Get-ChildItem (Join-Path $stage '*.bak') -Force -ErrorAction SilentlyContinue | Remove-Item -Force

# 2a. Lichnye dannye v payload nedopustimy. Esli chto-to ostanovilos - padaem,
# inache podpiska i UUID uehali by v publichnyj Setup.exe.
foreach ($dataFile in @('servers.json', 'settings.json', 'domains.txt')) {
    $p = Join-Path $stage $dataFile
    if (Test-Path -LiteralPath $p) { Remove-Item -LiteralPath $p -Force -ErrorAction Stop }
    if (Test-Path -LiteralPath $p) { throw ('personal file left in stage: ' + $dataFile) }
}
$rtLeft = @(Get-ChildItem -LiteralPath (Join-Path $stage 'runtime') -Force -ErrorAction SilentlyContinue)
if ($rtLeft.Count -gt 0) { throw ('runtime is not empty in stage: ' + $rtLeft[0].Name) }

# 2b. Kriticheskie fajly dolzhny byt' na meste: inache sobiraetsya pustoj produkt.
foreach ($must in @('NOMINDConnect.ps1', 'engine.ps1', 'bin\xray.exe')) {
    if (!(Test-Path -LiteralPath (Join-Path $stage $must))) { throw ('missing in payload: ' + $must) }
}

# 2c. Значения по умолчанию для чистой установки. Лежат отдельно от payload:
# установщик кладёт их только если файла ещё нет. Берём чистый settings.json
# из корня проекта, а не из dist (там могут быть личные настройки).
$defaults = Join-Path $inst 'defaults'
if (Test-Path $defaults) { Remove-Item $defaults -Recurse -Force }
New-Item -ItemType Directory -Path $defaults | Out-Null

[IO.File]::WriteAllText((Join-Path $defaults 'servers.json'), '[]', (New-Object Text.UTF8Encoding($false)))
$sampleDom = Join-Path $root 'domains.sample.txt'
if (Test-Path -LiteralPath $sampleDom) {
    Copy-Item -LiteralPath $sampleDom -Destination (Join-Path $defaults 'domains.txt') -Force
} else {
    [IO.File]::WriteAllText((Join-Path $defaults 'domains.txt'), '', (New-Object Text.UTF8Encoding($false)))
}

# настройки по умолчанию: режим и порты берём из чистого шаблона, без личных полей
$srcSet = Join-Path $root 'settings.json'
if (!(Test-Path -LiteralPath $srcSet)) { $srcSet = Join-Path $dist 'settings.json' }
$clean = [ordered]@{
    mode           = 'global'
    httpPort       = 10809
    socksPort      = 10808
    ruDirect       = $true
    guardAutostart = $true
    blockAds       = $false
    closeToTray    = $true
    checkUpdates   = $true
    server         = ''
    subs           = @()
}
if (Test-Path -LiteralPath $srcSet) {
    try {
        $old = Get-Content $srcSet -Raw -Encoding UTF8 | ConvertFrom-Json
        if ($old.mode -eq 'smart') { $clean.mode = 'smart' }
        if ($old.httpPort) { $clean.httpPort = [int]$old.httpPort }
        if ($old.socksPort) { $clean.socksPort = [int]$old.socksPort }
        if ($null -ne $old.ruDirect) { $clean.ruDirect = [bool]$old.ruDirect }
        if ($null -ne $old.guardAutostart) { $clean.guardAutostart = [bool]$old.guardAutostart }
        if ($null -ne $old.blockAds) { $clean.blockAds = [bool]$old.blockAds }
        if ($null -ne $old.closeToTray) { $clean.closeToTray = [bool]$old.closeToTray }
        if ($null -ne $old.checkUpdates) { $clean.checkUpdates = [bool]$old.checkUpdates }
    } catch { }
}
[IO.File]::WriteAllText((Join-Path $defaults 'settings.json'), ($clean | ConvertTo-Json), (New-Object Text.UTF8Encoding($false)))

# 3. Скрипт установщика в UTF-8 с BOM (иначе NSIS не поймёт русский текст)
$nsi = Join-Path $inst 'installer.nsi'
$text = [IO.File]::ReadAllText($nsi, [Text.Encoding]::UTF8)
[IO.File]::WriteAllText($nsi, $text, (New-Object Text.UTF8Encoding($true)))

# 4. Компиляция
Push-Location $inst
try {
    & $Makensis '/V2' ('/DAPPVERSION=' + $version) ('/DAPPVERSION4=' + $version4) 'installer.nsi'
    if ($LASTEXITCODE -ne 0) { throw "makensis вернул код $LASTEXITCODE" }
} finally {
    Pop-Location
}

$setup = Join-Path $root 'NOMIND-Connect-Setup.exe'
if (!(Test-Path $setup)) { throw 'Установщик не создан' }
# 4a. Подпись установщика — это и есть то, что проверяет SmartScreen.
if ($signCert) { Invoke-SignFile $setup $signCert | Out-Null }

# 4b. Пакет обновления «на месте»: та же чистая начинка, но без страниц
# мастера и без UAC (RequestExecutionLevel user). Два артефакта из одного
# stage: Setup.exe — для первой установки, Update.exe — для обновлений.
$unsi = Join-Path $inst 'update.nsi'
$utext = [IO.File]::ReadAllText($unsi, [Text.Encoding]::UTF8)
[IO.File]::WriteAllText($unsi, $utext, (New-Object Text.UTF8Encoding($true)))
Push-Location $inst
try {
    & $Makensis '/V2' ('/DAPPVERSION=' + $version) ('/DAPPVERSION4=' + $version4) 'update.nsi'
    if ($LASTEXITCODE -ne 0) { throw "makensis (update) вернул код $LASTEXITCODE" }
} finally {
    Pop-Location
}
$update = Join-Path $root 'NOMIND-Connect-Update.exe'
if (!(Test-Path $update)) { throw 'Пакет обновления не создан' }
if ($signCert) { Invoke-SignFile $update $signCert | Out-Null }

# 5. Портативный архив (та же чистая начинка, без runtime-логов и .bak)
Add-Type -AssemblyName System.IO.Compression.FileSystem
$zip = Join-Path $root 'NOMIND-Connect-portable.zip'
$zipRoot = Join-Path $inst 'ziproot'
if (Test-Path $zipRoot) { Remove-Item $zipRoot -Recurse -Force }
New-Item -ItemType Directory -Path (Join-Path $zipRoot 'NOMIND Connect') -Force | Out-Null
Copy-Item (Join-Path $stage '*') (Join-Path $zipRoot 'NOMIND Connect') -Recurse -Force
# портативная сборка — как чистая установка: кладём данные по умолчанию
Copy-Item (Join-Path $defaults '*') (Join-Path $zipRoot 'NOMIND Connect') -Force
if (Test-Path $zip) { Remove-Item $zip -Force }
[IO.Compression.ZipFile]::CreateFromDirectory($zipRoot, $zip, [IO.Compression.CompressionLevel]::Optimal, $false)
Remove-Item $zipRoot -Recurse -Force

Get-Item $setup, $update, $zip | Select-Object Name, @{n = 'MB'; e = { [math]::Round($_.Length / 1MB, 1) } }, LastWriteTime | Format-Table -AutoSize
