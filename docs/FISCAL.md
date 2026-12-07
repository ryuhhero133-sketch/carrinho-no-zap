# Fiscal — NFC-e modelo 65, SEFAZ-PE e NFePHP

Este documento cobre a emissão de **NFC-e (modelo 65)** para a Eduardo e Borges
Perfumaria em **Pernambuco**, usando o conector local em PHP com **NFePHP** e o
certificado A1 já existente.

> **Ambiente inicial:** homologação. Nenhuma nota de homologação tem valor
> fiscal. Só mude para produção depois de validar o CSC de produção, a
> numeração e o certificado.

---

## 1. Arquitetura

```text
Navegador (Cloudflare)
   │  supabase-js (Publishable Key + sessão do funcionário)
   ▼
Supabase Postgres
   ├─ fiscal_documents / fiscal_queue  ← fila
   ├─ private.fiscal_secrets (CSC)     ← sem acesso do frontend
   └─ print_jobs                       ← comprovante/DANFE
   ▲
   │  HTTPS de saída (polling a cada 5 s)
   │  Publishable Key + token do dispositivo
   ▼
Conector local PHP/NFePHP (na loja)
   ├─ certificado A1 + senha (arquivo local)
   ├─ assinatura XML, QR Code, envio à SEFAZ-PE
   ├─ DANFE NFC-e (PDF 58/80 mm)
   └─ impressora térmica
```

Não há porta exposta na internet. O conector inicia a conexão, busca jobs e
devolve o resultado. Isso funciona atrás de NAT e não precisa de Cloudflare
Tunnel.

---

## 2. Onde cada segredo fica

| Segredo                      | Local                                | Nunca                                      |
| ---------------------------- | ------------------------------------ | ------------------------------------------ |
| Certificado A1 `.pfx`/`.p12` | `fiscal-connector/certs/`            | repositório, frontend, Supabase            |
| Senha do certificado         | `fiscal-connector/.env`              | repositório, frontend, banco               |
| Token do conector            | `.env` do conector (hash no banco)   | frontend (só é exibido uma vez na criação) |
| CSC (id + segredo)           | `private.fiscal_secrets` no Postgres | frontend, logs, repositório                |
| Publishable Key              | `.env` do frontend                   | é pública, mas não dá acesso aos dados     |
| Service role                 | somente painel/Edge Functions        | frontend, Cloudflare, conector             |

O schema `private` não tem policies e está revogado para `anon`/`authenticated`.
As funções `fiscal_claim_jobs` e `fiscal_connector_info` são `SECURITY DEFINER` e
só devolvem o CSC depois de validar o **hash** do token do dispositivo.

---

## 3. Pré-requisitos fiscais

- Certificado A1 válido (e senha).
- Inscrição Estadual ativa.
- Credenciamento **83** para NFC-e em Pernambuco.
- CSC de homologação (e o de produção quando for virar a chave).
- Endereço fiscal completo, incluindo **código IBGE do município** (Recife =
  `2611606`).
- Regime tributário (CRT): normalmente **1 — Simples Nacional**.
- NCM dos produtos (perfumaria: `33030010`), CFOP `5102`, CSOSN `102` (Simples).

> A SEFAZ-PE pode exigir ajustes de CST/CSOSN/alíquota conforme o regime e o
> produto. O conector já envia o padrão Simples (CSOSN 102, PIS/COFINS 49) e
> permite trocar CFOP/CSOSN/NCM por produto no banco.

---

## 4. Configuração no PDV

Em **Configurações**:

1. **Empresa e endereço fiscal**: razão social, fantasia, CNPJ, IE, IM, CNAE,
   CRT, CEP, logradouro, número, bairro, cidade, UF e código IBGE.
2. **NFC-e e CSC**:
   - Ambiente: **Homologação**.
   - Série: `1` (ou a série autorizada).
   - Próximo número NFC-e: `1` em homologação. Em produção, use o próximo número
     livre da série.
   - Identificador CSC e CSC (o segredo é gravado em `private.fiscal_secrets` e
     não volta para a tela).
   - “Habilitar emissão fiscal” ligado.
   - “Emitir automaticamente ao finalizar a venda” opcional.
3. Clique em **Salvar configurações**.
4. **Conector fiscal local → Criar token**. Copie o token para o `.env` do
   conector.
5. **Consultar SEFAZ** enfileira um job de status; o conector devolve
   `cStat`/`xMotivo` e a validade do certificado.
6. **Emitir NFC-e do último pedido** cria uma emissão de teste em homologação.

Se faltar algum campo, o banner e a lista “Pendências” mostram exatamente o que
falta.

---

## 5. Instalação do conector

```bash
cd fiscal-connector
composer install
copy .env.example .env
```

Edite `.env`:

```env
SUPABASE_URL=https://uoadlauxtnywuvgnqtaw.supabase.co
SUPABASE_PUBLISHABLE_KEY=sb_publishable_...
FISCAL_DEVICE_TOKEN=token-gerado-no-pdv
CERT_PATH=./certs/certificado.pfx
CERT_PASSWORD=senha-do-certificado
NFE_SCHEME=PL_010g
PRINTER_MODE=none
```

Coloque o certificado em `certs/`. O `.gitignore` já bloqueia `.env`, `.pfx`,
XMLs e DANFEs.

Diagnóstico:

```bash
php bin/check.php
php bin/check.php --sefaz
```

O primeiro comando valida token, empresa, CSC, fila, certificado e impressora. O
segundo consulta o status do serviço na SEFAZ.

Execução:

```bash
php bin/connector.php
```

Mantenha em execução (Agendador de Tarefas do Windows, NSSM, systemd, PM2 etc.).

### Windows — serviço

```powershell
# exemplo com NSSM
nssm install PdvFiscal "C:\php\php.exe" "C:\pdv\fiscal-connector\bin\connector.php"
nssm set PdvFiscal AppDirectory "C:\pdv\fiscal-connector"
nssm start PdvFiscal
```

Use um usuário com acesso à pasta do certificado e à impressora.

---

## 6. Como a emissão funciona

1. A venda é finalizada e gravada.
2. Se `auto_emit` estiver ligado (ou se o operador clicar em emitir), o banco:
   - valida os dados fiscais;
   - aloca um número (`fiscal_settings.next_number`);
   - cria `fiscal_documents` (status `queued`);
   - cria `fiscal_queue` (`emit`).
3. O conector reivindica o job e:
   - monta o XML com `NFePHP\NFe\Make` (layout 4.00, modelo 65);
   - calcula a chave de acesso (44 dígitos, DV módulo 11);
   - assina com o A1;
   - inclui o QR Code (CSC/CSCid);
   - envia em modo síncrono (`sefazEnviaLote(..., indSinc=1)`);
   - se a SEFAZ devolver lote assíncrono, consulta o recibo;
   - anexa o protocolo com `Complements::toAuthorize`;
   - salva XML em `storage/xml` e gera o DANFE NFC-e em PDF;
   - devolve `authorized`, `rejected` ou `error` para o banco.
4. A tela atualiza o status e libera XML/DANFE/reimpressão.

Rejeições da SEFAZ são **conclusões** (não ficam em retry infinito). Erros de
rede/exception viram `error` e são reprocessados com backoff (até 10 tentativas).
O botão **Reprocessar** reenfileira rejeições.

---

## 7. QR Code e CSC

O QR Code da NFC-e é montado pelo NFePHP a partir de:

- chave de acesso;
- ambiente (`1` produção, `2` homologação);
- CSC e identificador CSC;
- URL de consulta da UF.

O CSC **de homologação** é diferente do de produção. Ao virar para produção:

1. Troque o ambiente para **Produção**.
2. Informe o CSC de produção (o segredo anterior é mantido se o campo ficar em
   branco; para trocar, digite o novo).
3. Ajuste a série e o próximo número para o primeiro número livre da SEFAZ.
4. Rode `php bin/check.php --sefaz`.
5. Faça uma venda real pequena e confira a autorização.

Se a SEFAZ de PE exigir QR Code versão 3, o NFePHP suporta
`forceQRCodeVersion('300')`; nesse caso o CSC pode ser dispensado. O conector usa
o padrão da biblioteca e envia CSC quando configurado. Valide com a SEFAZ-PE
antes de produção.

---

## 8. Cancelamento

- NFC-e autorizada pode ser cancelada em até **30 minutos** (regra geral; confirme
  o prazo de PE).
- O motivo precisa ter **≥ 15 caracteres**.
- O PDV envia o evento para a fila; o conector chama `sefazCancela` com a chave e
  o protocolo.
- O estoque e o financeiro são devolvidos **na hora** no PDV; o documento fiscal
  fica `cancelled` quando a SEFAZ aceita o evento.
- Se a venda for cancelada antes da autorização, o job de emissão é marcado como
  erro e o documento é cancelado localmente.

---

## 9. Impressão térmica

### Navegador

O botão **Imprimir comprovante** usa `window.print()` e o CSS `@media print`
(80 mm). É o fallback mais simples, sem instalar nada.

### Conector

O botão **Imprimir na térmica** cria um `print_jobs`. O conector imprime:

- `receipt` — comprovante em texto ESC/POS com itens, totais, pagamento, chave e
  URL de consulta;
- `danfe` — DANFE NFC-e em PDF (com QR Code), gerado pelo `sped-da`
  (`NFePHP\DA\NFe\Danfce`, 58/80 mm).

Modos no `.env`:

| `PRINTER_MODE` | Como imprime                                                          |
| -------------- | --------------------------------------------------------------------- |
| `none`         | salva em `storage/prints` (teste)                                     |
| `network`      | ESC/POS/PDF direto para `PRINTER_HOST:PRINTER_PORT` (geralmente 9100) |
| `windows`      | comando `print` para `PRINTER_NAME` (compartilhamento)                |
| `sumatra`      | PDF via SumatraPDF para `PRINTER_NAME` (recomendado para DANFE)       |

`AUTO_PRINT=true` imprime o DANFE automaticamente após a autorização.

Para 58 mm, use `PAPER_WIDTH=58`. Para 80 mm, `PAPER_WIDTH=80`.

---

## 10. Segurança operacional

- Rode o conector em uma máquina confiável, com usuário dedicado e disco
  criptografado (BitLocker/LUKS).
- Não compartilhe o `.env` nem o `.pfx`. O `.gitignore` já os exclui.
- Revogue o token do conector em **Configurações → Conector fiscal local** se a
  máquina for perdida/trocada.
- O CSC não aparece na tela depois de salvo; para trocar, digite o novo.
- Não coloque o conector atrás de um proxy público. Ele só faz saída HTTPS.
- Guarde XMLs/DANFEs por 5 anos. Faça backup de `storage/xml`,
  `storage/danfe` e do banco.
- A senha do certificado nunca é logada; o logger redige `csc`, `token`,
  `password`, `cert` e `xml`.

---

## 11. Diagnóstico de rejeições

| Código/situação              | Significado               | O que fazer                                                  |
| ---------------------------- | ------------------------- | ------------------------------------------------------------ |
| `107`                        | serviço em operação       | OK no status                                                 |
| `100`                        | autorizado                | NFC-e válida                                                 |
| `103`                        | lote recebido             | o conector consulta o recibo                                 |
| `539`                        | duplicidade de NF-e       | já existe nota com a mesma chave/número; não reenvie         |
| `204`                        | duplicidade de NF-e       | idem                                                         |
| `778`                        | informado NCM inexistente | corrija o NCM do produto                                     |
| `610`                        | total do ICMS difere      | confira CSOSN/alíquota/totais                                |
| `225`                        | schema inválido           | atualize o `NFE_SCHEME`/NFePHP                               |
| `280`                        | certificado inválido      | renove/ajuste o A1                                           |
| `999`                        | erro de comunicação       | verifique internet/proxy; o job fica `error` e tenta de novo |
| `Rejeição 297`               | IE inválida               | confira a IE e o cadastro na SEFAZ                           |
| `CSC inválido`               | CSC de ambiente errado    | homologação usa CSC de homologação                           |
| “Certificado não encontrado” | caminho                   | ajuste `CERT_PATH` (relativo à pasta do conector)            |
| “Token inválido”             | token revogado            | crie outro em Configurações                                  |

Logs: `fiscal-connector/storage/logs/connector.log` (sem segredos).

Comandos úteis:

```bash
php bin/check.php --sefaz
tail -f storage/logs/connector.log        # Linux
Get-Content storage\logs\connector.log -Wait  # Windows PowerShell
```

---

## 12. Limites desta versão

- Emissão **presencial** de NFC-e (indPres = 1), consumidor final.
- Sem contingência offline automática; se a SEFAZ estiver indisponível, o job
  fica em erro e pode ser reprocessado.
- Sem CC-e, inutilização, manifestação ou distribuição de DF-e.
- Sem integração com TEF/POS; o pagamento é registrado manualmente.
- Produção exige validação fiscal com o contador e a SEFAZ-PE.
