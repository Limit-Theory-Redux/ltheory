# Starts a developer testbed (a scenario that is not part of the game:
# Config/Scenarios/Developer.lua). Run from anywhere:
#
#   tools\testbeds\run.ps1 <testbed> [engine options, e.g. --headless]
#
# $env:LTR_SEED picks another seed.
#
# The binary is the first of bin\meridian.exe, bin\ltr.exe, target\release-fast,
# target\release and target\debug; $env:MERIDIAN_BIN overrides it.
param([string]$Testbed)

$states = [ordered]@{
    weapons   = 'Testbeds/WeaponSystem'
    explosion = 'Testbeds/Explosion'
    sensors   = 'Testbeds/Sensor'
    planet    = 'PlanetTest'
    moon      = 'MoonTest'
}

if (-not $Testbed -or -not $states.Contains($Testbed)) {
    if ($Testbed) { Write-Error "No testbed '$Testbed'." }
    Write-Host 'Usage: tools\testbeds\run.ps1 <testbed> [engine options]'
    foreach ($name in $states.Keys) { Write-Host ("  {0,-10} {1}" -f $name, $states[$name]) }
    exit $(if ($Testbed) { 2 } else { 0 })
}

$root = Resolve-Path (Join-Path $PSScriptRoot '..\..')
Set-Location $root
$bin = $env:MERIDIAN_BIN
if (-not $bin) {
    foreach ($candidate in 'bin\meridian.exe', 'bin\ltr.exe', 'target\release-fast\meridian.exe',
                           'target\release\meridian.exe', 'target\debug\meridian.exe') {
        if (Test-Path $candidate) { $bin = $candidate; break }
    }
}
if (-not $bin) {
    Write-Error 'No meridian binary: build one (cargo build --profile release-fast) or set MERIDIAN_BIN.'
    exit 1
}
& $bin @args $states[$Testbed]
exit $LASTEXITCODE
