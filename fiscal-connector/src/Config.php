<?php

declare(strict_types=1);

namespace PdvFiscal;

use Dotenv\Dotenv;
use RuntimeException;

/**
 * Configuração do conector. Segredos vêm exclusivamente do .env local.
 */
final class Config
{
    public function __construct(
        public readonly string $baseDir,
        public readonly string $supabaseUrl,
        public readonly string $supabaseKey,
        public readonly string $deviceToken,
        public readonly string $certPath,
        public readonly string $certPassword,
        public readonly string $scheme,
        public readonly string $printerMode,
        public readonly string $printerHost,
        public readonly int $printerPort,
        public readonly string $printerName,
        public readonly string $sumatraPath,
        public readonly int $paperWidth,
        public readonly bool $autoPrint,
        public readonly int $pollSeconds,
        public readonly string $logPath,
        public readonly string $xmlDir,
        public readonly string $danfeDir,
        public readonly string $printDir,
        public readonly array $respTech,
    ) {
    }

    public static function load(string $baseDir): self
    {
        Dotenv::createImmutable($baseDir)->safeLoad();

        $supabaseUrl = rtrim(self::required('SUPABASE_URL'), '/');
        $supabaseKey = self::required('SUPABASE_PUBLISHABLE_KEY');
        $deviceToken = self::required('FISCAL_DEVICE_TOKEN');
        // Senha do A1 em arquivo separado, para quem preferir não usar o
        // configurador interativo. Ambos ficam fora do Git.
        if (is_file($baseDir . '/.env.certificate')) {
            Dotenv::createImmutable($baseDir, '.env.certificate')->safeLoad();
        }
        // Configuração privada criada no computador da loja, fora do frontend.
        $localCertificate = [];
        $localPath = $baseDir . '/certs/local-certificate.json';
        if (is_file($localPath)) {
            $localCertificate = json_decode((string) file_get_contents($localPath), true, 16, JSON_THROW_ON_ERROR);
            if (!is_array($localCertificate)
                || !is_string($localCertificate['path'] ?? null)
                || !is_string($localCertificate['password'] ?? null)
                || $localCertificate['password'] === '') {
                throw new RuntimeException('Configuração privada do A1 inválida. Execute o configurador local.');
            }
        }
        $certPassword = $localCertificate['password'] ?? self::required('CERT_PASSWORD');
        $certPath = self::resolvePath($baseDir, $localCertificate['path'] ?? self::required('CERT_PATH'));
        if (!is_file($certPath)) {
            throw new RuntimeException(
                "Certificado A1 não encontrado em {$certPath}. Coloque o .pfx na pasta certs/ e ajuste CERT_PATH."
            );
        }

        $xmlDir = self::resolvePath($baseDir, 'storage/xml');
        $danfeDir = self::resolvePath($baseDir, 'storage/danfe');
        $printDir = self::resolvePath($baseDir, 'storage/prints');
        $logDir = self::resolvePath($baseDir, 'storage/logs');
        foreach ([$xmlDir, $danfeDir, $printDir, $logDir] as $dir) {
            if (!is_dir($dir) && !mkdir($dir, 0775, true) && !is_dir($dir)) {
                throw new RuntimeException("Não foi possível criar o diretório {$dir}.");
            }
        }

        $mode = strtolower(self::env('PRINTER_MODE', 'none') ?? 'none');
        if (!in_array($mode, ['none', 'network', 'windows', 'sumatra'], true)) {
            $mode = 'none';
        }

        $width = (int) (self::env('PAPER_WIDTH', '80') ?? '80');
        if (!in_array($width, [58, 80], true)) {
            $width = 80;
        }

        return new self(
            baseDir: $baseDir,
            supabaseUrl: $supabaseUrl,
            supabaseKey: $supabaseKey,
            deviceToken: $deviceToken,
            certPath: $certPath,
            certPassword: $certPassword,
            scheme: (string) (self::env('NFE_SCHEME', 'PL_010g') ?? 'PL_010g'),
            printerMode: $mode,
            printerHost: (string) (self::env('PRINTER_HOST', '') ?? ''),
            printerPort: (int) (self::env('PRINTER_PORT', '9100') ?? '9100'),
            printerName: (string) (self::env('PRINTER_NAME', '') ?? ''),
            sumatraPath: (string) (self::env('SUMATRA_PATH', '') ?? ''),
            paperWidth: $width,
            autoPrint: self::boolEnv('AUTO_PRINT', false),
            pollSeconds: max(2, (int) (self::env('POLL_SECONDS', '5') ?? '5')),
            logPath: $logDir . '/connector.log',
            xmlDir: $xmlDir,
            danfeDir: $danfeDir,
            printDir: $printDir,
            respTech: [
                'cnpj' => self::digits(self::env('RESP_TEC_CNPJ', '') ?? ''),
                'contato' => (string) (self::env('RESP_TEC_CONTATO', '') ?? ''),
                'email' => (string) (self::env('RESP_TEC_EMAIL', '') ?? ''),
                'fone' => self::digits(self::env('RESP_TEC_FONE', '') ?? ''),
            ],
        );
    }

    public static function digits(?string $value): string
    {
        return preg_replace('/\D+/', '', (string) $value) ?? '';
    }

    private static function required(string $key): string
    {
        $value = self::env($key);
        if ($value === null || trim($value) === '') {
            throw new RuntimeException("Variável {$key} não configurada no fiscal-connector/.env.");
        }
        return trim($value);
    }

    private static function env(string $key, ?string $default = null): ?string
    {
        $value = $_ENV[$key] ?? $_SERVER[$key] ?? getenv($key);
        if ($value === false || $value === null) {
            return $default;
        }
        return (string) $value;
    }

    private static function boolEnv(string $key, bool $default): bool
    {
        $value = self::env($key);
        if ($value === null) {
            return $default;
        }
        return in_array(strtolower(trim($value)), ['1', 'true', 'sim', 'yes', 'on'], true);
    }

    private static function resolvePath(string $baseDir, string $path): string
    {
        $path = trim($path);
        if ($path === '') {
            return $baseDir;
        }
        if (preg_match('/^[A-Za-z]:[\\\\\\/]/', $path) === 1 || str_starts_with($path, '\\\\')) {
            return $path;
        }
        return $baseDir . DIRECTORY_SEPARATOR . ltrim(str_replace(['/', '\\'], DIRECTORY_SEPARATOR, $path), DIRECTORY_SEPARATOR);
    }
}
