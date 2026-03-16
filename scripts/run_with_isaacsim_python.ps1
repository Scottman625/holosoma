<#
.SYNOPSIS
    Run a command using Isaac Sim's bundled Python (_isaac_sim\python.bat).

.DESCRIPTION
    Use this to train/run with the same Python that Isaac Sim uses, avoiding
    conda/CUDA conflicts. Sets PYTHONPATH so the bundled Python can import holosoma.

.PARAMETER Command
    The command to run (e.g. "python", "python -m holosoma.train_agent", or full path to script).
    Remaining arguments are passed through.

.EXAMPLE
    .\scripts\run_with_isaacsim_python.ps1 src/holosoma/holosoma/train_agent.py exp:t1-29dof-fast-sac simulator:isaacsim
.EXAMPLE
    .\scripts\run_with_isaacsim_python.ps1 -m holosoma.train_agent exp:t1-29dof-fast-sac simulator:isaacsim
#>

param(
    [Parameter(ValueFromRemainingArguments = $true)]
    [string[]] $Command
)

$ErrorActionPreference = "Stop"
$scriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$rootDir = (Resolve-Path (Join-Path $scriptDir "..")).Path

$isaacsimPython = Join-Path $rootDir "_isaac_sim\python.bat"
if (-not (Test-Path $isaacsimPython)) {
    Write-Error @"
Isaac Sim bundled Python not found: $isaacsimPython

Install Isaac Sim standalone under the project as _isaac_sim, or use
the conda environment instead: . .\scripts\source_isaacsim_setup.ps1
"@
}

$holosomaSrc = Join-Path $rootDir "src"
if ($env:PYTHONPATH) {
    $env:PYTHONPATH = "$holosomaSrc;$env:PYTHONPATH"
} else {
    $env:PYTHONPATH = $holosomaSrc
}
$env:OMNI_KIT_ACCEPT_EULA = "1"

if (-not $Command -or $Command.Count -eq 0) {
    Write-Host "Usage: .\scripts\run_with_isaacsim_python.ps1 <script.py> [args...]" -ForegroundColor Yellow
    Write-Host "   or: .\scripts\run_with_isaacsim_python.ps1 -m holosoma.train_agent [args...]" -ForegroundColor Yellow
    exit 1
}

& $isaacsimPython @Command
exit $LASTEXITCODE
