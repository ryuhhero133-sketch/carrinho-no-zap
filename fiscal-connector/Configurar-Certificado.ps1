# Execute somente no computador da loja, nunca no Cloudflare.
# Exemplo (sem colocar a senha no comando):
# .\Configurar-Certificado.ps1 -PfxPath "C:\Seguro\certificado.pfx" -Cnpj "CNPJ_DO_EMITENTE"
[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)]
    [string]$PfxPath,
    [Parameter(Mandatory = $true)]
    [string]$Cnpj,
    [System.Security.SecureString]$Password,
    [string]$PhpPath = 'php.exe',
    [switch]$InspectOnly
)

$ErrorActionPreference = 'Stop'
$baseDir = $PSScriptRoot
$certificateDir = Join-Path $baseDir 'certs'
$collection = New-Object System.Security.Cryptography.X509Certificates.X509Certificate2Collection
$process = $null
$passwordPointer = [IntPtr]::Zero
$plainPassword = $null

try {
    if (-not (Test-Path -LiteralPath $PfxPath -PathType Leaf)) {
        throw 'O arquivo PFX indicado não foi encontrado.'
    }
    if (($Cnpj -replace '\D', '').Length -ne 14) {
        throw 'Informe o CNPJ do emitente com 14 dígitos.'
    }
    if (-not (Test-Path -LiteralPath (Join-Path $baseDir 'vendor\autoload.php'))) {
        throw 'Instale as dependências PHP com composer install antes de configurar o A1.'
    }
    $php = (Get-Command $PhpPath -ErrorAction Stop).Source
    if (-not $Password) {
        $Password = Read-Host 'Senha do certificado A1 (não será exibida)' -AsSecureString
    }

    if (-not $InspectOnly) {
        if ((Test-Path -LiteralPath (Join-Path $certificateDir 'emitente.pfx')) -or
            (Test-Path -LiteralPath (Join-Path $certificateDir 'local-certificate.json'))) {
            throw 'Já existe um A1 configurado. Não substituirei os arquivos automaticamente.'
        }
        [void][System.IO.Directory]::CreateDirectory($certificateDir)

        # Somente o usuário que executa o conector e SYSTEM acessam os segredos.
        $acl = New-Object System.Security.AccessControl.DirectorySecurity
        $acl.SetAccessRuleProtection($true, $false)
        $inheritance = [System.Security.AccessControl.InheritanceFlags]'ContainerInherit, ObjectInherit'
        $propagation = [System.Security.AccessControl.PropagationFlags]::None
        $allow = [System.Security.AccessControl.AccessControlType]::Allow
        $userSid = [System.Security.Principal.WindowsIdentity]::GetCurrent().User
        $systemSid = New-Object System.Security.Principal.SecurityIdentifier 'S-1-5-18'
        foreach ($sid in @($userSid, $systemSid)) {
            $rule = New-Object System.Security.AccessControl.FileSystemAccessRule(
                $sid, 'FullControl', $inheritance, $propagation, $allow
            )
            $acl.AddAccessRule($rule)
        }
        $acl.SetOwner($userSid)
        Set-Acl -LiteralPath $certificateDir -AclObject $acl
    }

    $passwordPointer = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($Password)
    $plainPassword = [Runtime.InteropServices.Marshal]::PtrToStringBSTR($passwordPointer)
    $flags = [System.Security.Cryptography.X509Certificates.X509KeyStorageFlags]::Exportable -bor
        [System.Security.Cryptography.X509Certificates.X509KeyStorageFlags]::EphemeralKeySet
    $collection.Import([System.IO.File]::ReadAllBytes((Resolve-Path -LiteralPath $PfxPath).Path), $plainPassword, $flags)
    $withKey = @($collection | Where-Object { $_.HasPrivateKey })
    if ($withKey.Count -ne 1) {
        throw 'O PFX precisa conter exatamente um certificado com chave privada.'
    }
    if ($withKey[0].NotAfter -lt (Get-Date) -or $withKey[0].NotBefore -gt (Get-Date)) {
        throw 'O certificado está fora do período de validade.'
    }

    # O Windows lê o PFX legado em memória; o PHP reexporta com OpenSSL moderno.
    # O original nunca é alterado. A senha não aparece em argumentos ou no log.
    $bytes = $collection.Export(
        [System.Security.Cryptography.X509Certificates.X509ContentType]::Pfx,
        $plainPassword
    )
    $payload = @{
        pfx = [Convert]::ToBase64String($bytes)
        password = $plainPassword
        expected_cnpj = ($Cnpj -replace '\D', '')
    } | ConvertTo-Json -Compress
    $script = Join-Path $baseDir 'bin\import-a1.php'
    $start = New-Object System.Diagnostics.ProcessStartInfo
    $start.FileName = $php
    $start.Arguments = '"' + $script + '"' + $(if ($InspectOnly) { ' --inspect-only' } else { '' })
    $start.WorkingDirectory = $baseDir
    $start.UseShellExecute = $false
    $start.CreateNoWindow = $true
    $start.RedirectStandardInput = $true
    $start.RedirectStandardOutput = $true
    $start.RedirectStandardError = $true
    $start.StandardOutputEncoding = [System.Text.Encoding]::UTF8
    $process = New-Object System.Diagnostics.Process
    $process.StartInfo = $start
    [void]$process.Start()
    $process.StandardInput.Write($payload)
    $process.StandardInput.Close()
    $output = $process.StandardOutput.ReadToEnd()
    $errorOutput = $process.StandardError.ReadToEnd()
    $process.WaitForExit()
    if ($process.ExitCode -ne 0) {
        throw 'O PHP não validou o A1. Confira CNPJ, senha, validade e extensões; nenhum arquivo anterior foi substituído.'
    }
    $report = $output | ConvertFrom-Json
    if (-not $report.ok -or -not $report.issuer_matches) {
        throw 'O certificado não corresponde ao emitente informado.'
    }
    Write-Output ('A1 validado para NFePHP. Validade: ' + $report.valid_until)
    if ($InspectOnly) {
        Write-Output 'Verificação somente em memória: certificado e senha não foram gravados.'
    } else {
        Write-Output 'A1 configurado somente no conector local, com acesso restrito ao usuário e SYSTEM.'
    }
} catch {
    # Não imprimir exceções de importação: podem conter o nome original do arquivo.
    Write-Error 'Configuração do A1 não concluída. Confira o arquivo, a senha, o CNPJ e os pré-requisitos. Não compartilhe senha ou chave privada.'
    exit 1
} finally {
    if ($passwordPointer -ne [IntPtr]::Zero) {
        [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($passwordPointer)
    }
    foreach ($certificate in $collection) { $certificate.Dispose() }
    if ($process) { $process.Dispose() }
    $plainPassword = $null
    $payload = $null
    $bytes = $null
    $errorOutput = $null
}
