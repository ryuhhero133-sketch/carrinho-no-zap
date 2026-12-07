# PDV Eduardo e Borges — Perfumaria

> **Instalação remota pendente — não usar em produção.** A revisão de instalação
> de 07/12/2026 reproduziu cinco falhas de isolamento, pagamentos, caixa e fiscal
> que os testes nominais não cobriam. O banco remoto não foi alterado. Consulte
> [docs/INSTALACAO_PENDENCIAS.md](docs/INSTALACAO_PENDENCIAS.md) antes de executar
> os comandos de instalação abaixo. O esquema precisa ser corrigido pelo
> Lovable, conforme `AGENTS.md`.

Frente de caixa (PDV) da **Eduardo e Borges Perfumaria**, com venda por código de
barras, controle real de estoque, caixa, financeiro, relatórios, clientes, equipe
e emissão de **NFC-e modelo 65** pela SEFAZ-PE.

A identidade visual original foi preservada: fundo roxo/ametista, dourado, a
logomarca, o menu de dez teclas, o carrinho e o envio pelo WhatsApp.

> **Versão 2.0 — dados reais.** Não há mais produtos, vendas ou clientes
> demonstrativos em `localStorage`. Tudo é gravado no Supabase com RLS,
> validação no servidor, baixa de estoque transacional e prevenção de venda
> duplicada por chave de idempotência.

---

## Stack

| Camada     | Tecnologia                                                                                |
| ---------- | ----------------------------------------------------------------------------------------- |
| Frontend   | React 19, TanStack Start/Router, Tailwind CSS 4, shadcn/ui, lucide-react, Recharts/sonner |
| Backend    | Supabase (Postgres 17, Auth, RLS, RPCs, Edge Functions)                                   |
| Fiscal     | Conector local em PHP 8.2+ com **NFePHP/sped-nfe** e **sped-da**                          |
| Deploy web | Cloudflare Workers (Nitro/Cloudflare)                                                     |
| Impressão  | Navegador (cupom 80 mm) ou impressora térmica via conector local                          |

---

## Começando

```bash
npm install
npm run dev
```

O arquivo `.env` já aponta para o projeto Supabase **perfumaria**:

```env
VITE_SUPABASE_URL=https://uoadlauxtnywuvgnqtaw.supabase.co
VITE_SUPABASE_PUBLISHABLE_KEY=sb_publishable_...
```

> A URL correta termina em `...wuvgnqtaw.supabase.co` (com **g**). O host sem o
> `g` não resolve. A Publishable Key é pública; a `service_role`, o certificado
> A1 e o CSC **nunca** entram no frontend.

Se o banco ainda não tiver as tabelas, o app mostra a tela de configuração. Aplique
as migrations (veja [docs/SUPABASE.md](docs/SUPABASE.md)):

```bash
# Opção A — CLI (precisa de login e senha do banco)
npx supabase link --project-ref uoadlauxtnywuvgnqtaw
npx supabase db push

# Opção B — SQL Editor do dashboard
# cole o conteúdo de supabase/APPLY_ALL.sql
```

No primeiro acesso, crie a conta do proprietário na própria tela de login. O
sistema cria a empresa, o vínculo `owner`, as configurações e as categorias
padrão.

---

## O que está implementado

- **Produtos e códigos de barras** — código interno, múltiplos EANs, NCM, CFOP,
  CSOSN, custo, preço, estoque mínimo e categorias/marcas/fornecedores
  normalizados (criados automaticamente pelo nome).
- **Estoque** — saldo por produto, movimentações imutáveis com saldo após cada
  lançamento, bloqueio de venda sem estoque e ajuste manual com motivo.
- **Vendas** — preço e desconto recalculados no servidor, limite de desconto por
  perfil, pagamento simples ou misto, troco, baixa de estoque na mesma transação,
  cancelamento com devolução de estoque e estorno financeiro.
- **Idempotência** — `idempotency_key` única por loja. Retry de rede devolve a
  mesma venda; a chave pendente fica em `sessionStorage` apenas para evitar
  duplicidade (não é dado comercial).
- **Caixa** — abertura com fundo de troco, vendas em dinheiro, suprimento,
  sangria, despesas, estorno e fechamento com valor esperado/conferido/diferença.
- **Clientes** — CPF/CNPJ validado, WhatsApp, e-mail, observações e histórico.
- **Financeiro** — despesas pagas/pendentes, categorias, lançamentos no ledger e
  saldo por período.
- **Relatórios reais** — faturamento, custo, lucro, ticket, vendas por dia,
  formas de pagamento, faturamento mensal, mais vendidos, estoque e despesas.
- **Equipe e autenticação** — Supabase Auth, papéis (`owner`, `admin`, `manager`,
  `cashier`, `stock`, `finance`, `fiscal`, `viewer`), convite por Edge Function e
  vínculo de usuário existente.
- **Fiscal** — configuração da empresa, CSC, série/numeração, ambiente, fila de
  emissão, autorização/rejeição/cancelamento, XML, QR Code e DANFE NFC-e.
- **Impressão térmica** — fila de impressão no banco; o conector local imprime
  comprovante e DANFE, sem expor porta na internet.
- **Auditoria** — log de alterações em produtos, vendas, clientes, caixa,
  despesas, documentos fiscais e equipe.

Consulte a operação em [docs/OPERACAO.md](docs/OPERACAO.md).

---

## Estrutura

```text
src/
  routes/index.tsx              tela do PDV (layout original)
  components/pdv/               modais e telas (Pagamento, Caixa, Produtos...)
  lib/auth.tsx                  sessão Supabase + empresa/funcionário
  lib/pdv/store.tsx             estado e ações do PDV
  lib/pdv/api.ts                queries e RPCs tipadas
  lib/pdv/useReport.tsx         período e relatórios reais
supabase/
  migrations/                   SQL versionado (núcleo → fiscal → relatórios)
  APPLY_ALL.sql                 bundle para o SQL Editor
  functions/invite-staff/       convite de funcionário (Edge Function)
fiscal-connector/               conector PHP/NFePHP (roda na loja)
docs/                           instalação, Supabase, fiscal, Cloudflare e operação
scripts/                        testes de migrations e bundle
```

---

## Scripts

```bash
npm run dev          # desenvolvimento
npm run build        # build de produção (Cloudflare/Nitro)
npm run test         # testes do app
npm run db:check     # aplica as migrations em Postgres WASM + testa RLS/venda/fiscal
npm run db:bundle    # regenera supabase/APPLY_ALL.sql
npm run db:push      # supabase db push (requer CLI/link)
npm run lint
```

No conector:

```bash
cd fiscal-connector
composer install
php bin/check.php --sefaz
php bin/connector.php
```

---

## Documentação

- [Instalação e configuração](docs/INSTALL.md)
- [Supabase: schema, RLS, RPCs e migrations](docs/SUPABASE.md)
- [Fiscal: NFC-e, NFePHP, certificado, CSC e impressão](docs/FISCAL.md)
- [Cloudflare: build, deploy, variáveis e domínio](docs/CLOUDFLARE.md)
- [Operação diária do PDV](docs/OPERACAO.md)
- [Conector fiscal local](fiscal-connector/README.md)

---

## Segurança em uma frase

O navegador só tem a **Publishable Key**; o certificado A1, a senha, o CSC e a
`service_role` ficam no conector local ou no schema `private` do Postgres, nunca
no bundle do frontend.
