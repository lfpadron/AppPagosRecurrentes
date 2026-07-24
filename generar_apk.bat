@echo off
setlocal EnableExtensions EnableDelayedExpansion

set "ROOT_DIR=%~dp0"
set "MOBILE_DIR=%ROOT_DIR%mobile"
set "DIST_DIR=%ROOT_DIR%dist\android"
set "ENV_FILE=%ROOT_DIR%android_build.env"
set "DEFAULT_USER_ID=00000000-0000-0000-0000-000000000001"
set "DEFAULT_API_BASE_URL=https://api.pagos-recurrentes.com"
set "APK_SOURCE=%MOBILE_DIR%\build\app\outputs\flutter-apk\app-release.apk"

set "RUN_CLEAN=1"
set "OPEN_DIR=1"
set "COPY_PATH=1"
for %%A in (%*) do (
  if /I "%%~A"=="--no-clean" set "RUN_CLEAN=0"
  if /I "%%~A"=="--no-open" set "OPEN_DIR=0"
  if /I "%%~A"=="--no-clip" set "COPY_PATH=0"
)

if /I "%~1"=="help" goto :help
if /I "%~1"=="-h" goto :help
if /I "%~1"=="--help" goto :help

if not exist "%MOBILE_DIR%\pubspec.yaml" (
  echo [ERROR] No se encontro mobile\pubspec.yaml.
  echo Ejecuta este .bat desde la raiz del proyecto.
  exit /b 1
)

if exist "%ENV_FILE%" (
  echo [Config] Cargando %ENV_FILE%
  call :load_env "%ENV_FILE%"
) else (
  echo [Config] No existe android_build.env; se usaran variables de entorno o captura manual.
)

set "MODE=%~1"
if "%MODE%"=="" goto :interactive
call :mode_to_api "%MODE%" "%~2"
if errorlevel 1 goto :usage_error
goto :configure

:interactive
echo.
echo ============================================
echo   Pagos Recurrentes - Generar APK Android
echo ============================================
echo.
echo Selecciona API para sincronizacion:
echo   1^) Produccion  https://api.pagos-recurrentes.com
echo   2^) Local emulador Android  http://10.0.2.2:8000
echo   3^) Personalizada
echo.
set /p "CHOICE=Opcion [1]: "
if "%CHOICE%"=="" set "CHOICE=1"
if "%CHOICE%"=="1" set "API_BASE_URL=%DEFAULT_API_BASE_URL%"
if "%CHOICE%"=="2" set "API_BASE_URL=http://10.0.2.2:8000"
if "%CHOICE%"=="3" set /p "API_BASE_URL=Escribe API_BASE_URL: "
if "%API_BASE_URL%"=="" (
  echo [ERROR] Opcion invalida.
  exit /b 1
)
echo.
set /p "CLEAN_ANSWER=Ejecutar flutter clean antes de construir? [S/n]: "
if /I "%CLEAN_ANSWER%"=="N" set "RUN_CLEAN=0"
goto :configure

:configure
if "%API_BASE_URL%"=="" set "API_BASE_URL=%DEFAULT_API_BASE_URL%"
if "%USER_ID%"=="" set "USER_ID=%DEFAULT_USER_ID%"
set "DATA_MODE=local"

call :ensure_supabase
call :timestamp

set "APK_NAME=pagos-recurrentes_%BUILD_STAMP%.apk"
set "APK_DEST=%DIST_DIR%\%APK_NAME%"
set "APK_LATEST=%DIST_DIR%\pagos-recurrentes_latest.apk"

echo.
echo [Resumen]
echo   API_BASE_URL=%API_BASE_URL%
echo   DATA_MODE=%DATA_MODE%
echo   USER_ID=%USER_ID%
if "%SUPABASE_URL%"=="" (
  echo   SUPABASE_URL=no configurada
) else (
  echo   SUPABASE_URL=%SUPABASE_URL%
)
if "%SUPABASE_ANON_KEY%"=="" (
  echo   SUPABASE_ANON_KEY=no configurada
) else (
  echo   SUPABASE_ANON_KEY=configurada
)
echo   Salida=%APK_DEST%
echo.

call :build_apk || exit /b 1
call :copy_apk || exit /b 1
call :post_actions

echo.
echo [OK] APK listo:
echo   %APK_DEST%
echo.
exit /b 0

:mode_to_api
set "MODE_VALUE=%~1"
set "SECOND_VALUE=%~2"
if /I "%MODE_VALUE%"=="prod" (
  set "API_BASE_URL=%DEFAULT_API_BASE_URL%"
  exit /b 0
)
if /I "%MODE_VALUE%"=="production" (
  set "API_BASE_URL=%DEFAULT_API_BASE_URL%"
  exit /b 0
)
if /I "%MODE_VALUE%"=="local" (
  set "API_BASE_URL=http://10.0.2.2:8000"
  exit /b 0
)
if /I "%MODE_VALUE%"=="emulador" (
  set "API_BASE_URL=http://10.0.2.2:8000"
  exit /b 0
)
if /I "%MODE_VALUE%"=="custom" (
  if "%SECOND_VALUE%"=="" exit /b 1
  set "API_BASE_URL=%SECOND_VALUE%"
  exit /b 0
)
if /I "%MODE_VALUE:~0,4%"=="http" (
  set "API_BASE_URL=%MODE_VALUE%"
  exit /b 0
)
exit /b 1

:ensure_supabase
if "%SUPABASE_URL%"=="" (
  echo.
  echo [Auth] SUPABASE_URL no esta configurada.
  set /p "SUPABASE_URL=SUPABASE_URL ^(Enter para omitir auth/sync^): "
)
if "%SUPABASE_ANON_KEY%"=="" (
  echo.
  echo [Auth] SUPABASE_ANON_KEY no esta configurada.
  set /p "SUPABASE_ANON_KEY=SUPABASE_ANON_KEY ^(Enter para omitir auth/sync^): "
)
exit /b 0

:timestamp
set "BUILD_STAMP="
for /f "usebackq delims=" %%I in (`powershell -NoProfile -Command "Get-Date -Format yyyyMMdd_HHmmss"`) do set "BUILD_STAMP=%%I"
if not "%BUILD_STAMP%"=="" exit /b 0
set "BUILD_STAMP=%DATE%_%TIME%"
set "BUILD_STAMP=%BUILD_STAMP:/=-%"
set "BUILD_STAMP=%BUILD_STAMP::=-%"
set "BUILD_STAMP=%BUILD_STAMP:.=-%"
set "BUILD_STAMP=%BUILD_STAMP:,=-%"
set "BUILD_STAMP=%BUILD_STAMP: =0%"
exit /b 0

:build_apk
echo.
echo [1/3] Preparando Flutter...
cd /d "%MOBILE_DIR%" || exit /b 1
if "%RUN_CLEAN%"=="1" (
  call flutter clean
  if errorlevel 1 exit /b 1
) else (
  echo [Flutter] Omitiendo flutter clean.
)
call flutter pub get
if errorlevel 1 exit /b 1

echo.
echo [2/3] Construyendo APK release...
call flutter build apk --release "--dart-define=API_BASE_URL=%API_BASE_URL%" "--dart-define=USER_ID=%USER_ID%" "--dart-define=DATA_MODE=%DATA_MODE%" "--dart-define=SUPABASE_URL=%SUPABASE_URL%" "--dart-define=SUPABASE_ANON_KEY=%SUPABASE_ANON_KEY%"
if errorlevel 1 exit /b 1
exit /b 0

:copy_apk
echo.
echo [3/3] Copiando APK a dist\android...
if not exist "%APK_SOURCE%" (
  echo [ERROR] No se encontro APK generado:
  echo   %APK_SOURCE%
  exit /b 1
)
if not exist "%DIST_DIR%" mkdir "%DIST_DIR%"
copy /Y "%APK_SOURCE%" "%APK_DEST%" >nul
if errorlevel 1 exit /b 1
copy /Y "%APK_SOURCE%" "%APK_LATEST%" >nul
if errorlevel 1 exit /b 1
echo Copia versionada: %APK_DEST%
echo Copia rapida:     %APK_LATEST%
exit /b 0

:post_actions
if "%COPY_PATH%"=="1" (
  echo %DIST_DIR%| clip
  echo [Portapapeles] Ruta de carpeta copiada: %DIST_DIR%
)
if "%OPEN_DIR%"=="1" (
  start "" "%DIST_DIR%"
)
exit /b 0

:load_env
for /f "usebackq eol=# tokens=1,* delims==" %%A in ("%~1") do (
  if not "%%~A"=="" set "%%~A=%%~B"
)
exit /b 0

:usage_error
echo [ERROR] Opcion no reconocida.
echo.
goto :help

:help
echo.
echo Uso:
echo   generar_apk.bat
echo   generar_apk.bat prod
echo   generar_apk.bat local
echo   generar_apk.bat custom https://api.tu-dominio.com
echo   generar_apk.bat https://api.tu-dominio.com
echo.
echo Opciones:
echo   --no-clean   No ejecutar flutter clean.
echo   --no-open    No abrir Explorer al terminar.
echo   --no-clip    No copiar la ruta de salida al portapapeles.
echo.
echo Config opcional:
echo   Crea android_build.env junto a este script con:
echo     SUPABASE_URL=https://TU_PROYECTO.supabase.co
echo     SUPABASE_ANON_KEY=TU_SUPABASE_ANON_PUBLIC_KEY
echo.
exit /b 0
