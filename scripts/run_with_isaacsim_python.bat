@echo off
rem Run a command using Isaac Sim's bundled Python (e.g. _isaac_sim\python.bat).
rem Use this to train/run with the same Python that Isaac Sim uses, avoiding
rem conda/CUDA conflicts.
rem
rem Usage (script path and args passed to Isaac Sim Python):
rem   call scripts\run_with_isaacsim_python.bat src\holosoma\holosoma\train_agent.py exp:t1-29dof-fast-sac simulator:isaacsim ...
rem   call scripts\run_with_isaacsim_python.bat -m holosoma.train_agent exp:t1-29dof-fast-sac simulator:isaacsim ...

set "SCRIPT_DIR=%~dp0"
set "ROOT_DIR=%SCRIPT_DIR%.."

set "ISAACSIM_PYTHON=%ROOT_DIR%\_isaac_sim\python.bat"
if not exist "%ISAACSIM_PYTHON%" (
    echo [ERROR] Isaac Sim bundled Python not found: %ISAACSIM_PYTHON%
    echo.
    echo Install Isaac Sim standalone under the project as _isaac_sim, or use
    echo the conda environment instead: call scripts\source_isaacsim_setup.bat
    exit /b 1
)

rem So that Isaac Sim Python can import holosoma
if defined PYTHONPATH (
    set "PYTHONPATH=%ROOT_DIR%\src;%PYTHONPATH%"
) else (
    set "PYTHONPATH=%ROOT_DIR%\src"
)

set "OMNI_KIT_ACCEPT_EULA=1"

if "%~1"=="" (
    echo Usage: call scripts\run_with_isaacsim_python.bat ^<script.py^> [args...]
    echo        or: call scripts\run_with_isaacsim_python.bat -m holosoma.train_agent [args...]
    exit /b 1
)

call "%ISAACSIM_PYTHON%" %*
exit /b %ERRORLEVEL%
