@echo off
rem Install holosoma and its dependencies into Isaac Sim's Python environment.
rem Run from repo root. Use this when running training via _isaac_sim\python.bat or launch_isaacsim.bat -p.
rem
rem Usage: call scripts\install_holosoma_in_isaacsim.bat

set "SCRIPT_DIR=%~dp0"
set "ROOT_DIR=%SCRIPT_DIR%.."

set "ISAAC_PYTHON=%ROOT_DIR%\_isaac_sim\python.bat"
if not exist "%ISAAC_PYTHON%" (
    echo [ERROR] Isaac Sim python.bat not found: %ISAAC_PYTHON%
    exit /b 1
)

echo [INFO] Installing holosoma into Isaac Sim Python environment...
echo [INFO] Using: %ISAAC_PYTHON%
"%ISAAC_PYTHON%" -m pip install --upgrade pip
"%ISAAC_PYTHON%" -m pip install -e "%ROOT_DIR%\src\holosoma"
if errorlevel 1 (
    echo [ERROR] pip install failed.
    exit /b 1
)
echo [INFO] Done. Run training with: scripts\launch_isaacsim.bat -p src\holosoma\holosoma\train_agent.py ...
exit /b 0
