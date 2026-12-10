# Builds a portable, self-contained Windows build of Inquadra into dist\Inquadra.
# No .NET install or admin rights needed to run the result: copy the folder and run Inquadra.exe.
$ErrorActionPreference = "Stop"
$here = Split-Path -Parent $MyInvocation.MyCommand.Path
Set-Location $here

# Use a local dotnet if the SDK is not on PATH (see DECISIONS.md / project setup).
if (-not (Get-Command dotnet -ErrorAction SilentlyContinue)) {
    $local = "C:\Users\$env:USERNAME\dotnet"
    if (Test-Path "$local\dotnet.exe") { $env:DOTNET_ROOT = $local; $env:PATH = "$local;$env:PATH" }
}
$env:DOTNET_CLI_TELEMETRY_OPTOUT = "1"
$env:DOTNET_NOLOGO = "1"

$out = Join-Path $here "dist\Inquadra"
if (Test-Path $out) { Remove-Item $out -Recurse -Force }

dotnet publish src\Inquadra.App\Inquadra.App.csproj `
    -c Release -r win-x64 --self-contained true `
    -p:PublishSingleFile=false `
    -o $out

Write-Host ""
Write-Host "Portable build pronta in: $out"
Write-Host "Esegui: $out\Inquadra.exe"
