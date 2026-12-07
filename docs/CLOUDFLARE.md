# Cloudflare — build, deploy e domínio

O PDV é uma aplicação **TanStack Start/Nitro** que compila para **Cloudflare
Workers** (com assets estáticos). O conector fiscal **não** roda na Cloudflare:
ele fica na loja e só faz conexões de saída para o Supabase e a SEFAZ.

---

## 1. Build

```bash
npm install
npm run build
```

Saída:

```text
.output/
  public/          assets estáticos
  server/
    index.mjs      Worker
    wrangler.json  configuração gerada pelo Nitro
```

O build injeta as variáveis `VITE_*` no bundle. Elas precisam existir **no
momento do build**:

```env
VITE_SUPABASE_URL=https://uoadlauxtnywuvgnqtaw.supabase.co
VITE_SUPABASE_PUBLISHABLE_KEY=sb_publishable_...
```

---

## 2. Deploy manual (Wrangler)

```bash
npx wrangler login
npm run build
npx wrangler deploy --config .output/server/wrangler.json --name pdv-eduardo-e-borges
```

O `wrangler.json` gerado já contém:

- `compatibility_flags: ["nodejs_compat"]`;
- assets em `..\public` (relativo a `.output/server`);
- `main: index.mjs`;
- `no_bundle: true`.

Se quiser fixar um nome/observabilidade, copie o arquivo gerado para a raiz e
passe a usar `--config`. Não edite `.output` à mão: ele é recriado no build.

---

## 3. Cloudflare Workers Builds (CI/CD)

No dashboard:

1. **Workers & Pages → Create → Workers → Connect to Git**.
2. Selecione `ryuhhero133-sketch/carrinho-no-zap` (branch `main`).
3. Configurações:

| Campo          | Valor                                                                                   |
| -------------- | --------------------------------------------------------------------------------------- |
| Build command  | `npm install && npm run build`                                                          |
| Deploy command | `npx wrangler deploy --config .output/server/wrangler.json --name pdv-eduardo-e-borges` |
| Root directory | `/`                                                                                     |
| Node version   | 22                                                                                      |

4. **Variables and Secrets** (build-time):
   - `VITE_SUPABASE_URL`
   - `VITE_SUPABASE_PUBLISHABLE_KEY`
5. Salve e faça o primeiro deploy.

> Como as variáveis `VITE_*` são embutidas no bundle, alterá-las exige um novo
> build/deploy. A Publishable Key é pública; não coloque a `service_role` nem o
> CSC nas variáveis da Cloudflare.

---

## 4. Domínio personalizado

1. Workers & Pages → seu Worker → **Settings → Domains & Routes**.
2. **Add custom domain**, por exemplo `pdv.eduardoborges.com.br`.
3. A Cloudflare cria o DNS e o certificado TLS automaticamente (o domínio precisa
   estar na mesma conta/zona).
4. No Supabase: **Authentication → URL Configuration**:
   - Site URL: `https://pdv.eduardoborges.com.br`
   - Redirect URLs: `https://pdv.eduardoborges.com.br/**` e
     `http://localhost:5173/**`.
5. Refaça o build se a URL afetar links absolutos (o app usa rotas relativas).

---

## 5. O que **não** vai para a Cloudflare

| Item                   | Onde fica                                       |
| ---------------------- | ----------------------------------------------- |
| Certificado A1 + senha | PC da loja (`fiscal-connector/.env` + `certs/`) |
| CSC                    | `private.fiscal_secrets` no Supabase            |
| Token do conector      | `.env` do conector                              |
| Service role           | painel Supabase / Edge Functions                |
| XMLs/DANFEs            | banco + disco do conector                       |

O conector não abre porta. **Não** é necessário Cloudflare Tunnel para emitir
NFC-e. Se um dia quiser acessar o conector remotamente para diagnóstico, use
Cloudflare Tunnel + Access e uma regra restrita; a emissão continua por polling.

---

## 6. Cache, assets e segurança

- Assets com hash são servidos pelo binding `ASSETS`; HTML/SSR não deve ser
  cacheado agressivamente.
- O Supabase já responde CORS para o domínio; configure a Site URL no Auth.
- Ative **WAF Managed Rules** e um rate limit básico no domínio do PDV, se
  desejar. O login já é protegido pelo Supabase Auth.
- Não desative `nodejs_compat`: o bundle usa APIs compatíveis com Node.
- Segredos de runtime: o frontend só precisa das duas `VITE_*`. Nada mais.

---

## 7. Rollback

- Workers & Pages → Deployments → escolha uma versão anterior → **Rollback**.
- Ou faça `git revert` do commit e deixe o CI publicar.
- Migrations de banco **não** fazem rollback automático: escreva uma migration
  corretiva.

---

## 8. Observabilidade

- **Workers Logs**: erros de SSR, requests 5xx.
- **Supabase Logs**: PostgREST/Auth/Postgres.
- **Conector**: `fiscal-connector/storage/logs/connector.log`.
- **Fila fiscal**: Configurações → Documentos fiscais recentes e
  `fiscal_dashboard()`.

---

## 9. Checklist de produção

- [ ] `npm run build` local sem erros.
- [ ] Variáveis `VITE_*` configuradas no build da Cloudflare.
- [ ] Deploy concluído e domínio com HTTPS.
- [ ] Supabase Auth Site URL/Redirect URLs atualizados.
- [ ] Primeiro acesso owner feito no domínio final.
- [ ] Conector rodando na loja com token novo.
- [ ] `php bin/check.php --sefaz` OK.
- [ ] NFC-e de homologação autorizada.
- [ ] Backup do banco e dos XMLs configurado.
