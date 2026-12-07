# Conector fiscal local — NFePHP / SEFAZ-PE

Serviço PHP que roda **dentro da loja**, busca a fila no Supabase e emite
NFC-e modelo 65 pela SEFAZ de Pernambuco. Não abre porta na internet.

---

## Requisitos

- PHP 8.2+ com `curl`, `openssl`, `dom`, `mbstring`, `soap`, `gd`, `json`
- Composer 2.x
- Certificado A1 (`.pfx`/`.p12`) + senha
- CSC de homologação/produção
- Impressora térmica (opcional)

No Windows, instale o PHP com as extensões habilitadas no `php.ini`:

```ini
extension=curl
extension=openssl
extension=mbstring
extension=soap
extension=gd
extension=dom
```

---

## Instalação

```bash
cd fiscal-connector
composer install
copy .env.example .env
```

Edite `.env`:

```env
SUPABASE_URL=https://uoadlauxtnywuvgnqtaw.supabase.co
SUPABASE_PUBLISHABLE_KEY=sb_publishable_...
FISCAL_DEVICE_TOKEN=token-gerado-em-configuracoes
CERT_PATH=./certs/certificado.pfx
CERT_PASSWORD=senha-do-certificado
NFE_SCHEME=PL_010g
```

1. No PDV, abra **Configurações → Conector fiscal local** e clique em
   **Criar token**.
2. Copie o token (aparece uma única vez) para `FISCAL_DEVICE_TOKEN`.
3. Coloque o `.pfx` em `certs/`.
4. Ajuste a impressão (`PRINTER_MODE`, `PRINTER_HOST`/`PRINTER_NAME`).

---

## Diagnóstico

```bash
php bin/check.php
php bin/check.php --sefaz
```

O primeiro valida token, empresa, CSC, fila, certificado e impressora. O segundo
consulta o status da SEFAZ (`cStat 107` = serviço em operação).

---

## Execução

```bash
php bin/connector.php
```

O conector:

1. busca jobs `emit`, `cancel`, `status` na fila fiscal;
2. emite/cancela/consulta com NFePHP;
3. devolve o resultado ao Supabase;
4. busca `print_jobs` e imprime comprovante/DANFE;
5. repete a cada `POLL_SECONDS`.

Mantenha em execução como serviço (NSSM/systemd/Task Scheduler). O lock
`storage/connector.lock` impede duas instâncias.

---

## Impressão

| Modo      | Uso                                                             |
| --------- | --------------------------------------------------------------- |
| `none`    | grava em `storage/prints` (teste)                               |
| `network` | ESC/POS/PDF para `PRINTER_HOST:PRINTER_PORT` (ex.: 9100)        |
| `windows` | `print` para `PRINTER_NAME` (compartilhamento)                  |
| `sumatra` | PDF via SumatraPDF para `PRINTER_NAME` (recomendado para DANFE) |

`PAPER_WIDTH=58` ou `80`. `AUTO_PRINT=true` imprime o DANFE após autorizar.

O comprovante em texto inclui chave, protocolo e URL de consulta. O QR Code
oficial fica no DANFE PDF gerado por `NFePHP\DA\NFe\Danfce`.

---

## Estrutura

```text
bin/connector.php     loop principal
bin/check.php         diagnóstico
src/Config.php        .env e caminhos
src/Supabase.php      RPCs da fila (token do dispositivo)
src/NfceService.php   Make/sign/envio/cancelamento/DANFE
src/Printer.php       ESC/POS, Windows e SumatraPDF
src/Log.php           log com redação de segredos
certs/                certificado A1 (ignorado pelo Git)
storage/xml           XMLs autorizados
storage/danfe         PDFs
storage/prints        fallback de impressão
storage/logs          connector.log
```

---

## Segurança

- `.env`, `certs/`, `storage/` e `vendor/` são ignorados pelo Git.
- O CSC chega pelo job e não é gravado em disco; o logger o redige.
- O token do dispositivo pode ser revogado no PDV a qualquer momento.
- O certificado e a senha nunca saem desta máquina.
- Não exponha o conector na internet. Ele só faz conexões de saída.
- Guarde XMLs/DANFEs por 5 anos.

---

## Problemas comuns

| Erro                             | Solução                                                     |
| -------------------------------- | ----------------------------------------------------------- |
| `Certificado A1 não encontrado`  | confira `CERT_PATH` (relativo à pasta do conector)          |
| `Token inválido ou revogado`     | crie outro token em Configurações                           |
| `Configuração fiscal incompleta` | preencha empresa/endereço/IE/CSC no PDV                     |
| `CSC não pode ser criado`        | confira CSC/CSCid de homologação                            |
| `Lote não enviado`               | leia `cStat`/`xMotivo` no log; rede/proxy/SEFAZ             |
| `NFC-e rejeitada`                | veja a mensagem em Documentos fiscais; corrija e reprocesse |
| `Não foi possível gerar DANFE`   | confira `ext-gd` e `scheme` do NFePHP                       |
| Impressora não responde          | teste `PRINTER_MODE`, IP/porta ou nome compartilhado        |

Log: `storage/logs/connector.log`.
