@echo off
rem Launches Project Colony with the winget-installed Godot 4.7.2 (windowed exe, no console).
rem "start" detaches the game, then this window closes immediately.
set "GODOT=%LOCALAPPDATA%\Microsoft\WinGet\Packages\GodotEngine.GodotEngine_Microsoft.Winget.Source_8wekyb3d8bbwe\Godot_v4.7.2-stable_win64.exe"
if not exist "%GODOT%" (
  echo Godot not found at "%GODOT%". Install it with: winget install GodotEngine.GodotEngine --scope user
  pause
  exit /b 1
)
start "" "%GODOT%" --path "%~dp0." %*
exit
