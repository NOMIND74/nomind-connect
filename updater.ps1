#requires -Version 5.1
<#
Signed update channel for NOMIND Connect.

Manifest: version.json published as a GitHub release asset.
Integrity: ECDSA P-256 signature over a fixed text payload, SHA-256 of the
installer inside the signed payload. The private key never ships with the app.

Public key is embedded below. Private key lives in
%USERPROFILE%\.config\nomind\update-signing-key.bin (DPAPI, see tools\update-keygen.ps1).
#>

# Set after the repository exists, e.g. 'someuser/nomind-connect'.
$script:UpdateRepo = 'NOMIND74/nomind-connect'

# base64(X || Y) of the ECDSA P-256 public key.
$script:UpdatePubKey = '1OzVC4Qr6WO08Pp00fwSgqdODUiRxXgybN5nhPEYsbqNK8ZEe3wHR22sZge77zIMOtuPtfwxYbHVV9+RflnAsA=='

$script:UpdateMaxManifest = 64KB
$script:UpdateMaxInstaller = 256MB
$script:UpdateMaxPackage = 256MB

function Get-AppVersion {
    $root = if ($script:Root) { $script:Root } else { $PSScriptRoot }
    $f = Join-Path $root 'version.txt'
    try {
        if (Test-Path -LiteralPath $f) {
            $v = ([IO.File]::ReadAllText($f)).Trim()
            if ($v -match '^\d{1,3}\.\d{1,3}\.\d{1,3}$') { return $v }
        }
    } catch { }
    return '0.0.0'
}

function Compare-AppVersion([string]$a, [string]$b) {
    $va = $null; $vb = $null
    if (![version]::TryParse(([string]$a).Trim(), [ref]$va)) { $va = [version]'0.0.0' }
    if (![version]::TryParse(([string]$b).Trim(), [ref]$vb)) { $vb = [version]'0.0.0' }
    return $va.CompareTo($vb)
}

# The signature covers exactly this text. Keep it identical in release.ps1.
function Get-UpdatePayload($m) {
    return ([string]$m.version + "`n" + [string]$m.sha256 + "`n" + [string]$m.url + "`n" + [string]$m.published)
}

function Test-ManifestFields($m) {
    if (!$m) { return $false }
    if ([string]$m.version -notmatch '^\d{1,3}\.\d{1,3}\.\d{1,3}$') { return $false }
    if ([string]$m.sha256 -notmatch '^[0-9a-fA-F]{64}$') { return $false }
    if ([string]$m.url -notmatch '^https://') { return $false }
    # URL privyazan k nashemu repozitoriyu: podpisannyj manifest ne mozhet
    # uvesti ustanovshchik na chuzhoj host.
    if (!([string]$m.url).StartsWith((Get-UpdateUrlPrefix), 'OrdinalIgnoreCase')) { return $false }
    if ([string]$m.url -notmatch '^https://[A-Za-z0-9._~:/?#\[\]@!$&''()*+,;=%-]+$') { return $false }
    if (([string]$m.url).Length -gt 512) { return $false }
    if ([string]$m.published -notmatch '^\d{4}-\d{2}-\d{2}$') { return $false }
    if ([string]$m.signature -notmatch '^[A-Za-z0-9+/=]{40,200}$') { return $false }

    # Optional in-place update package. Either all three fields are present and
    # valid, or none of them: a half-filled block is treated as an attack.
    $updUrl = [string]$m.updUrl
    $updSha = [string]$m.updSha256
    $updSig = [string]$m.updSignature
    if ($updUrl -or $updSha -or $updSig) {
        if ($updUrl -notmatch '^https://') { return $false }
        if (!($updUrl.StartsWith((Get-UpdateUrlPrefix), 'OrdinalIgnoreCase'))) { return $false }
        if (!($updUrl.EndsWith('/NOMIND-Connect-Update.exe', 'OrdinalIgnoreCase'))) { return $false }
        if ($updUrl -notmatch '^https://[A-Za-z0-9._~:/?#\[\]@!$&''()*+,;=%-]+$') { return $false }
        if ($updUrl.Length -gt 512) { return $false }
        if ($updSha -notmatch '^[0-9a-fA-F]{64}$') { return $false }
        if ($updSig -notmatch '^[A-Za-z0-9+/=]{40,200}$') { return $false }
    }
    return $true
}

# Payload of the second signature: it covers only the in-place package, so the
# main (installer) payload stays byte-identical for older clients.
function Get-UpdatePackagePayload($m) {
    return ([string]$m.version + "`n" + [string]$m.updSha256 + "`n" + [string]$m.updUrl + "`n" + [string]$m.published)
}

function Test-UpdateSignature($m) {
    try {
        $sig = [Convert]::FromBase64String([string]$m.signature)
        $pub = [Convert]::FromBase64String($script:UpdatePubKey)
        if ($sig.Length -ne 64 -or $pub.Length -ne 64) { return $false }

        $cp = New-Object System.Security.Cryptography.ECParameters
        $cp.Curve = [System.Security.Cryptography.ECCurve+NamedCurves]::nistP256
        $pt = New-Object System.Security.Cryptography.ECPoint
        $pt.X = [byte[]]$pub[0..31]
        $pt.Y = [byte[]]$pub[32..63]
        $cp.Q = $pt

        $ec = [System.Security.Cryptography.ECDsa]::Create()
        try {
            $ec.ImportParameters($cp)
            $data = [Text.Encoding]::UTF8.GetBytes((Get-UpdatePayload $m))
            return $ec.VerifyData($data, $sig, [System.Security.Cryptography.HashAlgorithmName]::SHA256)
        } finally { $ec.Dispose() }
    } catch { return $false }
}

function Test-UpdatePackageSignature($m) {
    try {
        if (![string]$m.updSignature -or ![string]$m.updUrl -or ![string]$m.updSha256) { return $false }
        $sig = [Convert]::FromBase64String([string]$m.updSignature)
        $pub = [Convert]::FromBase64String($script:UpdatePubKey)
        if ($sig.Length -ne 64 -or $pub.Length -ne 64) { return $false }

        $cp = New-Object System.Security.Cryptography.ECParameters
        $cp.Curve = [System.Security.Cryptography.ECCurve+NamedCurves]::nistP256
        $pt = New-Object System.Security.Cryptography.ECPoint
        $pt.X = [byte[]]$pub[0..31]
        $pt.Y = [byte[]]$pub[32..63]
        $cp.Q = $pt

        $ec = [System.Security.Cryptography.ECDsa]::Create()
        try {
            $ec.ImportParameters($cp)
            $data = [Text.Encoding]::UTF8.GetBytes((Get-UpdatePackagePayload $m))
            return $ec.VerifyData($data, $sig, [System.Security.Cryptography.HashAlgorithmName]::SHA256)
        } finally { $ec.Dispose() }
    } catch { return $false }
}

function Get-UpdateUrlPrefix {
    return ('https://github.com/' + $script:UpdateRepo + '/releases/download/')
}

function New-UpdateResult($current) {
    return [pscustomobject]@{
        Ok           = $false
        Available    = $false
        Current      = $current
        Version      = ''
        Url          = ''
        Sha256       = ''
        Published    = ''
        Signature    = ''
        Notes        = ''
        Error        = ''
        UpdAvailable = $false
        UpdUrl       = ''
        UpdSha256    = ''
        UpdSignature = ''
    }
}

function Get-UpdateResponse([string]$url, [int]$timeoutMs, [long]$maxBytes) {
    [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
    $req = [Net.HttpWebRequest]::Create($url)
    $req.Timeout = $timeoutMs
    $req.ReadWriteTimeout = $timeoutMs
    $req.UserAgent = 'NOMIND-Connect-Updater'
    $req.Accept = 'application/json, application/octet-stream'
    $resp = $req.GetResponse()
    try {
        if ($resp.ResponseUri -and $resp.ResponseUri.Scheme -ne 'https') { throw 'update channel redirected to a non-https url' }
        $len = [long]$resp.ContentLength
        if ($len -gt $maxBytes) { throw ('response is too large: ' + $len + ' bytes') }
        $ms = New-Object IO.MemoryStream
        $stream = $resp.GetResponseStream()
        $buf = New-Object byte[] 16384
        $total = 0
        while (($n = $stream.Read($buf, 0, $buf.Length)) -gt 0) {
            $total += $n
            if ($total -gt $maxBytes) { throw 'response is too large' }
            $ms.Write($buf, 0, $n)
        }
        return $ms.ToArray()
    } finally { $resp.Close() }
}

function Invoke-UpdateCheck {
    $current = Get-AppVersion
    $res = New-UpdateResult $current
    if (!$script:UpdateRepo -or $script:UpdateRepo -match '^OWNER/') {
        $res.Error = 'update channel is not configured'
        return $res
    }
    $res.Ok = $true

    $url = 'https://github.com/' + $script:UpdateRepo + '/releases/latest/download/version.json'
    try {
        $bytes = Get-UpdateResponse $url 12000 $script:UpdateMaxManifest
    } catch {
        $res.Ok = $false
        $res.Error = 'cannot download update manifest: ' + $_.Exception.Message
        return $res
    }

    try {
        $m = ([Text.Encoding]::UTF8.GetString($bytes)) | ConvertFrom-Json
    } catch {
        $res.Ok = $false
        $res.Error = 'update manifest is not valid JSON'
        return $res
    }

    if (!(Test-ManifestFields $m)) {
        $res.Ok = $false
        $res.Error = 'update manifest has invalid fields'
        return $res
    }
    if (!(Test-UpdateSignature $m)) {
        $res.Ok = $false
        $res.Error = 'update manifest signature is not valid'
        return $res
    }

    $res.Version = [string]$m.version
    $res.Sha256 = ([string]$m.sha256).ToLower()
    $res.Url = [string]$m.url
    $res.Published = [string]$m.published
    $res.Signature = [string]$m.signature
    $notes = ([string]$m.notes) -replace '[\x00-\x08\x0B\x0C\x0E-\x1F]', ''
    if ($notes.Length -gt 1500) { $notes = $notes.Substring(0, 1500) + '...' }
    $res.Notes = $notes

    # In-place package: only trusted when its own signature is valid.
    if ([string]$m.updUrl) {
        if (Test-UpdatePackageSignature $m) {
            $res.UpdUrl = [string]$m.updUrl
            $res.UpdSha256 = ([string]$m.updSha256).ToLower()
            $res.UpdSignature = [string]$m.updSignature
            $res.UpdAvailable = $true
        }
    }

    if ((Compare-AppVersion $current $res.Version) -ge 0) {
        $res.Available = $false
        return $res
    }
    $res.Available = $true
    return $res
}

function Save-UpdateInstaller($u) {
    if (!$u -or !$u.Url -or !$u.Sha256) { throw 'no update to download' }
    if ([string]$u.Url -notmatch '^https://') { throw 'refusing non-https update url' }
    if (!([string]$u.Url).StartsWith((Get-UpdateUrlPrefix), 'OrdinalIgnoreCase')) { throw 'refusing update url outside the release channel' }
    if ([string]$u.Sha256 -notmatch '^[0-9a-fA-F]{64}$') { throw 'invalid installer hash' }

    $ver = ([string]$u.Version) -replace '[^0-9.]', ''
    $dst = Join-Path $env:TEMP ('NOMIND-Connect-Setup-' + $ver + '.exe')
    Remove-Item -LiteralPath $dst -Force -ErrorAction SilentlyContinue

    [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
    $req = [Net.HttpWebRequest]::Create([string]$u.Url)
    $req.Timeout = 60000
    $req.ReadWriteTimeout = 60000
    $req.UserAgent = 'NOMIND-Connect-Updater'
    $resp = $req.GetResponse()
    try {
        if ($resp.ResponseUri -and $resp.ResponseUri.Scheme -ne 'https') { throw 'installer download redirected to a non-https url' }
        $len = [long]$resp.ContentLength
        if ($len -gt $script:UpdateMaxInstaller) { throw 'installer is too large' }
        $fs = [IO.File]::Create($dst)
        try {
            $stream = $resp.GetResponseStream()
            $buf = New-Object byte[] 65536
            $total = 0
            while (($n = $stream.Read($buf, 0, $buf.Length)) -gt 0) {
                $total += $n
                if ($total -gt $script:UpdateMaxInstaller) { throw 'installer is too large' }
                $fs.Write($buf, 0, $n)
            }
        } finally { $fs.Dispose() }
    } finally { $resp.Close() }

    $hash = (Get-FileHash -LiteralPath $dst -Algorithm SHA256).Hash.ToLower()
    if ($hash -ne ([string]$u.Sha256).ToLower()) {
        Remove-Item -LiteralPath $dst -Force -ErrorAction SilentlyContinue
        throw 'installer SHA-256 mismatch - download rejected'
    }
    return $dst
}

# In-place update package (NOMIND-Connect-Update.exe). Same checks as the
# installer plus a progress callback so the UI can show a percentage.
function Save-UpdatePackage($u, $Progress) {
    if (!$u -or !$u.Url -or !$u.Sha256) { throw 'no update package to download' }
    if ([string]$u.Url -notmatch '^https://') { throw 'refusing non-https update url' }
    if (!([string]$u.Url).StartsWith((Get-UpdateUrlPrefix), 'OrdinalIgnoreCase')) { throw 'refusing update url outside the release channel' }
    if (!([string]$u.Url).EndsWith('/NOMIND-Connect-Update.exe', 'OrdinalIgnoreCase')) { throw 'refusing unexpected update asset name' }
    if ([string]$u.Sha256 -notmatch '^[0-9a-fA-F]{64}$') { throw 'invalid update package hash' }

    $ver = ([string]$u.Version) -replace '[^0-9.]', ''
    $dst = Join-Path $env:TEMP ('NOMIND-Connect-Update-' + $ver + '.exe')
    Remove-Item -LiteralPath $dst -Force -ErrorAction SilentlyContinue

    [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
    $req = [Net.HttpWebRequest]::Create([string]$u.Url)
    $req.Timeout = 60000
    $req.ReadWriteTimeout = 60000
    $req.UserAgent = 'NOMIND-Connect-Updater'
    $resp = $req.GetResponse()
    try {
        if ($resp.ResponseUri -and $resp.ResponseUri.Scheme -ne 'https') { throw 'update download redirected to a non-https url' }
        $len = [long]$resp.ContentLength
        if ($len -gt $script:UpdateMaxPackage) { throw 'update package is too large' }
        $fs = [IO.File]::Create($dst)
        try {
            $stream = $resp.GetResponseStream()
            $buf = New-Object byte[] 65536
            $total = 0
            $lastPct = -1
            while (($n = $stream.Read($buf, 0, $buf.Length)) -gt 0) {
                $total += $n
                if ($total -gt $script:UpdateMaxPackage) { throw 'update package is too large' }
                $fs.Write($buf, 0, $n)
                if ($Progress -and $len -gt 0) {
                    $pct = [int]([Math]::Floor(100.0 * $total / $len))
                    if ($pct -ne $lastPct) {
                        $lastPct = $pct
                        try { & $Progress $pct } catch { }
                    }
                }
            }
        } finally { $fs.Dispose() }
    } finally { $resp.Close() }

    $hash = (Get-FileHash -LiteralPath $dst -Algorithm SHA256).Hash.ToLower()
    if ($hash -ne ([string]$u.Sha256).ToLower()) {
        Remove-Item -LiteralPath $dst -Force -ErrorAction SilentlyContinue
        throw 'update package SHA-256 mismatch - download rejected'
    }
    return $dst
}
