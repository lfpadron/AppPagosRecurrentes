param(
  [string]$HostName = "pagos-recurrentes.com",
  [string]$User = "root",
  [string]$SshKey = ".\pagosrec_dev",
  [string]$ApiBaseUrl = "https://api.pagos-recurrentes.com",
  [string]$SupabaseUrl = "",
  [string]$SupabaseAnonKey = "",
  [string]$RemotePath = "/var/www/pagos-recurrentes-app"
)

$ErrorActionPreference = "Stop"
$RootDir = Resolve-Path (Join-Path $PSScriptRoot "..")
$MobileDir = Join-Path $RootDir "mobile"
$BuildDir = Join-Path $MobileDir "build\web"
$DeployStamp = Get-Date -Format "yyyyMMdd_HHmmss"
$RemoteTarget = "${User}@${HostName}"

function Invoke-CheckedCommand {
  param(
    [Parameter(Mandatory = $true)]
    [string]$FilePath,
    [Parameter(Mandatory = $true)]
    [string[]]$ArgumentList
  )

  & $FilePath @ArgumentList
  if ($LASTEXITCODE -ne 0) {
    throw "$FilePath fallo con codigo $LASTEXITCODE"
  }
}

Write-Host ""
Write-Host "[1/3] Construyendo Flutter Web sin cache PWA..."
Push-Location $MobileDir
try {
  Invoke-CheckedCommand -FilePath "flutter" -ArgumentList @("clean")
  Invoke-CheckedCommand -FilePath "flutter" -ArgumentList @("pub", "get")
  $buildArgs = @(
    "build",
    "web",
    "--release",
    "--no-wasm-dry-run",
    "--pwa-strategy=none",
    "--dart-define=API_BASE_URL=$ApiBaseUrl",
    "--dart-define=DATA_MODE=api",
    "--dart-define=APP_BUILD_STAMP=$DeployStamp"
  )
  if ($SupabaseUrl -ne "") {
    $buildArgs += "--dart-define=SUPABASE_URL=$SupabaseUrl"
  }
  if ($SupabaseAnonKey -ne "") {
    $buildArgs += "--dart-define=SUPABASE_ANON_KEY=$SupabaseAnonKey"
  }
  Invoke-CheckedCommand -FilePath "flutter" -ArgumentList $buildArgs
} finally {
  Pop-Location
}

if (-not (Test-Path $BuildDir)) {
  throw "No existe $BuildDir"
}

$VersionFile = Join-Path $BuildDir "deploy-version.txt"
@(
  "app=pagos-recurrentes-web"
  "build_stamp=$DeployStamp"
  "built_at_local=$((Get-Date).ToString("yyyy-MM-dd HH:mm:ss"))"
  "api_base_url=$ApiBaseUrl"
  "pwa_strategy=none"
) | Set-Content -Path $VersionFile -Encoding UTF8

Write-Host ""
Write-Host "[2/3] Preparando directorio remoto y subiendo build a ${RemoteTarget}:$RemotePath..."
$RemotePrepCommand = "case '$RemotePath' in /var/www/*) mkdir -p '$RemotePath' && find '$RemotePath' -mindepth 1 -maxdepth 1 -exec rm -rf {} \; ;; *) echo 'RemotePath no permitido: $RemotePath' >&2; exit 1 ;; esac"
Invoke-CheckedCommand -FilePath "ssh" -ArgumentList @("-i", $SshKey, $RemoteTarget, $RemotePrepCommand)
Invoke-CheckedCommand -FilePath "scp" -ArgumentList @("-i", $SshKey, "-r", "$BuildDir\.", "${RemoteTarget}:$RemotePath/")

Write-Host ""
Write-Host "[3/3] Ajustando permisos y recargando Caddy..."
$RemoteCommand = "chown -R caddy:caddy $RemotePath && find $RemotePath -type d -exec chmod 755 {} \; && find $RemotePath -type f -exec chmod 644 {} \; && systemctl reload caddy"
Invoke-CheckedCommand -FilePath "ssh" -ArgumentList @("-i", $SshKey, $RemoteTarget, $RemoteCommand)

Write-Host ""
Write-Host "Web app publicada en https://app.pagos-recurrentes.com"
Write-Host "Version publicada:"
Invoke-CheckedCommand -FilePath "ssh" -ArgumentList @("-i", $SshKey, $RemoteTarget, "cat '$RemotePath/deploy-version.txt'")
