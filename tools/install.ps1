# Install Recur for OBS on Windows (run in an administrator PowerShell from the unzipped release folder,
# or after a build). Copies recur\ into C:\ProgramData\obs-studio\plugins\. Restart OBS afterwards,
# then Sources > + > Recur; the dock opens by itself the first time (afterwards from Docks > Recur).
param([string]$From = "")
$ErrorActionPreference = "Stop"
if (-not $From) {
  $here = Split-Path -Parent $MyInvocation.MyCommand.Path
  foreach ($c in @("$here\recur", "$here\..\build\stage\recur")) {
    if (Test-Path "$c\recur.dll") { $From = $c; break }
  }
}
if (-not $From -or -not (Test-Path "$From\recur.dll")) { throw "could not find recur\recur.dll" }
$dest = "$env:ProgramData\obs-studio\plugins\recur"
if (Test-Path $dest) { Remove-Item -Recurse -Force $dest }
New-Item -ItemType Directory -Force -Path (Split-Path -Parent $dest) | Out-Null
Copy-Item -Recurse $From $dest
Write-Host "installed -> $dest  (restart OBS, then Sources > + > Recur; the dock is under Docks > Recur)"
