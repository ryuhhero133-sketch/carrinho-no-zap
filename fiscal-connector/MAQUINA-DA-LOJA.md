# Configuração no computador da loja

> **Windows 8.1:** o instalador detecta e usa PHP 8.3. O Chrome 109 é o último
> disponível para 8.1; o site foi projetado para Chrome 111+. Ele pode abrir com
> pequenas diferenças visuais. Para uso fiscal diário e segurança, o ideal é
> migrar esse PC para Windows 10/11 64 bits. O banco está no Supabase; a migração
> não perde vendas nem produtos.

O site fica no **Cloudflare**. O **A1, o CSC e a impressora Elgin** não podem ficar
no navegador; por isso a loja precisa de um pequeno conector local nesta máquina.
Não instale o conector no servidor do Cloudflare.

## Instalação em um clique (recomendada)

No computador da loja, com a Elgin já instalada no Windows:

1. Baixe o ZIP da branch de revisão:
   <https://github.com/ryuhhero133-sketch/carrinho-no-zap/archive/refs/heads/review/pdv-instalacao-segura-20261207.zip>
2. Extraia em `C:\PDV`.
3. No PDV, abra **Configurações → Conector fiscal local → Criar token** e copie o token.
4. Clique com o botão direito em `fiscal-connector\Instalar-Windows.ps1` → **Executar com
   PowerShell**.
5. Informe o token, o caminho do `.pfx`, o CNPJ e a senha do A1 quando pedir.
6. O instalador baixa o PHP portátil, instala as dependências, detecta a Elgin pelo
   `Get-Printer`, configura o `.env`, cria o atalho de inicialização e abre o conector.

Se o Windows bloquear o script:

```powershell
cd C:\PDV\fiscal-connector
powershell -ExecutionPolicy Bypass -File .\Instalar-Windows.ps1
```

O instalador pergunta o nome da impressora se não encontrar “Elgin” automaticamente.
O nome precisa ser exatamente o da fila do Windows (`Get-Printer`). Ele não substitui
um A1 já configurado.

Depois de iniciar, os recibos que estavam na fila devem sair em alguns segundos. No
PDV, o botão **Imprimir na Elgin** mostra o status: na fila, imprimindo, impresso ou
erro.

## Pré-requisitos manuais

- Windows com PHP 8.2+ (extensões `curl`, `openssl`, `dom`, `mbstring`, `soap` e `gd`)
  Composer 2
- Certificado A1 e senha
- Impressora Elgin instalada ou acessível na rede
- Token do conector criado no PDV, em **Configurações → Conector fiscal local**

## Preparar as dependências

```powershell
cd fiscal-connector
composer install
Copy-Item .env.example .env
```

Preencha no `.env` somente o token e os dados da impressora. Não coloque a senha
do A1 no `.env`: use o configurador abaixo, que grava a configuração em arquivo
separado e com acesso restrito.

`PRINTER_NAME` deve ser exatamente o nome exibido em **Impressoras do Windows**.
Se a Elgin estiver em rede, use `PRINTER_MODE=network`, `PRINTER_HOST` e
`PRINTER_PORT=9100`. Não foi possível testar a impressora deste computador.

## Instalar o A1 com senha

O certificado original não foi movido para o site. Para configurá-lo na máquina
da loja:

```powershell
.\Configurar-Certificado.ps1 -PfxPath "C:\Caminho\certificado.pfx" -Cnpj "36293105000123"
```

O script pede a senha sem exibi-la, valida o CNPJ e a validade, converte o PFX
legado para um formato compatível com o OpenSSL do PHP e grava os arquivos em
`certs/` com acesso restrito ao usuário e ao SYSTEM. O arquivo original não é
alterado. Para testar sem gravar nada:

```powershell
.\Configurar-Certificado.ps1 -PfxPath "C:\Caminho\certificado.pfx" -Cnpj "36293105000123" -InspectOnly
```

> Se já existir um A1 configurado, o script não substitui automaticamente.
> Guarde o PFX original em local seguro. A senha nunca deve ser enviada ao
> Cloudflare, ao Supabase, ao GitHub ou ao chat.

## Validar

```powershell
php bin/check.php
php bin/check.php --sefaz
php bin/connector.php
```

- `check.php` valida token, empresa, CSC, certificado, fila e impressora.
- `--sefaz` consulta o serviço de homologação.
- `connector.php` deve ficar em execução. Use o Agendador de Tarefas/NSSM para
  iniciar com o Windows.

## Impressora Elgin

O conector envia comprovante em texto no modo `network` e DANFE em PDF no modo
`sumatra`/`windows`. Para a Elgin, escolha o modo que corresponda à instalação
real:

- **USB/compartilhada:** `PRINTER_MODE=windows`, `PRINTER_NAME=...`
- **Rede:** `PRINTER_MODE=network`, `PRINTER_HOST=IP`, `PRINTER_PORT=9100`
- **PDF:** `PRINTER_MODE=sumatra` com `SUMATRA_PATH` e `PRINTER_NAME`

O modo `none` apenas salva os arquivos em `storage/prints`; ele não testa a
impressora.

## Antes de emitir notas reais

O CSC informado é de **homologação**. O regime escolhido é **MEI (CRT 4)**.
Antes de produção, o contador precisa confirmar:

- CSC de produção e série/numeração inicial;
- IE, endereço fiscal e código IBGE;
- CFOP, CSOSN, NCM e substituição tributária dos perfumes;
- obrigatoriedade de NFe/NFC-e e regras do MEI para o produto.

O conector não deve ser configurado como produção enquanto esses pontos não forem
validados. O banco também precisa ser corrigido pelo Lovable antes da instalação.
