<?php

declare(strict_types=1);

/**
 * Recebe PFX e senha somente por stdin, nunca por argumentos ou HTTP.
 * Chamado pelo configurador Windows no computador da loja.
 * --inspect-only valida a compatibilidade sem gravar certificado ou senha.
 */
require dirname(__DIR__) . '/vendor/autoload.php';

use NFePHP\Common\Certificate;

$created = [];

try {
    $input = stream_get_contents(STDIN, 2 * 1024 * 1024 + 1);
    if ($input === false || strlen($input) > 2 * 1024 * 1024) {
        throw new RuntimeException('INVALID_INPUT');
    }
    $data = json_decode($input, true, 16, JSON_THROW_ON_ERROR);
    if (!is_array($data) || !is_string($data['pfx'] ?? null) || !is_string($data['password'] ?? null)) {
        throw new RuntimeException('INVALID_INPUT');
    }

    $password = $data['password'];
    $pfx = base64_decode($data['pfx'], true);
    if ($pfx === false || strlen($pfx) > 1024 * 1024 || $password === '') {
        throw new RuntimeException('INVALID_INPUT');
    }

    $parts = [];
    if (!openssl_pkcs12_read($pfx, $parts, $password) || empty($parts['pkey']) || empty($parts['cert'])) {
        throw new RuntimeException('PFX_UNREADABLE');
    }
    // Reexporta com os padrões modernos do OpenSSL 3, preservando a cadeia.
    $modernPfx = '';
    $options = ['friendly_name' => 'PDV Eduardo e Borges'];
    if (!empty($parts['extracerts'])) {
        $options['extracerts'] = $parts['extracerts'];
    }
    if (!openssl_pkcs12_export($parts['cert'], $modernPfx, $parts['pkey'], $password, $options)) {
        throw new RuntimeException('PFX_EXPORT_FAILED');
    }

    $certificate = Certificate::readPfx($modernPfx, $password);
    $cnpj = preg_replace('/\D+/', '', (string) $certificate->getCnpj());
    $expected = preg_replace('/\D+/', '', (string) ($data['expected_cnpj'] ?? ''));
    if (strlen((string) $cnpj) !== 14 || strlen((string) $expected) !== 14 || $cnpj !== $expected) {
        throw new RuntimeException('ISSUER_MISMATCH');
    }
    $now = new DateTimeImmutable();
    if ($certificate->isExpired() || $certificate->getValidFrom() > $now) {
        throw new RuntimeException('CERTIFICATE_OUTSIDE_VALIDITY');
    }

    if (!in_array('--inspect-only', $argv, true)) {
        $directory = dirname(__DIR__) . '/certs';
        if (!is_dir($directory)) {
            throw new RuntimeException('PRIVATE_DIRECTORY_MISSING');
        }
        $target = $directory . '/emitente.pfx';
        $configPath = $directory . '/local-certificate.json';
        if (file_exists($target) || file_exists($configPath)) {
            throw new RuntimeException('LOCAL_CERTIFICATE_ALREADY_CONFIGURED');
        }

        $config = json_encode([
            'path' => 'certs/emitente.pfx',
            'password' => $password,
            'cnpj' => $cnpj,
        ], JSON_THROW_ON_ERROR | JSON_UNESCAPED_SLASHES);

        foreach ([$target => $modernPfx, $configPath => $config] as $path => $content) {
            $handle = fopen($path, 'xb');
            if ($handle === false) {
                throw new RuntimeException('PRIVATE_WRITE_FAILED');
            }
            $created[] = $path;
            chmod($path, 0600);
            try {
                $remaining = $content;
                while ($remaining !== '') {
                    $written = fwrite($handle, $remaining);
                    if ($written === false || $written === 0) {
                        throw new RuntimeException('PRIVATE_WRITE_FAILED');
                    }
                    $remaining = substr($remaining, $written);
                }
                fflush($handle);
            } finally {
                fclose($handle);
            }
        }
    }

    echo json_encode([
        'ok' => true,
        'compatible_with_nfephp' => true,
        'issuer_matches' => true,
        'valid_until' => $certificate->getValidTo()->format('Y-m-d'),
        'saved_locally' => !in_array('--inspect-only', $argv, true),
    ], JSON_THROW_ON_ERROR), PHP_EOL;
} catch (Throwable $error) {
    // Exclui somente os arquivos novos criados por esta execução incompleta.
    foreach ($created as $path) {
        if (is_file($path)) {
            unlink($path);
        }
    }
    $allowed = [
        'INVALID_INPUT', 'PFX_UNREADABLE', 'PFX_EXPORT_FAILED', 'ISSUER_MISMATCH',
        'CERTIFICATE_OUTSIDE_VALIDITY', 'PRIVATE_DIRECTORY_MISSING',
        'LOCAL_CERTIFICATE_ALREADY_CONFIGURED', 'PRIVATE_WRITE_FAILED',
    ];
    $code = in_array($error->getMessage(), $allowed, true) ? $error->getMessage() : 'IMPORT_FAILED';
    fwrite(STDERR, "A1: {$code}. Nenhum segredo foi exibido.\n");
    exit(1);
} finally {
    unset($password, $pfx, $modernPfx, $parts, $data, $input, $config, $remaining, $content);
}
