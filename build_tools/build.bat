@echo off
setlocal
pushd "%~dp0.." || exit /b 1
where py >nul 2>&1
if errorlevel 1 (
    python -B build.py --platform windows --arch all
) else (
    py -3 -B build.py --platform windows --arch all
)
if errorlevel 1 (
    popd
    pause
    exit /b 1
)
start "" "%CD%\dist"
popd
