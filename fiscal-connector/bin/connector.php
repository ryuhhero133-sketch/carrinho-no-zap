<?php

declare(strict_types=1);

require dirname(__DIR__) . '/vendor/autoload.php';

use PdvFiscal\Config;
use PdvFiscal\Log;
use PdvFiscal\NfceService;
use PdvFiscal\Printer;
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

$lockPath = $baseDir . '/storage/connector.lock';
$lock = fopen($lockPath, 'c');
if ($lock === false || !flock($lock, LOCK_EX | LOCK_NB)) {
    fwrite(STDERR, "[ERRO] Já existe um conector em execução." . PHP_EOL);
    exit(1);
}

try {
    $supabase = new Supabase($config->supabaseUrl, $config->supabaseKey, $config->deviceToken);
    $info = $supabase->connectorInfo();
    $nfce = new NfceService($config);
    $printer = new Printer($config);
} catch (Throwable $exception) {
    Log::error('Falha ao iniciar o conector.', ['error' => $exception->getMessage()]);
    fwrite(STDERR, "[ERRO] " . $exception->getMessage() . PHP_EOL);
    exit(1);
}

$certificate = $nfce->certificateInfo();
Log::info('Conector iniciado.', [
    'company' => $info['company']['legal_name'] ?? '',
    'environment' => $info['fiscal']['environment'] ?? '',
    'pending' => $info['pending'] ?? 0,
    'print_pending' => $info['print_pending'] ?? 0,
    'certificate_valid_to' => $certificate['valid_to'],
    'printer_mode' => $config->printerMode,
]);

fwrite(STDOUT, "Conector fiscal Eduardo e Borges iniciado." . PHP_EOL);
fwrite(STDOUT, "Empresa: " . ($info['company']['legal_name'] ?? '') . PHP_EOL);
fwrite(STDOUT, "Ambiente: " . ($info['fiscal']['environment'] ?? '') . PHP_EOL);
fwrite(STDOUT, "Certificado válido até: " . ($certificate['valid_to'] ?? '?') . PHP_EOL);
fwrite(STDOUT, "Fila fiscal pendente: " . ($info['pending'] ?? 0) . PHP_EOL);
fwrite(STDOUT, "Fila de impressão: " . ($info['print_pending'] ?? 0) . PHP_EOL);
fwrite(STDOUT, "Pressione Ctrl+C para encerrar." . PHP_EOL);

while (true) {
    try {
        $jobs = $supabase->claimJobs(5);
        foreach ($jobs as $job) {
            $jobId = (int) ($job['job_id'] ?? 0);
            $operation = (string) ($job['operation'] ?? '');
            $documentNumber = (string) ($job['document']['number'] ?? '—');

            try {
                $result = match ($operation) {
                    'emit' => $nfce->emit($job),
                    'cancel' => $nfce->cancel($job),
                    'status' => $nfce->status($job),
                    default => throw new RuntimeException("Operação fiscal desconhecida: {$operation}"),
                };

                $supabase->completeJob($jobId, 'done', $result);
                Log::info('Job fiscal concluído.', [
                    'job' => $jobId,
                    'operation' => $operation,
                    'document' => $documentNumber,
                    'status' => $result['status'] ?? ($result['cStat'] ?? ''),
                ]);

                if (
                    $operation === 'emit'
                    && ($result['status'] ?? '') === 'authorized'
                    && $config->autoPrint
                    && !empty($result['xml'])
                    && !empty($result['access_key'])
                ) {
                    $pdf = $nfce->generateDanfe((string) $result['xml'], (string) $result['access_key']);
                    if ($pdf !== null) {
                        $printer->printPdf($pdf, 1);
                        Log::info('DANFE enviado para a impressora.', ['key' => $result['access_key']]);
                    }
                }
            } catch (Throwable $exception) {
                Log::error('Falha no job fiscal.', [
                    'job' => $jobId,
                    'operation' => $operation,
                    'document' => $documentNumber,
                    'error' => $exception->getMessage(),
                ]);
                try {
                    $supabase->completeJob($jobId, 'error', ['error' => $exception->getMessage()]);
                } catch (Throwable $completeError) {
                    Log::error('Falha ao devolver erro do job fiscal.', ['error' => $completeError->getMessage()]);
                }
            }
        }

        $printJobs = $supabase->claimPrintJobs(5);
        foreach ($printJobs as $job) {
            $jobId = (int) ($job['job_id'] ?? 0);
            $kind = (string) ($job['kind'] ?? 'receipt');
            $copies = (int) ($job['payload']['copies'] ?? 1);

            try {
                if ($kind === 'danfe') {
                    $xml = (string) ($job['document']['xml'] ?? '');
                    $key = (string) ($job['document']['access_key'] ?? '');
                    if ($xml === '' || $key === '') {
                        throw new RuntimeException('XML do DANFE ausente no job de impressão.');
                    }
                    $pdf = $nfce->generateDanfe($xml, $key);
                    if ($pdf === null) {
                        throw new RuntimeException('Não foi possível gerar o DANFE para impressão.');
                    }
                    $printer->printPdf($pdf, $copies);
                } else {
                    $printer->printReceipt($job['payload'] ?? [], $copies);
                }

                $supabase->completePrintJob($jobId, 'done');
                Log::info('Job de impressão concluído.', ['job' => $jobId, 'kind' => $kind]);
            } catch (Throwable $exception) {
                Log::error('Falha na impressão.', ['job' => $jobId, 'kind' => $kind, 'error' => $exception->getMessage()]);
                try {
                    $supabase->completePrintJob($jobId, 'error', $exception->getMessage());
                } catch (Throwable $completeError) {
                    Log::error('Falha ao devolver erro de impressão.', ['error' => $completeError->getMessage()]);
                }
            }
        }
    } catch (Throwable $exception) {
        Log::error('Erro no ciclo do conector.', ['error' => $exception->getMessage()]);
    }

    sleep($config->pollSeconds);
}
