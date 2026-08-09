@echo off
setlocal

cd /d "%~dp0"

set "HOST_NAME=147.182.209.99"
set "DEPLOY_USER=root"
set "SSH_KEY=%~dp0pagosrec_dev"
set "API_BASE_URL=https://api.pagos-recurrentes.com"

if exist "%~dp0deploy_web.local.bat" (
  call "%~dp0deploy_web.local.bat"
)

if "%SUPABASE_URL%"=="" (
  echo.
  set /p "SUPABASE_URL=Supabase URL: "
)

if "%SUPABASE_ANON_KEY%"=="" (
  echo.
  set /p "SUPABASE_ANON_KEY=Supabase anon key: "
)

echo.
echo Desplegando web app en %HOST_NAME%...
echo API: %API_BASE_URL%
echo.

powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0deploy\deploy_web.ps1" ^
  -HostName "%HOST_NAME%" ^
  -User "%DEPLOY_USER%" ^
  -SshKey "%SSH_KEY%" ^
  -ApiBaseUrl "%API_BASE_URL%" ^
  -SupabaseUrl "%SUPABASE_URL%" ^
  -SupabaseAnonKey "%SUPABASE_ANON_KEY%"

if errorlevel 1 (
  echo.
  echo Deploy web fallo.
  pause
  exit /b 1
)

echo.
echo Deploy web terminado.
pause
