# Instalação — status em 07/12/2026

## Concluído

- Banco remoto **perfumaria** (`uoadlauxtnywuvgnqtaw`) instalado com as 9
  migrations e o patch `202612070001_security_integrity.sql`.
- Verificação remota somente leitura:
  - `organizations = 0`, `products = 0`, `fiscal_documents = 0`;
  - `complete_sale` existe;
  - trigger `payments_validate_cash` existe;
  - índice `cash_movements_expense_despesa_uniq` existe.
- `npm run db:check`: fluxo completo aprovado.
- `npm run db:security:check`: os cinco casos que falhavam agora passam.
- Leitor de código de barras: 12 testes de unidade/UI passam.
- Build de produção para Cloudflare compila.
- A1 conferido em memória: legível pelo Windows, compatível com NFePHP após
  conversão, CNPJ do emitente confere com o anexo e validade até **07/12/2027**.
- Certificado, senha e CSC **não** foram gravados neste computador, no Git ou no
  frontend.

## Pendente

1. **Publicar a versão nova no Cloudflare.** O endereço
   `https://carrinho-no-zap.ryuhhero133.workers.dev/` ainda mostra a demo antiga,
   com dados locais. O `wrangler` não está autenticado; a autorização OAuth
   expirou duas vezes.
2. **Criar a conta do proprietário** na tela de primeiro acesso, depois do deploy.
3. **Máquina da loja:** instalar o conector, o A1 e a impressora Elgin. O A1 e a
   impressora não estão neste computador.
4. **Dados fiscais reais:** IE, endereço completo com código IBGE, confirmação do
   MEI/CRT 4 e regras de NCM/CFOP/CSOSN. O CSC disponível é de homologação; para
   notas reais, é necessário o CSC de produção.

## Como publicar no Cloudflare

### Opção A — API Token (recomendada para eu concluir)

No painel Cloudflare:

1. **My Profile → API Tokens → Create Token**.
2. Use o modelo **Edit Cloudflare Workers**.
3. Restrinja à conta que possui o Worker `carrinho-no-zap`.
4. Copie o token e envie somente ele; ele pode ser revogado depois do deploy.

Com o token, o comando é:

```powershell
$env:CLOUDFLARE_API_TOKEN = "token-criado"
npm run build
npx wrangler deploy --config .output/server/wrangler.json --name carrinho-no-zap
```

### Opção B — Login interativo

```powershell
npx wrangler login
npm run build
npx wrangler deploy --config .output/server/wrangler.json --name carrinho-no-zap
```

O navegador precisa concluir o OAuth na conta que possui o Worker.

### Opção C — Publicar pelo Lovable

Se o projeto publica pelo Lovable, disponibilize a branch de revisão no editor e
use o fluxo de publicação normal. A `main` não foi alterada.

Branch de revisão:
<https://github.com/ryuhhero133-sketch/carrinho-no-zap/tree/review/pdv-instalacao-segura-20261207>

## Impressora Elgin i7 Plus

O manual identifica a **Elgin i7 Plus** (térmica, 80 mm) e o leitor **Elgin Flash
II** (USB, emula teclado). Configuração no computador da loja:

- **USB:** instale o driver da Elgin, compartilhe/defina o nome e use
  `PRINTER_MODE=windows` + `PRINTER_NAME` exatamente como no Windows.
- **Rede:** `PRINTER_MODE=network`, `PRINTER_HOST=IP`, `PRINTER_PORT=9100`.
- **PDF/DANFE:** `PRINTER_MODE=sumatra` com `SUMATRA_PATH`.

O modo `none` só salva os arquivos; não testa a impressora.

## Fiscal

O conector já está no repositório. Na máquina da loja:

```powershell
cd fiscal-connector
composer install
Copy-Item .env.example .env
.\Configurar-Certificado.ps1 -PfxPath "C:\Caminho\certificado.pfx" -Cnpj "36293105000123"
php bin/check.php --sefaz
php bin/connector.php
```

Antes de produção, o contador deve confirmar a emissão de NFC-e pelo MEI, a IE, o
endereço/IBGE, o CSC de produção e a tributação dos perfumes. Não habilite
produção nem alíquotas presumidas sem essa validação.
