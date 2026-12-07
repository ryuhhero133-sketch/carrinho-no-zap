# Instalação e configuração

> **Banco do projeto perfumaria já instalado** com as migrations e o patch de
> segurança em 07/12/2026. Para um ambiente novo, rode `npm run db:preflight`
> antes de aplicar. Consulte [INSTALACAO_PENDENCIAS.md](INSTALACAO_PENDENCIAS.md)
> para o que ainda falta (deploy no Cloudflare e máquina da loja).

Guia do zero até a primeira NFC-e de homologação.

---

## 1. Pré-requisitos

| Item           | Versão / observação                                                           |
| -------------- | ----------------------------------------------------------------------------- |
| Node.js        | 20 ou superior (recomendado 22/24)                                            |
| npm            | 10+                                                                           |
| Supabase       | projeto **perfumaria** já criado                                              |
| Cloudflare     | conta para publicar o PDV (opcional para uso local)                           |
| PHP            | 8.2+ com `curl`, `openssl`, `dom`, `mbstring`, `soap`, `gd` (conector fiscal) |
| Composer       | 2.x                                                                           |
| Certificado A1 | `.pfx`/`.p12` válido + senha (homologação/produção)                           |
| Impressora     | térmica 58/80 mm (opcional; o navegador também imprime)                       |

---

## 2. Projeto web

```bash
npm install
```

Confira o `.env` na raiz:

```env
VITE_SUPABASE_URL=https://uoadlauxtnywuvgnqtaw.supabase.co
VITE_SUPABASE_PUBLISHABLE_KEY=sb_publishable_...
```

> O host correto tem **g**: `uoadlauxtnywuvgnqtaw`. A Publishable Key é pública.
> Nunca use a `service_role` aqui.

Se o `.env` não existir:

```bash
copy .env.example .env
# edite com a URL e a Publishable Key do projeto
```

---

## 3. Banco de dados

Escolha **uma** opção:

### SQL Editor

1. Dashboard do Supabase → **SQL Editor**.
2. Abra `supabase/APPLY_ALL.sql`, copie tudo e execute.
3. Aguarde o `Success`.

### CLI

```bash
npx supabase login
npx supabase link --project-ref uoadlauxtnywuvgnqtaw
npx supabase db push
```

### Validar localmente

```bash
npm run db:check
```

O teste aplica todas as migrations em um Postgres WASM e executa venda, estoque,
caixa, fiscal, impressão, cancelamento e RLS. Se passar, o SQL está consistente.

---

## 4. Primeiro acesso

```bash
npm run dev
```

1. Abra `http://localhost:5173`.
2. Clique em **Primeiro acesso**.
3. Informe seu nome, a empresa e (opcional) o CNPJ.
4. Crie o e-mail/senha do proprietário.
5. Se a confirmação de e-mail estiver ativa, confirme e faça login; a tela
   “Concluir configuração” cria a empresa.
6. O sistema cria automaticamente:
   - organização + vínculo `owner`;
   - preferências;
   - categorias de produto (Feminino, Masculino, Unissex, Cosméticos...);
   - categorias de despesa (Aluguel, Energia, ...).

> Esse bootstrap só funciona enquanto não existe nenhum funcionário. Depois, a
> função é bloqueada.

---

## 5. Primeiros cadastros

1. **Produtos** → cadastre nome, marca, categoria, fornecedor, volume, EAN,
   código interno, custo, preço, estoque inicial, estoque mínimo e NCM.
   - Categorias, marcas e fornecedores são criados pelo nome.
   - O estoque só muda quando o campo “Estoque atual” é editado.
2. **Clientes** → opcional; o CPF/CNPJ é validado no servidor.
3. **Caixa** (status no topo) → abra com o fundo de troco.
4. Faça uma venda de teste, escolha a forma de pagamento e finalize.
5. Confira **Estoque**, **Financeiro** e **Relatórios**.

---

## 6. Equipe

Em **Configurações → Equipe**:

- **Convidar**: usa a Edge Function `invite-staff` para criar o usuário no
  Supabase Auth e enviar o convite.
- **Vincular existente**: para um usuário já criado em Authentication → Users;
  chama `link_staff_by_email`.

Deploy da função de convite (uma vez):

```bash
npx supabase functions deploy invite-staff
```

Sem SMTP configurado, crie o usuário em **Authentication → Users** e use
“Vincular existente”.

Papéis: `owner`, `admin`, `manager`, `cashier`, `stock`, `finance`, `fiscal`,
`viewer`. O desconto máximo do operador é definido em `staff.max_discount_pct`
(padrão 0; o convite de caixa usa 10%).

---

## 7. Conector fiscal local

O conector roda no computador da loja (Windows/Linux) e faz **polling** no
Supabase; ele não abre porta na internet.

```bash
cd fiscal-connector
copy .env.example .env
```

No `.env` do conector:

```env
SUPABASE_URL=https://uoadlauxtnywuvgnqtaw.supabase.co
SUPABASE_PUBLISHABLE_KEY=sb_publishable_...
FISCAL_DEVICE_TOKEN=token-gerado-em-configuracoes
CERT_PATH=./certs/certificado.pfx
CERT_PASSWORD=senha-do-certificado
PRINTER_MODE=none
```

1. No PDV: **Configurações → Conector fiscal local → Criar token**.
2. Copie o token (aparece uma única vez) para `FISCAL_DEVICE_TOKEN`.
3. Coloque o `.pfx` em `fiscal-connector/certs/`.
4. Instale as dependências:

```bash
composer install
```

5. Diagnóstico:

```bash
php bin/check.php --sefaz
```

6. Rode:

```bash
php bin/connector.php
```

Detalhes em [FISCAL.md](FISCAL.md).

---

## 8. Cloudflare

Siga [CLOUDFLARE.md](CLOUDFLARE.md). Resumo:

```bash
npm run build
npx wrangler deploy --config .output/server/wrangler.json --name pdv-eduardo-e-borges
```

Variáveis de build na Cloudflare:

- `VITE_SUPABASE_URL`
- `VITE_SUPABASE_PUBLISHABLE_KEY`

Configure a Site URL e as Redirect URLs no Supabase Auth com o domínio final.

---

## 9. Checklist de aceite

- [ ] `npm run db:check` passou.
- [ ] `npm run build` passou.
- [ ] Primeiro acesso criou `organizations` + `staff(owner)`.
- [ ] Produto cadastrado com EAN e estoque.
- [ ] Caixa aberto.
- [ ] Venda finalizada; estoque baixou; financeiro registrou.
- [ ] Retry da mesma venda (mesma chave) não duplicou.
- [ ] Cancelamento devolveu estoque.
- [ ] Relatórios mostram a venda e a despesa.
- [ ] Conector `check.php --sefaz` retorna `cStat 107` (serviço em operação)
      em homologação.
- [ ] NFC-e de teste autorizada (`cStat 100`) e XML/DANFE disponíveis.
- [ ] Impressão térmica do comprovante/DANFE.
- [ ] RLS: um usuário autenticado sem vínculo não vê produtos/vendas.

---

## 10. Problemas comuns

| Sintoma                               | Causa provável                                  | Solução                                                           |
| ------------------------------------- | ----------------------------------------------- | ----------------------------------------------------------------- |
| “Conecte o Supabase”                  | `.env` ausente/incompleto                       | copie `.env.example` e reinicie `npm run dev`                     |
| “Não foi possível carregar a empresa” | migrations não aplicadas ou usuário sem `staff` | execute `APPLY_ALL.sql`; confira `staff.active`                   |
| 401 na API                            | URL sem `g` ou Publishable Key de outro projeto | use `uoadlauxtnywuvgnqtaw.supabase.co` e a chave do projeto       |
| “Caixa fechado” ao pagar              | sessão de caixa não aberta                      | clique em “Caixa fechado” no topo e abra                          |
| “Estoque insuficiente”                | saldo real menor que o carrinho                 | ajuste o estoque ou a quantidade                                  |
| “Desconto acima do limite”            | `staff.max_discount_pct`                        | gerente/owner aumenta o limite em Configurações → Equipe (ou SQL) |
| Convite não envia                     | SMTP/Edge Function                              | crie o usuário no Auth e use “Vincular existente”                 |
| Conector offline                      | não está rodando/token revogado                 | `php bin/connector.php`; recrie o token se necessário             |
| Fiscal não configura                  | campos obrigatórios/CSC                         | preencha endereço fiscal completo, IE, CSC ID/segredo             |
| NFC-e rejeitada                       | NCM/CFOP/CSOSN/IE/CSC                           | leia a mensagem em Configurações → Documentos fiscais             |
| Certificado inválido                  | vencido/senha errada                            | renove o A1 e ajuste `CERT_PATH`/`CERT_PASSWORD`                  |

---

## 11. Atualizações

```bash
git pull
npm install
# se houver migrations novas:
npx supabase db push
npm run build
```

Nunca altere migrations já aplicadas em produção: crie uma nova migration.
