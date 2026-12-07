/**
 * Valida as migrations em um Postgres real (PGlite/WASM) e executa um fluxo
 * completo: bootstrap, produtos, estoque, venda idempotente, caixa, relatórios,
 * fiscal (fila + autorização simulada), impressão e RLS.
 *
 * Uso: npm run db:check
 */
import { PGlite } from "@electric-sql/pglite";
import { readFileSync, readdirSync, existsSync } from "node:fs";
import { join } from "node:path";

const db = new PGlite();
const OWNER_ID = "11111111-1111-4111-8111-111111111111";
const OTHER_ID = "22222222-2222-4222-8222-222222222222";
let failures = 0;

function ok(name, detail = "") {
  console.log(`  ok  ${name}${detail ? ` — ${detail}` : ""}`);
}

function fail(name, error) {
  failures += 1;
  console.error(`FAIL  ${name}`);
  console.error(`      ${error?.message ?? error}`);
}

async function expect(name, fn) {
  try {
    await fn();
    ok(name);
  } catch (error) {
    fail(name, error);
  }
}

async function expectError(name, fn, code) {
  try {
    await fn();
    fail(name, "deveria ter falhado");
  } catch (error) {
    const msg = String(error?.message ?? error);
    if (code && !msg.includes(code)) {
      fail(name, `esperava ${code}, recebeu: ${msg}`);
    } else {
      ok(name);
    }
  }
}

async function asUser(id, fn) {
  await db.exec(`select set_config('request.jwt.claim.sub', '${id}', false);`);
  await db.exec("set role authenticated;");
  try {
    return await fn();
  } finally {
    await db.exec("reset role;");
  }
}

async function main() {
  console.log("\n=== 1. Preparando Auth/roles de teste ===");
  await db.exec(`
    create role anon nologin;
    create role authenticated nologin;
    create role service_role nologin;
    create schema auth;
    create table auth.users (
      id uuid primary key,
      email text unique not null
    );
    create or replace function auth.uid()
    returns uuid language sql stable
    as $$ select nullif(current_setting('request.jwt.claim.sub', true), '')::uuid $$;
    grant usage on schema public to anon, authenticated, service_role;
    grant usage on schema auth to anon, authenticated, service_role;
  `);
  await db.exec(
    `insert into auth.users (id, email) values ('${OWNER_ID}', 'dono@eduardoborges.local'), ('${OTHER_ID}', 'sem-acesso@eduardoborges.local');`,
  );
  ok("Auth de teste criado");

  console.log("\n=== 2. Aplicando migrations ===");
  const dir = join(process.cwd(), "supabase", "migrations");
  for (const file of readdirSync(dir)
    .filter((f) => f.endsWith(".sql"))
    .sort()) {
    try {
      await db.exec(readFileSync(join(dir, file), "utf8"));
      ok(file);
    } catch (error) {
      fail(file, error);
      console.error("\nSQL inválido. Abortando.");
      process.exit(1);
    }
  }

  const patchDir = join(process.cwd(), "supabase", "patches");
  if (existsSync(patchDir)) {
    for (const file of readdirSync(patchDir)
      .filter((f) => f.endsWith(".sql"))
      .sort()) {
      try {
        await db.exec(readFileSync(join(patchDir, file), "utf8"));
        ok(file);
      } catch (error) {
        fail(file, error);
        console.error("\nPatch SQL inválido. Abortando.");
        process.exit(1);
      }
    }
  }

  console.log("\n=== 3. Bootstrap do proprietário ===");
  await expect("bootstrap_status começa não inicializado", async () => {
    const { rows } = await db.query("select public.bootstrap_status() as s");
    if (rows[0].s.initialized !== false) throw new Error("já inicializado");
  });

  await asUser(OWNER_ID, async () => {
    const { rows } = await db.query(
      `select public.bootstrap_owner('Eduardo', 'Eduardo e Borges Perfumaria LTDA', '12.345.678/0001-99') as r`,
    );
    if (!rows[0].r?.org_id) throw new Error("sem org_id");
  });
  ok("bootstrap_owner");

  const { rows: orgRows } = await db.query("select id, slug, cnpj from public.organizations");
  if (orgRows.length !== 1) throw new Error("organização não criada");
  const ORG_ID = orgRows[0].id;

  const { rows: staffRows } = await db.query(
    "select role, name, max_discount_pct from public.staff",
  );
  if (staffRows.length !== 1 || staffRows[0].role !== "owner")
    throw new Error("staff owner não criado");
  ok("organização + owner + settings", `org=${ORG_ID.slice(0, 8)}…`);

  console.log("\n=== 4. Produtos e estoque ===");
  const productA = await asUser(OWNER_ID, async () => {
    const { rows } = await db.query(`
      select public.upsert_product('{
        "name": "Lumière Rose Eau de Parfum",
        "brand": "Maison B",
        "category": "Feminino",
        "supplier": "Distribuidora PE",
        "volume_ml": 100,
        "barcode": "7891000000011",
        "internal_code": "001",
        "cost_price": 120,
        "sale_price": 100,
        "stock": 10,
        "min_stock": 3,
        "ncm": "3303.00.10",
        "active": true
      }'::jsonb) as p
    `);
    return rows[0].p;
  });
  if (!productA?.id) throw new Error("produto A não criado");
  ok("upsert_product A", `${productA.name} / estoque ${productA.stock}`);

  const productB = await asUser(OWNER_ID, async () => {
    const { rows } = await db.query(`
      select public.upsert_product('{
        "name": "Body Splash Vanille",
        "brand": "Doux",
        "category": "Cosméticos",
        "barcode": "7891000000066",
        "internal_code": "006",
        "cost_price": 25,
        "sale_price": 50,
        "stock": 30,
        "min_stock": 5,
        "ncm": "3303.00.10"
      }'::jsonb) as p
    `);
    return rows[0].p;
  });
  ok("upsert_product B", `${productB.name} / estoque ${productB.stock}`);

  await expectError(
    "código de barras duplicado é rejeitado",
    () =>
      asUser(OWNER_ID, () =>
        db.query(`
          select public.upsert_product('{
            "name": "Duplicado", "barcode": "7891000000011", "sale_price": 10, "stock": 1
          }'::jsonb)
        `),
      ),
    "BARCODE_TAKEN",
  );

  const { rows: invRows } = await db.query(
    "select product_id, quantity from public.inventory order by quantity desc",
  );
  if (invRows.length !== 2) throw new Error("inventário não criado");
  ok("inventário inicial", invRows.map((r) => Number(r.quantity)).join(" / "));

  console.log("\n=== 5. Venda com caixa aberto ===");
  await asUser(OWNER_ID, async () => {
    await db.query("select public.open_cash_session(100)");
  });
  ok("open_cash_session");

  const total = 200;
  const salePayload = JSON.stringify([
    { product_id: productA.id, quantity: 1, discount: 0 },
    { product_id: productB.id, quantity: 2, discount: 0 },
  ]);
  const payPayload = JSON.stringify([{ method: "dinheiro", amount: total, tendered: 210 }]);

  const sale = await asUser(OWNER_ID, async () => {
    const { rows } = await db.query(
      `select public.complete_sale(
        'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa'::uuid,
        $1::jsonb,
        $2::jsonb,
        null,
        0,
        'venda de teste'
      ) as s`,
      [salePayload, payPayload],
    );
    return rows[0].s;
  });
  if (Number(sale.total) !== total) throw new Error(`total ${sale.total}`);
  if (Number(sale.troco) !== 10) throw new Error(`troco ${sale.troco}`);
  if (sale.itens.length !== 2) throw new Error("itens");
  ok("complete_sale", `#${sale.number} total R$ ${sale.total} troco R$ ${sale.troco}`);

  const { rows: stockAfter } = await db.query(
    "select product_id, quantity from public.inventory order by product_id",
  );
  const stockA = Number(stockAfter.find((r) => r.product_id === productA.id).quantity);
  const stockB = Number(stockAfter.find((r) => r.product_id === productB.id).quantity);
  if (stockA !== 9 || stockB !== 28) throw new Error(`estoque ${stockA}/${stockB}`);
  ok("baixa de estoque atômica", `A=${stockA} B=${stockB}`);

  const duplicate = await asUser(OWNER_ID, async () => {
    const { rows } = await db.query(
      `select public.complete_sale(
        'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa'::uuid,
        $1::jsonb,
        $2::jsonb,
        null,
        0,
        'venda de teste'
      ) as s`,
      [salePayload, payPayload],
    );
    return rows[0].s;
  });
  if (duplicate.number !== sale.number) throw new Error("idempotência falhou");
  ok("idempotência devolve a mesma venda", `#${duplicate.number}`);

  await expectError(
    "estoque insuficiente é rejeitado",
    () =>
      asUser(OWNER_ID, () =>
        db.query(
          `select public.complete_sale(
            'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb'::uuid,
            $1::jsonb,
            $2::jsonb
          )`,
          [
            JSON.stringify([{ product_id: productA.id, quantity: 99, discount: 0 }]),
            JSON.stringify([{ method: "pix", amount: 9900 }]),
          ],
        ),
      ),
    "INSUFFICIENT_STOCK",
  );

  await db.exec("update public.staff set max_discount_pct = 10 where role = 'owner'");
  await expectError(
    "desconto acima do limite do operador é rejeitado",
    () =>
      asUser(OWNER_ID, () =>
        db.query(
          `select public.complete_sale(
            'cccccccc-cccc-4ccc-8ccc-cccccccccccc'::uuid,
            $1::jsonb,
            $2::jsonb,
            null,
            20
          )`,
          [
            JSON.stringify([{ product_id: productB.id, quantity: 1, discount: 0 }]),
            JSON.stringify([{ method: "pix", amount: 30 }]),
          ],
        ),
      ),
    "DISCOUNT_LIMIT",
  );
  await db.exec("update public.staff set max_discount_pct = 100 where role = 'owner'");

  console.log("\n=== 6. Relatórios e caixa ===");
  const report = await asUser(OWNER_ID, async () => {
    const { rows } = await db.query(
      "select public.report_dashboard(current_date - 1, current_date) as r",
    );
    return rows[0].r;
  });
  if (Number(report.totals.revenue) !== 200) throw new Error(`receita ${report.totals.revenue}`);
  if (report.top_products.length === 0) throw new Error("sem top products");
  ok("report_dashboard", `receita R$ ${report.totals.revenue} / lucro R$ ${report.totals.profit}`);

  const closed = await asUser(OWNER_ID, async () => {
    const { rows } = await db.query("select id from public.cash_sessions where status = 'open'");
    const { rows: res } = await db.query(
      "select public.close_cash_session($1, 310, 'conferido') as c",
      [rows[0].id],
    );
    return res[0].c;
  });
  if (Number(closed.expected_amount) !== 300 || Number(closed.difference) !== 10) {
    throw new Error(`esperado ${closed.expected_amount} dif ${closed.difference}`);
  }
  ok(
    "fechamento de caixa",
    `esperado R$ ${closed.expected_amount} / diferença R$ ${closed.difference}`,
  );

  console.log("\n=== 7. Fiscal (configuração, dispositivo, fila) ===");
  const fiscalSettings = await asUser(OWNER_ID, async () => {
    const { rows } = await db.query(`
      select public.update_fiscal_settings('{
        "environment": "homologacao",
        "uf": "PE",
        "series": 1,
        "auto_emit": false,
        "emission_enabled": true,
        "cnpj": "12.345.678/0001-99",
        "ie": "123456789",
        "crt": 1,
        "company_name": "Eduardo e Borges Perfumaria LTDA",
        "trade_name": "Eduardo e Borges Perfumaria",
        "csc_id": "000001",
        "csc_secret": "ABC123TESTE",
        "address": {
          "cep": "50000000", "street": "Rua da Aurora", "number": "100",
          "district": "Boa Vista", "city": "Recife", "state": "PE", "ibge_code": "2611606"
        }
      }'::jsonb) as f
    `);
    return rows[0].f;
  });
  if (!fiscalSettings.configured) throw new Error("fiscal não configurado");
  ok("update_fiscal_settings", `ambiente=${fiscalSettings.environment} CSC ok`);

  const { rows: secretRows } = await db.query("select csc_secret from private.fiscal_secrets");
  if (secretRows[0]?.csc_secret !== "ABC123TESTE") throw new Error("CSC não persistido no private");
  ok("CSC isolado no schema private");

  const enqueued = await asUser(OWNER_ID, async () => {
    const { rows } = await db.query("select public.enqueue_fiscal_document($1, true) as d", [
      sale.id,
    ]);
    return rows[0].d;
  });
  if (!enqueued.document_id) throw new Error("documento não enfileirado");
  ok("enqueue_fiscal_document", `NFC-e ${enqueued.series}/${enqueued.number}`);

  const device = await asUser(OWNER_ID, async () => {
    const { rows } = await db.query("select public.create_fiscal_device('Caixa principal') as d");
    return rows[0].d;
  });
  if (!device.token || device.token.length !== 64) throw new Error("token inválido");
  ok("create_fiscal_device", `prefixo ${device.token_prefix}`);

  const jobs = await db.query("select public.fiscal_claim_jobs($1, 5) as j", [device.token]);
  const job = jobs.rows[0].j?.[0];
  if (!job) throw new Error("fila não retornou job");
  if (job.fiscal.csc_secret !== "ABC123TESTE") throw new Error("CSC não chegou ao conector");
  ok("fiscal_claim_jobs", `job ${job.job_id} / NFC-e ${job.document.number}`);

  await db.query(`select public.fiscal_complete_job($1, $2, 'done', $3::jsonb)`, [
    device.token,
    job.job_id,
    JSON.stringify({
      status: "authorized",
      access_key: "26261234567800019965000010000000011000000010",
      protocol: "135260000000001",
      xml: "<nfeProc/>",
      qr_code: "https://nfce.svc.fazenda.gov.br/qrcode?p=teste",
      qr_url: "https://nfce.svc.fazenda.gov.br/qrcode",
    }),
  ]);
  const { rows: docRows } = await db.query(
    "select status, access_key from public.fiscal_documents where id = $1",
    [enqueued.document_id],
  );
  if (docRows[0].status !== "authorized") throw new Error(`status ${docRows[0].status}`);
  ok("fiscal_complete_job", "NFC-e autorizada (simulada)");

  const authorizedSale = await asUser(OWNER_ID, async () => {
    const { rows } = await db.query("select public.sale_result($1) as s", [sale.id]);
    return rows[0].s;
  });
  if (authorizedSale.fiscal_status !== "authorized") throw new Error("venda não atualizada");
  ok("venda reflete status fiscal autorizado");

  console.log("\n=== 8. Impressão térmica ===");
  const printJobId = await asUser(OWNER_ID, async () => {
    const { rows } = await db.query(
      "select public.queue_print_job($1, 'receipt', '{\"copies\":1}'::jsonb) as id",
      [sale.id],
    );
    return rows[0].id;
  });
  const printJobs = await db.query("select public.claim_print_jobs($1, 5) as j", [device.token]);
  const printJob = printJobs.rows[0].j?.[0];
  if (!printJob || printJob.kind !== "receipt") throw new Error("print job não retornado");
  await db.query("select public.complete_print_job($1, $2, 'done', null)", [
    device.token,
    printJob.job_id,
  ]);
  ok("fila de impressão", `job ${printJob.job_id}`);

  console.log("\n=== 9. RLS ===");
  await asUser(OTHER_ID, async () => {
    const { rows: products } = await db.query("select count(*)::int as n from public.products");
    const { rows: sales } = await db.query("select count(*)::int as n from public.sales");
    const { rows: views } = await db.query("select count(*)::int as n from public.v_products_full");
    if (products[0].n !== 0 || sales[0].n !== 0 || views[0].n !== 0) {
      throw new Error(`vazou dados: ${products[0].n}/${sales[0].n}/${views[0].n}`);
    }
  });
  ok("usuário autenticado sem vínculo não vê dados");

  await asUser(OTHER_ID, async () => {
    await expectError(
      "sem vínculo não abre caixa",
      () => db.query("select public.open_cash_session(0)"),
      "FORBIDDEN",
    );
  });

  await expectError(
    "anon não lê vendas",
    async () => {
      await db.exec("set role anon;");
      try {
        await db.query("select count(*) from public.sales");
      } finally {
        await db.exec("reset role;");
      }
    },
    "permission denied",
  );

  console.log("\n=== 10. Despesas e financeiro ===");
  await asUser(OWNER_ID, async () => {
    await db.query(`
      select public.upsert_expense('{
        "description": "Conta de energia", "amount": 250, "category": "Energia",
        "paid": true, "payment_method": "pix"
      }'::jsonb)
    `);
  });
  const { rows: expenseRows } = await db.query(
    "select status, amount from public.expenses order by created_at desc limit 1",
  );
  if (expenseRows[0].status !== "paid") throw new Error("despesa não paga");
  const { rows: finRows } = await db.query(
    "select amount from public.finance_entries where expense_id is not null",
  );
  if (Number(finRows[0].amount) !== -250) throw new Error("lançamento de despesa incorreto");
  ok("despesa paga gera lançamento -R$ 250");

  const report2 = await asUser(OWNER_ID, async () => {
    const { rows } = await db.query(
      "select public.report_dashboard(current_date - 1, current_date) as r",
    );
    return rows[0].r;
  });
  if (Number(report2.totals.expenses) < 250) throw new Error("despesa não aparece no relatório");
  ok(
    "relatório consolidado",
    `receita R$ ${report2.totals.income} / despesas R$ ${report2.totals.expenses}`,
  );

  console.log("\n=== 11. Cancelamento ===");
  await expectError(
    "cancelamento com motivo curto é bloqueado",
    () => asUser(OWNER_ID, () => db.query("select public.cancel_sale($1, 'erro')", [sale.id])),
    "FISCAL_CANCEL_REASON_TOO_SHORT",
  );
  ok("NFC-e autorizada exige motivo ≥ 15 caracteres");

  const cancelled = await asUser(OWNER_ID, async () => {
    const { rows } = await db.query(
      "select public.cancel_sale($1, 'Cancelamento solicitado pelo cliente') as s",
      [sale.id],
    );
    return rows[0].s;
  });
  if (cancelled.status !== "cancelled") throw new Error("venda não cancelada");
  const { rows: stockBack } = await db.query(
    "select quantity from public.inventory where product_id = $1",
    [productA.id],
  );
  if (Number(stockBack[0].quantity) !== 10) throw new Error("estoque não devolvido");
  ok("cancelamento devolve estoque e enfileira evento fiscal");

  const cancelJobs = await db.query("select public.fiscal_claim_jobs($1, 5) as j", [device.token]);
  const cancelJob = cancelJobs.rows[0].j?.[0];
  if (!cancelJob || cancelJob.operation !== "cancel")
    throw new Error("evento de cancelamento não enfileirado");
  await db.query(
    `select public.fiscal_complete_job($1, $2, 'done', '{"status":"cancelled","reason":"Cancelamento solicitado pelo cliente"}'::jsonb)`,
    [device.token, cancelJob.job_id],
  );
  const { rows: cancelledDoc } = await db.query(
    "select status from public.fiscal_documents where id = $1",
    [enqueued.document_id],
  );
  if (cancelledDoc[0].status !== "cancelled") throw new Error("documento fiscal não cancelado");
  ok("evento fiscal de cancelamento concluído");

  console.log("\n=== 12. Constraints e segurança ===");
  await expectError(
    "não é possível ler fiscal_secrets como authenticated",
    async () => {
      await db.exec("set role authenticated;");
      try {
        await db.query("select * from private.fiscal_secrets");
      } finally {
        await db.exec("reset role;");
      }
    },
    "permission denied",
  );

  await expectError(
    "CSC não pode ser lido por anon",
    async () => {
      await db.exec("set role anon;");
      try {
        await db.query("select public.get_fiscal_settings()");
      } finally {
        await db.exec("reset role;");
      }
    },
    "permission denied",
  );

  ok("schema private protegido");

  console.log(
    `\n${failures === 0 ? "✅ TODAS AS VERIFICAÇÕES PASSARAM" : `❌ ${failures} falha(s)`}\n`,
  );
  process.exit(failures === 0 ? 0 : 1);
}

main().catch((error) => {
  console.error("\nErro fatal:", error);
  process.exit(1);
});
