<?php

declare(strict_types=1);

namespace PdvFiscal;

use RuntimeException;

/**
 * Impressão térmica. O conector roda dentro da loja, então não há porta
 * exposta na internet: ele busca a fila no Supabase e imprime localmente.
 */
final class Printer
{
    public function __construct(private readonly Config $config)
    {
    }

    public function printReceipt(array $payload, int $copies = 1): void
    {
        $text = $this->buildReceiptText($payload);
        $this->printText($text, $copies);
    }

    public function printPdf(string $path, int $copies = 1): void
    {
        if (!is_file($path)) {
            throw new RuntimeException("PDF não encontrado: {$path}");
        }

        $copies = max(1, min(3, $copies));
        $mode = $this->config->printerMode;

        for ($copy = 0; $copy < $copies; $copy++) {
            if ($mode === 'none') {
                $target = $this->config->printDir . DIRECTORY_SEPARATOR . 'danfe-' . date('Ymd-His') . '-' . $copy . '.pdf';
                copy($path, $target);
                Log::info('DANFE salvo para impressão manual.', ['path' => $target]);
                continue;
            }

            if ($mode === 'sumatra') {
                $this->printWithSumatra($path);
                continue;
            }

            if ($mode === 'windows') {
                $this->printWithWindows($path);
                continue;
            }

            if ($mode === 'network') {
                $bytes = file_get_contents($path);
                if ($bytes === false) {
                    throw new RuntimeException('Não foi possível ler o PDF para impressão.');
                }
                $this->writeNetwork($bytes);
            }
        }
    }

    public function buildReceiptText(array $payload): string
    {
        $width = $this->config->paperWidth >= 80 ? 48 : 32;
        $company = $payload['company'] ?? [];
        $salePayload = $payload['sale_payload'] ?? [];
        $sale = $salePayload['sale'] ?? [];
        $items = $salePayload['items'] ?? [];
        $payments = $salePayload['payments'] ?? [];
        $fiscal = $payload['fiscal'] ?? null;

        $lines = [];
        $lines[] = '';
        $lines[] = $this->center((string) ($company['trade_name'] ?? $company['legal_name'] ?? 'EDUARDO E BORGES'), $width);
        $lines[] = $this->center('EDUARDO E BORGES PERFUMARIA', $width);
        $cnpj = Config::digits($company['cnpj'] ?? '');
        if ($cnpj !== '') {
            $lines[] = $this->center('CNPJ ' . $this->formatCnpj($cnpj), $width);
        }
        $ie = trim((string) ($company['ie'] ?? ''));
        if ($ie !== '') {
            $lines[] = $this->center('IE ' . $ie, $width);
        }
        $address = $company['address'] ?? [];
        $addressLine = trim(implode(', ', array_filter([
            (string) ($address['street'] ?? ''),
            (string) ($address['number'] ?? ''),
            (string) ($address['district'] ?? ''),
            (string) ($address['city'] ?? ''),
            (string) ($address['state'] ?? ''),
        ])));
        if ($addressLine !== '') {
            $lines[] = $this->center($addressLine, $width);
        }
        $lines[] = str_repeat('-', $width);

        $createdAt = (string) ($sale['created_at'] ?? '');
        $date = $createdAt !== '' ? date('d/m/Y H:i', strtotime($createdAt)) : date('d/m/Y H:i');
        $lines[] = $this->line('Pedido #' . (string) ($sale['number'] ?? ''), $date, $width);
        $customer = trim((string) ($sale['customer_name'] ?? ''));
        $lines[] = 'Cliente: ' . ($customer !== '' ? $customer : 'Consumidor final');
        $lines[] = str_repeat('-', $width);

        foreach ($items as $item) {
            $name = trim((string) ($item['product_name'] ?? 'Produto'));
            $quantity = (float) ($item['quantity'] ?? 0);
            $total = (float) ($item['total'] ?? 0);
            $lines[] = $this->formatQuantity($quantity) . 'x ' . mb_substr($name, 0, $width - 4);
            $lines[] = $this->line('   ' . $this->money((float) ($item['unit_price'] ?? 0)) . ' un.', $this->money($total), $width);
        }

        $lines[] = str_repeat('-', $width);
        $lines[] = $this->line('Subtotal', $this->money((float) ($sale['subtotal'] ?? 0)), $width);
        $discount = (float) ($sale['item_discount'] ?? 0) + (float) ($sale['discount'] ?? 0);
        if ($discount > 0) {
            $lines[] = $this->line('Desconto', '-' . $this->money($discount), $width);
        }
        $lines[] = $this->line('TOTAL', $this->money((float) ($sale['total'] ?? 0)), $width);
        $lines[] = $this->line('Pagamento', $this->paymentLabel((string) ($sale['forma'] ?? '')), $width);
        $change = (float) ($sale['change_amount'] ?? 0);
        if ($change > 0) {
            $lines[] = $this->line('Troco', $this->money($change), $width);
        }
        foreach ($payments as $payment) {
            $method = $this->paymentLabel((string) ($payment['method'] ?? ''));
            $amount = (float) ($payment['amount'] ?? 0);
            $lines[] = $this->line('  ' . $method, $this->money($amount), $width);
        }

        $lines[] = str_repeat('-', $width);
        if (is_array($fiscal) && !empty($fiscal['access_key'])) {
            $lines[] = $this->center('NFC-e nº ' . (string) ($fiscal['number'] ?? '') . ' Série ' . (string) ($fiscal['series'] ?? ''), $width);
            $lines[] = 'Chave:';
            $lines[] = $this->wrap((string) $fiscal['access_key'], $width);
            $protocol = trim((string) ($fiscal['protocol'] ?? ''));
            if ($protocol !== '') {
                $lines[] = 'Protocolo: ' . $protocol;
            }
            $qrUrl = trim((string) ($fiscal['qr_url'] ?? ''));
            if ($qrUrl !== '') {
                $lines[] = 'Consulte:';
                $lines[] = $this->wrap($qrUrl, $width);
            }
            $lines[] = $this->center('QR Code no DANFE NFC-e', $width);
        } else {
            $lines[] = $this->center('Documento sem valor fiscal', $width);
        }

        $lines[] = str_repeat('-', $width);
        $lines[] = $this->center('Obrigado pela preferência!', $width);
        $lines[] = $this->center('PDV Eduardo e Borges', $width);
        $lines[] = '';
        $lines[] = '';
        $lines[] = '';

        return implode("\n", $lines);
    }

    private function printText(string $text, int $copies): void
    {
        $copies = max(1, min(3, $copies));
        $mode = $this->config->printerMode;

        if ($mode === 'none') {
            $path = $this->config->printDir . DIRECTORY_SEPARATOR . 'receipt-' . date('Ymd-His') . '.txt';
            file_put_contents($path, $text);
            Log::info('Comprovante salvo para impressão manual.', ['path' => $path]);
            return;
        }

        for ($copy = 0; $copy < $copies; $copy++) {
            if ($mode === 'network') {
                $this->writeNetwork($this->escpos($text));
                continue;
            }
            if ($mode === 'windows') {
                $this->printTextWithWindows($text);
                continue;
            }
            if ($mode === 'sumatra') {
                $this->printTextWithWindows($text);
            }
        }
    }

    private function escpos(string $text): string
    {
        $encoded = @iconv('UTF-8', 'CP850//TRANSLIT//IGNORE', $text);
        if ($encoded === false) {
            $encoded = $text;
        }
        return "\x1B@" . $encoded . "\x1DVA\x00";
    }

    private function writeNetwork(string $bytes): void
    {
        $host = $this->config->printerHost;
        $port = $this->config->printerPort;
        if ($host === '') {
            throw new RuntimeException('PRINTER_HOST não configurado para impressão de rede.');
        }

        $socket = @fsockopen($host, $port, $errno, $error, 5);
        if ($socket === false) {
            throw new RuntimeException("Não foi possível conectar à impressora {$host}:{$port} ({$errno} {$error}).");
        }
        fwrite($socket, $bytes);
        fclose($socket);
    }

    private function printTextWithWindows(string $text): void
    {
        $printer = $this->config->printerName;
        if ($printer === '') {
            throw new RuntimeException('PRINTER_NAME não configurado.');
        }

        $temp = tempnam(sys_get_temp_dir(), 'eb-receipt-');
        if ($temp === false) {
            throw new RuntimeException('Não foi possível criar arquivo temporário de impressão.');
        }
        file_put_contents($temp, $text);
        $command = 'print /D:' . escapeshellarg($printer) . ' ' . escapeshellarg($temp);
        exec($command . ' 2>&1', $output, $code);
        @unlink($temp);

        if ($code !== 0) {
            throw new RuntimeException('Falha ao imprimir: ' . implode(' ', $output));
        }
    }

    private function printWithWindows(string $path): void
    {
        $printer = $this->config->printerName;
        if ($printer === '') {
            throw new RuntimeException('PRINTER_NAME não configurado.');
        }
        $command = 'print /D:' . escapeshellarg($printer) . ' ' . escapeshellarg($path);
        exec($command . ' 2>&1', $output, $code);
        if ($code !== 0) {
            throw new RuntimeException('Falha ao imprimir PDF: ' . implode(' ', $output));
        }
    }

    private function printWithSumatra(string $path): void
    {
        $sumatra = $this->config->sumatraPath;
        if ($sumatra === '' || !is_file($sumatra)) {
            throw new RuntimeException('SUMATRA_PATH não encontrado para imprimir DANFE em PDF.');
        }

        $printer = $this->config->printerName;
        $printTo = $printer !== ''
            ? '-print-to ' . escapeshellarg($printer)
            : '-print-to-default';
        $command = '"' . $sumatra . '" ' . $printTo . ' -silent ' . escapeshellarg($path);
        exec($command . ' 2>&1', $output, $code);

        if ($code !== 0) {
            throw new RuntimeException('Falha ao imprimir DANFE: ' . implode(' ', $output));
        }
    }

    private function center(string $text, int $width): string
    {
        $text = trim($text);
        $length = mb_strlen($text);
        if ($length >= $width) {
            return mb_substr($text, 0, $width);
        }
        $left = (int) floor(($width - $length) / 2);
        return str_repeat(' ', $left) . $text;
    }

    private function line(string $left, string $right, int $width): string
    {
        $left = trim($left);
        $right = trim($right);
        $space = $width - mb_strlen($left) - mb_strlen($right);
        if ($space < 1) {
            $left = mb_substr($left, 0, max(0, $width - mb_strlen($right) - 1));
            $space = max(1, $width - mb_strlen($left) - mb_strlen($right));
        }
        return $left . str_repeat(' ', $space) . $right;
    }

    private function wrap(string $text, int $width): string
    {
        return implode("\n", str_split($text, $width));
    }

    private function money(float $value): string
    {
        return 'R$ ' . number_format($value, 2, ',', '.');
    }

    private function formatQuantity(float $value): string
    {
        $formatted = number_format($value, 3, ',', '.');
        return rtrim(rtrim($formatted, '0'), ',');
    }

    private function formatCnpj(string $cnpj): string
    {
        if (strlen($cnpj) !== 14) {
            return $cnpj;
        }
        return preg_replace('/(\d{2})(\d{3})(\d{3})(\d{4})(\d{2})/', '$1.$2.$3/$4-$5', $cnpj) ?? $cnpj;
    }

    private function paymentLabel(string $method): string
    {
        return match ($method) {
            'dinheiro' => 'Dinheiro',
            'pix' => 'PIX',
            'debito' => 'Cartão de débito',
            'credito' => 'Cartão de crédito',
            'vale' => 'Vale',
            'transferencia' => 'Transferência',
            'misto' => 'Pagamento misto',
            default => $method !== '' ? ucfirst($method) : 'Pagamento',
        };
    }
}
