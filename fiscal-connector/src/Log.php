<?php

declare(strict_types=1);

namespace PdvFiscal;

use Monolog\Formatter\LineFormatter;
use Monolog\Handler\StreamHandler;
use Monolog\Level;
use Monolog\Logger;

final class Log
{
    private static ?Logger $logger = null;

    public static function init(string $path): void
    {
        $handler = new StreamHandler($path, Level::Debug);
        $handler->setFormatter(new LineFormatter(null, 'Y-m-d H:i:s', true, true));
        self::$logger = new Logger('pdv-fiscal');
        self::$logger->pushHandler($handler);
    }

    public static function info(string $message, array $context = []): void
    {
        self::$logger?->info($message, self::redact($context));
    }

    public static function warning(string $message, array $context = []): void
    {
        self::$logger?->warning($message, self::redact($context));
    }

    public static function error(string $message, array $context = []): void
    {
        if (self::$logger !== null) {
            self::$logger->error($message, self::redact($context));
            return;
        }
        error_log($message . ' ' . json_encode(self::redact($context), JSON_UNESCAPED_UNICODE));
    }

    /**
     * Nunca grava CSC, senha, token ou XML completo no log.
     */
    private static function redact(array $context): array
    {
        foreach ($context as $key => $value) {
            if (is_array($value)) {
                $context[$key] = self::redact($value);
                continue;
            }
            if (is_string($key) && preg_match('/secret|password|senha|token|csc|cert|xml/i', $key) === 1) {
                $context[$key] = '***';
                continue;
            }
            if (is_string($value) && strlen($value) > 500) {
                $context[$key] = substr($value, 0, 500) . '…';
            }
        }
        return $context;
    }
}
