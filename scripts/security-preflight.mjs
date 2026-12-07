/**
 * Preflight local de segurança e integridade ANTES de instalar o banco.
 * Não acessa rede, credenciais, certificados nem o Supabase remoto.
 * Carrega as migrations existentes, sem alterá-las, em Postgres efêmero.
 */
import assert from "node:assert/strict";
import { readFileSync, readdirSync } from "node:fs";
import { join } from "node:path";
import { fileURLToPath } from "node:url";
import { PGlite } from "@electric-sql/pglite";
const root = fileURLToPath(new URL("../", import.meta.url));
const users = ["11111111-1111-4111-8111-111111111111", "22222222-2222-4222-8222-222222222222"];
const failures = [];
const db = new PGlite();

async function value(sql, params = []) {
  const { rows } = await db.query(sql, params);
  return rows[0]?.result;
}

async function asUser(id, action) {
  await db.query("select set_config('request.jwt.claim.sub', $1, false)", [id]);
  await db.exec("set role authenticated");
  try {
    return await action();
  } finally {
    await db.exec("reset role");
    await db.query("select set_config('request.jwt.claim.sub', '', false)");
  }
}

async function check(name, action) {
  try {
    await action();
    console.log(`PASS ${name}`);
  } catch (error) {
    failures.push(name);
    console.error(`FAIL ${name}: ${error.message}`);
  }
}

async function main() {
  await db.exec(`
    create role anon nologin;
    create role authenticated nologin;
    create role service_role nologin;
    create schema auth;
    create table auth.users (id uuid primary key, email text not null unique);
    create function auth.uid() returns uuid language sql stable as $$
      select nullif(current_setting('request.jwt.claim.sub', true), '')::uuid
    $$;
    grant usage on schema public, auth to anon, authenticated, service_role;
  `);
  const migrationDir = join(root, "supabase", "migrations");
  for (const file of readdirSync(migrationDir)
    .filter((name) => name.endsWith(".sql"))
    .sort()) {
    await db.exec(readFileSync(join(migrationDir, file), "utf8"));
  }

  const patchDir = join(root, "supabase", "patches");
  for (const file of readdirSync(patchDir)
    .filter((name) => name.endsWith(".sql"))
    .sort()) {
    await db.exec(readFileSync(join(patchDir, file), "utf8"));
  }

  const orgs = [];
  for (let index = 0; index < users.length; index += 1) {
    const userId = users[index];
    await db.query("insert into auth.users (id, email) values ($1, $2)", [
      userId,
      `teste-${index}@example.invalid`,
    ]);
    const orgId = await value(
      `insert into public.organizations (slug, legal_name, trade_name)
       values ($1, $1, $1) returning id as result`,
      [`preflight-${index}`],
    );
    orgs.push(orgId);
    await db.query(
      `insert into public.staff (org_id, user_id, name, role, max_discount_pct)
       values ($1, $2, 'Teste local', 'owner', 100)`,
      [orgId, userId],
    );
    await asUser(userId, () =>
      value("select public.update_fiscal_settings($1::jsonb) as result", [
        JSON.stringify({
          environment: "homologacao",
          emission_enabled: true,
          company_name: "EMPRESA DE TESTE LOCAL",
          cnpj: "12345678000199",
          ie: "123456789",
          crt: 1,
          csc_id: "000001",
          csc_secret: "VALOR-FICTICIO-SOMENTE-MEMORIA",
          address: {
            cep: "50000000",
            street: "Rua Teste",
            number: "1",
            district: "Centro",
            city: "Recife",
            state: "PE",
            ibge_code: "2611606",
          },
        }),
      ]),
    );
  }

  const foreignSale = await value(
    `insert into public.sales (org_id, idempotency_key, total)
     values ($1, gen_random_uuid(), 10) returning id as result`,
    [orgs[1]],
  );

  await check("Empresa A não pode enfileirar NFC-e de uma venda da empresa B", async () => {
    await assert.rejects(() =>
      asUser(users[0], () =>
        value("select public.enqueue_fiscal_document($1, true) as result", [foreignSale]),
      ),
    );
  });

  await asUser(users[0], () => value("select public.open_cash_session(100) as result"));
  const product = await asUser(users[0], () =>
    value("select public.upsert_product($1::jsonb) as result", [
      JSON.stringify({ name: "Produto local", sale_price: 10, cost_price: 2, stock: 10 }),
    ]),
  );

  await check("Pagamento em dinheiro exige valor recebido suficiente", async () => {
    await assert.rejects(() =>
      asUser(users[0], () =>
        value(
          `select public.complete_sale(
            gen_random_uuid(), $1::jsonb, $2::jsonb, null, 0, null
          ) as result`,
          [
            JSON.stringify([{ product_id: product.id, quantity: 1, discount: 0 }]),
            JSON.stringify([{ method: "dinheiro", amount: 10, tendered: 1 }]),
          ],
        ),
      ),
    );
  });

  const expenseInput = {
    description: "Despesa local de preflight",
    amount: 5,
    paid: true,
    payment_method: "dinheiro",
  };
  const expense = await asUser(users[0], () =>
    value("select public.upsert_expense($1::jsonb) as result", [JSON.stringify(expenseInput)]),
  );
  await asUser(users[0], () =>
    value("select public.upsert_expense($1::jsonb) as result", [
      JSON.stringify({ ...expenseInput, id: expense.id }),
    ]),
  );

  await check("Salvar a mesma despesa paga não pode duplicar saída do caixa", async () => {
    const cashDebit = await value(
      `select coalesce(sum(amount), 0) as result from public.cash_movements
       where expense_id = $1 and movement_type = 'despesa'`,
      [expense.id],
    );
    assert.equal(Number(cashDebit), 5, `saída esperada 5; registrada ${cashDebit}`);
  });

  await asUser(users[0], () => value("select public.cancel_expense($1) as result", [expense.id]));
  await check("Cancelar despesa deve zerar o efeito financeiro, sem criar receita", async () => {
    const balance = await value(
      "select coalesce(sum(amount), 0) as result from public.finance_entries where expense_id=$1",
      [expense.id],
    );
    assert.equal(Number(balance), 0, `saldo esperado 0; registrado ${balance}`);
  });

  await check("Cancelamento fiscal rejeitado mantém o documento autorizado", async () => {
    const device = await asUser(users[1], () =>
      value("select public.create_fiscal_device('Preflight local') as result"),
    );
    const queued = await asUser(users[1], () =>
      value("select public.enqueue_fiscal_document($1, true) as result", [foreignSale]),
    );
    const jobs = await value("select public.fiscal_claim_jobs($1, 5) as result", [device.token]);
    const emission = jobs.find((job) => job.document?.id === queued.document_id);
    assert.ok(emission, "Job de emissão local ausente");
    await value("select public.fiscal_complete_job($1, $2, 'done', $3::jsonb) as result", [
      device.token,
      emission.job_id,
      JSON.stringify({ status: "authorized" }),
    ]);
    await asUser(users[1], () =>
      value("select public.cancel_fiscal_document($1, $2) as result", [
        queued.document_id,
        "Cancelamento para teste local de rejeicao",
      ]),
    );
    const cancelJobs = await value("select public.fiscal_claim_jobs($1, 5) as result", [
      device.token,
    ]);
    const cancel = cancelJobs.find((job) => job.operation === "cancel");
    assert.ok(cancel, "Job de cancelamento local ausente");
    await value("select public.fiscal_complete_job($1, $2, 'done', $3::jsonb) as result", [
      device.token,
      cancel.job_id,
      JSON.stringify({
        status: "rejected",
        code: "501",
        message: "Rejeicao simulada localmente",
      }),
    ]);
    const status = await value("select status as result from public.fiscal_documents where id=$1", [
      queued.document_id,
    ]);
    assert.equal(
      status,
      "authorized",
      `documento autorizado deve continuar autorizado; status=${status}`,
    );
  });

  if (failures.length) {
    console.error(
      `\nINSTALAÇÃO BLOQUEADA: ${failures.length} verificações de segurança/integridade falharam.`,
    );
    console.error(
      "Solicite a correção pelo Lovable conforme AGENTS.md antes de aplicar as migrations.",
    );
    process.exitCode = 1;
  } else {
    console.log("\nPreflight de segurança aprovado.");
  }
}

try {
  await main();
} catch (error) {
  console.error(`Preflight não concluído: ${error.message}`);
  process.exitCode = 1;
} finally {
  await db.close();
}
