# Builds NTA Remote Host Setup (nta/setup) into a single exe for .NET Framework 4.8, which is part of
# Windows 10 and 11. Needs the Roslyn C# compiler that comes with Visual Studio / Build Tools
# (on GitHub's windows-2022 runners it is already there).
#
#   pwsh nta/setup/build.ps1 [-Build 123] [-Version 0.40.1] [-Out nta/setup/out/NTARemoteHostSetup-x64.exe]
param(
  [string]$Build = '0',
  [string]$Version = $env:NTA_VERSION, # shown to people as V<version>; empty = "dev"
  [string]$Out = (Join-Path $PSScriptRoot 'out\NTARemoteHostSetup-x64.exe')
)
$ErrorActionPreference = 'Stop'
$root = $PSScriptRoot
$repo = Resolve-Path (Join-Path $root '..\..')

$vswhere = Join-Path ${env:ProgramFiles(x86)} 'Microsoft Visual Studio\Installer\vswhere.exe'
$csc = $null
if (Test-Path $vswhere) {
  $csc = & $vswhere -latest -products * -requires Microsoft.Component.MSBuild -find 'MSBuild\**\Bin\Roslyn\csc.exe' | Select-Object -First 1
}
if (-not $csc) { throw 'The Roslyn C# compiler (csc.exe from Visual Studio or Build Tools) was not found.' }

# Compile against the .NET Framework 4.8 reference assemblies when installed, else the in-box 4.x runtime.
$refs = Join-Path ${env:ProgramFiles(x86)} 'Reference Assemblies\Microsoft\Framework\.NETFramework\v4.8'
if (-not (Test-Path (Join-Path $refs 'mscorlib.dll'))) { $refs = Join-Path $env:WINDIR 'Microsoft.NET\Framework64\v4.0.30319' }

$obj = Join-Path $root 'obj'
New-Item -ItemType Directory -Force -Path $obj, (Split-Path $Out) | Out-Null
$n = [int]($Build -replace '[^0-9]', '0')
$label = if ($Version) { "V$Version" } else { 'dev' }
Set-Content -Path (Join-Path $obj 'Version.cs') -Encoding UTF8 -Value @(
  '[assembly: System.Reflection.AssemblyVersion("1.0.' + $n + '.0")]'
  '[assembly: System.Reflection.AssemblyFileVersion("1.0.' + $n + '.0")]'
  '[assembly: System.Reflection.AssemblyInformationalVersion("' + $label + '")]'
)

$sources = @(Get-ChildItem (Join-Path $root 'src\*.cs') | ForEach-Object FullName) + (Join-Path $obj 'Version.cs')
$cscArgs = @(
  '/nologo', '/noconfig', '/nostdlib+', '/target:winexe', '/platform:x64', '/optimize+', '/langversion:7.3',
  '/deterministic', '/warnaserror-', "/out:$Out",
  "/win32manifest:$(Join-Path $root 'app.manifest')",
  "/win32icon:$(Join-Path $repo 'nta\branding\host\icon.ico')",
  "/resource:$(Join-Path $repo 'nta\branding\source\nta-logo-white.png'),NTA.Logo.png"
)
foreach ($r in 'mscorlib', 'System', 'System.Core', 'System.Drawing', 'System.Windows.Forms', 'System.Web.Extensions', 'System.ServiceProcess') {
  $cscArgs += "/reference:$(Join-Path $refs "$r.dll")"
}
& $csc @cscArgs @sources
if ($LASTEXITCODE -ne 0) { throw "csc failed ($LASTEXITCODE)" }
$hash = (Get-FileHash $Out -Algorithm SHA256).Hash.ToLower()
Write-Host "Built $Out ($label, 1.0.$n, $((Get-Item $Out).Length) bytes, sha256 $hash)"
