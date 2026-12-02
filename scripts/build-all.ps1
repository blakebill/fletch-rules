param(
    [string]$FletchExe = "",
    [string]$OutputDir = "dist",
    [string]$WorkDir = "work",
    [string]$CustomDir = "custom"
)

$ErrorActionPreference = "Stop"
$ProgressPreference = "SilentlyContinue"

$RepoRoot = Split-Path -Parent $PSScriptRoot
if ([string]::IsNullOrWhiteSpace($FletchExe)) {
    $candidates = @(
        (Join-Path $RepoRoot "tools\fletch.exe"),
        (Join-Path $RepoRoot "..\fletch\target\release\fletch.exe"),
        "fletch.exe"
    )
    foreach ($c in $candidates) {
        if (Test-Path $c) { $FletchExe = (Resolve-Path $c).Path; break }
    }
}
if ([string]::IsNullOrWhiteSpace($FletchExe) -or -not (Test-Path $FletchExe)) {
    throw "fletch.exe not found. Pass -FletchExe <path-to-fletch.exe>."
}

function Resolve-RepoPath {
    param([string]$Base, [string]$InputPath)
    if ([IO.Path]::IsPathRooted($InputPath)) {
        return [IO.Path]::GetFullPath($InputPath)
    }
    return [IO.Path]::GetFullPath((Join-Path $Base $InputPath))
}

$OutputDir = Resolve-RepoPath $RepoRoot $OutputDir
$WorkDir = Resolve-RepoPath $RepoRoot $WorkDir
$CustomRoot = Resolve-RepoPath $RepoRoot $CustomDir
$CustomGeoSiteDir = [IO.Path]::GetFullPath((Join-Path $CustomRoot "geosite"))
$CustomGeoIpDir = [IO.Path]::GetFullPath((Join-Path $CustomRoot "geoip"))

New-Item -ItemType Directory -Force -Path $OutputDir | Out-Null
New-Item -ItemType Directory -Force -Path $WorkDir | Out-Null
$GeoIpOverridesDir = Join-Path $WorkDir "geoip-overrides"
if (Test-Path $GeoIpOverridesDir) { Remove-Item -Recurse -Force $GeoIpOverridesDir }
New-Item -ItemType Directory -Force -Path $GeoIpOverridesDir | Out-Null

function Invoke-DownloadWithFallback {
    param(
        [string[]]$Urls,
        [string]$OutFile,
        [string]$Label,
        [int]$RetriesPerUrl = 2
    )
    $headers = @{ "User-Agent" = "fletch-rules-builder/1.0" }
    $lastErr = $null
    foreach ($url in $Urls) {
        for ($attempt = 1; $attempt -le $RetriesPerUrl; $attempt++) {
            $tmpGz = "$OutFile.dl.gz"
            try {
                Write-Host "  Fetching $Label ($url)..."
                if ($url.EndsWith(".gz", [StringComparison]::OrdinalIgnoreCase) -and -not $OutFile.EndsWith(".gz", [StringComparison]::OrdinalIgnoreCase)) {
                    Invoke-WebRequest -Uri $url -OutFile $tmpGz -Headers $headers -TimeoutSec 60 -UseBasicParsing
                    $inStream = [System.IO.File]::OpenRead($tmpGz)
                    try {
                        $gzStream = New-Object System.IO.Compression.GZipStream($inStream, [System.IO.Compression.CompressionMode]::Decompress)
                        try {
                            $outStream = [System.IO.File]::Create($OutFile)
                            try {
                                $gzStream.CopyTo($outStream)
                            } finally { $outStream.Dispose() }
                        } finally { $gzStream.Dispose() }
                    } finally {
                        $inStream.Dispose()
                        Remove-Item -Force $tmpGz -ErrorAction SilentlyContinue
                    }
                } else {
                    Invoke-WebRequest -Uri $url -OutFile $OutFile -Headers $headers -TimeoutSec 60 -UseBasicParsing
                }
                if ((Test-Path $OutFile) -and (Get-Item $OutFile).Length -gt 0) {
                    return
                }
            } catch {
                $lastErr = $_
                Remove-Item -Force $tmpGz -ErrorAction SilentlyContinue
                Write-Warning "  Attempt $attempt failed for $Label ($url): $($_.Exception.Message)"
                Start-Sleep -Seconds 2
            }
        }
    }
    throw "Failed to download $Label from all candidate URLs. Last error: $lastErr"
}

Write-Host "==> 1/6 Downloading v2fly/domain-list-community (authoritative GeoSite raw tree)..."
$dlcTar = Join-Path $WorkDir "dlc.tar.gz"
$dlcExtract = Join-Path $WorkDir "dlc"
if (Test-Path $dlcExtract) { Remove-Item -Recurse -Force $dlcExtract }
New-Item -ItemType Directory -Force -Path $dlcExtract | Out-Null
Invoke-DownloadWithFallback -Label "v2fly/domain-list-community" -OutFile $dlcTar -Urls @(
    "https://codeload.github.com/v2fly/domain-list-community/tar.gz/refs/heads/master",
    "https://github.com/v2fly/domain-list-community/archive/refs/heads/master.tar.gz"
)
tar -xzf $dlcTar -C $dlcExtract
if ($LASTEXITCODE -ne 0) {
    throw "tar extraction of $dlcTar failed with exit code $LASTEXITCODE."
}
$dlcDataDir = Get-ChildItem -Path $dlcExtract -Directory | ForEach-Object { Join-Path $_.FullName "data" } | Where-Object { Test-Path $_ } | Select-Object -First 1
if (-not $dlcDataDir) {
    throw "Failed to locate v2fly/domain-list-community data/ directory after extraction."
}
$dlcCount = (Get-ChildItem -Path $dlcDataDir -File).Count
Write-Host "  Extracted $dlcCount raw GeoSite category files from $dlcDataDir"

Write-Host "==> 2/6 Downloading sapics/ip-location-db CC0 RIR+BGP Country IPv4/IPv6 CSVs..."
$ipv4Csv = Join-Path $WorkDir "geo-whois-asn-country-ipv4.csv"
$ipv6Csv = Join-Path $WorkDir "geo-whois-asn-country-ipv6.csv"
Invoke-DownloadWithFallback -Label "Country IPv4 CSV" -OutFile $ipv4Csv -Urls @(
    "https://cdn.jsdelivr.net/npm/@ip-location-db/geo-whois-asn-country/geo-whois-asn-country-ipv4.csv",
    "https://raw.githubusercontent.com/sapics/ip-location-db/main/geo-whois-asn-country/geo-whois-asn-country-ipv4.csv"
)
Invoke-DownloadWithFallback -Label "Country IPv6 CSV" -OutFile $ipv6Csv -Urls @(
    "https://cdn.jsdelivr.net/npm/@ip-location-db/geo-whois-asn-country/geo-whois-asn-country-ipv6.csv",
    "https://raw.githubusercontent.com/sapics/ip-location-db/main/geo-whois-asn-country/geo-whois-asn-country-ipv6.csv"
)

Write-Host "==> 3/6 Downloading APNIC & China Mainland BGP CIDRs (authoritative CN override)..."
$apnicFile = Join-Path $WorkDir "delegated-apnic-latest"
$cnIpipFile = Join-Path $WorkDir "china_ip_list.txt"
$cnV6File = Join-Path $WorkDir "china6.txt"
Invoke-DownloadWithFallback -Label "APNIC delegated-apnic-latest" -OutFile $apnicFile -Urls @(
    "https://ftp.apnic.net/apnic/stats/apnic/delegated-apnic-latest",
    "http://ftp.apnic.net/apnic/stats/apnic/delegated-apnic-latest"
)
Invoke-DownloadWithFallback -Label "17mon/china_ip_list (IPIP.net BGP IPv4)" -OutFile $cnIpipFile -Urls @(
    "https://raw.githubusercontent.com/17mon/china_ip_list/master/china_ip_list.txt",
    "https://cdn.jsdelivr.net/gh/17mon/china_ip_list@master/china_ip_list.txt"
)
Invoke-DownloadWithFallback -Label "gaoyifan/china-operator-ip (China BGP IPv6)" -OutFile $cnV6File -Urls @(
    "https://raw.githubusercontent.com/gaoyifan/china-operator-ip/ip-lists/china6.txt",
    "https://cdn.jsdelivr.net/gh/gaoyifan/china-operator-ip@ip-lists/china6.txt"
)

# Merge IPIP.net IPv4 + China BGP IPv6 + APNIC CN IPv4/IPv6 into authoritative `cn.txt`
$cnLines = New-Object System.Collections.Generic.List[string]
Get-Content $cnIpipFile | Where-Object { $_ -and -not $_.StartsWith('#') } | ForEach-Object { $cnLines.Add($_.Trim()) }
Get-Content $cnV6File | Where-Object { $_ -and -not $_.StartsWith('#') } | ForEach-Object { $cnLines.Add($_.Trim()) }
foreach ($line in Get-Content $apnicFile) {
    if ($line -match '^apnic\|CN\|ipv4\|([0-9.]+)\|([0-9]+)\|[0-9]*\|(allocated|assigned)(?:\|.*)?$') {
        $startIp = [System.Net.IPAddress]::Parse($Matches[1]).GetAddressBytes()
        [Array]::Reverse($startIp)
        $startU32 = [BitConverter]::ToUInt32($startIp, 0)
        $endU32 = $startU32 + [uint32]$Matches[2] - 1
        $endBytes = [BitConverter]::GetBytes($endU32)
        [Array]::Reverse($endBytes)
        $endIp = ([System.Net.IPAddress]::new($endBytes)).ToString()
        $cnLines.Add("$($Matches[1])-$endIp")
    } elseif ($line -match '^apnic\|CN\|ipv6\|([0-9a-fA-F:]+)\|([0-9]+)\|[0-9]*\|(allocated|assigned)(?:\|.*)?$') {
        $cnLines.Add("$($Matches[1])/$($Matches[2])")
    }
}
Set-Content -Path (Join-Path $GeoIpOverridesDir "cn.txt") -Value $cnLines -Encoding ascii
Write-Host "  Synthesized authoritative cn.txt ($($cnLines.Count) raw ranges/CIDRs)"

Write-Host "==> 4/6 Downloading official service CIDR feeds (Cloudflare / Telegram / Google / CloudFront / Fastly)..."
$cfV4 = Join-Path $WorkDir "cf-v4.txt"
$cfV6 = Join-Path $WorkDir "cf-v6.txt"
Invoke-DownloadWithFallback -Label "Cloudflare IPv4" -OutFile $cfV4 -Urls @("https://www.cloudflare.com/ips-v4")
Invoke-DownloadWithFallback -Label "Cloudflare IPv6" -OutFile $cfV6 -Urls @("https://www.cloudflare.com/ips-v6")
@((Get-Content $cfV4), (Get-Content $cfV6)) | Set-Content -Path (Join-Path $GeoIpOverridesDir "cloudflare.txt") -Encoding ascii

Invoke-DownloadWithFallback -Label "Telegram official CIDRs" -OutFile (Join-Path $GeoIpOverridesDir "telegram.txt") -Urls @(
    "https://core.telegram.org/resources/cidr.txt"
)

try {
    $googJsonFile = Join-Path $WorkDir "goog.json"
    Invoke-DownloadWithFallback -Label "Google official IP ranges" -OutFile $googJsonFile -Urls @("https://www.gstatic.com/ipranges/goog.json")
    $goog = Get-Content $googJsonFile -Raw | ConvertFrom-Json
    $googCidrs = @()
    foreach ($p in $goog.prefixes) {
        if ($p.ipv4Prefix) { $googCidrs += $p.ipv4Prefix }
        if ($p.ipv6Prefix) { $googCidrs += $p.ipv6Prefix }
    }
    if ($googCidrs.Count -gt 0) {
        Set-Content -Path (Join-Path $GeoIpOverridesDir "google.txt") -Value $googCidrs -Encoding ascii
    }
} catch {
    Write-Warning "Skipping optional google.txt service feed: $($_.Exception.Message)"
}

try {
    $awsJsonFile = Join-Path $WorkDir "aws.json"
    Invoke-DownloadWithFallback -Label "AWS CloudFront IP ranges" -OutFile $awsJsonFile -Urls @("https://ip-ranges.amazonaws.com/ip-ranges.json")
    $aws = Get-Content $awsJsonFile -Raw | ConvertFrom-Json
    $cfAws = @()
    foreach ($p in $aws.prefixes) { if ($p.service -eq "CLOUDFRONT" -and $p.ip_prefix) { $cfAws += $p.ip_prefix } }
    foreach ($p in $aws.ipv6_prefixes) { if ($p.service -eq "CLOUDFRONT" -and $p.ipv6_prefix) { $cfAws += $p.ipv6_prefix } }
    if ($cfAws.Count -gt 0) {
        Set-Content -Path (Join-Path $GeoIpOverridesDir "cloudfront.txt") -Value $cfAws -Encoding ascii
    }
} catch {
    Write-Warning "Skipping optional cloudfront.txt service feed: $($_.Exception.Message)"
}

try {
    $fastlyJsonFile = Join-Path $WorkDir "fastly.json"
    Invoke-DownloadWithFallback -Label "Fastly public IP list" -OutFile $fastlyJsonFile -Urls @("https://api.fastly.com/public-ip-list")
    $fastly = Get-Content $fastlyJsonFile -Raw | ConvertFrom-Json
    $fastlyCidrs = @()
    if ($fastly.addresses) { $fastlyCidrs += $fastly.addresses }
    if ($fastly.ipv6_addresses) { $fastlyCidrs += $fastly.ipv6_addresses }
    if ($fastlyCidrs.Count -gt 0) {
        Set-Content -Path (Join-Path $GeoIpOverridesDir "fastly.txt") -Value $fastlyCidrs -Encoding ascii
    }
} catch {
    Write-Warning "Skipping optional fastly.txt service feed: $($_.Exception.Message)"
}

# Apply user custom GeoIP overrides from `custom/geoip/*.txt` (appends cleanly with newline preservation)
if (Test-Path $CustomGeoIpDir) {
    Get-ChildItem -Path $CustomGeoIpDir -File | Where-Object { -not $_.Name.StartsWith('.') } | ForEach-Object {
        $destFile = Join-Path $GeoIpOverridesDir $_.Name
        if (Test-Path $destFile) {
            $merged = @()
            $merged += [IO.File]::ReadAllLines($destFile)
            $merged += [IO.File]::ReadAllLines($_.FullName)
            Set-Content -Path $destFile -Value $merged -Encoding utf8
        } else {
            Copy-Item $_.FullName $destFile -Force
        }
    }
}

Write-Host "==> 5/6 Downloading raw IPv4/IPv6 ASN datasets (for embedded 4-in-1 FASN table)..."
$asnV4Csv = Join-Path $WorkDir "asn-ipv4.csv"
$asnV6Csv = Join-Path $WorkDir "asn-ipv6.csv"
Invoke-DownloadWithFallback -Label "ASN IPv4 CSV/TSV" -OutFile $asnV4Csv -Urls @(
    "https://cdn.jsdelivr.net/npm/@ip-location-db/asn/asn-ipv4.csv",
    "https://raw.githubusercontent.com/sapics/ip-location-db/main/asn/asn-ipv4.csv",
    "https://cdn.jsdelivr.net/npm/@ip-location-db/iptoasn-asn/iptoasn-asn-ipv4.csv",
    "https://iptoasn.com/data/ip2asn-v4.tsv.gz"
)
Invoke-DownloadWithFallback -Label "ASN IPv6 CSV/TSV" -OutFile $asnV6Csv -Urls @(
    "https://cdn.jsdelivr.net/npm/@ip-location-db/asn/asn-ipv6.csv",
    "https://raw.githubusercontent.com/sapics/ip-location-db/main/asn/asn-ipv6.csv",
    "https://cdn.jsdelivr.net/npm/@ip-location-db/iptoasn-asn/iptoasn-asn-ipv6.csv",
    "https://iptoasn.com/data/ip2asn-v6.tsv.gz"
)

Write-Host "==> 6/6 Compiling 4-in-1 fletch.fgd (GeoSite + GeoIP + Country + ASN), compressing fletch.fgd.zst, and verifying..."
$fgdRaw = Join-Path $WorkDir "fletch.fgd"
$fgdZst = Join-Path $OutputDir "fletch.fgd.zst"
$fgdVerified = Join-Path $WorkDir "fletch.verified.fgd"

# Ensure no stale standalone ASN.mmdb remains in OutputDir
$staleAsn = Join-Path $OutputDir "ASN.mmdb"
if (Test-Path $staleAsn) { Remove-Item -Force $staleAsn -ErrorAction SilentlyContinue }

$buildArgs = @(
    "geodata", "build-raw",
    "--dlc-dir", $dlcDataDir,
    "--country-ipv4-csv", $ipv4Csv,
    "--country-ipv6-csv", $ipv6Csv,
    "--apnic-file", $apnicFile,
    "--geoip-dir", $GeoIpOverridesDir,
    "--asn-ipv4-csv", $asnV4Csv,
    "--asn-ipv6-csv", $asnV6Csv,
    "-o", $fgdRaw
)
if (Test-Path $CustomGeoSiteDir) {
    $buildArgs += @("--extra-geosite-dir", $CustomGeoSiteDir)
}

$compileOut = & $FletchExe @buildArgs
if ($LASTEXITCODE -ne 0) {
    throw "fletch geodata build-raw failed with exit code $LASTEXITCODE."
}
Write-Host $compileOut

$inspectJson = (& $FletchExe geodata inspect $fgdRaw) -join "`n"
if ($LASTEXITCODE -ne 0) {
    throw "fletch geodata inspect failed."
}
Write-Host $inspectJson
$inspect = $inspectJson | ConvertFrom-Json
if (-not $inspect.crc32_ok) { throw "Compiled fletch.fgd failed CRC32 verification." }
if ($inspect.geosite_categories -lt 1000) { throw "Unexpectedly low GeoSite category count: $($inspect.geosite_categories)" }
if ($inspect.geoip_categories -lt 200) { throw "Unexpectedly low GeoIP category count: $($inspect.geoip_categories)" }
if (-not $inspect.has_asn -or $inspect.asn_ranges -lt 50000) {
    throw "Unexpectedly missing or small embedded ASN table: has_asn=$($inspect.has_asn), asn_ranges=$($inspect.asn_ranges)"
}

$asnVerifyRaw = & $FletchExe geodata verify-asn $fgdRaw
if ($LASTEXITCODE -ne 0) {
    throw "Embedded ASN verification failed via fletch geodata verify-asn!"
}
Write-Host $asnVerifyRaw

# Compress with zstd level 19 (window <= 8 MiB, 100% compatible with Fletch's pure-Rust ruzstd decoder)
zstd -19 -f $fgdRaw -o $fgdZst
if ($LASTEXITCODE -ne 0) {
    throw "zstd compression failed."
}

# Round-trip unpack verification using Fletch's own decoder
& $FletchExe geodata unpack $fgdZst -o $fgdVerified | Out-Host
if ($LASTEXITCODE -ne 0) {
    throw "fletch geodata unpack roundtrip verification failed."
}
$hRaw = (Get-FileHash -Algorithm SHA256 $fgdRaw).Hash.ToLowerInvariant()
$hVer = (Get-FileHash -Algorithm SHA256 $fgdVerified).Hash.ToLowerInvariant()
if ($hRaw -ne $hVer) {
    throw "Roundtrip SHA-256 mismatch: raw=$hRaw != unpacked=$hVer"
}

$hZst = (Get-FileHash -Algorithm SHA256 $fgdZst).Hash.ToLowerInvariant()
$sumsPath = Join-Path $OutputDir "SHA256SUMS.txt"
@(
    "$hZst  fletch.fgd.zst"
) | Set-Content -Path $sumsPath -Encoding ascii

$zstSizeMb = [Math]::Round((Get-Item $fgdZst).Length / 1MB, 2)
$rawSizeMb = [Math]::Round((Get-Item $fgdRaw).Length / 1MB, 2)

Write-Host ""
Write-Host "Build complete (4-in-1 single archive)!" -ForegroundColor Green
Write-Host "  fletch.fgd (uncompressed): $rawSizeMb MB ($($inspect.geosite_categories) GeoSite / $($inspect.geoip_categories) GeoIP / $($inspect.asn_ranges) ASN ranges)"
Write-Host "  dist/fletch.fgd.zst      : $zstSizeMb MB (SHA256: $hZst)"
Write-Host "  dist/SHA256SUMS.txt      : ready"
