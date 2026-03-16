@echo off

rem Windows helper to activate IsaacSim conda environment in Command Prompt.
rem Usage:
rem   call scripts\source_isaacsim_setup.bat

set "SCRIPT_DIR=%~dp0"
set "COMMON_SH=%SCRIPT_DIR%source_common.sh"

call :load_common_vars
call :detect_conda

if not defined CONDA_ENV_NAME set "CONDA_ENV_NAME=myenv"
echo conda environment name is set to: %CONDA_ENV_NAME%

set "OMNI_KIT_ACCEPT_EULA=1"

if not defined CONDA_BAT (
    echo [WARNING] Conda CLI not found in PATH and not detected under CONDA_ROOT.
    echo           Use PowerShell script instead:
    echo             . .\scripts\source_isaacsim_setup.ps1
    goto :summary
)

call :activate_env "%CONDA_ENV_NAME%"
if errorlevel 1 (
    set "REQUESTED_ENV=%CONDA_ENV_NAME%"
    for %%E in (myenv myenv base) do (
        if /I not "%%~E"=="%REQUESTED_ENV%" (
            call :activate_env "%%~E"
            if not errorlevel 1 (
                set "CONDA_ENV_NAME=%%~E"
                echo [WARNING] Conda environment '%REQUESTED_ENV%' was not found. Falling back to '%%~E'.
                goto :summary
            )
        )
    )
    echo [WARNING] Conda environment '%REQUESTED_ENV%' was not found.
    echo           Create it first, or set CONDA_ENV_NAME to an existing environment before calling this script.
)

goto :summary

:load_common_vars
if not exist "%COMMON_SH%" goto :eof

for /f "usebackq tokens=1,* delims==" %%A in (`findstr /R /C:"^[ ]*WORKSPACE_DIR[ ]*=" /C:"^[ ]*CONDA_ROOT[ ]*=" "%COMMON_SH%"`) do (
    if /I "%%~A"=="WORKSPACE_DIR" set "WORKSPACE_DIR=%%~B"
    if /I "%%~A"=="CONDA_ROOT" set "CONDA_ROOT=%%~B"
)

if defined WORKSPACE_DIR (
    set "WORKSPACE_DIR=%WORKSPACE_DIR:$HOME=%USERPROFILE%%"
    set "WORKSPACE_DIR=%WORKSPACE_DIR:/=\%"
)

if defined CONDA_ROOT (
    if defined WORKSPACE_DIR (
        if /I "%CONDA_ROOT:~0,15%"=="$WORKSPACE_DIR/" set "CONDA_ROOT=%WORKSPACE_DIR%%CONDA_ROOT:~15%"
        if /I "%CONDA_ROOT:~0,15%"=="$WORKSPACE_DIR\" set "CONDA_ROOT=%WORKSPACE_DIR%%CONDA_ROOT:~15%"
    )
    set "CONDA_ROOT=%CONDA_ROOT:$HOME=%USERPROFILE%%"
    set "CONDA_ROOT=%CONDA_ROOT:/=\%"
)

goto :eof

:detect_conda
set "CONDA_BAT="

if defined CONDA_ROOT (
    if exist "%CONDA_ROOT%\condabin\conda.bat" set "CONDA_BAT=%CONDA_ROOT%\condabin\conda.bat"
)

if not defined CONDA_BAT (
    for /f "delims=" %%I in ('where conda.bat 2^>nul') do (
        if not defined CONDA_BAT set "CONDA_BAT=%%I"
    )
)

if not defined CONDA_BAT (
    for %%D in (
        "%USERPROFILE%\miniconda3"
        "%USERPROFILE%\anaconda3"
        "C:\ProgramData\miniconda3"
        "C:\ProgramData\anaconda3"
        "%LOCALAPPDATA%\miniconda3"
        "%LOCALAPPDATA%\anaconda3"
    ) do (
        if not defined CONDA_BAT (
            if exist "%%~fD\condabin\conda.bat" (
                set "CONDA_ROOT=%%~fD"
                set "CONDA_BAT=%%~fD\condabin\conda.bat"
                echo Detected local conda install at: %CONDA_ROOT%
            )
        )
    )
)

if defined CONDA_BAT (
    if not defined CONDA_ROOT (
        for %%I in ("%CONDA_BAT%\..\..") do set "CONDA_ROOT=%%~fI"
    ) else (
        if not exist "%CONDA_ROOT%" (
            for %%I in ("%CONDA_BAT%\..\..") do set "CONDA_ROOT=%%~fI"
        )
    )
)

goto :eof

:activate_env
set "TARGET_ENV=%~1"
call "%CONDA_BAT%" activate "%TARGET_ENV%" >nul 2>&1
if errorlevel 1 exit /b 1
if /I "%CONDA_DEFAULT_ENV%"=="%TARGET_ENV%" exit /b 0
exit /b 1

:summary
echo.
echo === Environment Summary ===
echo CONDA_ROOT: %CONDA_ROOT%
echo CONDA_ENV_NAME: %CONDA_ENV_NAME%
echo OMNI_KIT_ACCEPT_EULA: %OMNI_KIT_ACCEPT_EULA%
echo.
echo To apply these settings to current cmd.exe session, call this file
echo   call scripts\source_isaacsim_setup.bat
goto :eof
