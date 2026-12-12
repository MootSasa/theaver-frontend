<#
.SYNOPSIS
  Builds Theaver's unified on-device speech recognition DLL (`theaver_asr.dll`)
  for Windows x64 from `native/theaver_asr`.
#>
$ErrorActionPreference = "Stop"

$ScriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$FrontendDir = (Resolve-Path (Join-Path $ScriptDir "..")).Path
$CrateDir = Join-Path $FrontendDir "native\theaver_asr"
$OutDir = Join-Path $FrontendDir "windows\theaver_asr"

Write-Host "[theaver_asr] Building Windows release DLL from $CrateDir"
Push-Location $CrateDir
try {
  rustc --version
  cargo build --release
} finally {
  Pop-Location
}

New-Item -ItemType Directory -Force -Path $OutDir | Out-Null
$BuiltDll = Join-Path $CrateDir "target\release\theaver_asr.dll"
if (-not (Test-Path $BuiltDll)) {
  throw "Expected compiled DLL not found at $BuiltDll"
}
Copy-Item -Path $BuiltDll -Destination (Join-Path $OutDir "theaver_asr.dll") -Force
Get-Item (Join-Path $OutDir "theaver_asr.dll") | Format-Table Name, Length
