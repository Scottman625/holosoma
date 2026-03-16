@echo off
setlocal EnableDelayedExpansion

rem Launch Isaac Sim on Windows, or run a Python script with Isaac Sim's Python (GPU).
rem Usage:
rem   call scripts\launch_isaacsim.bat
rem       Launch Isaac Sim GUI.
rem   call scripts\launch_isaacsim.bat -p script.py [args...]
rem       Run script with Isaac Sim's python.bat (uses GPU, same as run_with_isaacsim_python.bat).

set "SCRIPT_DIR=%~dp0"
set "ROOT_DIR=%SCRIPT_DIR%.."
set "ISAAC_DIR=%ROOT_DIR%\_isaac_sim"

rem -p: run Python script with Isaac Sim's bundled Python (GPU). Skip conda summary.
rem Use goto so %* is expanded after shift (in same ( ) block %* is parsed before shift).
if "%~1"=="-p" (
    shift /1
    goto run_python_part
)
goto :skip_run_python

:run_python_part
rem Capture post-shift args at runtime (batch expands %* at parse time otherwise).
set "RUN_ARGS=%*"
call :run_with_isaac_python %RUN_ARGS%
exit /b %ERRORLEVEL%

:run_with_isaac_python
set "OMNI_KIT_ACCEPT_EULA=1"
set "ISAACSIM_PYTHON="
if exist "!ISAAC_DIR!\python.bat" set "ISAACSIM_PYTHON=!ISAAC_DIR!\python.bat"
if not defined ISAACSIM_PYTHON if exist "!ISAAC_DIR!\python\python.bat" set "ISAACSIM_PYTHON=!ISAAC_DIR!\python\python.bat"
if defined ISAACSIM_PYTHON (
    if defined PYTHONPATH (
        set "PYTHONPATH=%ROOT_DIR%\src;!PYTHONPATH!"
    ) else (
        set "PYTHONPATH=%ROOT_DIR%\src"
    )
    echo [INFO] Running script with Isaac Sim Python ^(GPU^)
    call "!ISAACSIM_PYTHON!" %*
    exit /b %ERRORLEVEL%
)
set "ISAACSIM_EXE=!ISAAC_DIR!\isaac-sim.bat"
if not exist "!ISAACSIM_EXE!" (
    echo [ERROR] Isaac Sim python.bat and isaac-sim.bat not found under _isaac_sim.
    exit /b 1
)
if defined PYTHONPATH (
    set "PYTHONPATH=%ROOT_DIR%\src;!PYTHONPATH!"
) else (
    set "PYTHONPATH=%ROOT_DIR%\src"
)
echo [INFO] Running script with Isaac Sim ^(fallback^)
call "!ISAACSIM_EXE!" %*
goto :eof
:skip_run_python

call "%SCRIPT_DIR%source_isaacsim_setup.bat"
if errorlevel 1 (
    echo [ERROR] Failed to initialize IsaacSim environment.
    exit /b 1
)

set "ISAACSIM_EXE=%ROOT_DIR%\_isaac_sim\isaac-sim.bat"
if not exist "%ISAACSIM_EXE%" (
    echo [ERROR] Isaac Sim launcher not found: %ISAACSIM_EXE%
    exit /b 1
)

echo [INFO] Launching Isaac Sim: %ISAACSIM_EXE%
call "%ISAACSIM_EXE%" %*
exit /b %ERRORLEVEL%
