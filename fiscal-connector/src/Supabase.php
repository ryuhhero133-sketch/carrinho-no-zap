<?php

declare(strict_types=1);

namespace PdvFiscal;

use JsonException;
use RuntimeException;

/**
 * Cliente mínimo das RPCs fiscais. Usa a Publishable Key + token do dispositivo:
 * o token autoriza somente a fila fiscal e a impressão.
 */
final class Supabase
{
    public function __construct(
        private readonly string $url,
        private readonly string $key,
        private readonly string $deviceToken,
    ) {
    }

    public function connectorInfo(): array
    {
        return $this->rpc('fiscal_connector_info', ['p_token' => $this->deviceToken]);
    }

    public function claimJobs(int $limit = 5): array
    {
        $result = $this->rpc('fiscal_claim_jobs', [
            'p_token' => $this->deviceToken,
            'p_limit' => $limit,
        ]);
        return is_array($result) ? $result : [];
    }

    public function completeJob(int $jobId, string $status, array $result): void
    {
        $this->rpc('fiscal_complete_job', [
            'p_token' => $this->deviceToken,
            'p_job_id' => $jobId,
            'p_status' => $status,
            'p_result' => $result,
        ]);
    }

    public function claimPrintJobs(int $limit = 5): array
    {
        $result = $this->rpc('claim_print_jobs', [
            'p_token' => $this->deviceToken,
            'p_limit' => $limit,
        ]);
        return is_array($result) ? $result : [];
    }

    public function completePrintJob(int $jobId, string $status, ?string $error = null): void
    {
        $this->rpc('complete_print_job', [
            'p_token' => $this->deviceToken,
            'p_job_id' => $jobId,
            'p_status' => $status,
            'p_error' => $error,
        ]);
    }

    private function rpc(string $name, array $payload): mixed
    {
        $body = json_encode($payload, JSON_UNESCAPED_UNICODE | JSON_UNESCAPED_SLASHES | JSON_THROW_ON_ERROR);
        $url = $this->url . '/rest/v1/rpc/' . rawurlencode($name);
        $lastError = '';

        for ($attempt = 1; $attempt <= 3; $attempt++) {
            $curl = curl_init($url);
            if ($curl === false) {
                throw new RuntimeException('Não foi possível iniciar o cURL.');
            }

            curl_setopt_array($curl, [
                CURLOPT_POST => true,
                CURLOPT_POSTFIELDS => $body,
                CURLOPT_RETURNTRANSFER => true,
                CURLOPT_CONNECTTIMEOUT => 15,
                CURLOPT_TIMEOUT => 90,
                CURLOPT_SSL_VERIFYPEER => true,
                CURLOPT_SSL_VERIFYHOST => 2,
                CURLOPT_HTTPHEADER => [
                    'Content-Type: application/json',
                    'Accept: application/json',
                    'apikey: ' . $this->key,
                    'Authorization: Bearer ' . $this->key,
                    'User-Agent: EB-PDV-Fiscal/1.0',
                ],
            ]);

            $response = curl_exec($curl);
            $httpCode = (int) curl_getinfo($curl, CURLINFO_HTTP_CODE);
            $curlError = curl_error($curl);
            curl_close($curl);

            if ($response === false || $curlError !== '') {
                $lastError = 'Falha de rede: ' . $curlError;
                sleep($attempt);
                continue;
            }

            if ($httpCode >= 200 && $httpCode < 300) {
                if (trim((string) $response) === '') {
                    return [];
                }
                try {
                    return json_decode((string) $response, true, 512, JSON_THROW_ON_ERROR);
                } catch (JsonException $exception) {
                    throw new RuntimeException('Resposta JSON inválida do Supabase: ' . $exception->getMessage());
                }
            }

            $message = $this->extractMessage((string) $response);
            $lastError = "HTTP {$httpCode}: {$message}";

            if ($httpCode >= 500) {
                sleep($attempt);
                continue;
            }

            throw new RuntimeException("Supabase RPC {$name} falhou: {$lastError}");
        }

        throw new RuntimeException("Supabase RPC {$name} falhou após tentativas: {$lastError}");
    }

    private function extractMessage(string $body): string
    {
        $decoded = json_decode($body, true);
        if (is_array($decoded)) {
            return (string) ($decoded['message'] ?? $decoded['error'] ?? $body);
        }
        return substr($body, 0, 500);
    }
}
