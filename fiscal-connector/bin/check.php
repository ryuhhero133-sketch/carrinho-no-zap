<?php

declare(strict_types=1);

require dirname(__DIR__) . '/vendor/autoload.php';

use PdvFiscal\Config;
use PdvFiscal\Log;
use PdvFiscal\NfceService;
use PdvFiscal\Supabase;
use Throwable;

$baseDir = dirname(__DIR__);

try {
    $config = Config::load($baseDir);
    Log::init($config->logPath);
} catch (Throwable $exception) {
    fwrite(STDERR, "[ERRO] " . $exception->getMessage() . PHP_EOL);
    exit(1);
}

echo "== PDV Eduardo e Borges — diagnóstico fiscal ==" . PHP_EOL;
echo "Ambiente local configurado: " . $config->printerMode . " / " . $config->paperWidth . "mm" . PHP_EOL;

try {
    $supabase = new Supabase($config->supabaseUrl, $config->supabaseKey, $config->deviceToken);
    $info = $supabase->connectorInfo();

    echo "Empresa: " . ($info['company']['legal_name'] ?? '') . PHP_EOL;
    echo "CNPJ: " . ($info['company']['cnpj'] ?? '') . PHP_EOL;
    echo "UF: " . ($info['fiscal']['uf'] ?? '') . PHP_EOL;
    echo "Ambiente: " . ($info['fiscal']['environment'] ?? '') . PHP_EOL;
    echo "Série: " . ($info['fiscal']['series'] ?? '') . PHP_EOL;
    echo "CSC configurado: " . (!empty($info['fiscal']['csc_secret']) ? 'sim' : 'NÃO') . PHP_EOL;
    echo "Fila fiscal: " . ($info['pending'] ?? 0) . PHP_EOL;
    echo "Fila de impressão: " . ($info['print_pending'] ?? 0) . PHP_EOL;

    $nfce = new NfceService($config);
    $certificate = $nfce->certificateInfo();
    echo "Certificado: " . ($certificate['subject'] ?: '(sem subject)') . PHP_EOL;
    echo "Válido de " . ($certificate['valid_from'] ?? '?') . " até " . ($certificate['valid_to'] ?? '?') . PHP_EOL;

    if (in_array('--sefaz', $argv, true)) {
        echo PHP_EOL . "Consultando status da SEFAZ..." . PHP_EOL;
        $status = $nfce->status([
            'company' => $info['company'] ?? [],
            'fiscal' => $info['fiscal'] ?? [],
        ]);
        echo "cStat: " . ($status['cStat'] ?? '') . " — " . ($status['xMotivo'] ?? '') . PHP_EOL;
    } else {
        echo PHP_EOL . "Use: php bin/check.php --sefaz para consultar a SEFAZ." . PHP_EOL;
    }

    echo PHP_EOL . "Diagnóstico concluído." . PHP_EOL;
    Log::info('Diagnóstico executado com sucesso.');
    exit(0);
} catch (Throwable $exception) {
    fwrite(STDERR, "[ERRO] " . $exception->getMessage() . PHP_EOL);
    Log::error('Diagnóstico falhou.', ['error' => $exception->getMessage()]);
    exit(1);
}
