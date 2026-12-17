[CmdletBinding()]
param(
    [string]$BaseDir = $PSScriptRoot,
    [string]$DeviceToken,
    [string]$PrinterName,
    [string]$PfxPath,
    [string]$Cnpj,
    [System.Security.SecureString]$CertificatePassword,
    [string]$PhpPath,
    [string]$PhpVersion,
    [switch]$SkipCertificate,
    [switch]$DryRun
)

$ErrorActionPreference = 'Stop'
$script:step = 0

function Write-Step([string]$message) {
    $script:step++
    Write-Host ""
    Write-Host ("[{0}] {1}" -f $script:step, $message) -ForegroundColor Cyan
}

function Write-Ok([string]$message) { Write-Host ("  OK  {0}" -f $message) -ForegroundColor Green }
function Write-Warn([string]$message) { Write-Host ("  !   {0}" -f $message) -ForegroundColor Yellow }
function Fail([string]$message) { throw $message }

function Set-EnvValue([string]$path, [string]$key, [string]$value) {
    $lines = @(Get-Content -LiteralPath $path -ErrorAction SilentlyContinue)
    $found = $false
    $pattern = '^' + [regex]::Escape($key) + '='
    $lines = @($lines | ForEach-Object {
        if ($_ -match $pattern) {
            $found = $true
            "$key=$value"
        } else {
            $_
        }
    })
    if (-not $found) { $lines += "$key=$value" }
    [System.IO.File]::WriteAllLines($path, $lines, [System.Text.UTF8Encoding]::new($false))
}

if (-not (Test-Path -LiteralPath (Join-Path $BaseDir 'composer.json'))) {
    Fail "Execute este script dentro da pasta fiscal-connector."
}
$BaseDir = (Resolve-Path -LiteralPath $BaseDir).Path
$arch = if ([Environment]::Is64BitOperatingSystem) { 'x64' } else { 'x86' }

if ($DryRun) {
    Write-Host "MODO DE TESTE: nenhum download, instalacao ou impressao sera executado." -ForegroundColor Yellow
}

Write-Step "PHP"
$phpDir = Join-Path $BaseDir 'php'
$php = if ($PhpPath) {
    if (Test-Path -LiteralPath $PhpPath) { (Resolve-Path -LiteralPath $PhpPath).Path }
    elseif ($DryRun) { $PhpPath }
    else { Fail "php.exe nao encontrado em $PhpPath." }
} else { Join-Path $phpDir 'php.exe' }
if (-not $PhpPath -and -not (Test-Path -LiteralPath $php)) {
    if ($DryRun) {
        Write-Host "  Seria baixado o PHP portatil em $phpDir"
    } else {
        $releases = Invoke-RestMethod -Uri 'https://windows.php.net/downloads/releases/releases.json' -TimeoutSec 60
        $os = [Environment]::OSVersion.Version
        $isWindows81 = ($os.Major -eq 6 -and $os.Minor -eq 3)
        if ($isWindows81) {
            Write-Warn "Windows 8.1 detectado. Usando PHP 8.3; o navegador recomendado e o Chrome 109."
        }
        $preferred = if ($PhpVersion) {
            @($PhpVersion)
        } elseif ($isWindows81) {
            @('8.3', '8.2')
        } else {
            @('8.5', '8.4', '8.3')
        }
        $chosenVersion = $null
        $node = $null
        foreach ($candidate in $preferred) {
            if ($releases.PSObject.Properties.Name -notcontains $candidate) { continue }
            $key17 = "ts-vs17-$arch"
            $key16 = "ts-vs16-$arch"
            $candidateNode = $releases.$candidate.$key17
            if (-not $candidateNode) { $candidateNode = $releases.$candidate.$key16 }
            if ($candidateNode) {
                $chosenVersion = $candidate
                $node = $candidateNode
                break
            }
        }
        if (-not $node) { Fail "Nao foi possivel localizar o PHP portatil para Windows $arch." }
        $version = $chosenVersion
        $zipName = $node.zip.path
        $zipFile = Join-Path $env:TEMP $zipName
        Write-Host "  Baixando $zipName ..."
        Invoke-WebRequest -Uri ("https://windows.php.net/downloads/releases/" + $zipName) -OutFile $zipFile -TimeoutSec 300
        New-Item -ItemType Directory -Path $phpDir -Force | Out-Null
        Expand-Archive -LiteralPath $zipFile -DestinationPath $phpDir -Force
        Remove-Item -LiteralPath $zipFile -Force -ErrorAction SilentlyContinue
        $php = Join-Path $phpDir 'php.exe'
        Write-Ok "PHP instalado em $phpDir"
    }
}

if (-not $DryRun) {
    if (-not (Test-Path -LiteralPath $php)) { Fail "php.exe nao encontrado em $php." }
    $phpDir = Split-Path -Parent $php
    $cacert = Join-Path $phpDir 'cacert.pem'
    $ini = Join-Path $phpDir 'php.ini'
    if (-not (Test-Path -LiteralPath $cacert)) {
        Write-Host "  Baixando cadeia de certificados HTTPS ..."
        Invoke-WebRequest -Uri 'https://curl.se/ca/cacert.pem' -OutFile $cacert -TimeoutSec 120
    }
    if (-not (Test-Path -LiteralPath $ini)) {
        $iniText = @"
extension_dir="ext"
extension=openssl
extension=curl
extension=mbstring
extension=fileinfo
extension=zip
extension=soap
extension=gd
extension=sockets
curl.cainfo="$($cacert -replace '\\','/')"
openssl.cafile="$($cacert -replace '\\','/')"
date.timezone=America/Recife
memory_limit=512M
max_execution_time=300
"@
        [System.IO.File]::WriteAllText($ini, $iniText, [System.Text.UTF8Encoding]::new($false))
        Write-Ok "php.ini criado"
    }
    & $php -v | Out-Null
    if ($LASTEXITCODE -ne 0) {
        Fail "O PHP nao executou. Instale o Microsoft Visual C++ 2015-2022 Redistributable ($arch) e rode novamente."
    }
    & $php -m | Out-Null
    Write-Ok ("PHP " + ((& $php -r "echo PHP_VERSION;") 2>$null))
}

Write-Step "Dependencias (Composer)"
$composer = Join-Path $BaseDir 'composer.phar'
if (-not (Test-Path -LiteralPath $composer)) {
    if ($DryRun) {
        Write-Host "  Seria baixado o composer.phar"
    } else {
        Write-Host "  Baixando Composer ..."
        Invoke-WebRequest -Uri 'https://getcomposer.org/composer-stable.phar' -OutFile $composer -TimeoutSec 120
    }
}
if (-not $DryRun) {
    Push-Location $BaseDir
    try {
        & $php $composer install --no-dev --no-interaction --prefer-dist --no-progress
        if ($LASTEXITCODE -ne 0) { Fail "Composer install falhou. Verifique a internet e as extensoes do PHP." }
    } finally {
        Pop-Location
    }
    Write-Ok "Dependencias instaladas"
}

Write-Step "Configuracao do conector"
$envFile = Join-Path $BaseDir '.env'
if (-not (Test-Path -LiteralPath $envFile)) {
    if ($DryRun) {
        Write-Host "  Seria criado o .env a partir do .env.example"
    } else {
        Copy-Item -LiteralPath (Join-Path $BaseDir '.env.example') -Destination $envFile
        Write-Ok ".env criado"
    }
}
if (-not $DeviceToken) {
    if ($DryRun) {
        $DeviceToken = 'TESTE'
    } else {
        Write-Host "  Crie o token no PDV: Configuracoes -> Conector fiscal local -> Criar token."
        $DeviceToken = Read-Host "Cole o token do conector"
    }
}
if (-not $DeviceToken) { Fail "Token do conector nao informado." }
if (-not $DryRun) { Set-EnvValue $envFile 'FISCAL_DEVICE_TOKEN' $DeviceToken }
Write-Ok $(if ($DryRun) { "Token seria gravado no .env" } else { "Token gravado no .env" })

if (-not $PrinterName) {
    $candidates = @(Get-Printer | Where-Object { $_.Name -match 'Elgin|i7|i8|Bematech|Termica|POS' })
    if ($candidates.Count -eq 1) {
        $PrinterName = $candidates[0].Name
    } elseif ($candidates.Count -gt 1) {
        Write-Host "  Impressoras encontradas:"
        for ($i = 0; $i -lt $candidates.Count; $i++) { Write-Host ("    [{0}] {1}" -f ($i + 1), $candidates[$i].Name) }
        $choice = Read-Host "Escolha o numero da Elgin"
        $index = [int]$choice - 1
        if ($index -ge 0 -and $index -lt $candidates.Count) { $PrinterName = $candidates[$index].Name }
    }
    if (-not $PrinterName) {
        Get-Printer | Select-Object Name, DriverName, PortName | Format-Table -AutoSize
        $PrinterName = Read-Host "Digite o nome exato da impressora no Windows"
    }
}
if (-not $PrinterName) { Fail "Nome da impressora nao informado." }
if (-not $DryRun) {
    Set-EnvValue $envFile 'PRINTER_MODE' 'windows'
    Set-EnvValue $envFile 'PRINTER_NAME' $PrinterName
    Set-EnvValue $envFile 'PAPER_WIDTH' '80'
    Set-EnvValue $envFile 'AUTO_PRINT' 'false'
}
Write-Ok "Impressora configurada: $PrinterName"

if (-not $SkipCertificate) {
    Write-Step "Certificado A1"
    if (-not $PfxPath) { $PfxPath = Read-Host "Caminho completo do arquivo .pfx" }
    if (-not $Cnpj) { $Cnpj = Read-Host "CNPJ do emitente (14 digitos)" }
    if (-not $CertificatePassword) {
        $CertificatePassword = Read-Host "Senha do certificado A1 (nao sera exibida)" -AsSecureString
    }
    try {
        & (Join-Path $BaseDir 'Configurar-Certificado.ps1') -PfxPath $PfxPath -Cnpj $Cnpj -Password $CertificatePassword -PhpPath $php
        if ($LASTEXITCODE -ne 0) { throw "Configurador retornou erro." }
        Write-Ok "A1 configurado"
    } catch {
        Write-Warn "O A1 nao foi configurado. A impressao continua, mas a emissao fiscal nao vai funcionar ate corrigir."
    }
}

Write-Step "Diagnostico"
if (-not $DryRun) {
    Push-Location $BaseDir
    try {
        & $php bin/check.php
        if ($LASTEXITCODE -ne 0) { Write-Warn "O diagnostico encontrou pendencias. Veja a mensagem acima." }
    } finally {
        Pop-Location
    }
}

Write-Step "Inicializacao automatica"
$cmdPath = Join-Path $BaseDir 'Iniciar-Conector.cmd'
if (-not $DryRun) {
    $cmdLines = @(
        '@echo off',
        'cd /d "%~dp0"',
        ('"' + $php + '" bin\connector.php'),
        'pause'
    )
    [System.IO.File]::WriteAllLines($cmdPath, $cmdLines, [System.Text.Encoding]::Default)
    $startup = [Environment]::GetFolderPath('Startup')
    $startupCmd = Join-Path $startup 'PDV-Conector.cmd'
    Copy-Item -LiteralPath $cmdPath -Destination $startupCmd -Force
    Write-Ok "Atalho criado em $startupCmd"
    Start-Process -FilePath $cmdPath -WorkingDirectory $BaseDir
} else {
    Write-Host "  Seria criado $cmdPath e um atalho na pasta Inicializar do Windows."
}

Write-Host ""
Write-Host "Conector configurado. A janela do conector deve ficar aberta." -ForegroundColor Green
Write-Host "No PDV, abra Configuracoes -> Conector fiscal local e confirme Online." -ForegroundColor Green
Write-Host "Os recibos que estavam na fila devem sair em alguns segundos." -ForegroundColor Green
Write-Host "Log: $BaseDir\storage\logs\connector.log" -ForegroundColor DarkGray
