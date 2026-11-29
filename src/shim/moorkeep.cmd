@echo off
rem Moorkeep shim. Stable on purpose: updates switch versions through current.txt and
rem do not rewrite this file while it may be running.
rem For the menu and shortcuts. Pass-through ("exec") needs moorkeep.ps1: cmd.exe
rem re-reads batch arguments, so a .cmd cannot forward them safely.
setlocal EnableExtensions DisableDelayedExpansion
title Moorkeep

set "MOORKEEP_PREVIOUS_PSEP=%PSExecutionPolicyPreference%"
set "MOORKEEP_SHIM=1"
set "MOORKEEP_FROM_CMD=1"
rem A PSModulePath inherited from PowerShell 7 can break Windows PowerShell 5.1.
rem Clear it for the launcher; claude gets the original value back.
set "MOORKEEP_PREVIOUS_PSMODULEPATH=%PSModulePath%"
set "PSModulePath="

rem No argument inspection here: cmd.exe cannot parse arbitrary arguments safely.
set "MK_PAUSE=1"
if defined MOORKEEP_NO_PAUSE set "MK_PAUSE="

set "MK_VERSION="
if exist "%~dp0current.txt" set /p MK_VERSION=<"%~dp0current.txt"
if not defined MK_VERSION goto :broken
set "MK_ENTRY=%~dp0versions\%MK_VERSION%\moorkeep.ps1"
if not exist "%MK_ENTRY%" goto :broken

"%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe" -NoLogo -NoProfile -ExecutionPolicy RemoteSigned -File "%MK_ENTRY%" %*
set "MK_CODE=%ERRORLEVEL%"
if "%MK_CODE%"=="0" goto :end
if not defined MK_PAUSE goto :end
echo.
echo [ERROR] Moorkeep exited with code %MK_CODE%. The message above explains why.
echo         No Claude Code session was affected.
pause
goto :end

:broken
set "MK_CODE=72"
echo [ERROR] The Moorkeep installation in "%~dp0" is incomplete.
echo         Run Install.ps1 again from a release package.
if defined MK_PAUSE pause

:end
endlocal & exit /b %MK_CODE%
