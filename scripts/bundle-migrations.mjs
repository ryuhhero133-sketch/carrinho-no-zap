/**
 * Gera supabase/APPLY_ALL.sql para colar de uma vez no SQL Editor do Supabase.
 * Uso: npm run db:bundle
 */
import { readFileSync, readdirSync, writeFileSync, existsSync } from "node:fs";
import { join } from "node:path";

const dir = join(process.cwd(), "supabase", "migrations");
const files = readdirSync(dir)
  .filter((file) => file.endsWith(".sql"))
  .sort();
const patchDir = join(process.cwd(), "supabase", "patches");
const patches = existsSync(patchDir)
  ? readdirSync(patchDir)
      .filter((file) => file.endsWith(".sql"))
      .sort()
  : [];

if (files.length === 0) {
  console.error("Nenhuma migration encontrada em supabase/migrations.");
  process.exit(1);
}

const header = `-- ============================================================================
-- PDV Eduardo e Borges — APPLY_ALL gerado automaticamente
-- NÃO edite este arquivo à mão. Rode: npm run db:bundle
-- Migrations: ${files.join(", ")}
-- Patches: ${patches.join(", ") || "nenhum"}
-- ============================================================================

begin;
`;

const body =
  files
    .map((file) => {
      const sql = readFileSync(join(dir, file), "utf8").trim();
      return `\n-- >>> ${file}\n${sql}\n`;
    })
    .join("") +
  patches
    .map((file) => {
      const sql = readFileSync(join(patchDir, file), "utf8").trim();
      return `\n-- >>> patch: ${file}\n${sql}\n`;
    })
    .join("");

const footer = "\ncommit;\n";
const target = join(process.cwd(), "supabase", "APPLY_ALL.sql");
writeFileSync(target, header + body + footer, "utf8");
console.log(`Gerado ${target} (${files.length} migrations, ${patches.length} patches).`);
