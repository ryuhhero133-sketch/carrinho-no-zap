-- ============================================================================
-- PDV Eduardo e Borges — 01 · Núcleo
-- Empresa, equipe/autenticação, configurações, auditoria e bootstrap.
-- Todas as tabelas comerciais são multiempresa por org_id e protegidas por RLS.
-- ============================================================================

-- ----------------------------------------------------------------------------
-- Organizações (uma por loja/CNPJ). O PDV usa uma organização, mas o modelo
-- já está preparado para mais de uma unidade.
-- ----------------------------------------------------------------------------
create table if not exists public.organizations (
  id uuid primary key default gen_random_uuid(),
  slug text not null unique,
  legal_name text not null,
  trade_name text not null,
  cnpj text,
  ie text,
  im text,
  crt smallint not null default 1 check (crt in (1, 2, 3, 4)),
  tax_regime text not null default 'Simples Nacional',
  address jsonb not null default '{}'::jsonb,
  phone text,
  email text,
  logo_url text,
  timezone text not null default 'America/Recife',
  active boolean not null default true,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  constraint organizations_cnpj_digits check (cnpj is null or cnpj ~ '^[0-9]{14}$')
);

comment on table public.organizations is 'Empresa/loja dona dos dados do PDV.';
comment on column public.organizations.address is
  'Endereço fiscal estruturado: {cep, street, number, complement, district, city, state, ibge_code, country}.';

-- ----------------------------------------------------------------------------
-- Funcionários. Ligados a auth.users (Supabase Auth). O papel (role) é a
-- única fonte de autorização usada pelas policies e RPCs.
-- ----------------------------------------------------------------------------
create table if not exists public.staff (
  id uuid primary key default gen_random_uuid(),
  org_id uuid not null references public.organizations(id) on delete cascade,
  user_id uuid unique references auth.users(id) on delete cascade,
  name text not null,
  email text,
  phone text,
  cpf text,
  role text not null default 'cashier'
    check (role in ('owner', 'admin', 'manager', 'cashier', 'stock', 'finance', 'fiscal', 'viewer')),
  active boolean not null default true,
  max_discount_pct numeric(5, 2) not null default 0
    check (max_discount_pct >= 0 and max_discount_pct <= 100),
  commission_pct numeric(5, 2) not null default 0
    check (commission_pct >= 0 and commission_pct <= 100),
  hired_at date,
  last_seen_at timestamptz,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  constraint staff_cpf_digits check (cpf is null or cpf ~ '^[0-9]{11}$')
);

create index if not exists staff_org_idx on public.staff (org_id);
create index if not exists staff_user_idx on public.staff (user_id);
create unique index if not exists staff_org_email_uniq
  on public.staff (org_id, lower(email)) where email is not null and email <> '';
create unique index if not exists staff_org_cpf_uniq
  on public.staff (org_id, cpf) where cpf is not null and cpf <> '';

-- ----------------------------------------------------------------------------
-- Preferências não fiscais da loja (desconto máximo, impressão, etc.).
-- ----------------------------------------------------------------------------
create table if not exists public.settings (
  org_id uuid primary key references public.organizations(id) on delete cascade,
  data jsonb not null default '{}'::jsonb,
  updated_at timestamptz not null default now()
);

-- ----------------------------------------------------------------------------
-- Auditoria imutável das operações sensíveis.
-- ----------------------------------------------------------------------------
create table if not exists public.audit_log (
  id bigint generated always as identity primary key,
  org_id uuid,
  actor_id uuid,
  actor_email text,
  action text not null,
  table_name text not null,
  record_id text,
  old_data jsonb,
  new_data jsonb,
  created_at timestamptz not null default now()
);

create index if not exists audit_log_org_created_idx on public.audit_log (org_id, created_at desc);
create index if not exists audit_log_table_idx on public.audit_log (table_name, created_at desc);

-- ----------------------------------------------------------------------------
-- Utilidades
-- ----------------------------------------------------------------------------
create or replace function public.set_updated_at()
returns trigger
language plpgsql
set search_path = public, pg_temp
as $$
begin
  new.updated_at := now();
  return new;
end;
$$;

create or replace function public.only_digits(p_value text)
returns text
language sql
immutable
as $$
  select nullif(regexp_replace(coalesce(p_value, ''), '[^0-9]', '', 'g'), '');
$$;

-- ----------------------------------------------------------------------------
-- Contexto do usuário autenticado. SECURITY DEFINER para não recursar em RLS.
-- ----------------------------------------------------------------------------
create or replace function public.current_org_id()
returns uuid
language sql
stable
security definer
set search_path = public, pg_temp
as $$
  select s.org_id
    from public.staff s
   where s.user_id = auth.uid()
     and s.active
   limit 1;
$$;

create or replace function public.current_staff_role()
returns text
language sql
stable
security definer
set search_path = public, pg_temp
as $$
  select s.role
    from public.staff s
   where s.user_id = auth.uid()
     and s.active
   limit 1;
$$;

create or replace function public.is_staff()
returns boolean
language sql
stable
security definer
set search_path = public, pg_temp
as $$
  select exists (
    select 1 from public.staff s
     where s.user_id = auth.uid() and s.active
  );
$$;

create or replace function public.has_any_role(p_roles text[])
returns boolean
language sql
stable
security definer
set search_path = public, pg_temp
as $$
  select exists (
    select 1 from public.staff s
     where s.user_id = auth.uid()
       and s.active
       and s.role = any (p_roles)
  );
$$;

create or replace function public.is_manager()
returns boolean
language sql
stable
security definer
set search_path = public, pg_temp
as $$
  select public.has_any_role(array['owner', 'admin', 'manager']);
$$;

-- ----------------------------------------------------------------------------
-- Auditoria genérica (usada por triggers nas tabelas sensíveis).
-- ----------------------------------------------------------------------------
create or replace function public.audit_trigger_fn()
returns trigger
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_org uuid;
  v_actor uuid := auth.uid();
  v_email text;
  v_record_id text;
begin
  if tg_op = 'DELETE' then
    v_org := nullif(to_jsonb(old) ->> 'org_id', '')::uuid;
    v_record_id := nullif(to_jsonb(old) ->> 'id', '');
  else
    v_org := nullif(to_jsonb(new) ->> 'org_id', '')::uuid;
    v_record_id := nullif(to_jsonb(new) ->> 'id', '');
  end if;

  v_org := coalesce(v_org, public.current_org_id());

  select u.email into v_email from auth.users u where u.id = v_actor;

  insert into public.audit_log (
    org_id, actor_id, actor_email, action, table_name, record_id, old_data, new_data
  ) values (
    v_org,
    v_actor,
    v_email,
    lower(tg_op),
    tg_table_name,
    v_record_id,
    case when tg_op in ('UPDATE', 'DELETE') then to_jsonb(old) end,
    case when tg_op in ('INSERT', 'UPDATE') then to_jsonb(new) end
  );

  if tg_op = 'DELETE' then
    return old;
  end if;
  return new;
end;
$$;

-- ----------------------------------------------------------------------------
-- Triggers updated_at
-- ----------------------------------------------------------------------------
drop trigger if exists organizations_updated_at on public.organizations;
create trigger organizations_updated_at
  before update on public.organizations
  for each row execute function public.set_updated_at();

drop trigger if exists staff_updated_at on public.staff;
create trigger staff_updated_at
  before update on public.staff
  for each row execute function public.set_updated_at();

drop trigger if exists organizations_audit on public.organizations;
create trigger organizations_audit
  after insert or update or delete on public.organizations
  for each row execute function public.audit_trigger_fn();

drop trigger if exists staff_audit on public.staff;
create trigger staff_audit
  after insert or update or delete on public.staff
  for each row execute function public.audit_trigger_fn();

-- Protege a identidade do vínculo e impede remover o último proprietário ativo.
create or replace function public.guard_staff_update()
returns trigger
language plpgsql
security definer
set search_path = public, pg_temp
as $$
begin
  if new.org_id <> old.org_id then
    raise exception 'STAFF_ORG_IMMUTABLE' using errcode = '22023';
  end if;
  if new.user_id is distinct from old.user_id then
    raise exception 'STAFF_USER_IMMUTABLE' using errcode = '22023';
  end if;

  if old.role = 'owner'
     and old.active
     and (new.role <> 'owner' or not new.active)
     and not exists (
       select 1 from public.staff s
        where s.org_id = old.org_id
          and s.role = 'owner'
          and s.active
          and s.id <> old.id
     ) then
    raise exception 'LAST_OWNER_REQUIRED' using errcode = 'P0001';
  end if;

  return new;
end;
$$;

drop trigger if exists staff_guard_update on public.staff;
create trigger staff_guard_update
  before update on public.staff
  for each row execute function public.guard_staff_update();

-- ----------------------------------------------------------------------------
-- Primeiro acesso: só funciona enquanto NÃO existe nenhum funcionário.
-- Cria a organização + o proprietário. Depois disso é bloqueado.
-- ----------------------------------------------------------------------------
create or replace function public.bootstrap_status()
returns jsonb
language sql
stable
security definer
set search_path = public, pg_temp
as $$
  select jsonb_build_object(
    'initialized', exists (select 1 from public.staff),
    'authenticated', auth.uid() is not null
  );
$$;

create or replace function public.bootstrap_owner(
  p_name text,
  p_company text,
  p_cnpj text default null
)
returns jsonb
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_uid uuid := auth.uid();
  v_email text;
  v_org public.organizations%rowtype;
  v_slug text;
  v_cnpj text := public.only_digits(p_cnpj);
begin
  if v_uid is null then
    raise exception 'AUTH_REQUIRED' using errcode = '42501';
  end if;

  if exists (select 1 from public.staff) then
    raise exception 'ALREADY_INITIALIZED' using errcode = 'P0001';
  end if;

  if coalesce(trim(p_name), '') = '' or coalesce(trim(p_company), '') = '' then
    raise exception 'NAME_AND_COMPANY_REQUIRED' using errcode = '22023';
  end if;

  if v_cnpj is not null and length(v_cnpj) <> 14 then
    raise exception 'INVALID_CNPJ' using errcode = '22023';
  end if;

  select u.email into v_email from auth.users u where u.id = v_uid;

  v_slug := trim(both '-' from lower(regexp_replace(p_company, '[^a-zA-Z0-9]+', '-', 'g')));
  if coalesce(v_slug, '') = '' then
    v_slug := 'loja-' || substr(v_uid::text, 1, 8);
  end if;
  if exists (select 1 from public.organizations o where o.slug = v_slug) then
    v_slug := v_slug || '-' || substr(v_uid::text, 1, 8);
  end if;

  insert into public.organizations (slug, legal_name, trade_name, cnpj)
  values (v_slug, trim(p_company), trim(p_company), v_cnpj)
  returning * into v_org;

  insert into public.staff (org_id, user_id, name, email, role, max_discount_pct)
  values (v_org.id, v_uid, trim(p_name), v_email, 'owner', 100);

  insert into public.settings (org_id, data)
  values (v_org.id, jsonb_build_object(
    'max_discount_cashier', 10,
    'receipt_footer', 'Obrigado pela preferência!',
    'print_mode', 'browser',
    'low_stock_alert', true
  ))
  on conflict (org_id) do nothing;

  return jsonb_build_object('org_id', v_org.id, 'slug', v_org.slug, 'role', 'owner');
end;
$$;

-- ----------------------------------------------------------------------------
-- Vínculo de funcionário já existente no Auth (feito pelo proprietário).
-- ----------------------------------------------------------------------------
create or replace function public.link_staff_by_email(
  p_email text,
  p_name text,
  p_role text,
  p_max_discount_pct numeric default 0
)
returns jsonb
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_org uuid := public.current_org_id();
  v_user_id uuid;
  v_staff public.staff%rowtype;
begin
  if v_org is null or not public.has_any_role(array['owner', 'admin']) then
    raise exception 'FORBIDDEN' using errcode = '42501';
  end if;

  if p_role not in ('admin', 'manager', 'cashier', 'stock', 'finance', 'fiscal', 'viewer') then
    raise exception 'INVALID_ROLE' using errcode = '22023';
  end if;

  select u.id into v_user_id
    from auth.users u
   where lower(u.email) = lower(trim(p_email))
   limit 1;

  if v_user_id is null then
    raise exception 'AUTH_USER_NOT_FOUND' using errcode = 'P0001';
  end if;

  insert into public.staff (org_id, user_id, name, email, role, max_discount_pct, active)
  values (v_org, v_user_id, trim(p_name), lower(trim(p_email)), p_role, greatest(0, least(100, coalesce(p_max_discount_pct, 0))), true)
  on conflict (user_id) do update
    set name = excluded.name,
        role = excluded.role,
        max_discount_pct = excluded.max_discount_pct,
        active = true,
        updated_at = now()
  returning * into v_staff;

  return jsonb_build_object('id', v_staff.id, 'role', v_staff.role);
end;
$$;

-- ----------------------------------------------------------------------------
-- Atualiza o próprio perfil (nome/telefone) sem permitir trocar o papel.
-- ----------------------------------------------------------------------------
create or replace function public.update_my_profile(p_name text, p_phone text default null)
returns void
language sql
security definer
set search_path = public, pg_temp
as $$
  update public.staff
     set name = coalesce(nullif(trim(p_name), ''), name),
         phone = nullif(trim(p_phone), ''),
         updated_at = now()
   where user_id = auth.uid()
     and active;
$$;

-- ----------------------------------------------------------------------------
-- RLS
-- ----------------------------------------------------------------------------
alter table public.organizations enable row level security;
alter table public.staff enable row level security;
alter table public.settings enable row level security;
alter table public.audit_log enable row level security;

drop policy if exists organizations_select on public.organizations;
create policy organizations_select on public.organizations
  for select to authenticated
  using (id = public.current_org_id() and public.is_staff());

drop policy if exists organizations_update on public.organizations;
create policy organizations_update on public.organizations
  for update to authenticated
  using (id = public.current_org_id() and public.has_any_role(array['owner', 'admin', 'manager']))
  with check (id = public.current_org_id());

drop policy if exists staff_select on public.staff;
create policy staff_select on public.staff
  for select to authenticated
  using (
    user_id = auth.uid()
    or (org_id = public.current_org_id() and public.has_any_role(array['owner', 'admin', 'manager']))
  );

drop policy if exists staff_update on public.staff;
create policy staff_update on public.staff
  for update to authenticated
  using (org_id = public.current_org_id() and public.has_any_role(array['owner', 'admin']))
  with check (org_id = public.current_org_id());

drop policy if exists settings_select on public.settings;
create policy settings_select on public.settings
  for select to authenticated
  using (org_id = public.current_org_id() and public.is_staff());

drop policy if exists settings_update on public.settings;
create policy settings_update on public.settings
  for update to authenticated
  using (org_id = public.current_org_id() and public.has_any_role(array['owner', 'admin', 'manager']))
  with check (org_id = public.current_org_id());

drop policy if exists audit_log_select on public.audit_log;
create policy audit_log_select on public.audit_log
  for select to authenticated
  using (org_id = public.current_org_id() and public.has_any_role(array['owner', 'admin']));

-- ----------------------------------------------------------------------------
-- Permissões
-- ----------------------------------------------------------------------------
revoke all on public.organizations, public.staff, public.settings, public.audit_log from anon;
grant select, update on public.organizations to authenticated;
grant select, update on public.staff to authenticated;
grant select, update on public.settings to authenticated;
grant select on public.audit_log to authenticated;

revoke all on function public.bootstrap_owner(text, text, text) from public;
revoke all on function public.link_staff_by_email(text, text, text, numeric) from public;
revoke all on function public.update_my_profile(text, text) from public;

grant execute on function public.bootstrap_status() to anon, authenticated;
grant execute on function public.bootstrap_owner(text, text, text) to authenticated;
grant execute on function public.link_staff_by_email(text, text, text, numeric) to authenticated;
grant execute on function public.update_my_profile(text, text) to authenticated;
grant execute on function public.current_org_id() to authenticated;
grant execute on function public.current_staff_role() to authenticated;
grant execute on function public.is_staff() to authenticated;
grant execute on function public.has_any_role(text[]) to authenticated;
grant execute on function public.is_manager() to authenticated;
