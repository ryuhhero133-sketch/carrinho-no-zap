# Supabase — schema, RLS, RPCs e migrations

> **Instalação suspensa.** O pacote SQL atual ainda não foi aplicado no projeto
> remoto e reprova o preflight de segurança. As opções de aplicação descritas
> abaixo são referência, não uma recomendação para executar esse bundle.
> Consulte [INSTALACAO_PENDENCIAS.md](INSTALACAO_PENDENCIAS.md) e peça a correção
> pelo Lovable conforme `AGENTS.md`.

Projeto: **perfumaria**  
URL: `https://uoadlauxtnywuvgnqtaw.supabase.co`  
Publishable Key: no `.env` local (nunca a `service_role`).

> Atenção ao host: `uoadlauxtnywuvgnqtaw` (com **g**). A variante sem `g` não
> resolve no DNS. A Publishable Key fornecida funciona nesse projeto.

---

## 1. Aplicar as migrations

As migrations ficam em `supabase/migrations/` e são numeradas na ordem de
dependência:

| #   | Arquivo                               | Conteúdo                                                                            |
| --- | ------------------------------------- | ----------------------------------------------------------------------------------- |
| 01  | `..._01_core_organizations_staff.sql` | organizações, equipe, preferências, auditoria, bootstrap                            |
| 02  | `..._02_catalog_inventory.sql`        | categorias, marcas, fornecedores, produtos, códigos de barras, estoque, movimentos  |
| 03  | `..._03_customers_sales.sql`          | clientes, vendas, itens, pagamentos                                                 |
| 04  | `..._04_cash_finance.sql`             | caixa, movimentos, despesas, categorias, ledger financeiro                          |
| 05  | `..._05_fiscal.sql`                   | configuração fiscal, segredos CSC, dispositivos, documentos, filas fiscal/impressão |
| 06  | `..._06_sales_engine.sql`             | RPC transacional de venda/cancelamento e payload fiscal                             |
| 07  | `..._07_cash_sessions.sql`            | abertura/fechamento de caixa, sangria/suprimento                                    |
| 08  | `..._08_reports.sql`                  | views e RPC de relatórios                                                           |
| 09  | `..._09_sefaz_status.sql`             | job de consulta de status da SEFAZ                                                  |

### Opção A — SQL Editor (mais simples)

1. Abra o dashboard do projeto → **SQL Editor**.
2. Cole todo o conteúdo de [`supabase/APPLY_ALL.sql`](../supabase/APPLY_ALL.sql).
3. Execute. O arquivo já vem com `begin; ... commit;`.

### Opção B — Supabase CLI

```bash
npx supabase login
npx supabase link --project-ref uoadlauxtnywuvgnqtaw
npx supabase db push
```

O CLI pede a senha do banco. Ela não deve ser colocada no repositório.

### Opção B2 — Management API com Personal Access Token

```powershell
$env:SUPABASE_ACCESS_TOKEN="sbp_..."
npm run db:apply:remote
```

O token é criado em **Account → Access Tokens**. O script aplica o bundle e
verifica as tabelas. Ele não grava o token em disco.

### Opção C — validação local antes de aplicar

```bash
npm run db:check
```

O script sobe um Postgres real em WASM (PGlite), aplica todas as migrations,
cria `auth.users`/`auth.uid()` de teste e executa: bootstrap, produtos,
estoque, venda idempotente, caixa, relatórios, CSC/fila fiscal, impressão,
cancelamento e testes de RLS. Ele não toca no projeto remoto.

---

## 2. Modelo de dados

Todas as tabelas comerciais têm `org_id` e RLS. A organização é criada no
primeiro acesso; o sistema já nasce preparado para mais de uma loja.

### Núcleo

- `organizations` — razão social, fantasia, CNPJ, IE, IM, CRT, endereço fiscal
  (`jsonb`), fuso.
- `staff` — vínculo com `auth.users`, papel, desconto máximo, ativo.
- `settings` — preferências não fiscais (`jsonb`).
- `audit_log` — quem alterou o quê, antes/depois (jsonb), imutável.

### Catálogo e estoque

- `categories`, `brands`, `suppliers` — nome único por loja (case-insensitive via
  `name_key` gerado).
- `products` — código interno, nome, marca/categoria/fornecedor, volume, preço,
  custo, NCM, CFOP, CSOSN, origem, unidade, ativo, soft delete.
- `product_barcodes` — vários EANs por produto, um principal.
- `inventory` — saldo atual por produto (`quantity >= 0`).
- `stock_movements` — imutável, `quantity_delta`, `balance_after`, motivo,
  referência (`venda`, `ajuste`, `devolucao`, etc.), autor.

### Vendas

- `customers` — CPF/CNPJ (11/14 dígitos), WhatsApp, e-mail, observações.
- `sales` — número sequencial, status, cliente (snapshot), operador, caixa,
  subtotal, descontos, total, forma de pagamento, troco, status fiscal,
  `idempotency_key` única por loja.
- `sale_items` — snapshot do produto (nome, EAN, NCM, CFOP, CSOSN, custo).
- `payments` — uma linha por forma; dinheiro guarda `tendered` e `change`.

### Caixa e financeiro

- `cash_sessions` — uma sessão aberta por loja (índice parcial único).
- `cash_movements` — venda, suprimento, sangria, despesa, estorno.
- `expenses` / `expense_categories` — despesas pagas/pendentes/canceladas.
- `finance_entries` — ledger assinado (receita positiva, despesa/estorno
  negativos), com vínculo à venda/despesa/caixa.

### Fiscal

- `fiscal_settings` — ambiente, UF, série, próximo número, auto-emissão,
  emissão habilitada, CNPJ/IE/IM/CNAE/CRT, endereço, status do certificado,
  impressora.
- `private.fiscal_secrets` — **CSC** (id + segredo). Sem policies; inacessível a
  `anon`/`authenticated`.
- `fiscal_devices` — token **hash** do conector (o token puro aparece uma única
  vez na criação).
- `fiscal_documents` — um por venda: modelo 65, série/número, chave, status,
  XML, QR, protocolo, rejeição, cancelamento.
- `fiscal_queue` — jobs `emit`, `cancel`, `status`; claim com `FOR UPDATE SKIP
LOCKED`, tentativas e backoff.
- `print_jobs` — comprovante/DANFE; payload enriquecido com empresa, venda,
  itens, pagamentos e dados fiscais.

---

## 3. RLS e papéis

Funções de contexto (todas `SECURITY DEFINER` com `search_path` fixo):

- `current_org_id()` — organização do funcionário autenticado.
- `is_staff()`, `current_staff_role()`, `has_any_role(text[])`, `is_manager()`.

Papéis:

| Papel     | Pode                                                                      |
| --------- | ------------------------------------------------------------------------- |
| `owner`   | tudo, inclusive equipe e fiscal                                           |
| `admin`   | tudo, inclusive equipe e fiscal                                           |
| `manager` | vendas, cancelamento, caixa, estoque, financeiro, fiscal (leitura/emitir) |
| `cashier` | vender, clientes, abrir/fechar o próprio caixa                            |
| `stock`   | catálogo e ajustes de estoque                                             |
| `finance` | despesas, ledger e relatórios financeiros                                 |
| `fiscal`  | configuração fiscal (leitura), emitir/reprocessar/cancelar                |
| `viewer`  | leitura do catálogo/vendas, sem escrita                                   |

As policies estão em cada migration (`*_select`, `*_write`). As tabelas de venda,
estoque, caixa e financeiro **não aceitam INSERT/UPDATE direto** do cliente:
somente as RPCs `SECURITY DEFINER` gravam. Isso impede fraude de preço, desconto,
estoque e total.

---

## 4. RPCs principais

### Venda

`complete_sale(p_idempotency_key uuid, p_items jsonb, p_payments jsonb, p_customer_id uuid, p_discount numeric, p_notes text)`

- Exige caixa aberto e funcionário ativo com papel de venda.
- Trava os produtos em ordem determinística (`FOR UPDATE`) para evitar deadlock.
- Ignora preços enviados pelo cliente; usa `products.sale_price`.
- Valida quantidade, estoque, desconto por item e desconto total contra
  `staff.max_discount_pct`.
- Confere a soma dos pagamentos, calcula troco e grava `payments`.
- Baixa `inventory`, grava `stock_movements`, `cash_movements` (dinheiro) e
  `finance_entries` na mesma transação.
- Chave de idempotência: se já existir, devolve `sale_result` da venda original.
- Se `fiscal_settings.auto_emit = true`, enfileira a NFC-e; falha fiscal **não**
  desfaz a venda (registra em `audit_log`).

`cancel_sale(p_sale_id, p_reason)` — gerente+; devolve estoque, estorna caixa e
financeiro. Se a NFC-e estiver autorizada, o motivo precisa ter ≥ 15 caracteres
e o cancelamento vai para a fila fiscal.

### Catálogo

- `upsert_product(jsonb)` — cria/atualiza produto, resolve/cria marca, categoria
  e fornecedor, grava EAN principal e aplica a diferença de estoque.
- `delete_product(uuid)` — soft delete + remove EANs.
- `adjust_stock(uuid, numeric, text, numeric)` — entrada/saída com saldo.

### Clientes

- `upsert_customer(jsonb)`, `delete_customer(uuid)` (inativa).

### Caixa

- `open_cash_session(numeric)` — idempotente: se já houver caixa aberto, devolve
  o resumo.
- `cash_movement('suprimento'|'sangria', numeric, text)`.
- `close_cash_session(uuid, numeric, text)` — calcula esperado e diferença.
- `cash_session_summary(uuid)`.

### Financeiro

- `upsert_expense(jsonb)` — paga/pendente; ao pagar, cria lançamento negativo;
  dinheiro gera movimento de caixa se houver sessão aberta.
- `cancel_expense(uuid)` — estorna.
- `report_dashboard(date, date)` — totais, séries diária/mensal, pagamentos,
  top produtos, despesas e estoque.

### Fiscal

- `get_fiscal_settings()` / `update_fiscal_settings(jsonb)` — CSC vai para
  `private.fiscal_secrets`; nunca volta no JSON.
- `enqueue_fiscal_document(uuid, boolean)` — cria documento, aloca número e job.
- `retry_fiscal_document(uuid)`, `cancel_fiscal_document(uuid, text)`.
- `request_fiscal_status()` — job de diagnóstico da SEFAZ.
- `fiscal_dashboard()` — contadores e conectores online.
- `create_fiscal_device(text)` / `list_fiscal_devices()` / `revoke_fiscal_device(uuid)`.
- `fiscal_claim_jobs(token, limit)` / `fiscal_complete_job(token, job, status, result)`.
- `queue_print_job(uuid, 'receipt'|'danfe', jsonb)`.
- `claim_print_jobs(token, limit)` / `complete_print_job(token, job, status, error)`.

As RPCs de conector são concedidas a `anon` porque usam o **token do
dispositivo**. O token é comparado ao SHA-256 armazenado; não dá acesso a
nenhuma tabela.

---

## 5. Autenticação

- Supabase Auth com e-mail/senha.
- O primeiro usuário criado pela tela de primeiro acesso chama
  `bootstrap_owner` e vira `owner`. A função só funciona enquanto **não existe
  nenhum funcionário**.
- Funcionários:
  - **Convidar** — Edge Function `invite-staff` (cria o usuário e envia convite).
  - **Vincular existente** — para usuários já criados em Authentication → Users.
- Em Supabase → Authentication → URL Configuration:
  - Site URL: `https://SEU-DOMINIO` (Cloudflare) e `http://localhost:5173`.
  - Redirect URLs: os mesmos endereços.
- Para uma loja interna, desative “Confirm email” em Authentication → Providers →
  Email; se mantiver ativo, o primeiro acesso conclui a configuração após o
  login.

### Edge Function de convite

```bash
npx supabase functions deploy invite-staff
```

Ela usa os secrets padrão `SUPABASE_URL`, `SUPABASE_ANON_KEY` e
`SUPABASE_SERVICE_ROLE_KEY` (fornecidos pelo Supabase). Opcional:
`STAFF_INVITE_REDIRECT_URL=https://SEU-DOMINIO`.

Se o envio de e-mail não estiver configurado, crie o usuário manualmente em
**Authentication → Users** e use “Vincular existente” na tela Configurações.

---

## 6. Backup e retenção

- **Banco**: use os backups automáticos do Supabase (Dashboard → Database →
  Backups) e faça um dump periódico com `pg_dump` se necessário.
- **XMLs fiscais**: o conector salva uma cópia em `fiscal-connector/storage/xml`
  e o XML autorizado também fica em `fiscal_documents.xml_content`. Guarde por
  pelo menos 5 anos (exigência fiscal).
- **DANFE**: PDFs em `fiscal-connector/storage/danfe`.
- **Auditoria**: `audit_log` registra alterações; não é editável pelo cliente.

---

## 7. Diagnóstico rápido

```sql
-- há organização/funcionário?
select count(*) from organizations;
select role, active from staff;

-- fila fiscal
select status, count(*) from fiscal_queue group by status;
select status, count(*) from fiscal_documents group by status;

-- caixa aberto
select id, opened_at, opening_amount from cash_sessions where status = 'open';

-- últimas vendas
select number, total, fiscal_status, created_at from sales order by created_at desc limit 10;
```

Se o app mostrar “Não foi possível carregar a empresa”, confirme que
`APPLY_ALL.sql` foi executado e que o usuário logado tem uma linha em `staff`
com `active = true`.
