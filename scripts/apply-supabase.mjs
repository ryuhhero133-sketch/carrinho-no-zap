/**
 * Aplica supabase/APPLY_ALL.sql no projeto remoto via Management API.
 *
 * Requer um Personal Access Token do Supabase (Account → Access Tokens):
 *   PowerShell:  $env:SUPABASE_ACCESS_TOKEN="sbp_..."; npm run db:apply:remote
 *   bash:        SUPABASE_ACCESS_TOKEN=sbp_... npm run db:apply:remote
 *
 * O token não é impresso nem gravado. Alternativa: cole APPLY_ALL.sql no
 * SQL Editor do dashboard.
 */
import { readFileSync } from "node:fs";
import { join } from "node:path";
import { fileURLToPath } from "node:url";
import { spawnSync } from "node:child_process";

// Nunca aplicar um bundle que falha nos testes de isolamento e integridade.
// Conforme AGENTS.md, mudanças de esquema devem ser solicitadas pelo Lovable.
const preflight = spawnSync(
  process.execPath,
  [
    "--liftoff-only",
    "--no-wasm-tier-up",
    "--wasm-num-compilation-tasks=1",
    "--max-old-space-size=256",
    fileURLToPath(new URL("./security-preflight.mjs", import.meta.url)),
  ],
  { stdio: "inherit" },
);
if (preflight.error || preflight.status !== 0) {
  console.error("Instalação remota interrompida: o preflight de segurança não foi aprovado.");
  process.exit(1);
}

const projectRef = process.env.SUPABASE_PROJECT_REF ?? "uoadlauxtnywuvgnqtaw";
const token = process.env.SUPABASE_ACCESS_TOKEN;
const sqlPath = join(process.cwd(), "supabase", "APPLY_ALL.sql");

if (!token) {
  console.error(
    "Defina SUPABASE_ACCESS_TOKEN (Personal Access Token) antes de rodar.\n" +
      "Dashboard Supabase → Account → Access Tokens → Generate new token.",
  );
  process.exit(1);
}

const sql = readFileSync(sqlPath, "utf8");
console.log(`Aplicando ${sqlPath} (${Math.round(sql.length / 1024)} KB) em ${projectRef}…`);

const response = await fetch(`https://api.supabase.com/v1/projects/${projectRef}/database/query`, {
  method: "POST",
  headers: {
    Authorization: `Bearer ${token}`,
    "Content-Type": "application/json",
  },
  body: JSON.stringify({ query: sql }),
});

const body = await response.text();

if (!response.ok) {
  console.error(`Falha (HTTP ${response.status}):`);
  console.error(body.slice(0, 4000));
  process.exit(1);
}

console.log("Migrations aplicadas.");
console.log(body.slice(0, 1000));

const verify = await fetch(`https://api.supabase.com/v1/projects/${projectRef}/database/query`, {
  method: "POST",
  headers: {
    Authorization: `Bearer ${token}`,
    "Content-Type": "application/json",
  },
  body: JSON.stringify({
    query:
      "select (select count(*) from public.organizations) as orgs, " +
      "(select count(*) from public.staff) as staff, " +
      "(select count(*) from public.products) as products, " +
      "(select count(*) from public.fiscal_documents) as fiscal_docs;",
  }),
});

console.log("Verificação:");
console.log((await verify.text()).slice(0, 1000));
