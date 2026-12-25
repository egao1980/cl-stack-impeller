# Take the Impeller shared library for windows-amd64 from Flutter's own CI
# artifact into lib/windows-amd64/, and the header it was built with into
# vendor/impeller/include/.
# Requires: tar (Windows' bsdtar). dumpbin (MSVC) is used when it is there.
# Usage: .\scripts\fetch-impeller.ps1 [-Vendor]
# Env: DEST_DIR (optional)
#
# Impeller is not built here. A source build is the Flutter engine (depot_tools,
# an engine checkout); the artifact is the engine CI's `impeller_sdk.zip` for
# one engine commit. The zip is checked against a pinned size, SHA-256 and MD5
# before it is opened and the script stops on a mismatch. Nothing else is
# downloaded.
#
# Where the pins come from:
#   engine commit  bin/internal/engine.version at the Flutter tag below
#   SHA-256        the subject digest of the SLSA provenance published beside
#                  the zip (impeller_sdk.zip.intoto.jsonl), read 2026-12-25
#   size, MD5      the object's metadata in the flutter_infra_release bucket
# To move to another engine commit change all of them together, run with
# -Vendor, regenerate the binding and bump the package revision.
param([switch]$Vendor)
$ErrorActionPreference = "Stop"

$Root = (Resolve-Path (Join-Path $PSScriptRoot "..")).Path
$FlutterVersion = "3.50.4"
$EngineSha = "9cd60c2018612c4602571f959abc20236181c996"
$ImpellerVersion = "1.4.0"
$Platform = "windows-x64"
$ZipBytes = 108142797
$ZipSha256 = "2393bd4b2141c1cef7da06f763e6328645cbe0be03057dc9385fb4f38fa248df"
$ZipMd5Base64 = "gfRJ14FWO0T9lvF0fQ3K+w=="
# What the checked zip holds; a change here means the zip is not the one pinned.
$DllBytes = 6887424
$DllSha256 = "2efaac09fcbd346a2e930ca34ae0004ca3d36368aee8abd84e6d3bfb5577fc29"
$HeaderSha256 = "b572ed76b826c429807c2015b50b5ce66c86878c1277c20e83c906c97e33ce0d"
$Os = "windows"
$Arch = "amd64"
$Out = if ($env:DEST_DIR) { $env:DEST_DIR } else { Join-Path $Root "lib\$Os-$Arch" }
$Build = Join-Path $Root "build\impeller-$EngineSha-$Os-$Arch"
$Zip = Join-Path $Root "build\impeller_sdk-$EngineSha-$Platform.zip"
$Url = "https://storage.googleapis.com/flutter_infra_release/flutter/$EngineSha/$Platform/impeller_sdk.zip"

New-Item -ItemType Directory -Force -Path (Join-Path $Root "build") | Out-Null

function Get-Sha256([string]$File) { (Get-FileHash -Path $File -Algorithm SHA256).Hash.ToLowerInvariant() }

if (-not (Test-Path $Zip)) {
  Write-Host "==> download $Url"
  Invoke-WebRequest -Uri $Url -OutFile $Zip
}
$size = (Get-Item $Zip).Length
$sha = Get-Sha256 $Zip
$md5 = [System.Security.Cryptography.MD5]::Create()
$stream = [IO.File]::OpenRead($Zip)
try { $md5Base64 = [Convert]::ToBase64String($md5.ComputeHash($stream)) } finally { $stream.Close() }
if ($size -ne $ZipBytes -or $sha -ne $ZipSha256 -or $md5Base64 -ne $ZipMd5Base64) {
  Remove-Item -Force $Zip
  throw "size or digest mismatch for $Url`n  expected $ZipBytes bytes sha256 $ZipSha256 md5 $ZipMd5Base64`n  got      $size bytes sha256 $sha md5 $md5Base64`nThe file was deleted; nothing was unpacked."
}
Write-Host "==> sha256 and md5 ok: $(Split-Path -Leaf $Zip) ($size bytes)"

if (Test-Path $Build) { Remove-Item -Recurse -Force $Build }
New-Item -ItemType Directory -Force -Path $Build | Out-Null
# Only the three files used are taken out of the zip (the static library in it
# is 400 MB).
$tar = Join-Path $env:SystemRoot "System32\tar.exe"
if (-not (Test-Path $tar)) { $tar = "tar" }
& $tar -xf $Zip -C $Build lib/impeller.dll include/impeller.h LICENSE.sdk.md
if ($LASTEXITCODE -ne 0) { throw "tar failed: $Zip" }

$dll = Join-Path $Build "lib\impeller.dll"
$header = Join-Path $Build "include\impeller.h"
$dllSize = (Get-Item $dll).Length
if ($dllSize -ne $DllBytes -or (Get-Sha256 $dll) -ne $DllSha256) { throw "impeller.dll is not the pinned file: $dllSize bytes $(Get-Sha256 $dll)" }
if ((Get-Sha256 $header) -ne $HeaderSha256) { throw "impeller.h is not the pinned file: $(Get-Sha256 $header)" }

# The header must state the version the package names.
$text = Get-Content $header -Raw
$parts = foreach ($p in "MAJOR", "MINOR", "PATCH") {
  if ($text -match "#define IMPELLER_VERSION_$p (\d+)") { $matches[1] } else { throw "IMPELLER_VERSION_$p not found in impeller.h" }
}
$headerVersion = $parts -join "."
if ($headerVersion -ne $ImpellerVersion) { throw "impeller.h states version $headerVersion, the package names $ImpellerVersion" }
Write-Host "==> impeller.h version $headerVersion (Flutter $FlutterVersion, engine $EngineSha)"

Write-Host "==> stage DLL into $Out"
if (Test-Path $Out) { Remove-Item -Recurse -Force $Out }
New-Item -ItemType Directory -Force -Path $Out | Out-Null
# The DLL is shipped as it is in the zip, byte for byte: its debug information
# is in a separate file that the zip does not hold, so there is nothing to strip.
Copy-Item $dll (Join-Path $Out "impeller.dll") -Force

if ($Vendor) {
  $v = Join-Path $Root "vendor\impeller"
  New-Item -ItemType Directory -Force -Path (Join-Path $v "include") | Out-Null
  Copy-Item $header (Join-Path $v "include\impeller.h") -Force
  Copy-Item (Join-Path $Build "LICENSE.sdk.md") (Join-Path $v "LICENSE.sdk.md") -Force
  Write-Host "==> vendored impeller.h and LICENSE.sdk.md into $v"
}

# The DLL must stand alone: report what it imports, refuse a dynamic C runtime.
if (Get-Command dumpbin -ErrorAction SilentlyContinue) {
  $deps = @(& dumpbin /nologo /dependents (Join-Path $Out "impeller.dll") | ForEach-Object { $_.Trim() } | Where-Object { $_ -match '(?i)\.dll$' -and $_ -notmatch '(?i)^Dump of file' })
  Write-Host "==> imports: $($deps -join ', ')"
  $bad = @($deps | Where-Object { $_ -match '(?i)^(vcruntime|msvcp|vcomp|concrt|ucrtbase|api-ms-win-crt|libstdc|libgcc|libwinpthread)' })
  if ($bad.Count) { throw "impeller.dll needs runtime DLLs a clean Windows lacks: $($bad -join ', ')" }
}

Write-Host "==> staged:"
Get-ChildItem $Out | Format-Table Name, Length
Write-Host "OK: Impeller $ImpellerVersion (engine $EngineSha) -> $Os/$Arch"
