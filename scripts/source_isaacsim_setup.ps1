<#
.SYNOPSIS
PowerShell helper to replicate the effects of scripts/source_isaacsim_setup.sh

This script:
- reads `scripts/source_common.sh` to pick up `WORKSPACE_DIR` / `CONDA_ROOT` if present
- sets `$env:CONDA_ENV_NAME` (default `rl_gpu`) and `$env:OMNI_KIT_ACCEPT_EULA`
- attempts to `conda activate` the environment if possible, otherwise prints guidance
- lists manual items that may need verification (e.g. contents of `source_common.sh`)

USAGE (PowerShell):
  .\scripts\source_isaacsim_setup.ps1   # dot-source to keep env vars in current session
#>

# Resolve script directory
$scriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path

# Read source_common.sh (if exists) and map a few assignments into environment variables
$commonPath = Join-Path $scriptDir 'source_common.sh'
if (Test-Path $commonPath) {
    $lines = Get-Content $commonPath
    foreach ($line in $lines) {
        if ($line -match '^[\s]*WORKSPACE_DIR\s*=\s*(.+)$') {
            $val = $Matches[1].Trim()
            $val = $val -replace '\$HOME', $env:USERPROFILE
            # do not fail if Resolve-Path cannot find it; keep literal if unresolved
            try { $env:WORKSPACE_DIR = (Resolve-Path -Path $val -ErrorAction Stop).Path } catch { $env:WORKSPACE_DIR = $val }
        }
        if ($line -match '^[\s]*CONDA_ROOT\s*=\s*(.+)$') {
            $val = $Matches[1].Trim()
            $val = $val -replace '\$WORKSPACE_DIR', $env:WORKSPACE_DIR
            $val = $val -replace '\$HOME', $env:USERPROFILE
            $env:CONDA_ROOT = ($val -replace '/', '\\')
        }
    }
}

# If CONDA_ROOT from shell config is missing on this machine, auto-detect common Windows installs.
if (-not $env:CONDA_ROOT -or -not (Test-Path $env:CONDA_ROOT)) {
    $candidateCondaRoots = @(
        "$env:USERPROFILE\\miniconda3",
        "$env:USERPROFILE\\anaconda3",
        "C:\\ProgramData\\miniconda3",
        "C:\\ProgramData\\anaconda3",
        "$env:LOCALAPPDATA\\miniconda3",
        "$env:LOCALAPPDATA\\anaconda3"
    )

    foreach ($candidate in $candidateCondaRoots) {
        if (Test-Path (Join-Path $candidate 'condabin\\conda.bat')) {
            $env:CONDA_ROOT = $candidate
            Write-Host "Detected local conda install at: $($env:CONDA_ROOT)" -ForegroundColor Cyan
            break
        }
    }
}

# Default env name
if (-not $env:CONDA_ENV_NAME -or $env:CONDA_ENV_NAME -eq '') { $env:CONDA_ENV_NAME = 'rl_gpu' }
Write-Host "conda environment name is set to: $($env:CONDA_ENV_NAME)"

# Set OMNI_KIT_ACCEPT_EULA as the shell script does
$env:OMNI_KIT_ACCEPT_EULA = '1'

function Test-CondaEnvironmentExists {
    param([string]$EnvName)

    try {
        $json = conda env list --json 2>$null | Out-String
        if (-not $json) { return $false }
        $envInfo = $json | ConvertFrom-Json
        if (-not $envInfo.envs) { return $false }

        foreach ($envPath in $envInfo.envs) {
            if ((Split-Path -Leaf $envPath) -eq $EnvName) {
                return $true
            }
        }
    } catch {
        return $false
    }

    return $false
}

function Get-CondaEnvironmentNames {
    try {
        $json = conda env list --json 2>$null | Out-String
        if (-not $json) { return @() }
        $envInfo = $json | ConvertFrom-Json
        if (-not $envInfo.envs) { return @() }

        $names = @()
        foreach ($envPath in $envInfo.envs) {
            $names += (Split-Path -Leaf $envPath)
        }
        return ($names | Where-Object { $_ -and $_ -ne '' } | Select-Object -Unique)
    } catch {
        return @()
    }
}

# Try to activate conda environment
$activated = $false
$condaAvailable = $false
$envMissing = $false
if (Get-Command conda -ErrorAction SilentlyContinue) {
    $condaAvailable = $true
    if (Test-CondaEnvironmentExists -EnvName $env:CONDA_ENV_NAME) {
        Write-Host "Activating conda environment $($env:CONDA_ENV_NAME) using 'conda activate'"
        conda activate $env:CONDA_ENV_NAME
        if ($env:CONDA_DEFAULT_ENV -eq $env:CONDA_ENV_NAME) {
            $activated = $true
        }
    } else {
        $envMissing = $true
    }
} else {
    if ($env:CONDA_ROOT -and (Test-Path $env:CONDA_ROOT)) {
        $condaBat = Join-Path $env:CONDA_ROOT 'condabin\conda.bat'
        if (Test-Path $condaBat) {
            $condaAvailable = $true
            Write-Host "Found conda batch at: $condaBat" -ForegroundColor Yellow
            Write-Host "Initializing conda for current PowerShell session..." -ForegroundColor Yellow
            try {
                $hookScript = & $condaBat 'shell.powershell' 'hook' 2>$null
                if ($hookScript) {
                    Invoke-Expression ($hookScript | Out-String)
                    if (Test-CondaEnvironmentExists -EnvName $env:CONDA_ENV_NAME) {
                        Write-Host "Activating conda environment $($env:CONDA_ENV_NAME) using 'conda activate'"
                        conda activate $env:CONDA_ENV_NAME
                        if ($env:CONDA_DEFAULT_ENV -eq $env:CONDA_ENV_NAME) {
                            $activated = $true
                        }
                    } else {
                        $envMissing = $true
                    }
                }
            } catch {
                $activated = $false
            }
        }
    }
}

if (-not $activated) {
    if ($envMissing) {
        $requestedEnv = $env:CONDA_ENV_NAME
        $availableEnvNames = Get-CondaEnvironmentNames
        $fallbackOrder = @('rl_gpu', 'myenv', 'base')
        $fallbackEnv = $null
        foreach ($candidateEnv in $fallbackOrder) {
            if ($availableEnvNames -contains $candidateEnv) {
                $fallbackEnv = $candidateEnv
                break
            }
        }

        if ($fallbackEnv) {
            Write-Warning "Conda environment '$requestedEnv' was not found. Falling back to '$fallbackEnv'."
            conda activate $fallbackEnv
            if ($env:CONDA_DEFAULT_ENV -eq $fallbackEnv) {
                $env:CONDA_ENV_NAME = $fallbackEnv
                $activated = $true
            }
        }

        if (-not $activated) {
            Write-Warning "Conda environment '$requestedEnv' was not found."
            Write-Host "Create it with your project setup script (for example: '.\\scripts\\setup_isaacsim.sh' in bash), or set a different env name before sourcing:" -ForegroundColor Cyan
            Write-Host "  `$env:CONDA_ENV_NAME = 'myenv'" -ForegroundColor Cyan
        }
    } elseif (-not $condaAvailable) {
        Write-Warning "Conda CLI not found in PATH and not detected under CONDA_ROOT."
        Write-Host "To enable 'conda activate' in PowerShell run: 'conda init powershell' (then restart the shell)." -ForegroundColor Cyan
        Write-Host "Or run the original script from Git Bash / WSL: 'source scripts/source_isaacsim_setup.sh'" -ForegroundColor Cyan
    }
}

# Summary and manual confirmation items
Write-Host "`n=== Environment Summary ==="
Write-Host "CONDA_ROOT: $($env:CONDA_ROOT)"
Write-Host "CONDA_ENV_NAME: $($env:CONDA_ENV_NAME)"
Write-Host "OMNI_KIT_ACCEPT_EULA: $($env:OMNI_KIT_ACCEPT_EULA)"

Write-Host "`nManual checks you may need to perform:" -ForegroundColor Yellow
Write-Host " - Verify that values in 'scripts/source_common.sh' are compatible with Windows paths." -ForegroundColor Yellow
Write-Host " - If the bash script sources other scripts that set additional variables, add equivalent assignments here or run the bash script in WSL/Git Bash." -ForegroundColor Yellow
Write-Host " - If conda activation fails, run 'conda init powershell' then restart PowerShell, or activate in a Bash session." -ForegroundColor Yellow

Write-Host "`nTo apply these settings to your current PowerShell session, dot-source this file:" -ForegroundColor Green
Write-Host "  . .\scripts\source_isaacsim_setup.ps1" -ForegroundColor Green
Write-Host "`nTo use Isaac Sim's bundled Python instead (e.g. to avoid conda/CUDA conflicts), run:" -ForegroundColor Cyan
Write-Host "  .\scripts\run_with_isaacsim_python.ps1 src/holosoma/holosoma/train_agent.py exp:... simulator:isaacsim ..." -ForegroundColor Cyan
