import { createClient } from "@supabase/supabase-js";

const url = import.meta.env["VITE_SUPABASE_URL"] as string | undefined;
const publishableKey = import.meta.env["VITE_SUPABASE_PUBLISHABLE_KEY"] as string | undefined;

export const supabaseConfigured = Boolean(url && publishableKey);

/**
 * Somente a Publishable Key fica no frontend. Ela não dá acesso aos dados:
 * todas as tabelas usam RLS e as RPCs validam o vínculo do funcionário.
 * Certificado A1, senha do certificado, CSC e service_role NUNCA entram aqui.
 */
export const supabase = createClient(
  url ?? "https://placeholder.supabase.co",
  publishableKey ?? "public-anon-key",
  {
    auth: {
      persistSession: true,
      autoRefreshToken: true,
      detectSessionInUrl: true,
      storageKey: "eb-pdv-auth",
    },
    global: {
      headers: { "x-application-name": "eb-pdv" },
    },
  },
);
