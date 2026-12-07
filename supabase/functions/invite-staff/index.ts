// Convida um funcionário para o Supabase Auth e vincula à equipe da loja.
// Deploy: supabase functions deploy invite-staff
// Requer os secrets padrão SUPABASE_URL, SUPABASE_ANON_KEY e SUPABASE_SERVICE_ROLE_KEY.
import { createClient } from "https://esm.sh/@supabase/supabase-js@2.110.0";

const cors = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};

const ROLES = ["admin", "manager", "cashier", "stock", "finance", "fiscal", "viewer"];

function json(body: unknown, status = 200) {
  return new Response(JSON.stringify(body), {
    status,
    headers: { ...cors, "Content-Type": "application/json" },
  });
}

Deno.serve(async (request) => {
  if (request.method === "OPTIONS") return new Response("ok", { headers: cors });
  if (request.method !== "POST") return json({ error: "Método não permitido" }, 405);

  try {
    const supabaseUrl = Deno.env.get("SUPABASE_URL");
    const anonKey = Deno.env.get("SUPABASE_ANON_KEY");
    const serviceKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");
    if (!supabaseUrl || !anonKey || !serviceKey) {
      return json({ error: "Secrets do Supabase não configurados." }, 500);
    }

    const authorization = request.headers.get("Authorization") ?? "";
    if (!authorization.startsWith("Bearer ")) {
      return json({ error: "Sessão ausente." }, 401);
    }

    const userClient = createClient(supabaseUrl, anonKey, {
      global: { headers: { Authorization: authorization } },
      auth: { persistSession: false },
    });
    const {
      data: { user },
      error: userError,
    } = await userClient.auth.getUser();

    if (userError || !user) return json({ error: "Sessão inválida." }, 401);

    const admin = createClient(supabaseUrl, serviceKey, {
      auth: { persistSession: false, autoRefreshToken: false },
    });

    const { data: caller, error: callerError } = await admin
      .from("staff")
      .select("org_id, role, active")
      .eq("user_id", user.id)
      .maybeSingle();

    if (callerError || !caller || !caller.active || !["owner", "admin"].includes(caller.role)) {
      return json({ error: "Somente proprietário ou administrador pode convidar." }, 403);
    }

    const body = await request.json().catch(() => null);
    const name = String(body?.name ?? "").trim();
    const email = String(body?.email ?? "").trim().toLowerCase();
    const role = String(body?.role ?? "");

    if (name.length < 2) return json({ error: "Informe o nome do funcionário." }, 400);
    if (!/^[^@\s]+@[^@\s]+\.[^@\s]+$/.test(email)) {
      return json({ error: "E-mail inválido." }, 400);
    }
    if (!ROLES.includes(role)) return json({ error: "Papel inválido." }, 400);

    let targetId: string | null = null;
    let invited = false;

    const { data: list, error: listError } = await admin.auth.admin.listUsers({
      page: 1,
      perPage: 1000,
    });
    if (listError) return json({ error: listError.message }, 400);

    const existing = list.users.find((candidate) => candidate.email?.toLowerCase() === email);
    if (existing) {
      targetId = existing.id;
    } else {
      const redirectTo = Deno.env.get("STAFF_INVITE_REDIRECT_URL") ?? undefined;
      const { data: invite, error: inviteError } = await admin.auth.admin.inviteUserByEmail(email, {
        redirectTo,
        data: { full_name: name },
      });
      if (inviteError) return json({ error: inviteError.message }, 400);
      targetId = invite.user?.id ?? null;
      invited = true;
    }

    if (!targetId) return json({ error: "Não foi possível criar o usuário." }, 500);

    const { error: staffError } = await admin.from("staff").upsert(
      {
        org_id: caller.org_id,
        user_id: targetId,
        name,
        email,
        role,
        active: true,
        max_discount_pct: role === "cashier" ? 10 : 0,
      },
      { onConflict: "user_id" },
    );

    if (staffError) return json({ error: staffError.message }, 400);

    return json({ ok: true, user_id: targetId, invited });
  } catch (error) {
    return json({ error: error instanceof Error ? error.message : "Erro inesperado" }, 500);
  }
});
