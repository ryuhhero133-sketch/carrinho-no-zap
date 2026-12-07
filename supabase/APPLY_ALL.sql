-- ============================================================================
-- PDV Eduardo e Borges — APPLY_ALL gerado automaticamente
-- NÃO edite este arquivo à mão. Rode: npm run db:bundle
-- Migrations: 20261207100000_01_core_organizations_staff.sql, 20261207100100_02_catalog_inventory.sql, 20261207100200_03_customers_sales.sql, 20261207100300_04_cash_finance.sql, 20261207100400_05_fiscal.sql, 20261207100500_06_sales_engine.sql, 20261207100600_07_cash_sessions.sql, 20261207100700_08_reports.sql, 20261207100800_09_sefaz_status.sql
-- Patches: 202612070001_security_integrity.sql
-- ============================================================================

begin;

-- >>> 20261207100000_01_core_organizations_staff.sql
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

-- >>> 20261207100100_02_catalog_inventory.sql
-- ============================================================================
-- PDV Eduardo e Borges — 02 · Catálogo, códigos de barras e estoque
-- ============================================================================

-- ----------------------------------------------------------------------------
-- Categorias, marcas e fornecedores (normalizados, com nome único por loja).
-- ----------------------------------------------------------------------------
create table if not exists public.categories (
  id uuid primary key default gen_random_uuid(),
  org_id uuid not null references public.organizations(id) on delete cascade,
  name text not null,
  name_key text generated always as (lower(btrim(name))) stored,
  active boolean not null default true,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (org_id, name_key)
);

create table if not exists public.brands (
  id uuid primary key default gen_random_uuid(),
  org_id uuid not null references public.organizations(id) on delete cascade,
  name text not null,
  name_key text generated always as (lower(btrim(name))) stored,
  active boolean not null default true,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (org_id, name_key)
);

create table if not exists public.suppliers (
  id uuid primary key default gen_random_uuid(),
  org_id uuid not null references public.organizations(id) on delete cascade,
  name text not null,
  name_key text generated always as (lower(btrim(name))) stored,
  legal_name text,
  cnpj text,
  ie text,
  phone text,
  email text,
  address jsonb not null default '{}'::jsonb,
  notes text,
  active boolean not null default true,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (org_id, name_key)
);

-- ----------------------------------------------------------------------------
-- Produtos. Os dados fiscais têm valores seguros para perfumaria no Simples.
-- ----------------------------------------------------------------------------
create table if not exists public.products (
  id uuid primary key default gen_random_uuid(),
  org_id uuid not null references public.organizations(id) on delete cascade,
  internal_code text not null default '',
  name text not null,
  description text,
  brand_id uuid references public.brands(id) on delete set null,
  category_id uuid references public.categories(id) on delete set null,
  supplier_id uuid references public.suppliers(id) on delete set null,
  volume_ml integer not null default 0 check (volume_ml >= 0),
  unit text not null default 'UN',
  cost_price numeric(12, 2) not null default 0 check (cost_price >= 0),
  sale_price numeric(12, 2) not null default 0 check (sale_price >= 0),
  min_stock numeric(12, 3) not null default 0 check (min_stock >= 0),
  ncm text not null default '33030010',
  cest text,
  cfop text not null default '5102',
  csosn text not null default '102',
  origin smallint not null default 0 check (origin between 0 and 8),
  tax jsonb not null default '{}'::jsonb,
  image_path text,
  active boolean not null default true,
  deleted_at timestamptz,
  created_by uuid references public.staff(id) on delete set null,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create index if not exists products_org_active_idx on public.products (org_id, active) where deleted_at is null;
create index if not exists products_name_idx on public.products (org_id, lower(name)) where deleted_at is null;
create unique index if not exists products_internal_code_uniq
  on public.products (org_id, internal_code)
  where deleted_at is null and internal_code <> '';

-- ----------------------------------------------------------------------------
-- Códigos de barras (um produto pode ter vários; somente um principal).
-- ----------------------------------------------------------------------------
create table if not exists public.product_barcodes (
  id uuid primary key default gen_random_uuid(),
  org_id uuid not null references public.organizations(id) on delete cascade,
  product_id uuid not null references public.products(id) on delete cascade,
  barcode text not null,
  is_primary boolean not null default false,
  created_at timestamptz not null default now(),
  constraint product_barcodes_not_empty check (btrim(barcode) <> '')
);

create unique index if not exists product_barcodes_org_barcode_uniq
  on public.product_barcodes (org_id, barcode);
create unique index if not exists product_barcodes_one_primary
  on public.product_barcodes (product_id) where is_primary;
create index if not exists product_barcodes_product_idx on public.product_barcodes (product_id);

-- ----------------------------------------------------------------------------
-- Saldo de estoque (uma linha por produto).
-- ----------------------------------------------------------------------------
create table if not exists public.inventory (
  product_id uuid primary key references public.products(id) on delete cascade,
  org_id uuid not null references public.organizations(id) on delete cascade,
  quantity numeric(12, 3) not null default 0 check (quantity >= 0),
  reserved numeric(12, 3) not null default 0 check (reserved >= 0),
  updated_at timestamptz not null default now()
);

create index if not exists inventory_org_idx on public.inventory (org_id);

-- ----------------------------------------------------------------------------
-- Movimentações de estoque — imutáveis, com saldo após cada lançamento.
-- ----------------------------------------------------------------------------
create table if not exists public.stock_movements (
  id bigint generated always as identity primary key,
  org_id uuid not null references public.organizations(id) on delete cascade,
  product_id uuid not null references public.products(id) on delete cascade,
  movement_type text not null
    check (movement_type in ('entrada', 'saida', 'ajuste', 'venda', 'devolucao', 'perda', 'transferencia', 'inventario')),
  quantity_delta numeric(12, 3) not null check (quantity_delta <> 0),
  balance_after numeric(12, 3) not null,
  unit_cost numeric(12, 2),
  reason text,
  reference_type text,
  reference_id uuid,
  staff_id uuid references public.staff(id) on delete set null,
  created_at timestamptz not null default now()
);

create index if not exists stock_movements_org_created_idx on public.stock_movements (org_id, created_at desc);
create index if not exists stock_movements_product_idx on public.stock_movements (product_id, created_at desc);

-- ----------------------------------------------------------------------------
-- Triggers
-- ----------------------------------------------------------------------------
drop trigger if exists categories_updated_at on public.categories;
create trigger categories_updated_at before update on public.categories
  for each row execute function public.set_updated_at();

drop trigger if exists brands_updated_at on public.brands;
create trigger brands_updated_at before update on public.brands
  for each row execute function public.set_updated_at();

drop trigger if exists suppliers_updated_at on public.suppliers;
create trigger suppliers_updated_at before update on public.suppliers
  for each row execute function public.set_updated_at();

drop trigger if exists products_updated_at on public.products;
create trigger products_updated_at before update on public.products
  for each row execute function public.set_updated_at();

drop trigger if exists inventory_updated_at on public.inventory;
create trigger inventory_updated_at before update on public.inventory
  for each row execute function public.set_updated_at();

drop trigger if exists products_audit on public.products;
create trigger products_audit
  after insert or update or delete on public.products
  for each row execute function public.audit_trigger_fn();

create or replace function public.ensure_inventory_row()
returns trigger
language plpgsql
security definer
set search_path = public, pg_temp
as $$
begin
  insert into public.inventory (product_id, org_id, quantity)
  values (new.id, new.org_id, 0)
  on conflict (product_id) do nothing;
  return new;
end;
$$;

drop trigger if exists products_ensure_inventory on public.products;
create trigger products_ensure_inventory
  after insert on public.products
  for each row execute function public.ensure_inventory_row();

-- ----------------------------------------------------------------------------
-- View de leitura usada pelo PDV (security_invoker => RLS das tabelas base).
-- ----------------------------------------------------------------------------
drop view if exists public.v_products_full;
create view public.v_products_full
with (security_invoker = true)
as
select
  p.id,
  p.org_id,
  p.internal_code,
  p.name,
  p.description,
  p.volume_ml,
  p.unit,
  p.cost_price,
  p.sale_price,
  p.min_stock,
  p.ncm,
  p.cest,
  p.cfop,
  p.csosn,
  p.origin,
  p.tax,
  p.active,
  p.created_at,
  p.updated_at,
  coalesce(b.name, '') as brand_name,
  coalesce(c.name, '') as category_name,
  coalesce(s.name, '') as supplier_name,
  coalesce(i.quantity, 0) as stock_quantity,
  coalesce(bc.barcode, '') as barcode
from public.products p
left join public.brands b on b.id = p.brand_id
left join public.categories c on c.id = p.category_id
left join public.suppliers s on s.id = p.supplier_id
left join public.inventory i on i.product_id = p.id
left join lateral (
  select pb.barcode
    from public.product_barcodes pb
   where pb.product_id = p.id
   order by pb.is_primary desc, pb.created_at asc
   limit 1
) bc on true
where p.deleted_at is null;

-- ----------------------------------------------------------------------------
-- RPC: criar/editar produto + código de barras + saldo inicial/ajuste.
-- O cliente nunca escreve direto nas tabelas; tudo é validado aqui.
-- ----------------------------------------------------------------------------
create or replace function public.upsert_product(p jsonb)
returns jsonb
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_org uuid := public.current_org_id();
  v_staff uuid;
  v_product public.products%rowtype;
  v_id uuid;
  v_name text := btrim(coalesce(p ->> 'name', ''));
  v_internal text := btrim(coalesce(p ->> 'internal_code', ''));
  v_barcode text := btrim(coalesce(p ->> 'barcode', ''));
  v_brand text := btrim(coalesce(p ->> 'brand', ''));
  v_category text := btrim(coalesce(p ->> 'category', ''));
  v_supplier text := btrim(coalesce(p ->> 'supplier', ''));
  v_volume integer := greatest(0, coalesce((p ->> 'volume_ml')::integer, 0));
  v_cost numeric := greatest(0, coalesce((p ->> 'cost_price')::numeric, 0));
  v_price numeric := greatest(0, coalesce((p ->> 'sale_price')::numeric, 0));
  v_min numeric := greatest(0, coalesce((p ->> 'min_stock')::numeric, 0));
  v_stock numeric := greatest(0, coalesce((p ->> 'stock')::numeric, 0));
  v_active boolean := coalesce((p ->> 'active')::boolean, true);
  v_ncm text := regexp_replace(coalesce(nullif(p ->> 'ncm', ''), '33030010'), '[^0-9]', '', 'g');
  v_brand_id uuid;
  v_category_id uuid;
  v_supplier_id uuid;
  v_current_stock numeric;
  v_delta numeric;
  v_movement text;
begin
  if v_org is null or not public.has_any_role(array['owner', 'admin', 'manager', 'stock']) then
    raise exception 'FORBIDDEN' using errcode = '42501';
  end if;

  if v_name = '' then
    raise exception 'PRODUCT_NAME_REQUIRED' using errcode = '22023';
  end if;

  select s.id into v_staff from public.staff s where s.user_id = auth.uid() and s.active limit 1;

  begin
    if v_brand <> '' then
      insert into public.brands (org_id, name) values (v_org, v_brand)
      on conflict (org_id, name_key) do update set active = true
      returning id into v_brand_id;
    end if;

    if v_category <> '' then
      insert into public.categories (org_id, name) values (v_org, v_category)
      on conflict (org_id, name_key) do update set active = true
      returning id into v_category_id;
    end if;

    if v_supplier <> '' then
      insert into public.suppliers (org_id, name) values (v_org, v_supplier)
      on conflict (org_id, name_key) do update set active = true
      returning id into v_supplier_id;
    end if;

    if nullif(btrim(coalesce(p ->> 'id', '')), '') is not null then
      v_id := (p ->> 'id')::uuid;

      select * into v_product
        from public.products
       where id = v_id and org_id = v_org and deleted_at is null
       for update;

      if not found then
        raise exception 'PRODUCT_NOT_FOUND' using errcode = 'P0001';
      end if;

      update public.products
         set name = v_name,
             internal_code = v_internal,
             brand_id = v_brand_id,
             category_id = v_category_id,
             supplier_id = v_supplier_id,
             volume_ml = v_volume,
             cost_price = v_cost,
             sale_price = v_price,
             min_stock = v_min,
             ncm = v_ncm,
             active = v_active
       where id = v_id
       returning * into v_product;
    else
      insert into public.products (
        org_id, internal_code, name, brand_id, category_id, supplier_id,
        volume_ml, cost_price, sale_price, min_stock, ncm, active, created_by
      ) values (
        v_org, v_internal, v_name, v_brand_id, v_category_id, v_supplier_id,
        v_volume, v_cost, v_price, v_min, v_ncm, v_active, v_staff
      ) returning * into v_product;
    end if;
  exception
    when unique_violation then
      raise exception 'PRODUCT_CODE_OR_BARCODE_TAKEN' using errcode = 'P0001';
  end;

  -- Código de barras principal
  if v_barcode <> '' then
    if exists (
      select 1 from public.product_barcodes pb
       where pb.org_id = v_org and pb.barcode = v_barcode and pb.product_id <> v_product.id
    ) then
      raise exception 'BARCODE_TAKEN' using errcode = 'P0001';
    end if;

    delete from public.product_barcodes
     where product_id = v_product.id and is_primary;

    insert into public.product_barcodes (org_id, product_id, barcode, is_primary)
    values (v_org, v_product.id, v_barcode, true)
    on conflict (org_id, barcode) do update
      set product_id = excluded.product_id,
          is_primary = true;
  end if;

  -- Estoque: no cadastro define o saldo; na edição aplica a diferença.
  insert into public.inventory (product_id, org_id, quantity)
  values (v_product.id, v_org, 0)
  on conflict (product_id) do nothing;

  select quantity into v_current_stock
    from public.inventory
   where product_id = v_product.id
   for update;

  if v_current_stock is null then
    v_current_stock := 0;
  end if;

  if p ? 'stock' then
    v_delta := v_stock - v_current_stock;
    if v_delta <> 0 then
      if v_delta > 0 then
        v_movement := 'entrada';
      else
        v_movement := 'ajuste';
      end if;

      update public.inventory
         set quantity = v_stock
       where product_id = v_product.id;

      insert into public.stock_movements (
        org_id, product_id, movement_type, quantity_delta, balance_after,
        unit_cost, reason, reference_type, staff_id
      ) values (
        v_org, v_product.id, v_movement, v_delta, v_stock,
        v_cost, 'Cadastro/edição de produto no PDV', 'produto', v_staff
      );
    end if;
  end if;

  return jsonb_build_object(
    'id', v_product.id,
    'name', v_product.name,
    'internal_code', v_product.internal_code,
    'sale_price', v_product.sale_price,
    'stock', (select quantity from public.inventory where product_id = v_product.id)
  );
end;
$$;

create or replace function public.delete_product(p_id uuid)
returns jsonb
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_org uuid := public.current_org_id();
begin
  if v_org is null or not public.has_any_role(array['owner', 'admin', 'manager', 'stock']) then
    raise exception 'FORBIDDEN' using errcode = '42501';
  end if;

  update public.products
     set deleted_at = now(), active = false
   where id = p_id and org_id = v_org and deleted_at is null;

  if not found then
    raise exception 'PRODUCT_NOT_FOUND' using errcode = 'P0001';
  end if;

  delete from public.product_barcodes where product_id = p_id and org_id = v_org;

  return jsonb_build_object('id', p_id, 'deleted', true);
end;
$$;

create or replace function public.adjust_stock(
  p_product_id uuid,
  p_delta numeric,
  p_reason text default null,
  p_unit_cost numeric default null
)
returns jsonb
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_org uuid := public.current_org_id();
  v_staff uuid;
  v_current numeric;
  v_new numeric;
  v_product public.products%rowtype;
begin
  if v_org is null or not public.has_any_role(array['owner', 'admin', 'manager', 'stock']) then
    raise exception 'FORBIDDEN' using errcode = '42501';
  end if;

  if p_delta is null or p_delta = 0 then
    raise exception 'INVALID_QUANTITY' using errcode = '22023';
  end if;

  select * into v_product from public.products
   where id = p_product_id and org_id = v_org and deleted_at is null;
  if not found then
    raise exception 'PRODUCT_NOT_FOUND' using errcode = 'P0001';
  end if;

  select s.id into v_staff from public.staff s where s.user_id = auth.uid() and s.active limit 1;

  select quantity into v_current from public.inventory
   where product_id = p_product_id
   for update;

  if v_current is null then
    v_current := 0;
    insert into public.inventory (product_id, org_id, quantity) values (p_product_id, v_org, 0);
  end if;

  v_new := v_current + p_delta;
  if v_new < 0 then
    raise exception 'INSUFFICIENT_STOCK:%', v_product.name using errcode = 'P0001';
  end if;

  update public.inventory set quantity = v_new where product_id = p_product_id;

  insert into public.stock_movements (
    org_id, product_id, movement_type, quantity_delta, balance_after,
    unit_cost, reason, reference_type, staff_id
  ) values (
    v_org, p_product_id,
    case when p_delta > 0 then 'entrada' else 'saida' end,
    p_delta, v_new, p_unit_cost,
    coalesce(nullif(btrim(p_reason), ''), 'Ajuste manual de estoque'),
    'ajuste', v_staff
  );

  return jsonb_build_object('product_id', p_product_id, 'quantity', v_new);
end;
$$;

-- ----------------------------------------------------------------------------
-- RLS
-- ----------------------------------------------------------------------------
alter table public.categories enable row level security;
alter table public.brands enable row level security;
alter table public.suppliers enable row level security;
alter table public.products enable row level security;
alter table public.product_barcodes enable row level security;
alter table public.inventory enable row level security;
alter table public.stock_movements enable row level security;

drop policy if exists categories_select on public.categories;
create policy categories_select on public.categories
  for select to authenticated using (org_id = public.current_org_id() and public.is_staff());
drop policy if exists categories_write on public.categories;
create policy categories_write on public.categories
  for all to authenticated
  using (org_id = public.current_org_id() and public.has_any_role(array['owner', 'admin', 'manager', 'stock']))
  with check (org_id = public.current_org_id());

drop policy if exists brands_select on public.brands;
create policy brands_select on public.brands
  for select to authenticated using (org_id = public.current_org_id() and public.is_staff());
drop policy if exists brands_write on public.brands;
create policy brands_write on public.brands
  for all to authenticated
  using (org_id = public.current_org_id() and public.has_any_role(array['owner', 'admin', 'manager', 'stock']))
  with check (org_id = public.current_org_id());

drop policy if exists suppliers_select on public.suppliers;
create policy suppliers_select on public.suppliers
  for select to authenticated using (org_id = public.current_org_id() and public.is_staff());
drop policy if exists suppliers_write on public.suppliers;
create policy suppliers_write on public.suppliers
  for all to authenticated
  using (org_id = public.current_org_id() and public.has_any_role(array['owner', 'admin', 'manager', 'stock']))
  with check (org_id = public.current_org_id());

drop policy if exists products_select on public.products;
create policy products_select on public.products
  for select to authenticated using (org_id = public.current_org_id() and public.is_staff());
drop policy if exists products_insert on public.products;
create policy products_insert on public.products
  for insert to authenticated
  with check (org_id = public.current_org_id() and public.has_any_role(array['owner', 'admin', 'manager', 'stock']));
drop policy if exists products_update on public.products;
create policy products_update on public.products
  for update to authenticated
  using (org_id = public.current_org_id() and public.has_any_role(array['owner', 'admin', 'manager', 'stock']))
  with check (org_id = public.current_org_id());

drop policy if exists product_barcodes_select on public.product_barcodes;
create policy product_barcodes_select on public.product_barcodes
  for select to authenticated using (org_id = public.current_org_id() and public.is_staff());
drop policy if exists product_barcodes_write on public.product_barcodes;
create policy product_barcodes_write on public.product_barcodes
  for all to authenticated
  using (org_id = public.current_org_id() and public.has_any_role(array['owner', 'admin', 'manager', 'stock']))
  with check (org_id = public.current_org_id());

drop policy if exists inventory_select on public.inventory;
create policy inventory_select on public.inventory
  for select to authenticated using (org_id = public.current_org_id() and public.is_staff());

drop policy if exists stock_movements_select on public.stock_movements;
create policy stock_movements_select on public.stock_movements
  for select to authenticated using (org_id = public.current_org_id() and public.is_staff());

-- ----------------------------------------------------------------------------
-- Permissões
-- ----------------------------------------------------------------------------
revoke all on public.categories, public.brands, public.suppliers, public.products,
  public.product_barcodes, public.inventory, public.stock_movements, public.v_products_full from anon;
revoke insert, update, delete on public.inventory from authenticated;
revoke insert, update, delete on public.stock_movements from authenticated;

grant select on public.categories, public.brands, public.suppliers, public.products,
  public.product_barcodes, public.inventory, public.stock_movements, public.v_products_full to authenticated;
grant insert, update on public.categories, public.brands, public.suppliers, public.products, public.product_barcodes to authenticated;

revoke all on function public.upsert_product(jsonb) from public;
revoke all on function public.delete_product(uuid) from public;
revoke all on function public.adjust_stock(uuid, numeric, text, numeric) from public;
grant execute on function public.upsert_product(jsonb) to authenticated;
grant execute on function public.delete_product(uuid) to authenticated;
grant execute on function public.adjust_stock(uuid, numeric, text, numeric) to authenticated;

-- >>> 20261207100200_03_customers_sales.sql
-- ============================================================================
-- PDV Eduardo e Borges — 03 · Clientes, vendas, itens e pagamentos
-- As vendas são gravadas exclusivamente pelas RPCs (migration 07), que
-- validam preço, estoque, desconto, pagamento e idempotência no servidor.
-- ============================================================================

create table if not exists public.customers (
  id uuid primary key default gen_random_uuid(),
  org_id uuid not null references public.organizations(id) on delete cascade,
  name text not null,
  cpf_cnpj text,
  phone text,
  whatsapp text,
  email text,
  birth_date date,
  notes text,
  address jsonb not null default '{}'::jsonb,
  active boolean not null default true,
  created_by uuid references public.staff(id) on delete set null,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  constraint customers_document_digits check (
    cpf_cnpj is null or cpf_cnpj ~ '^[0-9]{11}$' or cpf_cnpj ~ '^[0-9]{14}$'
  )
);

create index if not exists customers_org_name_idx on public.customers (org_id, lower(name)) where active;
create unique index if not exists customers_org_document_uniq
  on public.customers (org_id, cpf_cnpj)
  where active and cpf_cnpj is not null and cpf_cnpj <> '';

create table if not exists public.sales (
  id uuid primary key default gen_random_uuid(),
  org_id uuid not null references public.organizations(id) on delete cascade,
  number bigint generated always as identity,
  status text not null default 'completed' check (status in ('completed', 'cancelled')),
  customer_id uuid references public.customers(id) on delete set null,
  customer_name text,
  customer_document text,
  staff_id uuid references public.staff(id) on delete set null,
  cash_session_id uuid,
  subtotal numeric(12, 2) not null default 0 check (subtotal >= 0),
  item_discount numeric(12, 2) not null default 0 check (item_discount >= 0),
  discount numeric(12, 2) not null default 0 check (discount >= 0),
  total numeric(12, 2) not null default 0 check (total >= 0),
  payment_method text,
  change_amount numeric(12, 2) not null default 0 check (change_amount >= 0),
  fiscal_status text not null default 'not_required'
    check (fiscal_status in ('not_required', 'pending', 'authorized', 'rejected', 'cancelled', 'contingency')),
  notes text,
  idempotency_key uuid not null,
  cancelled_at timestamptz,
  cancelled_by uuid references public.staff(id) on delete set null,
  cancel_reason text,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (org_id, idempotency_key)
);

create index if not exists sales_org_created_idx on public.sales (org_id, created_at desc);
create index if not exists sales_customer_idx on public.sales (customer_id, created_at desc);
create index if not exists sales_status_idx on public.sales (org_id, status, created_at desc);

create table if not exists public.sale_items (
  id bigint generated always as identity primary key,
  sale_id uuid not null references public.sales(id) on delete cascade,
  product_id uuid references public.products(id) on delete set null,
  product_name text not null,
  barcode text,
  internal_code text,
  quantity numeric(12, 3) not null check (quantity > 0),
  unit_price numeric(12, 2) not null check (unit_price >= 0),
  discount numeric(12, 2) not null default 0 check (discount >= 0),
  total numeric(12, 2) not null check (total >= 0),
  unit_cost numeric(12, 2) not null default 0 check (unit_cost >= 0),
  cost_total numeric(12, 2) not null default 0 check (cost_total >= 0),
  ncm text,
  cfop text,
  csosn text,
  origin smallint,
  unit text,
  created_at timestamptz not null default now()
);

create index if not exists sale_items_sale_idx on public.sale_items (sale_id);
create index if not exists sale_items_product_idx on public.sale_items (product_id, created_at desc);

create table if not exists public.payments (
  id uuid primary key default gen_random_uuid(),
  sale_id uuid not null references public.sales(id) on delete cascade,
  method text not null
    check (method in ('dinheiro', 'pix', 'debito', 'credito', 'vale', 'transferencia', 'outro')),
  amount numeric(12, 2) not null check (amount > 0),
  tendered numeric(12, 2) not null default 0 check (tendered >= 0),
  change_amount numeric(12, 2) not null default 0 check (change_amount >= 0),
  installments integer not null default 1 check (installments between 1 and 24),
  card_brand text,
  authorization_code text,
  status text not null default 'approved' check (status in ('approved', 'pending', 'refunded')),
  metadata jsonb not null default '{}'::jsonb,
  created_at timestamptz not null default now()
);

create index if not exists payments_sale_idx on public.payments (sale_id);
create index if not exists payments_method_idx on public.payments (method, created_at desc);

-- ----------------------------------------------------------------------------
-- Triggers
-- ----------------------------------------------------------------------------
drop trigger if exists customers_updated_at on public.customers;
create trigger customers_updated_at before update on public.customers
  for each row execute function public.set_updated_at();

drop trigger if exists sales_updated_at on public.sales;
create trigger sales_updated_at before update on public.sales
  for each row execute function public.set_updated_at();

drop trigger if exists customers_audit on public.customers;
create trigger customers_audit
  after insert or update or delete on public.customers
  for each row execute function public.audit_trigger_fn();

drop trigger if exists sales_audit on public.sales;
create trigger sales_audit
  after insert or update or delete on public.sales
  for each row execute function public.audit_trigger_fn();

-- ----------------------------------------------------------------------------
-- RPCs auxiliares de cliente (mantêm histórico e evitam exclusão física).
-- ----------------------------------------------------------------------------
create or replace function public.upsert_customer(p jsonb)
returns jsonb
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_org uuid := public.current_org_id();
  v_staff uuid;
  v_customer public.customers%rowtype;
  v_id uuid;
  v_name text := btrim(coalesce(p ->> 'name', ''));
  v_doc text := public.only_digits(p ->> 'cpf_cnpj');
  v_email text := nullif(btrim(coalesce(p ->> 'email', '')), '');
  v_whatsapp text := nullif(btrim(coalesce(p ->> 'whatsapp', '')), '');
begin
  if v_org is null or not public.has_any_role(array['owner', 'admin', 'manager', 'cashier', 'finance']) then
    raise exception 'FORBIDDEN' using errcode = '42501';
  end if;

  if v_name = '' then
    raise exception 'CUSTOMER_NAME_REQUIRED' using errcode = '22023';
  end if;

  if v_doc is not null and length(v_doc) not in (11, 14) then
    raise exception 'INVALID_DOCUMENT' using errcode = '22023';
  end if;

  select s.id into v_staff from public.staff s where s.user_id = auth.uid() and s.active limit 1;

  begin
    if nullif(btrim(coalesce(p ->> 'id', '')), '') is not null then
      v_id := (p ->> 'id')::uuid;

      update public.customers
         set name = v_name,
             cpf_cnpj = v_doc,
             phone = nullif(btrim(coalesce(p ->> 'phone', '')), ''),
             whatsapp = v_whatsapp,
             email = v_email,
             notes = nullif(btrim(coalesce(p ->> 'notes', '')), ''),
             active = coalesce((p ->> 'active')::boolean, true)
       where id = v_id and org_id = v_org
       returning * into v_customer;

      if not found then
        raise exception 'CUSTOMER_NOT_FOUND' using errcode = 'P0001';
      end if;
    else
      insert into public.customers (
        org_id, name, cpf_cnpj, phone, whatsapp, email, notes, created_by
      ) values (
        v_org, v_name, v_doc,
        nullif(btrim(coalesce(p ->> 'phone', '')), ''),
        v_whatsapp, v_email,
        nullif(btrim(coalesce(p ->> 'notes', '')), ''),
        v_staff
      ) returning * into v_customer;
    end if;
  exception
    when unique_violation then
      raise exception 'CUSTOMER_DOCUMENT_TAKEN' using errcode = 'P0001';
  end;

  return jsonb_build_object(
    'id', v_customer.id,
    'name', v_customer.name,
    'cpf_cnpj', v_customer.cpf_cnpj,
    'whatsapp', v_customer.whatsapp,
    'email', v_customer.email,
    'notes', v_customer.notes
  );
end;
$$;

create or replace function public.delete_customer(p_id uuid)
returns void
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_org uuid := public.current_org_id();
begin
  if v_org is null or not public.has_any_role(array['owner', 'admin', 'manager', 'cashier']) then
    raise exception 'FORBIDDEN' using errcode = '42501';
  end if;

  update public.customers
     set active = false
   where id = p_id and org_id = v_org;
end;
$$;

-- ----------------------------------------------------------------------------
-- RLS
-- ----------------------------------------------------------------------------
alter table public.customers enable row level security;
alter table public.sales enable row level security;
alter table public.sale_items enable row level security;
alter table public.payments enable row level security;

drop policy if exists customers_select on public.customers;
create policy customers_select on public.customers
  for select to authenticated
  using (org_id = public.current_org_id() and public.is_staff());

drop policy if exists customers_write on public.customers;
create policy customers_write on public.customers
  for all to authenticated
  using (org_id = public.current_org_id() and public.has_any_role(array['owner', 'admin', 'manager', 'cashier', 'finance']))
  with check (org_id = public.current_org_id());

drop policy if exists sales_select on public.sales;
create policy sales_select on public.sales
  for select to authenticated
  using (org_id = public.current_org_id() and public.is_staff());

drop policy if exists sale_items_select on public.sale_items;
create policy sale_items_select on public.sale_items
  for select to authenticated
  using (
    exists (
      select 1 from public.sales s
       where s.id = sale_items.sale_id
         and s.org_id = public.current_org_id()
    )
    and public.is_staff()
  );

drop policy if exists payments_select on public.payments;
create policy payments_select on public.payments
  for select to authenticated
  using (
    exists (
      select 1 from public.sales s
       where s.id = payments.sale_id
         and s.org_id = public.current_org_id()
    )
    and public.is_staff()
  );

-- Vendas, itens e pagamentos só são gravados pelas RPCs SECURITY DEFINER.
revoke all on public.customers, public.sales, public.sale_items, public.payments from anon;
revoke insert, update, delete on public.sales, public.sale_items, public.payments from authenticated;
grant select, insert, update on public.customers to authenticated;
grant select on public.sales, public.sale_items, public.payments to authenticated;

revoke all on function public.upsert_customer(jsonb) from public;
revoke all on function public.delete_customer(uuid) from public;
grant execute on function public.upsert_customer(jsonb) to authenticated;
grant execute on function public.delete_customer(uuid) to authenticated;

-- >>> 20261207100300_04_cash_finance.sql
-- ============================================================================
-- PDV Eduardo e Borges — 04 · Caixa, financeiro e despesas
-- ============================================================================

create table if not exists public.cash_sessions (
  id uuid primary key default gen_random_uuid(),
  org_id uuid not null references public.organizations(id) on delete cascade,
  status text not null default 'open' check (status in ('open', 'closed')),
  opened_by uuid references public.staff(id) on delete set null,
  opened_at timestamptz not null default now(),
  opening_amount numeric(12, 2) not null default 0 check (opening_amount >= 0),
  closed_by uuid references public.staff(id) on delete set null,
  closed_at timestamptz,
  counted_amount numeric(12, 2) check (counted_amount is null or counted_amount >= 0),
  expected_amount numeric(12, 2),
  difference numeric(12, 2),
  notes text,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create unique index if not exists cash_sessions_one_open_per_org
  on public.cash_sessions (org_id) where status = 'open';
create index if not exists cash_sessions_org_opened_idx on public.cash_sessions (org_id, opened_at desc);

create table if not exists public.cash_movements (
  id bigint generated always as identity primary key,
  org_id uuid not null references public.organizations(id) on delete cascade,
  session_id uuid not null references public.cash_sessions(id) on delete cascade,
  movement_type text not null
    check (movement_type in ('venda', 'suprimento', 'sangria', 'despesa', 'estorno')),
  amount numeric(12, 2) not null check (amount > 0),
  description text,
  sale_id uuid references public.sales(id) on delete set null,
  expense_id uuid,
  staff_id uuid references public.staff(id) on delete set null,
  created_at timestamptz not null default now()
);

create index if not exists cash_movements_session_idx on public.cash_movements (session_id, created_at);
create unique index if not exists cash_movements_sale_type_uniq
  on public.cash_movements (sale_id, movement_type)
  where sale_id is not null and movement_type in ('venda', 'estorno');

create table if not exists public.expense_categories (
  id uuid primary key default gen_random_uuid(),
  org_id uuid not null references public.organizations(id) on delete cascade,
  name text not null,
  name_key text generated always as (lower(btrim(name))) stored,
  active boolean not null default true,
  created_at timestamptz not null default now(),
  unique (org_id, name_key)
);

create table if not exists public.expenses (
  id uuid primary key default gen_random_uuid(),
  org_id uuid not null references public.organizations(id) on delete cascade,
  category_id uuid references public.expense_categories(id) on delete set null,
  supplier_id uuid references public.suppliers(id) on delete set null,
  description text not null,
  amount numeric(12, 2) not null check (amount > 0),
  expense_date date not null default current_date,
  due_date date,
  paid_at timestamptz,
  status text not null default 'pending' check (status in ('pending', 'paid', 'cancelled')),
  payment_method text check (payment_method is null or payment_method in ('dinheiro', 'pix', 'debito', 'credito', 'boleto', 'transferencia', 'outro')),
  document_number text,
  notes text,
  created_by uuid references public.staff(id) on delete set null,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create index if not exists expenses_org_date_idx on public.expenses (org_id, expense_date desc);
create index if not exists expenses_status_idx on public.expenses (org_id, status);

create table if not exists public.finance_entries (
  id bigint generated always as identity primary key,
  org_id uuid not null references public.organizations(id) on delete cascade,
  entry_type text not null
    check (entry_type in ('venda', 'despesa', 'estorno', 'suprimento', 'sangria', 'ajuste')),
  amount numeric(12, 2) not null check (amount <> 0),
  description text,
  sale_id uuid references public.sales(id) on delete set null,
  expense_id uuid references public.expenses(id) on delete set null,
  cash_session_id uuid references public.cash_sessions(id) on delete set null,
  occurred_at timestamptz not null default now(),
  created_by uuid references public.staff(id) on delete set null,
  created_at timestamptz not null default now()
);

create index if not exists finance_entries_org_date_idx on public.finance_entries (org_id, occurred_at desc);
create unique index if not exists finance_entries_sale_uniq
  on public.finance_entries (sale_id) where sale_id is not null and entry_type = 'venda';
create unique index if not exists finance_entries_expense_uniq
  on public.finance_entries (expense_id) where expense_id is not null and entry_type = 'despesa';

-- ----------------------------------------------------------------------------
-- Triggers
-- ----------------------------------------------------------------------------
drop trigger if exists cash_sessions_updated_at on public.cash_sessions;
create trigger cash_sessions_updated_at before update on public.cash_sessions
  for each row execute function public.set_updated_at();

drop trigger if exists expenses_updated_at on public.expenses;
create trigger expenses_updated_at before update on public.expenses
  for each row execute function public.set_updated_at();

drop trigger if exists cash_sessions_audit on public.cash_sessions;
create trigger cash_sessions_audit
  after insert or update or delete on public.cash_sessions
  for each row execute function public.audit_trigger_fn();

drop trigger if exists expenses_audit on public.expenses;
create trigger expenses_audit
  after insert or update or delete on public.expenses
  for each row execute function public.audit_trigger_fn();

-- ----------------------------------------------------------------------------
-- Dados padrão para toda nova organização.
-- ----------------------------------------------------------------------------
create or replace function public.seed_org_defaults()
returns trigger
language plpgsql
security definer
set search_path = public, pg_temp
as $$
begin
  insert into public.categories (org_id, name)
  select new.id, name
    from unnest(array['Feminino', 'Masculino', 'Unissex', 'Cosméticos', 'Infantil', 'Corporal', 'Outros']) as name
  on conflict (org_id, name_key) do nothing;

  insert into public.expense_categories (org_id, name)
  select new.id, name
    from unnest(array['Aluguel', 'Energia', 'Água', 'Internet', 'Salários', 'Marketing', 'Impostos', 'Fornecedores', 'Manutenção', 'Outros']) as name
  on conflict (org_id, name_key) do nothing;

  return new;
end;
$$;

drop trigger if exists organizations_seed_defaults on public.organizations;
create trigger organizations_seed_defaults
  after insert on public.organizations
  for each row execute function public.seed_org_defaults();

-- Organizações criadas antes da trigger (idempotente).
insert into public.categories (org_id, name)
select o.id, name
  from public.organizations o
  cross join unnest(array['Feminino', 'Masculino', 'Unissex', 'Cosméticos', 'Infantil', 'Corporal', 'Outros']) as name
on conflict (org_id, name_key) do nothing;

insert into public.expense_categories (org_id, name)
select o.id, name
  from public.organizations o
  cross join unnest(array['Aluguel', 'Energia', 'Água', 'Internet', 'Salários', 'Marketing', 'Impostos', 'Fornecedores', 'Manutenção', 'Outros']) as name
on conflict (org_id, name_key) do nothing;

-- ----------------------------------------------------------------------------
-- RPC: despesas (com lançamento automático no financeiro/caixa).
-- ----------------------------------------------------------------------------
create or replace function public.upsert_expense(p jsonb)
returns jsonb
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_org uuid := public.current_org_id();
  v_staff uuid;
  v_expense public.expenses%rowtype;
  v_category_id uuid;
  v_category text := btrim(coalesce(p ->> 'category', 'Outros'));
  v_description text := btrim(coalesce(p ->> 'description', ''));
  v_amount numeric := coalesce((p ->> 'amount')::numeric, 0);
  v_method text := nullif(btrim(coalesce(p ->> 'payment_method', '')), '');
  v_paid boolean := coalesce((p ->> 'paid')::boolean, false);
  v_session uuid;
  v_entry public.finance_entries%rowtype;
begin
  if v_org is null or not public.has_any_role(array['owner', 'admin', 'manager', 'finance']) then
    raise exception 'FORBIDDEN' using errcode = '42501';
  end if;

  if v_description = '' then
    raise exception 'DESCRIPTION_REQUIRED' using errcode = '22023';
  end if;

  if v_amount <= 0 then
    raise exception 'INVALID_AMOUNT' using errcode = '22023';
  end if;

  if v_method is not null and v_method not in ('dinheiro', 'pix', 'debito', 'credito', 'boleto', 'transferencia', 'outro') then
    raise exception 'INVALID_PAYMENT_METHOD' using errcode = '22023';
  end if;

  select s.id into v_staff from public.staff s where s.user_id = auth.uid() and s.active limit 1;

  insert into public.expense_categories (org_id, name)
  values (v_org, coalesce(nullif(v_category, ''), 'Outros'))
  on conflict (org_id, name_key) do update set active = true
  returning id into v_category_id;

  if nullif(btrim(coalesce(p ->> 'id', '')), '') is not null then
    select * into v_expense from public.expenses
     where id = (p ->> 'id')::uuid and org_id = v_org
     for update;

    if not found then
      raise exception 'EXPENSE_NOT_FOUND' using errcode = 'P0001';
    end if;

    update public.expenses
       set category_id = v_category_id,
           description = v_description,
           amount = v_amount,
           expense_date = coalesce((p ->> 'expense_date')::date, expense_date),
           due_date = nullif(p ->> 'due_date', '')::date,
           status = case when v_paid then 'paid' else 'pending' end,
           paid_at = case when v_paid then coalesce(paid_at, now()) else null end,
           payment_method = v_method,
           document_number = nullif(btrim(coalesce(p ->> 'document_number', '')), ''),
           notes = nullif(btrim(coalesce(p ->> 'notes', '')), '')
     where id = v_expense.id
     returning * into v_expense;
  else
    insert into public.expenses (
      org_id, category_id, description, amount, expense_date, due_date,
      status, paid_at, payment_method, document_number, notes, created_by
    ) values (
      v_org, v_category_id, v_description, v_amount,
      coalesce((p ->> 'expense_date')::date, current_date),
      nullif(p ->> 'due_date', '')::date,
      case when v_paid then 'paid' else 'pending' end,
      case when v_paid then now() else null end,
      v_method,
      nullif(btrim(coalesce(p ->> 'document_number', '')), ''),
      nullif(btrim(coalesce(p ->> 'notes', '')), ''),
      v_staff
    ) returning * into v_expense;
  end if;

  -- Lançamento no financeiro (somente uma vez por despesa).
  select * into v_entry from public.finance_entries
   where expense_id = v_expense.id and entry_type = 'despesa';

  if v_expense.status = 'paid' then
    if found then
      update public.finance_entries
         set amount = -v_expense.amount,
             description = 'Despesa: ' || v_expense.description,
             occurred_at = coalesce(v_expense.paid_at, now())
       where id = v_entry.id;
    else
      insert into public.finance_entries (
        org_id, entry_type, amount, description, expense_id, created_by
      ) values (
        v_org, 'despesa', -v_expense.amount,
        'Despesa: ' || v_expense.description, v_expense.id, v_staff
      );
    end if;

    if v_expense.payment_method = 'dinheiro' then
      select id into v_session from public.cash_sessions
       where org_id = v_org and status = 'open' limit 1;

      if v_session is not null then
        insert into public.cash_movements (
          org_id, session_id, movement_type, amount, description, expense_id, staff_id
        ) values (
          v_org, v_session, 'despesa', v_expense.amount,
          'Despesa: ' || v_expense.description, v_expense.id, v_staff
        );
      end if;
    end if;
  elsif found and v_expense.status <> 'paid' then
    -- Despesa deixou de estar paga: remove o lançamento.
    delete from public.finance_entries where id = v_entry.id;
  end if;

  return jsonb_build_object(
    'id', v_expense.id,
    'description', v_expense.description,
    'amount', v_expense.amount,
    'status', v_expense.status,
    'paid_at', v_expense.paid_at
  );
end;
$$;

create or replace function public.cancel_expense(p_id uuid)
returns void
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_org uuid := public.current_org_id();
  v_expense public.expenses%rowtype;
  v_staff uuid;
begin
  if v_org is null or not public.has_any_role(array['owner', 'admin', 'manager', 'finance']) then
    raise exception 'FORBIDDEN' using errcode = '42501';
  end if;

  select * into v_expense from public.expenses
   where id = p_id and org_id = v_org
   for update;

  if not found then
    raise exception 'EXPENSE_NOT_FOUND' using errcode = 'P0001';
  end if;

  select s.id into v_staff from public.staff s where s.user_id = auth.uid() and s.active limit 1;

  if v_expense.status = 'paid' then
    insert into public.finance_entries (
      org_id, entry_type, amount, description, expense_id, created_by
    ) values (
      v_org, 'estorno', v_expense.amount,
      'Estorno de despesa: ' || v_expense.description, v_expense.id, v_staff
    );
  end if;

  update public.expenses
     set status = 'cancelled'
   where id = p_id;

  delete from public.finance_entries
   where expense_id = p_id and entry_type = 'despesa';
end;
$$;

-- ----------------------------------------------------------------------------
-- RLS
-- ----------------------------------------------------------------------------
alter table public.cash_sessions enable row level security;
alter table public.cash_movements enable row level security;
alter table public.expense_categories enable row level security;
alter table public.expenses enable row level security;
alter table public.finance_entries enable row level security;

drop policy if exists cash_sessions_select on public.cash_sessions;
create policy cash_sessions_select on public.cash_sessions
  for select to authenticated
  using (org_id = public.current_org_id() and public.is_staff());

drop policy if exists cash_movements_select on public.cash_movements;
create policy cash_movements_select on public.cash_movements
  for select to authenticated
  using (org_id = public.current_org_id() and public.is_staff());

drop policy if exists expense_categories_select on public.expense_categories;
create policy expense_categories_select on public.expense_categories
  for select to authenticated
  using (org_id = public.current_org_id() and public.is_staff());

drop policy if exists expense_categories_write on public.expense_categories;
create policy expense_categories_write on public.expense_categories
  for all to authenticated
  using (org_id = public.current_org_id() and public.has_any_role(array['owner', 'admin', 'manager', 'finance']))
  with check (org_id = public.current_org_id());

drop policy if exists expenses_select on public.expenses;
create policy expenses_select on public.expenses
  for select to authenticated
  using (org_id = public.current_org_id() and public.has_any_role(array['owner', 'admin', 'manager', 'finance']));

drop policy if exists expenses_write on public.expenses;
create policy expenses_write on public.expenses
  for all to authenticated
  using (org_id = public.current_org_id() and public.has_any_role(array['owner', 'admin', 'manager', 'finance']))
  with check (org_id = public.current_org_id());

drop policy if exists finance_entries_select on public.finance_entries;
create policy finance_entries_select on public.finance_entries
  for select to authenticated
  using (org_id = public.current_org_id() and public.has_any_role(array['owner', 'admin', 'manager', 'finance']));

revoke all on public.cash_sessions, public.cash_movements, public.expense_categories,
  public.expenses, public.finance_entries from anon;
revoke insert, update, delete on public.cash_sessions, public.cash_movements, public.finance_entries from authenticated;
grant select on public.cash_sessions, public.cash_movements, public.expense_categories,
  public.expenses, public.finance_entries to authenticated;
grant insert, update on public.expenses to authenticated;
grant insert, update on public.expense_categories to authenticated;

revoke all on function public.upsert_expense(jsonb) from public;
revoke all on function public.cancel_expense(uuid) from public;
grant execute on function public.upsert_expense(jsonb) to authenticated;
grant execute on function public.cancel_expense(uuid) to authenticated;

-- >>> 20261207100400_05_fiscal.sql
-- ============================================================================
-- PDV Eduardo e Borges — 05 · Fiscal (NFC-e modelo 65), fila e impressão
-- O certificado A1 e a senha NUNCA entram no banco nem no frontend: ficam
-- apenas no conector local (PHP/NFePHP). O CSC fica no schema private e é
-- entregue somente ao conector autenticado por token de dispositivo.
-- ============================================================================

create schema if not exists private;
revoke all on schema private from anon, authenticated;
grant usage on schema private to service_role;

-- ----------------------------------------------------------------------------
-- Segredos fiscais (CSC). Sem policies: inacessível a anon/authenticated.
-- ----------------------------------------------------------------------------
create table if not exists private.fiscal_secrets (
  org_id uuid primary key references public.organizations(id) on delete cascade,
  csc_id text,
  csc_secret text,
  updated_at timestamptz not null default now()
);
alter table private.fiscal_secrets enable row level security;

-- ----------------------------------------------------------------------------
-- Configuração fiscal da loja (dados públicos para a equipe autorizada).
-- ----------------------------------------------------------------------------
create table if not exists public.fiscal_settings (
  org_id uuid primary key references public.organizations(id) on delete cascade,
  environment text not null default 'homologacao' check (environment in ('homologacao', 'producao')),
  uf text not null default 'PE',
  model smallint not null default 65 check (model = 65),
  series integer not null default 1 check (series >= 1),
  next_number bigint not null default 1 check (next_number >= 1),
  auto_emit boolean not null default false,
  emission_enabled boolean not null default false,
  cnpj text,
  ie text,
  im text,
  cnae text,
  crt smallint not null default 1 check (crt in (1, 2, 3, 4)),
  company_name text,
  trade_name text,
  address jsonb not null default '{}'::jsonb,
  certificate_subject text,
  certificate_valid_until date,
  certificate_checked_at timestamptz,
  last_status jsonb,
  last_status_at timestamptz,
  printer_name text,
  print_copies integer not null default 1 check (print_copies between 1 and 3),
  updated_by uuid references public.staff(id) on delete set null,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create table if not exists public.fiscal_devices (
  id uuid primary key default gen_random_uuid(),
  org_id uuid not null references public.organizations(id) on delete cascade,
  name text not null,
  token_hash text not null unique,
  token_prefix text not null,
  active boolean not null default true,
  last_seen_at timestamptz,
  created_by uuid references public.staff(id) on delete set null,
  created_at timestamptz not null default now()
);

create index if not exists fiscal_devices_org_idx on public.fiscal_devices (org_id, active);

-- ----------------------------------------------------------------------------
-- Documentos fiscais: um por venda; cancelamento é um evento no mesmo doc.
-- ----------------------------------------------------------------------------
create table if not exists public.fiscal_documents (
  id uuid primary key default gen_random_uuid(),
  org_id uuid not null references public.organizations(id) on delete cascade,
  sale_id uuid unique references public.sales(id) on delete cascade,
  model smallint not null default 65 check (model = 65),
  series integer not null,
  number bigint not null,
  access_key text,
  status text not null default 'queued'
    check (status in ('queued', 'processing', 'authorized', 'rejected', 'cancelled', 'contingency', 'error')),
  environment text not null check (environment in ('homologacao', 'producao')),
  protocol text,
  rejection_code text,
  rejection_message text,
  xml_content text,
  qr_code text,
  qr_url text,
  issued_at timestamptz,
  authorized_at timestamptz,
  cancelled_at timestamptz,
  cancel_reason text,
  is_test boolean not null default false,
  payload jsonb not null default '{}'::jsonb,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (org_id, model, series, number)
);

create index if not exists fiscal_documents_org_status_idx on public.fiscal_documents (org_id, status, created_at desc);
create index if not exists fiscal_documents_access_key_idx on public.fiscal_documents (access_key);

-- ----------------------------------------------------------------------------
-- Fila de emissão/cancelamento/consulta processada pelo conector local.
-- ----------------------------------------------------------------------------
create table if not exists public.fiscal_queue (
  id bigint generated always as identity primary key,
  org_id uuid not null references public.organizations(id) on delete cascade,
  document_id uuid not null references public.fiscal_documents(id) on delete cascade,
  operation text not null check (operation in ('emit', 'cancel', 'status', 'reprint')),
  status text not null default 'queued' check (status in ('queued', 'processing', 'done', 'error')),
  attempts integer not null default 0 check (attempts >= 0),
  max_attempts integer not null default 10 check (max_attempts between 1 and 50),
  next_attempt_at timestamptz not null default now(),
  locked_at timestamptz,
  locked_by text,
  last_error text,
  result jsonb,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create index if not exists fiscal_queue_pending_idx
  on public.fiscal_queue (org_id, status, next_attempt_at);
create unique index if not exists fiscal_queue_active_uniq
  on public.fiscal_queue (document_id, operation)
  where status in ('queued', 'processing');

-- ----------------------------------------------------------------------------
-- Impressão térmica (comprovante e DANFE NFC-e) pela fila do conector.
-- ----------------------------------------------------------------------------
create table if not exists public.print_jobs (
  id bigint generated always as identity primary key,
  org_id uuid not null references public.organizations(id) on delete cascade,
  sale_id uuid references public.sales(id) on delete cascade,
  document_id uuid references public.fiscal_documents(id) on delete set null,
  kind text not null check (kind in ('receipt', 'danfe')),
  payload jsonb not null default '{}'::jsonb,
  status text not null default 'queued' check (status in ('queued', 'processing', 'done', 'error')),
  attempts integer not null default 0,
  last_error text,
  locked_at timestamptz,
  locked_by text,
  created_by uuid references public.staff(id) on delete set null,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create index if not exists print_jobs_pending_idx on public.print_jobs (org_id, status, created_at);

-- ----------------------------------------------------------------------------
-- Triggers
-- ----------------------------------------------------------------------------
drop trigger if exists fiscal_settings_updated_at on public.fiscal_settings;
create trigger fiscal_settings_updated_at before update on public.fiscal_settings
  for each row execute function public.set_updated_at();

drop trigger if exists fiscal_documents_updated_at on public.fiscal_documents;
create trigger fiscal_documents_updated_at before update on public.fiscal_documents
  for each row execute function public.set_updated_at();

drop trigger if exists fiscal_queue_updated_at on public.fiscal_queue;
create trigger fiscal_queue_updated_at before update on public.fiscal_queue
  for each row execute function public.set_updated_at();

drop trigger if exists print_jobs_updated_at on public.print_jobs;
create trigger print_jobs_updated_at before update on public.print_jobs
  for each row execute function public.set_updated_at();

drop trigger if exists fiscal_documents_audit on public.fiscal_documents;
create trigger fiscal_documents_audit
  after insert or update or delete on public.fiscal_documents
  for each row execute function public.audit_trigger_fn();

-- ----------------------------------------------------------------------------
-- Internos
-- ----------------------------------------------------------------------------
create or replace function private.device_org(p_token text)
returns uuid
language sql
stable
security definer
set search_path = public, private, pg_temp
as $$
  select d.org_id
    from public.fiscal_devices d
   where d.active
     and d.token_hash = encode(sha256(convert_to(coalesce(p_token, ''), 'UTF8')), 'hex')
   limit 1;
$$;

create or replace function private.ensure_fiscal_settings(p_org uuid)
returns public.fiscal_settings
language plpgsql
security definer
set search_path = public, private, pg_temp
as $$
declare
  v_settings public.fiscal_settings%rowtype;
begin
  insert into public.fiscal_settings (
    org_id, cnpj, ie, im, crt, company_name, trade_name, address
  )
  select o.id, o.cnpj, o.ie, o.im, o.crt, o.legal_name, o.trade_name, o.address
    from public.organizations o
   where o.id = p_org
  on conflict (org_id) do nothing;

  select * into v_settings from public.fiscal_settings where org_id = p_org;
  return v_settings;
end;
$$;

create or replace function private.allocate_fiscal_number(p_org uuid)
returns bigint
language plpgsql
security definer
set search_path = public, private, pg_temp
as $$
declare
  v_number bigint;
begin
  update public.fiscal_settings
     set next_number = next_number + 1
   where org_id = p_org
   returning next_number - 1 into v_number;

  if v_number is null then
    raise exception 'FISCAL_SETTINGS_NOT_FOUND' using errcode = 'P0001';
  end if;

  return v_number;
end;
$$;

create or replace function public.fiscal_missing_fields(p_settings public.fiscal_settings)
returns text[]
language sql
immutable
as $$
  select array_remove(array[
    case when coalesce(p_settings.cnpj, '') = '' then 'CNPJ' end,
    case when coalesce(p_settings.ie, '') = '' then 'Inscrição Estadual' end,
    case when coalesce(p_settings.company_name, '') = '' then 'Razão social' end,
    case when coalesce(p_settings.address ->> 'street', '') = '' then 'Logradouro' end,
    case when coalesce(p_settings.address ->> 'number', '') = '' then 'Número' end,
    case when coalesce(p_settings.address ->> 'district', '') = '' then 'Bairro' end,
    case when coalesce(p_settings.address ->> 'city', '') = '' then 'Cidade' end,
    case when coalesce(p_settings.address ->> 'ibge_code', '') = '' then 'Código IBGE' end,
    case when coalesce(p_settings.address ->> 'cep', '') = '' then 'CEP' end
  ], null);
$$;

-- ----------------------------------------------------------------------------
-- Configuração fiscal — leitura sanitizada e gravação (owner/admin).
-- ----------------------------------------------------------------------------
create or replace function public.get_fiscal_settings()
returns jsonb
language plpgsql
security definer
set search_path = public, private, pg_temp
as $$
declare
  v_org uuid := public.current_org_id();
  v_settings public.fiscal_settings%rowtype;
  v_secret private.fiscal_secrets%rowtype;
  v_missing text[];
begin
  if v_org is null or not public.has_any_role(array['owner', 'admin', 'manager', 'fiscal']) then
    raise exception 'FORBIDDEN' using errcode = '42501';
  end if;

  v_settings := private.ensure_fiscal_settings(v_org);

  select * into v_secret from private.fiscal_secrets where org_id = v_org;
  v_missing := public.fiscal_missing_fields(v_settings);

  return jsonb_build_object(
    'environment', v_settings.environment,
    'uf', v_settings.uf,
    'model', v_settings.model,
    'series', v_settings.series,
    'next_number', v_settings.next_number,
    'auto_emit', v_settings.auto_emit,
    'emission_enabled', v_settings.emission_enabled,
    'cnpj', v_settings.cnpj,
    'ie', v_settings.ie,
    'im', v_settings.im,
    'cnae', v_settings.cnae,
    'crt', v_settings.crt,
    'company_name', v_settings.company_name,
    'trade_name', v_settings.trade_name,
    'address', v_settings.address,
    'certificate_subject', v_settings.certificate_subject,
    'certificate_valid_until', v_settings.certificate_valid_until,
    'certificate_checked_at', v_settings.certificate_checked_at,
    'last_status', v_settings.last_status,
    'last_status_at', v_settings.last_status_at,
    'printer_name', v_settings.printer_name,
    'print_copies', v_settings.print_copies,
    'csc_id', v_secret.csc_id,
    'has_csc', coalesce(v_secret.csc_secret, '') <> '',
    'missing_fields', to_jsonb(v_missing),
    'configured', coalesce(array_length(v_missing, 1), 0) = 0
      and coalesce(v_secret.csc_secret, '') <> ''
  );
end;
$$;

create or replace function public.update_fiscal_settings(p jsonb)
returns jsonb
language plpgsql
security definer
set search_path = public, private, pg_temp
as $$
declare
  v_org uuid := public.current_org_id();
  v_staff uuid;
  v_environment text := coalesce(nullif(p ->> 'environment', ''), 'homologacao');
  v_address jsonb := coalesce(p -> 'address', '{}'::jsonb);
  v_cnpj text := public.only_digits(p ->> 'cnpj');
  v_csc_secret text := nullif(btrim(coalesce(p ->> 'csc_secret', '')), '');
  v_csc_id text := nullif(btrim(coalesce(p ->> 'csc_id', '')), '');
  v_emission boolean := coalesce((p ->> 'emission_enabled')::boolean, false);
  v_series integer;
begin
  if v_org is null or not public.has_any_role(array['owner', 'admin']) then
    raise exception 'FORBIDDEN' using errcode = '42501';
  end if;

  if v_environment not in ('homologacao', 'producao') then
    raise exception 'INVALID_ENVIRONMENT' using errcode = '22023';
  end if;

  if v_cnpj is not null and length(v_cnpj) <> 14 then
    raise exception 'INVALID_CNPJ' using errcode = '22023';
  end if;

  if v_emission and v_csc_secret is null and not exists (
    select 1 from private.fiscal_secrets s where s.org_id = v_org and coalesce(s.csc_secret, '') <> ''
  ) then
    raise exception 'CSC_REQUIRED' using errcode = '22023';
  end if;

  if v_emission and coalesce(p ->> 'ie', '') = '' then
    raise exception 'IE_REQUIRED' using errcode = '22023';
  end if;

  select s.id into v_staff from public.staff s where s.user_id = auth.uid() and s.active limit 1;

  perform private.ensure_fiscal_settings(v_org);

  v_series := greatest(
    1,
    coalesce(
      (p ->> 'series')::integer,
      (select fs.series from public.fiscal_settings fs where fs.org_id = v_org)
    )
  );

  if p ? 'next_number' then
    if (p ->> 'next_number')::bigint < (
      select coalesce(max(d.number), 0) + 1
        from public.fiscal_documents d
       where d.org_id = v_org and d.model = 65 and d.series = v_series
    ) then
      raise exception 'NEXT_NUMBER_TOO_LOW' using errcode = '22023';
    end if;
  end if;

  update public.fiscal_settings
     set environment = v_environment,
         uf = coalesce(nullif(upper(p ->> 'uf'), ''), 'PE'),
         series = v_series,
         next_number = greatest(1, coalesce((p ->> 'next_number')::bigint, next_number)),
         auto_emit = coalesce((p ->> 'auto_emit')::boolean, auto_emit),
         emission_enabled = v_emission,
         cnpj = v_cnpj,
         ie = nullif(btrim(coalesce(p ->> 'ie', '')), ''),
         im = nullif(btrim(coalesce(p ->> 'im', '')), ''),
         cnae = nullif(btrim(coalesce(p ->> 'cnae', '')), ''),
         crt = greatest(1, least(4, coalesce((p ->> 'crt')::smallint, crt))),
         company_name = nullif(btrim(coalesce(p ->> 'company_name', '')), ''),
         trade_name = nullif(btrim(coalesce(p ->> 'trade_name', '')), ''),
         address = case when v_address = '{}'::jsonb then address else v_address end,
         printer_name = nullif(btrim(coalesce(p ->> 'printer_name', '')), ''),
         print_copies = greatest(1, least(3, coalesce((p ->> 'print_copies')::integer, print_copies))),
         updated_by = v_staff
   where org_id = v_org;

  insert into private.fiscal_secrets (org_id, csc_id, csc_secret, updated_at)
  values (v_org, v_csc_id, v_csc_secret, now())
  on conflict (org_id) do update
    set csc_id = coalesce(excluded.csc_id, private.fiscal_secrets.csc_id),
        csc_secret = coalesce(excluded.csc_secret, private.fiscal_secrets.csc_secret),
        updated_at = now();

  -- Mantém o cadastro da empresa sincronizado com os dados fiscais.
  update public.organizations
     set legal_name = coalesce(nullif(btrim(coalesce(p ->> 'company_name', '')), ''), legal_name),
         trade_name = coalesce(nullif(btrim(coalesce(p ->> 'trade_name', '')), ''), trade_name),
         cnpj = coalesce(v_cnpj, cnpj),
         ie = coalesce(nullif(btrim(coalesce(p ->> 'ie', '')), ''), ie),
         im = coalesce(nullif(btrim(coalesce(p ->> 'im', '')), ''), im),
         crt = greatest(1, least(4, coalesce((p ->> 'crt')::smallint, crt))),
         address = case when v_address = '{}'::jsonb then address else v_address end
   where id = v_org;

  return public.get_fiscal_settings();
end;
$$;

-- ----------------------------------------------------------------------------
-- Dispositivos do conector local. O token é exibido UMA vez.
-- ----------------------------------------------------------------------------
create or replace function public.create_fiscal_device(p_name text)
returns jsonb
language plpgsql
security definer
set search_path = public, private, pg_temp
as $$
declare
  v_org uuid := public.current_org_id();
  v_staff uuid;
  v_token text;
  v_device public.fiscal_devices%rowtype;
begin
  if v_org is null or not public.has_any_role(array['owner', 'admin']) then
    raise exception 'FORBIDDEN' using errcode = '42501';
  end if;

  if coalesce(btrim(p_name), '') = '' then
    raise exception 'DEVICE_NAME_REQUIRED' using errcode = '22023';
  end if;

  select s.id into v_staff from public.staff s where s.user_id = auth.uid() and s.active limit 1;

  v_token := replace(gen_random_uuid()::text, '-', '') || replace(gen_random_uuid()::text, '-', '');

  insert into public.fiscal_devices (org_id, name, token_hash, token_prefix, created_by)
  values (
    v_org,
    btrim(p_name),
    encode(sha256(convert_to(v_token, 'UTF8')), 'hex'),
    left(v_token, 8),
    v_staff
  ) returning * into v_device;

  perform private.ensure_fiscal_settings(v_org);

  return jsonb_build_object(
    'id', v_device.id,
    'name', v_device.name,
    'token', v_token,
    'token_prefix', v_device.token_prefix,
    'created_at', v_device.created_at
  );
end;
$$;

create or replace function public.list_fiscal_devices()
returns jsonb
language sql
stable
security definer
set search_path = public, private, pg_temp
as $$
  select coalesce(jsonb_agg(jsonb_build_object(
    'id', d.id,
    'name', d.name,
    'token_prefix', d.token_prefix,
    'active', d.active,
    'last_seen_at', d.last_seen_at,
    'created_at', d.created_at
  ) order by d.created_at desc), '[]'::jsonb)
  from public.fiscal_devices d
  where d.org_id = public.current_org_id()
    and public.has_any_role(array['owner', 'admin']);
$$;

create or replace function public.revoke_fiscal_device(p_id uuid)
returns void
language plpgsql
security definer
set search_path = public, private, pg_temp
as $$
begin
  if not public.has_any_role(array['owner', 'admin']) then
    raise exception 'FORBIDDEN' using errcode = '42501';
  end if;

  update public.fiscal_devices
     set active = false
   where id = p_id and org_id = public.current_org_id();
end;
$$;

-- ----------------------------------------------------------------------------
-- Enfileiramento de documentos fiscais
-- ----------------------------------------------------------------------------
create or replace function public.enqueue_fiscal_document(p_sale_id uuid, p_is_test boolean default false)
returns jsonb
language plpgsql
security definer
set search_path = public, private, pg_temp
as $$
declare
  v_org uuid := public.current_org_id();
  v_sale public.sales%rowtype;
  v_settings public.fiscal_settings%rowtype;
  v_existing public.fiscal_documents%rowtype;
  v_doc public.fiscal_documents%rowtype;
  v_missing text[];
  v_number bigint;
  v_payload jsonb;
begin
  if v_org is null or not public.has_any_role(array['owner', 'admin', 'manager', 'fiscal']) then
    raise exception 'FORBIDDEN' using errcode = '42501';
  end if;

  select * into v_sale from public.sales where id = p_sale_id and org_id = v_org;
  if not found or v_sale.status <> 'completed' then
    raise exception 'SALE_NOT_FOUND_OR_CANCELLED' using errcode = 'P0001';
  end if;

  select * into v_existing from public.fiscal_documents where sale_id = p_sale_id;
  if found then
    return jsonb_build_object(
      'document_id', v_existing.id,
      'number', v_existing.number,
      'series', v_existing.series,
      'status', v_existing.status,
      'existing', true
    );
  end if;

  v_settings := private.ensure_fiscal_settings(v_org);
  v_missing := public.fiscal_missing_fields(v_settings);

  if coalesce(array_length(v_missing, 1), 0) > 0 then
    raise exception 'FISCAL_NOT_CONFIGURED:%', array_to_string(v_missing, ', ') using errcode = 'P0001';
  end if;

  if not v_settings.emission_enabled then
    raise exception 'FISCAL_EMISSION_DISABLED' using errcode = 'P0001';
  end if;

  select jsonb_build_object(
    'sale', jsonb_build_object(
      'id', v_sale.id,
      'number', v_sale.number,
      'created_at', v_sale.created_at,
      'subtotal', v_sale.subtotal,
      'item_discount', v_sale.item_discount,
      'discount', v_sale.discount,
      'total', v_sale.total,
      'change_amount', v_sale.change_amount,
      'customer_name', v_sale.customer_name,
      'customer_document', v_sale.customer_document,
      'notes', v_sale.notes
    ),
    'customer', (
      select jsonb_build_object(
        'name', c.name,
        'document', c.cpf_cnpj,
        'email', c.email,
        'phone', c.whatsapp
      ) from public.customers c where c.id = v_sale.customer_id
    ),
    'items', coalesce((
      select jsonb_agg(jsonb_build_object(
        'product_id', si.product_id,
        'product_name', si.product_name,
        'barcode', si.barcode,
        'internal_code', si.internal_code,
        'quantity', si.quantity,
        'unit_price', si.unit_price,
        'discount', si.discount,
        'total', si.total,
        'unit_cost', si.unit_cost,
        'ncm', si.ncm,
        'cfop', si.cfop,
        'csosn', si.csosn,
        'origin', si.origin,
        'unit', si.unit
      ) order by si.id) from public.sale_items si where si.sale_id = v_sale.id
    ), '[]'::jsonb),
    'payments', coalesce((
      select jsonb_agg(jsonb_build_object(
        'method', p.method,
        'amount', p.amount,
        'tendered', p.tendered,
        'change_amount', p.change_amount,
        'installments', p.installments
      ) order by p.created_at) from public.payments p where p.sale_id = v_sale.id
    ), '[]'::jsonb)
  ) into v_payload;

  v_number := private.allocate_fiscal_number(v_org);

  insert into public.fiscal_documents (
    org_id, sale_id, model, series, number, status, environment, is_test, payload
  ) values (
    v_org, v_sale.id, 65, v_settings.series, v_number, 'queued', v_settings.environment, p_is_test, v_payload
  ) returning * into v_doc;

  insert into public.fiscal_queue (org_id, document_id, operation)
  values (v_org, v_doc.id, 'emit');

  update public.sales set fiscal_status = 'pending' where id = v_sale.id;

  return jsonb_build_object(
    'document_id', v_doc.id,
    'number', v_doc.number,
    'series', v_doc.series,
    'status', v_doc.status,
    'environment', v_doc.environment,
    'existing', false
  );
end;
$$;

create or replace function public.retry_fiscal_document(p_document_id uuid)
returns jsonb
language plpgsql
security definer
set search_path = public, private, pg_temp
as $$
declare
  v_org uuid := public.current_org_id();
  v_doc public.fiscal_documents%rowtype;
begin
  if v_org is null or not public.has_any_role(array['owner', 'admin', 'manager', 'fiscal']) then
    raise exception 'FORBIDDEN' using errcode = '42501';
  end if;

  select * into v_doc from public.fiscal_documents
   where id = p_document_id and org_id = v_org
   for update;

  if not found then
    raise exception 'DOCUMENT_NOT_FOUND' using errcode = 'P0001';
  end if;

  if v_doc.status = 'authorized' then
    raise exception 'DOCUMENT_ALREADY_AUTHORIZED' using errcode = 'P0001';
  end if;

  if exists (
    select 1 from public.fiscal_queue
     where document_id = v_doc.id and status in ('queued', 'processing')
  ) then
    raise exception 'JOB_ALREADY_QUEUED' using errcode = 'P0001';
  end if;

  update public.fiscal_documents
     set status = 'queued', rejection_code = null, rejection_message = null
   where id = v_doc.id;

  insert into public.fiscal_queue (org_id, document_id, operation)
  values (v_org, v_doc.id, 'emit');

  update public.sales set fiscal_status = 'pending' where id = v_doc.sale_id;

  return jsonb_build_object('document_id', v_doc.id, 'status', 'queued');
end;
$$;

create or replace function public.cancel_fiscal_document(p_document_id uuid, p_reason text)
returns jsonb
language plpgsql
security definer
set search_path = public, private, pg_temp
as $$
declare
  v_org uuid := public.current_org_id();
  v_doc public.fiscal_documents%rowtype;
begin
  if v_org is null or not public.has_any_role(array['owner', 'admin', 'manager', 'fiscal']) then
    raise exception 'FORBIDDEN' using errcode = '42501';
  end if;

  if length(btrim(coalesce(p_reason, ''))) < 15 then
    raise exception 'CANCEL_REASON_TOO_SHORT' using errcode = '22023';
  end if;

  select * into v_doc from public.fiscal_documents
   where id = p_document_id and org_id = v_org
   for update;

  if not found then
    raise exception 'DOCUMENT_NOT_FOUND' using errcode = 'P0001';
  end if;

  if v_doc.status <> 'authorized' then
    raise exception 'DOCUMENT_NOT_AUTHORIZED' using errcode = 'P0001';
  end if;

  insert into public.fiscal_queue (org_id, document_id, operation)
  values (v_org, v_doc.id, 'cancel');

  update public.fiscal_documents
     set cancel_reason = btrim(p_reason)
   where id = v_doc.id;

  return jsonb_build_object('document_id', v_doc.id, 'status', 'cancel_queued');
end;
$$;

create or replace function public.fiscal_dashboard()
returns jsonb
language plpgsql
security definer
set search_path = public, private, pg_temp
as $$
declare
  v_org uuid := public.current_org_id();
  v_settings public.fiscal_settings%rowtype;
  v_missing text[];
begin
  if v_org is null or not public.has_any_role(array['owner', 'admin', 'manager', 'fiscal']) then
    raise exception 'FORBIDDEN' using errcode = '42501';
  end if;

  v_settings := private.ensure_fiscal_settings(v_org);
  v_missing := public.fiscal_missing_fields(v_settings);

  return jsonb_build_object(
    'configured', coalesce(array_length(v_missing, 1), 0) = 0
      and exists (select 1 from private.fiscal_secrets s where s.org_id = v_org and coalesce(s.csc_secret, '') <> ''),
    'emission_enabled', v_settings.emission_enabled,
    'environment', v_settings.environment,
    'missing_fields', to_jsonb(v_missing),
    'documents', coalesce((
      select jsonb_object_agg(status, total)
        from (
          select status, count(*)::int as total
            from public.fiscal_documents
           where org_id = v_org
           group by status
        ) x
    ), '{}'::jsonb),
    'queue', coalesce((
      select jsonb_object_agg(status, total)
        from (
          select status, count(*)::int as total
            from public.fiscal_queue
           where org_id = v_org
           group by status
        ) x
    ), '{}'::jsonb),
    'devices_online', (
      select count(*)::int from public.fiscal_devices
       where org_id = v_org and active and last_seen_at > now() - interval '3 minutes'
    ),
    'last_status', v_settings.last_status,
    'last_status_at', v_settings.last_status_at
  );
end;
$$;

-- ----------------------------------------------------------------------------
-- Claim/completion jobs — autenticados pelo token do dispositivo.
-- ----------------------------------------------------------------------------
create or replace function public.fiscal_connector_info(p_token text)
returns jsonb
language plpgsql
security definer
set search_path = public, private, pg_temp
as $$
declare
  v_org uuid := private.device_org(p_token);
  v_settings public.fiscal_settings%rowtype;
  v_secret private.fiscal_secrets%rowtype;
begin
  if v_org is null then
    raise exception 'INVALID_DEVICE_TOKEN' using errcode = '42501';
  end if;

  v_settings := private.ensure_fiscal_settings(v_org);
  select * into v_secret from private.fiscal_secrets where org_id = v_org;

  return jsonb_build_object(
    'org_id', v_org,
    'company', jsonb_build_object(
      'legal_name', v_settings.company_name,
      'trade_name', v_settings.trade_name,
      'cnpj', v_settings.cnpj,
      'ie', v_settings.ie,
      'im', v_settings.im,
      'cnae', v_settings.cnae,
      'crt', v_settings.crt,
      'phone', (select o.phone from public.organizations o where o.id = v_org),
      'address', v_settings.address
    ),
    'fiscal', jsonb_build_object(
      'environment', v_settings.environment,
      'uf', v_settings.uf,
      'model', v_settings.model,
      'series', v_settings.series,
      'csc_id', v_secret.csc_id,
      'csc_secret', v_secret.csc_secret,
      'printer_name', v_settings.printer_name,
      'print_copies', v_settings.print_copies
    ),
    'pending', (
      select count(*)::int from public.fiscal_queue
       where org_id = v_org and status = 'queued'
    ),
    'print_pending', (
      select count(*)::int from public.print_jobs
       where org_id = v_org and status = 'queued'
    )
  );
end;
$$;

create or replace function public.fiscal_claim_jobs(p_token text, p_limit integer default 5)
returns jsonb
language plpgsql
security definer
set search_path = public, private, pg_temp
as $$
declare
  v_org uuid := private.device_org(p_token);
  v_limit integer := greatest(1, least(coalesce(p_limit, 5), 20));
  v_settings public.fiscal_settings%rowtype;
  v_secret private.fiscal_secrets%rowtype;
  v_result jsonb := '[]'::jsonb;
  v_job record;
  v_doc public.fiscal_documents%rowtype;
begin
  if v_org is null then
    raise exception 'INVALID_DEVICE_TOKEN' using errcode = '42501';
  end if;

  update public.fiscal_devices
     set last_seen_at = now()
   where org_id = v_org
     and token_hash = encode(sha256(convert_to(p_token, 'UTF8')), 'hex');

  v_settings := private.ensure_fiscal_settings(v_org);
  select * into v_secret from private.fiscal_secrets where org_id = v_org;

  for v_job in
    with picked as (
      select q.id
        from public.fiscal_queue q
       where q.org_id = v_org
         and (
           (q.status = 'queued' and q.next_attempt_at <= now())
           or (q.status = 'processing' and q.locked_at < now() - interval '15 minutes')
         )
       order by q.created_at
       limit v_limit
       for update skip locked
    )
    update public.fiscal_queue q
       set status = 'processing',
           locked_at = now(),
           locked_by = left(p_token, 8),
           attempts = q.attempts + 1
      from picked
     where q.id = picked.id
     returning q.*
  loop
    select * into v_doc from public.fiscal_documents where id = v_job.document_id;

    v_result := v_result || jsonb_build_array(jsonb_build_object(
      'job_id', v_job.id,
      'operation', v_job.operation,
      'attempts', v_job.attempts,
      'document', case when v_job.document_id is null then null else jsonb_build_object(
        'id', v_doc.id,
        'sale_id', v_doc.sale_id,
        'model', v_doc.model,
        'series', v_doc.series,
        'number', v_doc.number,
        'access_key', v_doc.access_key,
        'protocol', v_doc.protocol,
        'status', v_doc.status,
        'environment', v_doc.environment,
        'issued_at', v_doc.issued_at,
        'cancel_reason', v_doc.cancel_reason,
        'payload', v_doc.payload
      ) end,
      'company', jsonb_build_object(
        'legal_name', v_settings.company_name,
        'trade_name', v_settings.trade_name,
        'cnpj', v_settings.cnpj,
        'ie', v_settings.ie,
        'im', v_settings.im,
        'cnae', v_settings.cnae,
        'crt', v_settings.crt,
        'phone', (select o.phone from public.organizations o where o.id = v_org),
        'address', v_settings.address
      ),
      'fiscal', jsonb_build_object(
        'environment', v_settings.environment,
        'uf', v_settings.uf,
        'model', v_settings.model,
        'series', v_settings.series,
        'csc_id', v_secret.csc_id,
        'csc_secret', v_secret.csc_secret,
        'printer_name', v_settings.printer_name,
        'print_copies', v_settings.print_copies
      )
    ));
  end loop;

  return v_result;
end;
$$;

create or replace function public.fiscal_complete_job(
  p_token text,
  p_job_id bigint,
  p_status text,
  p_result jsonb default '{}'::jsonb
)
returns jsonb
language plpgsql
security definer
set search_path = public, private, pg_temp
as $$
declare
  v_org uuid := private.device_org(p_token);
  v_job public.fiscal_queue%rowtype;
  v_doc public.fiscal_documents%rowtype;
  v_doc_status text;
  v_retry interval;
begin
  if v_org is null then
    raise exception 'INVALID_DEVICE_TOKEN' using errcode = '42501';
  end if;

  if p_status not in ('done', 'error') then
    raise exception 'INVALID_STATUS' using errcode = '22023';
  end if;

  select * into v_job from public.fiscal_queue
   where id = p_job_id and org_id = v_org
   for update;

  if not found then
    raise exception 'JOB_NOT_FOUND' using errcode = 'P0001';
  end if;

  select * into v_doc from public.fiscal_documents where id = v_job.document_id;

  if p_status = 'error' then
    v_retry := make_interval(secs => least(900, 30 * greatest(1, v_job.attempts)));
    update public.fiscal_queue
       set status = case when v_job.attempts >= v_job.max_attempts then 'error' else 'queued' end,
           next_attempt_at = now() + v_retry,
           locked_at = null,
           locked_by = null,
           last_error = left(coalesce(p_result ->> 'error', 'Erro desconhecido'), 2000),
           result = p_result
     where id = v_job.id;

    if v_job.operation = 'emit' then
      update public.fiscal_documents
         set status = case when v_job.attempts >= v_job.max_attempts then 'error' else 'queued' end,
             rejection_code = left(coalesce(p_result ->> 'code', ''), 20),
             rejection_message = left(coalesce(p_result ->> 'error', ''), 2000)
       where id = v_doc.id;
    end if;

    return jsonb_build_object('job_id', v_job.id, 'status', 'error', 'retry', v_job.attempts < v_job.max_attempts);
  end if;

  update public.fiscal_queue
     set status = 'done',
         locked_at = null,
         locked_by = null,
         last_error = null,
         result = p_result,
         next_attempt_at = now()
   where id = v_job.id;

  if v_job.operation = 'emit' then
    v_doc_status := coalesce(p_result ->> 'status', 'rejected');

    if v_doc_status not in ('authorized', 'rejected', 'contingency') then
      v_doc_status := 'rejected';
    end if;

    update public.fiscal_documents
       set status = v_doc_status,
           access_key = coalesce(nullif(p_result ->> 'access_key', ''), access_key),
           protocol = coalesce(nullif(p_result ->> 'protocol', ''), protocol),
           rejection_code = case when v_doc_status = 'authorized' then null else left(coalesce(p_result ->> 'code', ''), 20) end,
           rejection_message = case when v_doc_status = 'authorized' then null else left(coalesce(p_result ->> 'message', ''), 2000) end,
           xml_content = coalesce(nullif(p_result ->> 'xml', ''), xml_content),
           qr_code = coalesce(nullif(p_result ->> 'qr_code', ''), qr_code),
           qr_url = coalesce(nullif(p_result ->> 'qr_url', ''), qr_url),
           issued_at = coalesce(issued_at, now()),
           authorized_at = case when v_doc_status = 'authorized' then coalesce(authorized_at, now()) else authorized_at end
     where id = v_doc.id;

    update public.sales
       set fiscal_status = case
         when v_doc_status = 'authorized' then 'authorized'
         when v_doc_status = 'contingency' then 'contingency'
         else 'rejected'
       end
     where id = v_doc.sale_id;
  elsif v_job.operation = 'cancel' then
    update public.fiscal_documents
       set status = 'cancelled',
           cancelled_at = now(),
           cancel_reason = coalesce(nullif(p_result ->> 'reason', ''), cancel_reason)
     where id = v_doc.id;

    update public.sales set fiscal_status = 'cancelled' where id = v_doc.sale_id;
  elsif v_job.operation = 'status' then
    update public.fiscal_settings
       set last_status = p_result,
           last_status_at = now(),
           certificate_subject = coalesce(nullif(p_result ->> 'certificate_subject', ''), certificate_subject),
           certificate_valid_until = coalesce(nullif(p_result ->> 'certificate_valid_until', '')::date, certificate_valid_until),
           certificate_checked_at = now()
     where org_id = v_org;
  end if;

  return jsonb_build_object('job_id', v_job.id, 'status', 'done');
end;
$$;

-- ----------------------------------------------------------------------------
-- Impressão térmica
-- ----------------------------------------------------------------------------
create or replace function public.queue_print_job(
  p_sale_id uuid,
  p_kind text,
  p_payload jsonb default '{}'::jsonb
)
returns bigint
language plpgsql
security definer
set search_path = public, private, pg_temp
as $$
declare
  v_org uuid := public.current_org_id();
  v_staff uuid;
  v_doc uuid;
  v_id bigint;
  v_payload jsonb;
begin
  if v_org is null or not public.has_any_role(array['owner', 'admin', 'manager', 'cashier', 'fiscal']) then
    raise exception 'FORBIDDEN' using errcode = '42501';
  end if;

  if p_kind not in ('receipt', 'danfe') then
    raise exception 'INVALID_PRINT_KIND' using errcode = '22023';
  end if;

  if not exists (select 1 from public.sales where id = p_sale_id and org_id = v_org) then
    raise exception 'SALE_NOT_FOUND' using errcode = 'P0001';
  end if;

  select id into v_doc from public.fiscal_documents where sale_id = p_sale_id and org_id = v_org;
  if p_kind = 'danfe' and v_doc is null then
    raise exception 'FISCAL_DOCUMENT_NOT_FOUND' using errcode = 'P0001';
  end if;

  select s.id into v_staff from public.staff s where s.user_id = auth.uid() and s.active limit 1;

  v_payload := coalesce(p_payload, '{}'::jsonb) || jsonb_build_object(
    'company', (
      select jsonb_build_object(
        'legal_name', o.legal_name,
        'trade_name', o.trade_name,
        'cnpj', o.cnpj,
        'ie', o.ie,
        'address', o.address
      ) from public.organizations o where o.id = v_org
    ),
    'sale_payload', private.fiscal_payload(p_sale_id),
    'fiscal', (
      select jsonb_build_object(
        'id', d.id,
        'number', d.number,
        'series', d.series,
        'status', d.status,
        'access_key', d.access_key,
        'protocol', d.protocol,
        'qr_code', d.qr_code,
        'qr_url', d.qr_url
      ) from public.fiscal_documents d where d.sale_id = p_sale_id
    )
  );

  insert into public.print_jobs (org_id, sale_id, document_id, kind, payload, created_by)
  values (v_org, p_sale_id, v_doc, p_kind, v_payload, v_staff)
  returning id into v_id;

  return v_id;
end;
$$;

create or replace function public.claim_print_jobs(p_token text, p_limit integer default 5)
returns jsonb
language plpgsql
security definer
set search_path = public, private, pg_temp
as $$
declare
  v_org uuid := private.device_org(p_token);
  v_limit integer := greatest(1, least(coalesce(p_limit, 5), 20));
  v_result jsonb := '[]'::jsonb;
  v_job record;
  v_doc public.fiscal_documents%rowtype;
begin
  if v_org is null then
    raise exception 'INVALID_DEVICE_TOKEN' using errcode = '42501';
  end if;

  for v_job in
    with picked as (
      select p.id
        from public.print_jobs p
       where p.org_id = v_org
         and (
           p.status = 'queued'
           or (p.status = 'processing' and p.locked_at < now() - interval '15 minutes')
         )
       order by p.created_at
       limit v_limit
       for update skip locked
    )
    update public.print_jobs p
       set status = 'processing',
           locked_at = now(),
           locked_by = left(p_token, 8),
           attempts = p.attempts + 1
      from picked
     where p.id = picked.id
     returning p.*
  loop
    select * into v_doc from public.fiscal_documents where id = v_job.document_id;

    v_result := v_result || jsonb_build_array(jsonb_build_object(
      'job_id', v_job.id,
      'kind', v_job.kind,
      'sale_id', v_job.sale_id,
      'payload', v_job.payload,
      'document', case when v_doc.id is null then null else jsonb_build_object(
        'id', v_doc.id,
        'access_key', v_doc.access_key,
        'xml', v_doc.xml_content,
        'qr_code', v_doc.qr_code,
        'protocol', v_doc.protocol
      ) end
    ));
  end loop;

  return v_result;
end;
$$;

create or replace function public.complete_print_job(
  p_token text,
  p_job_id bigint,
  p_status text,
  p_error text default null
)
returns void
language plpgsql
security definer
set search_path = public, private, pg_temp
as $$
declare
  v_org uuid := private.device_org(p_token);
begin
  if v_org is null then
    raise exception 'INVALID_DEVICE_TOKEN' using errcode = '42501';
  end if;

  update public.print_jobs
     set status = case when p_status = 'done' then 'done' else 'error' end,
         last_error = left(p_error, 2000),
         locked_at = null,
         locked_by = null
   where id = p_job_id and org_id = v_org;
end;
$$;

-- ----------------------------------------------------------------------------
-- RLS
-- ----------------------------------------------------------------------------
alter table public.fiscal_settings enable row level security;
alter table public.fiscal_devices enable row level security;
alter table public.fiscal_documents enable row level security;
alter table public.fiscal_queue enable row level security;
alter table public.print_jobs enable row level security;

drop policy if exists fiscal_settings_select on public.fiscal_settings;
create policy fiscal_settings_select on public.fiscal_settings
  for select to authenticated
  using (org_id = public.current_org_id() and public.has_any_role(array['owner', 'admin', 'manager', 'fiscal']));

drop policy if exists fiscal_devices_select on public.fiscal_devices;
create policy fiscal_devices_select on public.fiscal_devices
  for select to authenticated
  using (org_id = public.current_org_id() and public.has_any_role(array['owner', 'admin']));

drop policy if exists fiscal_documents_select on public.fiscal_documents;
create policy fiscal_documents_select on public.fiscal_documents
  for select to authenticated
  using (org_id = public.current_org_id() and public.is_staff());

drop policy if exists fiscal_queue_select on public.fiscal_queue;
create policy fiscal_queue_select on public.fiscal_queue
  for select to authenticated
  using (org_id = public.current_org_id() and public.has_any_role(array['owner', 'admin', 'manager', 'fiscal']));

drop policy if exists print_jobs_select on public.print_jobs;
create policy print_jobs_select on public.print_jobs
  for select to authenticated
  using (org_id = public.current_org_id() and public.is_staff());

revoke all on public.fiscal_settings, public.fiscal_devices, public.fiscal_documents,
  public.fiscal_queue, public.print_jobs from anon;
revoke insert, update, delete on public.fiscal_settings, public.fiscal_devices,
  public.fiscal_documents, public.fiscal_queue, public.print_jobs from authenticated;
grant select on public.fiscal_settings, public.fiscal_devices, public.fiscal_documents,
  public.fiscal_queue, public.print_jobs to authenticated;

revoke all on function public.get_fiscal_settings() from public;
revoke all on function public.update_fiscal_settings(jsonb) from public;
revoke all on function public.create_fiscal_device(text) from public;
revoke all on function public.list_fiscal_devices() from public;
revoke all on function public.revoke_fiscal_device(uuid) from public;
revoke all on function public.enqueue_fiscal_document(uuid, boolean) from public;
revoke all on function public.retry_fiscal_document(uuid) from public;
revoke all on function public.cancel_fiscal_document(uuid, text) from public;
revoke all on function public.fiscal_dashboard() from public;
revoke all on function public.fiscal_connector_info(text) from public;
revoke all on function public.fiscal_claim_jobs(text, integer) from public;
revoke all on function public.fiscal_complete_job(text, bigint, text, jsonb) from public;
revoke all on function public.queue_print_job(uuid, text, jsonb) from public;
revoke all on function public.claim_print_jobs(text, integer) from public;
revoke all on function public.complete_print_job(text, bigint, text, text) from public;
revoke all on function private.device_org(text) from public;
revoke all on function private.ensure_fiscal_settings(uuid) from public;
revoke all on function private.allocate_fiscal_number(uuid) from public;

grant execute on function public.get_fiscal_settings() to authenticated;
grant execute on function public.update_fiscal_settings(jsonb) to authenticated;
grant execute on function public.create_fiscal_device(text) to authenticated;
grant execute on function public.list_fiscal_devices() to authenticated;
grant execute on function public.revoke_fiscal_device(uuid) to authenticated;
grant execute on function public.enqueue_fiscal_document(uuid, boolean) to authenticated;
grant execute on function public.retry_fiscal_document(uuid) to authenticated;
grant execute on function public.cancel_fiscal_document(uuid, text) to authenticated;
grant execute on function public.fiscal_dashboard() to authenticated;
grant execute on function public.fiscal_connector_info(text) to anon, authenticated;
grant execute on function public.fiscal_claim_jobs(text, integer) to anon, authenticated;
grant execute on function public.fiscal_complete_job(text, bigint, text, jsonb) to anon, authenticated;
grant execute on function public.queue_print_job(uuid, text, jsonb) to authenticated;
grant execute on function public.claim_print_jobs(text, integer) to anon, authenticated;
grant execute on function public.complete_print_job(text, bigint, text, text) to anon, authenticated;

-- >>> 20261207100500_06_sales_engine.sql
-- ============================================================================
-- PDV Eduardo e Borges — 06 · Motor de vendas
-- Preço, desconto, estoque, pagamento e idempotência são validados aqui.
-- O cliente envia apenas product_id/quantidade/desconto e as formas de
-- pagamento; nunca envia o total como verdade.
-- ============================================================================

-- ----------------------------------------------------------------------------
-- Snapshot fiscal de uma venda (usado pela fila e pela reimpressão).
-- ----------------------------------------------------------------------------
create or replace function private.fiscal_payload(p_sale_id uuid)
returns jsonb
language sql
stable
security definer
set search_path = public, private, pg_temp
as $$
  select jsonb_build_object(
    'sale', jsonb_build_object(
      'id', s.id,
      'number', s.number,
      'created_at', s.created_at,
      'subtotal', s.subtotal,
      'item_discount', s.item_discount,
      'discount', s.discount,
      'total', s.total,
      'change_amount', s.change_amount,
      'customer_name', s.customer_name,
      'customer_document', s.customer_document,
      'notes', s.notes
    ),
    'customer', (
      select jsonb_build_object(
        'name', c.name,
        'document', c.cpf_cnpj,
        'email', c.email,
        'phone', c.whatsapp
      ) from public.customers c where c.id = s.customer_id
    ),
    'items', coalesce((
      select jsonb_agg(jsonb_build_object(
        'product_id', si.product_id,
        'product_name', si.product_name,
        'barcode', si.barcode,
        'internal_code', si.internal_code,
        'quantity', si.quantity,
        'unit_price', si.unit_price,
        'discount', si.discount,
        'total', si.total,
        'unit_cost', si.unit_cost,
        'ncm', si.ncm,
        'cfop', si.cfop,
        'csosn', si.csosn,
        'origin', si.origin,
        'unit', si.unit
      ) order by si.id) from public.sale_items si where si.sale_id = s.id
    ), '[]'::jsonb),
    'payments', coalesce((
      select jsonb_agg(jsonb_build_object(
        'method', p.method,
        'amount', p.amount,
        'tendered', p.tendered,
        'change_amount', p.change_amount,
        'installments', p.installments
      ) order by p.created_at) from public.payments p where p.sale_id = s.id
    ), '[]'::jsonb)
  )
  from public.sales s
  where s.id = p_sale_id;
$$;

create or replace function private.enqueue_fiscal_for_sale(p_sale_id uuid, p_is_test boolean default false)
returns jsonb
language plpgsql
security definer
set search_path = public, private, pg_temp
as $$
declare
  v_sale public.sales%rowtype;
  v_settings public.fiscal_settings%rowtype;
  v_existing public.fiscal_documents%rowtype;
  v_doc public.fiscal_documents%rowtype;
  v_missing text[];
  v_number bigint;
begin
  select * into v_sale from public.sales where id = p_sale_id;
  if not found then
    raise exception 'SALE_NOT_FOUND' using errcode = 'P0001';
  end if;

  select * into v_existing from public.fiscal_documents where sale_id = p_sale_id;
  if found then
    return jsonb_build_object(
      'document_id', v_existing.id,
      'number', v_existing.number,
      'series', v_existing.series,
      'status', v_existing.status,
      'existing', true
    );
  end if;

  v_settings := private.ensure_fiscal_settings(v_sale.org_id);
  v_missing := public.fiscal_missing_fields(v_settings);

  if coalesce(array_length(v_missing, 1), 0) > 0 then
    raise exception 'FISCAL_NOT_CONFIGURED:%', array_to_string(v_missing, ', ') using errcode = 'P0001';
  end if;

  if not v_settings.emission_enabled then
    raise exception 'FISCAL_EMISSION_DISABLED' using errcode = 'P0001';
  end if;

  v_number := private.allocate_fiscal_number(v_sale.org_id);

  insert into public.fiscal_documents (
    org_id, sale_id, model, series, number, status, environment, is_test, payload
  ) values (
    v_sale.org_id, v_sale.id, 65, v_settings.series, v_number, 'queued',
    v_settings.environment, p_is_test, private.fiscal_payload(v_sale.id)
  ) returning * into v_doc;

  insert into public.fiscal_queue (org_id, document_id, operation)
  values (v_sale.org_id, v_doc.id, 'emit');

  update public.sales set fiscal_status = 'pending' where id = v_sale.id;

  return jsonb_build_object(
    'document_id', v_doc.id,
    'number', v_doc.number,
    'series', v_doc.series,
    'status', v_doc.status,
    'environment', v_doc.environment,
    'existing', false
  );
end;
$$;

create or replace function public.enqueue_fiscal_document(p_sale_id uuid, p_is_test boolean default false)
returns jsonb
language plpgsql
security definer
set search_path = public, private, pg_temp
as $$
begin
  if public.current_org_id() is null
     or not public.has_any_role(array['owner', 'admin', 'manager', 'fiscal', 'cashier']) then
    raise exception 'FORBIDDEN' using errcode = '42501';
  end if;

  return private.enqueue_fiscal_for_sale(p_sale_id, p_is_test);
end;
$$;

-- ----------------------------------------------------------------------------
-- Resultado padronizado de venda (cupom, tela e WhatsApp).
-- ----------------------------------------------------------------------------
create or replace function public.sale_result(p_sale_id uuid)
returns jsonb
language plpgsql
stable
security definer
set search_path = public, private, pg_temp
as $$
declare
  v_org uuid := public.current_org_id();
  v_sale public.sales%rowtype;
  v_doc public.fiscal_documents%rowtype;
begin
  select * into v_sale from public.sales where id = p_sale_id and org_id = v_org;
  if not found then
    raise exception 'SALE_NOT_FOUND' using errcode = 'P0001';
  end if;

  select * into v_doc from public.fiscal_documents where sale_id = v_sale.id;

  return jsonb_build_object(
    'id', v_sale.id,
    'number', v_sale.number,
    'data', v_sale.created_at,
    'status', v_sale.status,
    'subtotal', v_sale.subtotal,
    'item_discount', v_sale.item_discount,
    'discount', v_sale.discount,
    'total', v_sale.total,
    'forma', v_sale.payment_method,
    'cliente', v_sale.customer_name,
    'troco', v_sale.change_amount,
    'fiscal_status', v_sale.fiscal_status,
    'fiscal', case when v_doc.id is null then null else jsonb_build_object(
      'document_id', v_doc.id,
      'number', v_doc.number,
      'series', v_doc.series,
      'status', v_doc.status,
      'environment', v_doc.environment,
      'access_key', v_doc.access_key,
      'protocol', v_doc.protocol,
      'qr_code', v_doc.qr_code,
      'qr_url', v_doc.qr_url,
      'rejection_message', v_doc.rejection_message
    ) end,
    'itens', coalesce((
      select jsonb_agg(jsonb_build_object(
        'product_id', si.product_id,
        'nome', si.product_name,
        'barcode', si.barcode,
        'qtd', si.quantity,
        'preco', si.unit_price,
        'desc', si.discount,
        'total', si.total,
        'custo', si.unit_cost
      ) order by si.id)
      from public.sale_items si where si.sale_id = v_sale.id
    ), '[]'::jsonb),
    'pagamentos', coalesce((
      select jsonb_agg(jsonb_build_object(
        'method', p.method,
        'amount', p.amount,
        'tendered', p.tendered,
        'change', p.change_amount,
        'installments', p.installments
      ) order by p.created_at)
      from public.payments p where p.sale_id = v_sale.id
    ), '[]'::jsonb)
  );
end;
$$;

-- ----------------------------------------------------------------------------
-- FINALIZAR VENDA
-- ----------------------------------------------------------------------------
create or replace function public.complete_sale(
  p_idempotency_key uuid,
  p_items jsonb,
  p_payments jsonb,
  p_customer_id uuid default null,
  p_discount numeric default 0,
  p_notes text default null
)
returns jsonb
language plpgsql
security definer
set search_path = public, private, pg_temp
as $$
declare
  v_org uuid := public.current_org_id();
  v_staff public.staff%rowtype;
  v_sale public.sales%rowtype;
  v_existing public.sales%rowtype;
  v_customer public.customers%rowtype;
  v_session uuid;
  v_item jsonb;
  v_pay jsonb;
  v_product public.products%rowtype;
  v_stock numeric;
  v_qty numeric;
  v_unit numeric;
  v_item_disc numeric;
  v_line numeric;
  v_cost_total numeric;
  v_subtotal numeric := 0;
  v_item_discount numeric := 0;
  v_sale_discount numeric := greatest(0, coalesce(p_discount, 0));
  v_total numeric;
  v_allowed_discount numeric;
  v_applied numeric := 0;
  v_cash_total numeric := 0;
  v_change numeric := 0;
  v_tendered numeric;
  v_change_row numeric;
  v_method text;
  v_methods text[];
  v_count integer;
begin
  select * into v_staff from public.staff
   where user_id = auth.uid() and active
   limit 1;

  if not found then
    raise exception 'AUTH_REQUIRED' using errcode = '42501';
  end if;

  if v_staff.role not in ('owner', 'admin', 'manager', 'cashier') then
    raise exception 'FORBIDDEN' using errcode = '42501';
  end if;

  if p_idempotency_key is null then
    raise exception 'IDEMPOTENCY_KEY_REQUIRED' using errcode = '22023';
  end if;

  -- Reenvio da mesma venda (retry de rede) devolve a venda já gravada.
  select * into v_existing from public.sales
   where org_id = v_staff.org_id and idempotency_key = p_idempotency_key;

  if found then
    return public.sale_result(v_existing.id);
  end if;

  select id into v_session from public.cash_sessions
   where org_id = v_staff.org_id and status = 'open'
   order by opened_at desc
   limit 1;

  if v_session is null then
    raise exception 'CASH_CLOSED' using errcode = 'P0001';
  end if;

  if p_items is null or jsonb_typeof(p_items) <> 'array' or jsonb_array_length(p_items) = 0 then
    raise exception 'EMPTY_SALE' using errcode = '22023';
  end if;

  v_count := jsonb_array_length(p_items);
  if v_count > 200 then
    raise exception 'TOO_MANY_ITEMS' using errcode = '22023';
  end if;

  if p_payments is null or jsonb_typeof(p_payments) <> 'array' or jsonb_array_length(p_payments) = 0 then
    raise exception 'PAYMENT_REQUIRED' using errcode = '22023';
  end if;

  if v_sale_discount < 0 then
    raise exception 'INVALID_SALE_DISCOUNT' using errcode = '22023';
  end if;

  if p_customer_id is not null then
    select * into v_customer from public.customers
     where id = p_customer_id and org_id = v_staff.org_id and active;
    if not found then
      raise exception 'CUSTOMER_NOT_FOUND' using errcode = 'P0001';
    end if;
  end if;

  -- Trava os produtos em ordem determinística para evitar deadlock entre caixas.
  perform 1
     from public.products p
    where p.id in (
      select (value ->> 'product_id')::uuid
        from jsonb_array_elements(p_items)
    )
      and p.org_id = v_staff.org_id
    order by p.id
    for update;

  begin
    insert into public.sales (
      org_id, status, customer_id, customer_name, customer_document,
      staff_id, cash_session_id, idempotency_key, notes, fiscal_status
    ) values (
      v_staff.org_id, 'completed', p_customer_id, v_customer.name, v_customer.cpf_cnpj,
      v_staff.id, v_session, p_idempotency_key,
      nullif(btrim(coalesce(p_notes, '')), ''), 'not_required'
    ) returning * into v_sale;
  exception
    when unique_violation then
      select * into v_existing from public.sales
       where org_id = v_staff.org_id and idempotency_key = p_idempotency_key;
      if found then
        return public.sale_result(v_existing.id);
      end if;
      raise;
  end;

  for v_item in select * from jsonb_array_elements(p_items)
  loop
    v_qty := coalesce((v_item ->> 'quantity')::numeric, 0);
    if v_qty <= 0 then
      raise exception 'INVALID_QUANTITY' using errcode = '22023';
    end if;

    select * into v_product
      from public.products
     where id = (v_item ->> 'product_id')::uuid
       and org_id = v_staff.org_id
       and deleted_at is null;

    if not found then
      raise exception 'PRODUCT_NOT_FOUND' using errcode = 'P0001';
    end if;

    if not v_product.active then
      raise exception 'PRODUCT_INACTIVE:%', v_product.name using errcode = 'P0001';
    end if;

    select quantity into v_stock
      from public.inventory
     where product_id = v_product.id
     for update;

    if v_stock is null then
      v_stock := 0;
      insert into public.inventory (product_id, org_id, quantity)
      values (v_product.id, v_staff.org_id, 0);
    end if;

    if v_stock < v_qty then
      raise exception 'INSUFFICIENT_STOCK:%', v_product.name using errcode = 'P0001';
    end if;

    v_unit := v_product.sale_price;
    v_item_disc := greatest(0, coalesce((v_item ->> 'discount')::numeric, 0));
    v_line := round(v_unit * v_qty, 2);

    if v_item_disc > v_line then
      raise exception 'INVALID_ITEM_DISCOUNT:%', v_product.name using errcode = '22023';
    end if;

    v_line := v_line - v_item_disc;
    v_cost_total := round(v_product.cost_price * v_qty, 2);

    insert into public.sale_items (
      sale_id, product_id, product_name, barcode, internal_code,
      quantity, unit_price, discount, total, unit_cost, cost_total,
      ncm, cfop, csosn, origin, unit
    ) values (
      v_sale.id, v_product.id, v_product.name,
      (select barcode from public.product_barcodes where product_id = v_product.id order by is_primary desc limit 1),
      v_product.internal_code,
      v_qty, v_unit, v_item_disc, v_line, v_product.cost_price, v_cost_total,
      v_product.ncm, v_product.cfop, v_product.csosn, v_product.origin, v_product.unit
    );

    update public.inventory
       set quantity = v_stock - v_qty
     where product_id = v_product.id;

    insert into public.stock_movements (
      org_id, product_id, movement_type, quantity_delta, balance_after,
      unit_cost, reason, reference_type, reference_id, staff_id
    ) values (
      v_staff.org_id, v_product.id, 'venda', -v_qty, v_stock - v_qty,
      v_product.cost_price, 'Venda #' || v_sale.number, 'venda', v_sale.id, v_staff.id
    );

    v_subtotal := v_subtotal + (v_unit * v_qty);
    v_item_discount := v_item_discount + v_item_disc;
  end loop;

  v_subtotal := round(v_subtotal, 2);
  v_item_discount := round(v_item_discount, 2);

  if v_sale_discount > (v_subtotal - v_item_discount) then
    raise exception 'INVALID_SALE_DISCOUNT' using errcode = '22023';
  end if;

  v_total := round(v_subtotal - v_item_discount - v_sale_discount, 2);

  v_allowed_discount := round(v_subtotal * coalesce(v_staff.max_discount_pct, 0) / 100.0, 2);
  if (v_item_discount + v_sale_discount) > (v_allowed_discount + 0.009) then
    raise exception 'DISCOUNT_LIMIT:%', v_staff.max_discount_pct using errcode = 'P0001';
  end if;

  v_methods := array[]::text[];

  for v_pay in select * from jsonb_array_elements(p_payments)
  loop
    v_method := coalesce(nullif(btrim(v_pay ->> 'method'), ''), '');
    if v_method not in ('dinheiro', 'pix', 'debito', 'credito', 'vale', 'transferencia', 'outro') then
      raise exception 'INVALID_PAYMENT_METHOD' using errcode = '22023';
    end if;

    v_tendered := round(coalesce((v_pay ->> 'amount')::numeric, 0), 2);
    if v_tendered <= 0 then
      raise exception 'INVALID_PAYMENT_AMOUNT' using errcode = '22023';
    end if;

    if v_method = 'dinheiro' then
      v_tendered := round(coalesce(nullif(v_pay ->> 'tendered', '')::numeric, v_tendered), 2);
      if v_tendered < 0 then
        raise exception 'INVALID_TENDERED' using errcode = '22023';
      end if;
      v_change_row := greatest(0, v_tendered - round(coalesce((v_pay ->> 'amount')::numeric, 0), 2));
      v_cash_total := v_cash_total + round(coalesce((v_pay ->> 'amount')::numeric, 0), 2);
    else
      v_tendered := round(coalesce((v_pay ->> 'amount')::numeric, 0), 2);
      v_change_row := 0;
    end if;

    v_applied := v_applied + round(coalesce((v_pay ->> 'amount')::numeric, 0), 2);
    v_change := v_change + v_change_row;
    v_methods := array_append(v_methods, v_method);

    insert into public.payments (
      sale_id, method, amount, tendered, change_amount, installments,
      card_brand, authorization_code, status, metadata
    ) values (
      v_sale.id, v_method,
      round(coalesce((v_pay ->> 'amount')::numeric, 0), 2),
      v_tendered, v_change_row,
      greatest(1, least(24, coalesce((v_pay ->> 'installments')::integer, 1))),
      nullif(btrim(coalesce(v_pay ->> 'card_brand', '')), ''),
      nullif(btrim(coalesce(v_pay ->> 'authorization_code', '')), ''),
      'approved',
      coalesce(v_pay -> 'metadata', '{}'::jsonb)
    );
  end loop;

  if v_applied < (v_total - 0.005) then
    raise exception 'INSUFFICIENT_PAYMENT:%', (v_total - v_applied) using errcode = 'P0001';
  end if;

  if v_applied > (v_total + 0.005) then
    raise exception 'PAYMENT_EXCEEDS_TOTAL' using errcode = '22023';
  end if;

  v_total := round(v_total, 2);

  update public.sales
     set subtotal = v_subtotal,
         item_discount = v_item_discount,
         discount = v_sale_discount,
         total = v_total,
         payment_method = case
           when (select count(distinct t.method) from unnest(v_methods) as t(method)) = 1 then v_methods[1]
           else 'misto'
         end,
         change_amount = round(v_change, 2)
   where id = v_sale.id
   returning * into v_sale;

  if v_cash_total > 0 then
    insert into public.cash_movements (
      org_id, session_id, movement_type, amount, description, sale_id, staff_id
    ) values (
      v_staff.org_id, v_session, 'venda', v_cash_total,
      'Venda #' || v_sale.number, v_sale.id, v_staff.id
    );
  end if;

  insert into public.finance_entries (
    org_id, entry_type, amount, description, sale_id, cash_session_id, occurred_at, created_by
  ) values (
    v_staff.org_id, 'venda', v_total,
    'Venda #' || v_sale.number, v_sale.id, v_session, now(), v_staff.id
  );

  -- Emissão automática opcional: nunca bloqueia a venda.
  if coalesce((
    select fs.auto_emit
      from public.fiscal_settings fs
     where fs.org_id = v_staff.org_id
  ), false) then
    begin
      perform private.enqueue_fiscal_for_sale(v_sale.id, false);
    exception
      when others then
        insert into public.audit_log (
          org_id, actor_id, actor_email, action, table_name, record_id, new_data
        ) values (
          v_staff.org_id, auth.uid(), v_staff.email,
          'fiscal_enqueue_failed', 'sales', v_sale.id::text,
          jsonb_build_object('sale_id', v_sale.id, 'error', sqlerrm)
        );
    end;
  end if;

  return public.sale_result(v_sale.id);
end;
$$;

-- ----------------------------------------------------------------------------
-- CANCELAR VENDA (devolve estoque, estorna financeiro e caixa)
-- ----------------------------------------------------------------------------
create or replace function public.cancel_sale(p_sale_id uuid, p_reason text)
returns jsonb
language plpgsql
security definer
set search_path = public, private, pg_temp
as $$
declare
  v_org uuid := public.current_org_id();
  v_staff public.staff%rowtype;
  v_sale public.sales%rowtype;
  v_item public.sale_items%rowtype;
  v_stock numeric;
  v_cash_total numeric := 0;
  v_doc public.fiscal_documents%rowtype;
begin
  select * into v_staff from public.staff where user_id = auth.uid() and active limit 1;
  if not found or v_staff.role not in ('owner', 'admin', 'manager') then
    raise exception 'FORBIDDEN' using errcode = '42501';
  end if;

  select * into v_sale from public.sales
   where id = p_sale_id and org_id = v_org
   for update;

  if not found then
    raise exception 'SALE_NOT_FOUND' using errcode = 'P0001';
  end if;

  if v_sale.status = 'cancelled' then
    raise exception 'SALE_ALREADY_CANCELLED' using errcode = 'P0001';
  end if;

  if length(btrim(coalesce(p_reason, ''))) < 3 then
    raise exception 'CANCEL_REASON_REQUIRED' using errcode = '22023';
  end if;

  for v_item in select * from public.sale_items where sale_id = v_sale.id
  loop
    if v_item.product_id is not null and exists (
      select 1 from public.products p where p.id = v_item.product_id and p.deleted_at is null
    ) then
      select quantity into v_stock from public.inventory
       where product_id = v_item.product_id
       for update;

      if v_stock is null then
        v_stock := 0;
        insert into public.inventory (product_id, org_id, quantity)
        values (v_item.product_id, v_org, 0);
      end if;

      update public.inventory
         set quantity = v_stock + v_item.quantity
       where product_id = v_item.product_id;

      insert into public.stock_movements (
        org_id, product_id, movement_type, quantity_delta, balance_after,
        unit_cost, reason, reference_type, reference_id, staff_id
      ) values (
        v_org, v_item.product_id, 'devolucao', v_item.quantity, v_stock + v_item.quantity,
        v_item.unit_cost, 'Cancelamento venda #' || v_sale.number,
        'venda', v_sale.id, v_staff.id
      );
    end if;
  end loop;

  select coalesce(sum(amount), 0) into v_cash_total
    from public.payments
   where sale_id = v_sale.id and method = 'dinheiro';

  if v_cash_total > 0 and v_sale.cash_session_id is not null then
    insert into public.cash_movements (
      org_id, session_id, movement_type, amount, description, sale_id, staff_id
    ) values (
      v_org, v_sale.cash_session_id, 'estorno', v_cash_total,
      'Cancelamento venda #' || v_sale.number, v_sale.id, v_staff.id
    );
  end if;

  insert into public.finance_entries (
    org_id, entry_type, amount, description, sale_id, cash_session_id, occurred_at, created_by
  ) values (
    v_org, 'estorno', -v_sale.total,
    'Cancelamento venda #' || v_sale.number || ' — ' || btrim(p_reason),
    v_sale.id, v_sale.cash_session_id, now(), v_staff.id
  );

  update public.sales
     set status = 'cancelled',
         cancelled_at = now(),
         cancelled_by = v_staff.id,
         cancel_reason = btrim(p_reason)
   where id = v_sale.id;

  select * into v_doc from public.fiscal_documents where sale_id = v_sale.id;

  if v_doc.id is not null then
    if v_doc.status = 'authorized' and length(btrim(p_reason)) < 15 then
      raise exception 'FISCAL_CANCEL_REASON_TOO_SHORT' using errcode = '22023';
    end if;

    if v_doc.status = 'authorized' then
      update public.fiscal_documents
         set cancel_reason = btrim(p_reason)
       where id = v_doc.id;

      insert into public.fiscal_queue (org_id, document_id, operation)
      values (v_org, v_doc.id, 'cancel');
    elsif v_doc.status <> 'cancelled' then
      update public.fiscal_queue
         set status = 'error',
             last_error = 'Venda cancelada antes da emissão',
             locked_at = null
       where document_id = v_doc.id and status in ('queued', 'processing');

      update public.fiscal_documents
         set status = 'cancelled',
             cancelled_at = now(),
             cancel_reason = btrim(p_reason)
       where id = v_doc.id;

      update public.sales set fiscal_status = 'cancelled' where id = v_sale.id;
    end if;
  end if;

  return public.sale_result(v_sale.id);
end;
$$;

revoke all on function public.sale_result(uuid) from public;
revoke all on function public.complete_sale(uuid, jsonb, jsonb, uuid, numeric, text) from public;
revoke all on function public.cancel_sale(uuid, text) from public;
grant execute on function public.sale_result(uuid) to authenticated;
grant execute on function public.complete_sale(uuid, jsonb, jsonb, uuid, numeric, text) to authenticated;
grant execute on function public.cancel_sale(uuid, text) to authenticated;

-- >>> 20261207100600_07_cash_sessions.sql
-- ============================================================================
-- PDV Eduardo e Borges — 07 · Abertura/fechamento de caixa e sangria
-- ============================================================================

create or replace function public.cash_session_summary(p_session_id uuid)
returns jsonb
language plpgsql
stable
security definer
set search_path = public, pg_temp
as $$
declare
  v_org uuid := public.current_org_id();
  v_session public.cash_sessions%rowtype;
  v_sales numeric := 0;
  v_suprimentos numeric := 0;
  v_sangrias numeric := 0;
  v_despesas numeric := 0;
  v_estornos numeric := 0;
begin
  select * into v_session from public.cash_sessions
   where id = p_session_id and org_id = v_org;

  if not found then
    raise exception 'CASH_SESSION_NOT_FOUND' using errcode = 'P0001';
  end if;

  select
    coalesce(sum(amount) filter (where movement_type = 'venda'), 0),
    coalesce(sum(amount) filter (where movement_type = 'suprimento'), 0),
    coalesce(sum(amount) filter (where movement_type = 'sangria'), 0),
    coalesce(sum(amount) filter (where movement_type = 'despesa'), 0),
    coalesce(sum(amount) filter (where movement_type = 'estorno'), 0)
  into v_sales, v_suprimentos, v_sangrias, v_despesas, v_estornos
  from public.cash_movements
  where session_id = v_session.id;

  return jsonb_build_object(
    'id', v_session.id,
    'status', v_session.status,
    'opened_at', v_session.opened_at,
    'closed_at', v_session.closed_at,
    'opening_amount', v_session.opening_amount,
    'counted_amount', v_session.counted_amount,
    'expected_amount', coalesce(
      v_session.expected_amount,
      v_session.opening_amount + v_sales + v_suprimentos - v_sangrias - v_despesas - v_estornos
    ),
    'difference', v_session.difference,
    'notes', v_session.notes,
    'totals', jsonb_build_object(
      'sales', v_sales,
      'suprimentos', v_suprimentos,
      'sangrias', v_sangrias,
      'despesas', v_despesas,
      'estornos', v_estornos
    ),
    'movements', coalesce((
      select jsonb_agg(jsonb_build_object(
        'id', m.id,
        'type', m.movement_type,
        'amount', m.amount,
        'description', m.description,
        'sale_id', m.sale_id,
        'created_at', m.created_at
      ) order by m.created_at desc)
      from public.cash_movements m
      where m.session_id = v_session.id
    ), '[]'::jsonb)
  );
end;
$$;

create or replace function public.open_cash_session(p_opening_amount numeric default 0)
returns jsonb
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_org uuid := public.current_org_id();
  v_staff public.staff%rowtype;
  v_session public.cash_sessions%rowtype;
  v_open public.cash_sessions%rowtype;
begin
  select * into v_staff from public.staff where user_id = auth.uid() and active limit 1;
  if not found or v_staff.role not in ('owner', 'admin', 'manager', 'cashier') then
    raise exception 'FORBIDDEN' using errcode = '42501';
  end if;

  if coalesce(p_opening_amount, 0) < 0 then
    raise exception 'INVALID_OPENING_AMOUNT' using errcode = '22023';
  end if;

  select * into v_open from public.cash_sessions
   where org_id = v_org and status = 'open'
   limit 1;

  if found then
    return public.cash_session_summary(v_open.id);
  end if;

  insert into public.cash_sessions (org_id, opened_by, opening_amount)
  values (v_org, v_staff.id, round(coalesce(p_opening_amount, 0), 2))
  returning * into v_session;

  return public.cash_session_summary(v_session.id);
end;
$$;

create or replace function public.cash_movement(
  p_type text,
  p_amount numeric,
  p_description text default null
)
returns jsonb
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_org uuid := public.current_org_id();
  v_staff public.staff%rowtype;
  v_session public.cash_sessions%rowtype;
  v_expected numeric;
begin
  select * into v_staff from public.staff where user_id = auth.uid() and active limit 1;
  if not found then
    raise exception 'FORBIDDEN' using errcode = '42501';
  end if;

  if p_type not in ('suprimento', 'sangria') then
    raise exception 'INVALID_CASH_MOVEMENT' using errcode = '22023';
  end if;

  if p_type = 'sangria' and v_staff.role not in ('owner', 'admin', 'manager') then
    raise exception 'FORBIDDEN' using errcode = '42501';
  end if;

  if v_staff.role not in ('owner', 'admin', 'manager', 'cashier') then
    raise exception 'FORBIDDEN' using errcode = '42501';
  end if;

  if coalesce(p_amount, 0) <= 0 then
    raise exception 'INVALID_AMOUNT' using errcode = '22023';
  end if;

  select * into v_session from public.cash_sessions
   where org_id = v_org and status = 'open'
   order by opened_at desc
   limit 1
   for update;

  if not found then
    raise exception 'CASH_CLOSED' using errcode = 'P0001';
  end if;

  if p_type = 'sangria' then
    select v_session.opening_amount
      + coalesce(sum(case
          when movement_type in ('venda', 'suprimento') then amount
          when movement_type in ('sangria', 'despesa', 'estorno') then -amount
          else 0 end), 0)
      into v_expected
      from public.cash_movements
     where session_id = v_session.id;

    if p_amount > v_expected then
      raise exception 'INSUFFICIENT_CASH:%', v_expected using errcode = 'P0001';
    end if;
  end if;

  insert into public.cash_movements (
    org_id, session_id, movement_type, amount, description, staff_id
  ) values (
    v_org, v_session.id, p_type, round(p_amount, 2),
    nullif(btrim(coalesce(p_description, '')), ''), v_staff.id
  );

  return public.cash_session_summary(v_session.id);
end;
$$;

create or replace function public.close_cash_session(
  p_session_id uuid,
  p_counted_amount numeric,
  p_notes text default null
)
returns jsonb
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_org uuid := public.current_org_id();
  v_staff public.staff%rowtype;
  v_session public.cash_sessions%rowtype;
  v_expected numeric;
begin
  select * into v_staff from public.staff where user_id = auth.uid() and active limit 1;
  if not found or v_staff.role not in ('owner', 'admin', 'manager', 'cashier') then
    raise exception 'FORBIDDEN' using errcode = '42501';
  end if;

  if coalesce(p_counted_amount, -1) < 0 then
    raise exception 'INVALID_COUNTED_AMOUNT' using errcode = '22023';
  end if;

  select * into v_session from public.cash_sessions
   where id = p_session_id and org_id = v_org
   for update;

  if not found then
    raise exception 'CASH_SESSION_NOT_FOUND' using errcode = 'P0001';
  end if;

  if v_session.status = 'closed' then
    raise exception 'CASH_ALREADY_CLOSED' using errcode = 'P0001';
  end if;

  if v_staff.role = 'cashier' and v_session.opened_by <> v_staff.id then
    raise exception 'FORBIDDEN' using errcode = '42501';
  end if;

  select v_session.opening_amount
    + coalesce(sum(case
        when movement_type in ('venda', 'suprimento') then amount
        when movement_type in ('sangria', 'despesa', 'estorno') then -amount
        else 0 end), 0)
    into v_expected
    from public.cash_movements
   where session_id = v_session.id;

  update public.cash_sessions
     set status = 'closed',
         closed_by = v_staff.id,
         closed_at = now(),
         counted_amount = round(p_counted_amount, 2),
         expected_amount = round(v_expected, 2),
         difference = round(p_counted_amount - v_expected, 2),
         notes = nullif(btrim(coalesce(p_notes, '')), '')
   where id = v_session.id;

  return public.cash_session_summary(v_session.id);
end;
$$;

revoke all on function public.cash_session_summary(uuid) from public;
revoke all on function public.open_cash_session(numeric) from public;
revoke all on function public.cash_movement(text, numeric, text) from public;
revoke all on function public.close_cash_session(uuid, numeric, text) from public;
grant execute on function public.cash_session_summary(uuid) to authenticated;
grant execute on function public.open_cash_session(numeric) to authenticated;
grant execute on function public.cash_movement(text, numeric, text) to authenticated;
grant execute on function public.close_cash_session(uuid, numeric, text) to authenticated;

-- >>> 20261207100700_08_reports.sql
-- ============================================================================
-- PDV Eduardo e Borges — 08 · Relatórios e gráficos reais
-- As views usam security_invoker, portanto respeitam a RLS de cada tabela.
-- ============================================================================

drop view if exists public.v_daily_sales;
create view public.v_daily_sales
with (security_invoker = true)
as
select
  s.org_id,
  (s.created_at at time zone o.timezone)::date as day,
  count(*)::int as sales_count,
  coalesce(sum(s.total), 0) as revenue,
  coalesce(sum(s.item_discount + s.discount), 0) as discounts,
  coalesce(avg(s.total), 0) as ticket
from public.sales s
join public.organizations o on o.id = s.org_id
where s.status = 'completed'
group by s.org_id, (s.created_at at time zone o.timezone)::date;

drop view if exists public.v_payment_summary;
create view public.v_payment_summary
with (security_invoker = true)
as
select
  s.org_id,
  p.method,
  count(distinct p.sale_id)::int as sales_count,
  coalesce(sum(p.amount), 0) as amount
from public.payments p
join public.sales s on s.id = p.sale_id
where s.status = 'completed'
group by s.org_id, p.method;

drop view if exists public.v_top_products;
create view public.v_top_products
with (security_invoker = true)
as
select
  s.org_id,
  si.product_id,
  si.product_name,
  sum(si.quantity) as quantity,
  sum(si.total) as revenue,
  sum(si.cost_total) as cost
from public.sale_items si
join public.sales s on s.id = si.sale_id
where s.status = 'completed'
group by s.org_id, si.product_id, si.product_name;

drop view if exists public.v_stock_alerts;
create view public.v_stock_alerts
with (security_invoker = true)
as
select
  p.org_id,
  p.id as product_id,
  p.name,
  coalesce(i.quantity, 0) as quantity,
  p.min_stock,
  p.cost_price,
  p.sale_price,
  case
    when coalesce(i.quantity, 0) <= 0 then 'esgotado'
    when coalesce(i.quantity, 0) <= p.min_stock then 'baixo'
    else 'ok'
  end as status
from public.products p
left join public.inventory i on i.product_id = p.id
where p.deleted_at is null and p.active;

drop view if exists public.v_customer_stats;
create view public.v_customer_stats
with (security_invoker = true)
as
select
  c.org_id,
  c.id as customer_id,
  c.name,
  c.whatsapp,
  c.email,
  count(s.id)::int as purchases,
  coalesce(sum(s.total), 0) as total_spent,
  max(s.created_at) as last_purchase_at
from public.customers c
left join public.sales s on s.customer_id = c.id and s.status = 'completed'
where c.active
group by c.org_id, c.id, c.name, c.whatsapp, c.email;

drop view if exists public.v_finance_summary;
create view public.v_finance_summary
with (security_invoker = true)
as
select
  f.org_id,
  (f.occurred_at at time zone o.timezone)::date as day,
  coalesce(sum(case when f.amount > 0 then f.amount else 0 end), 0) as income,
  coalesce(sum(case when f.amount < 0 then -f.amount else 0 end), 0) as expenses,
  coalesce(sum(f.amount), 0) as balance
from public.finance_entries f
join public.organizations o on o.id = f.org_id
group by f.org_id, (f.occurred_at at time zone o.timezone)::date;

-- ----------------------------------------------------------------------------
-- Dashboard usado por Financeiro e Relatórios. Filtro por período no servidor.
-- ----------------------------------------------------------------------------
create or replace function public.report_dashboard(p_from date default null, p_to date default null)
returns jsonb
language plpgsql
stable
security invoker
set search_path = public, pg_temp
as $$
declare
  v_org uuid := public.current_org_id();
  v_tz text;
  v_from date := coalesce(p_from, current_date - 29);
  v_to date := coalesce(p_to, current_date);
  v_revenue numeric := 0;
  v_cost numeric := 0;
  v_items numeric := 0;
  v_sales integer := 0;
  v_discounts numeric := 0;
  v_income numeric := 0;
  v_expenses numeric := 0;
begin
  if v_org is null or not public.is_staff() then
    raise exception 'FORBIDDEN' using errcode = '42501';
  end if;

  if v_from > v_to then
    raise exception 'INVALID_PERIOD' using errcode = '22023';
  end if;

  if v_to - v_from > 366 then
    raise exception 'PERIOD_TOO_LONG' using errcode = '22023';
  end if;

  select o.timezone into v_tz from public.organizations o where o.id = v_org;
  v_tz := coalesce(v_tz, 'America/Recife');

  select
    coalesce(sum(s.total), 0),
    count(*)::int,
    coalesce(sum(s.item_discount + s.discount), 0)
  into v_revenue, v_sales, v_discounts
  from public.sales s
  where s.org_id = v_org
    and s.status = 'completed'
    and (s.created_at at time zone v_tz)::date between v_from and v_to;

  select
    coalesce(sum(si.cost_total), 0),
    coalesce(sum(si.quantity), 0)
  into v_cost, v_items
  from public.sale_items si
  join public.sales s on s.id = si.sale_id
  where s.org_id = v_org
    and s.status = 'completed'
    and (s.created_at at time zone v_tz)::date between v_from and v_to;

  select
    coalesce(sum(case when f.amount > 0 then f.amount else 0 end), 0),
    coalesce(sum(case when f.amount < 0 then -f.amount else 0 end), 0)
  into v_income, v_expenses
  from public.finance_entries f
  where f.org_id = v_org
    and (f.occurred_at at time zone v_tz)::date between v_from and v_to;

  return jsonb_build_object(
    'period', jsonb_build_object('from', v_from, 'to', v_to),
    'totals', jsonb_build_object(
      'revenue', v_revenue,
      'cost', v_cost,
      'profit', v_revenue - v_cost,
      'ticket', case when v_sales > 0 then round(v_revenue / v_sales, 2) else 0 end,
      'sales_count', v_sales,
      'items_sold', v_items,
      'discounts', v_discounts,
      'income', v_income,
      'expenses', v_expenses,
      'balance', v_income - v_expenses
    ),
    'daily', coalesce((
      select jsonb_agg(jsonb_build_object(
        'label', to_char(x.day, 'DD/MM'),
        'date', x.day,
        'value', x.revenue,
        'sales', x.sales_count
      ) order by x.day)
      from (
        select
          (s.created_at at time zone v_tz)::date as day,
          sum(s.total) as revenue,
          count(*)::int as sales_count
        from public.sales s
        where s.org_id = v_org
          and s.status = 'completed'
          and (s.created_at at time zone v_tz)::date between v_from and v_to
        group by 1
      ) x
    ), '[]'::jsonb),
    'payments', coalesce((
      select jsonb_agg(jsonb_build_object(
        'label', x.method,
        'value', x.amount,
        'sales', x.sales_count
      ) order by x.amount desc)
      from (
        select p.method, sum(p.amount) as amount, count(distinct p.sale_id)::int as sales_count
        from public.payments p
        join public.sales s on s.id = p.sale_id
        where s.org_id = v_org
          and s.status = 'completed'
          and (s.created_at at time zone v_tz)::date between v_from and v_to
        group by p.method
      ) x
    ), '[]'::jsonb),
    'top_products', coalesce((
      select jsonb_agg(jsonb_build_object(
        'label', x.product_name,
        'value', x.quantity,
        'revenue', x.revenue
      ) order by x.quantity desc)
      from (
        select si.product_name, sum(si.quantity) as quantity, sum(si.total) as revenue
        from public.sale_items si
        join public.sales s on s.id = si.sale_id
        where s.org_id = v_org
          and s.status = 'completed'
          and (s.created_at at time zone v_tz)::date between v_from and v_to
        group by si.product_name
        order by sum(si.quantity) desc
        limit 10
      ) x
    ), '[]'::jsonb),
    'monthly', coalesce((
      select jsonb_agg(jsonb_build_object(
        'label', x.label,
        'value', x.revenue,
        'sales', x.sales_count
      ) order by x.month_start)
      from (
        select
          min(date_trunc('month', s.created_at at time zone v_tz)) as month_start,
          to_char(date_trunc('month', s.created_at at time zone v_tz), 'MM/YYYY') as label,
          sum(s.total) as revenue,
          count(*)::int as sales_count
        from public.sales s
        where s.org_id = v_org
          and s.status = 'completed'
          and (s.created_at at time zone v_tz)::date between v_from and v_to
        group by date_trunc('month', s.created_at at time zone v_tz)
      ) x
    ), '[]'::jsonb),
    'expenses', coalesce((
      select jsonb_agg(jsonb_build_object(
        'id', x.id,
        'description', x.description,
        'amount', x.amount,
        'status', x.status,
        'expense_date', x.expense_date,
        'category', x.category,
        'payment_method', x.payment_method
      ) order by x.expense_date desc)
      from (
        select e.id, e.description, e.amount, e.status, e.expense_date,
               coalesce(ec.name, 'Outros') as category, e.payment_method
        from public.expenses e
        left join public.expense_categories ec on ec.id = e.category_id
        where e.org_id = v_org
          and e.expense_date between v_from and v_to
        order by e.expense_date desc
        limit 100
      ) x
    ), '[]'::jsonb),
    'stock', (
      select jsonb_build_object(
        'items', coalesce(sum(i.quantity), 0),
        'invested', coalesce(sum(p.cost_price * i.quantity), 0),
        'potential', coalesce(sum(p.sale_price * i.quantity), 0),
        'low', count(*) filter (where i.quantity > 0 and i.quantity <= p.min_stock),
        'zero', count(*) filter (where i.quantity <= 0)
      )
      from public.products p
      join public.inventory i on i.product_id = p.id
      where p.org_id = v_org and p.deleted_at is null and p.active
    )
  );
end;
$$;

revoke all on public.v_daily_sales, public.v_payment_summary, public.v_top_products,
  public.v_stock_alerts, public.v_customer_stats, public.v_finance_summary from anon;
grant select on public.v_daily_sales, public.v_payment_summary, public.v_top_products,
  public.v_stock_alerts, public.v_customer_stats, public.v_finance_summary to authenticated;

revoke all on function public.report_dashboard(date, date) from public;
grant execute on function public.report_dashboard(date, date) to authenticated;

-- >>> 20261207100800_09_sefaz_status.sql
-- ============================================================================
-- PDV Eduardo e Borges — 09 · Consulta de status da SEFAZ
-- Job de diagnóstico sem documento fiscal associado.
-- ============================================================================

alter table public.fiscal_queue alter column document_id drop not null;

create unique index if not exists fiscal_queue_status_active_uniq
  on public.fiscal_queue (org_id)
  where operation = 'status' and status in ('queued', 'processing');

create or replace function public.request_fiscal_status()
returns bigint
language plpgsql
security definer
set search_path = public, private, pg_temp
as $$
declare
  v_org uuid := public.current_org_id();
  v_id bigint;
begin
  if v_org is null or not public.has_any_role(array['owner', 'admin', 'manager', 'fiscal']) then
    raise exception 'FORBIDDEN' using errcode = '42501';
  end if;

  if exists (
    select 1 from public.fiscal_queue
     where org_id = v_org
       and operation = 'status'
       and status in ('queued', 'processing')
  ) then
    raise exception 'JOB_ALREADY_QUEUED' using errcode = 'P0001';
  end if;

  insert into public.fiscal_queue (org_id, document_id, operation)
  values (v_org, null, 'status')
  returning id into v_id;

  return v_id;
end;
$$;

revoke all on function public.request_fiscal_status() from public;
grant execute on function public.request_fiscal_status() to authenticated;

-- >>> patch: 202612070001_security_integrity.sql
-- ============================================================================
-- Patch de segurança/integridade — aplicar DEPOIS das migrations 01..09.
-- Não altera as migrations originais. Corrige:
--   1. enfileiramento fiscal de venda de outra empresa;
--   2. dinheiro recebido menor que o valor aplicado;
--   3. saída de caixa duplicada ao regravar despesa paga;
--   4. estorno de despesa deixando receita indevida;
--   5. rejeição de cancelamento fiscal marcada como cancelamento aceito.
-- ============================================================================

-- 1. O helper privado só pode enfileirar venda da empresa do funcionário.
create or replace function private.enqueue_fiscal_for_sale(p_sale_id uuid, p_is_test boolean default false)
returns jsonb
language plpgsql
security definer
set search_path = public, private, pg_temp
as $$
declare
  v_sale public.sales%rowtype;
  v_settings public.fiscal_settings%rowtype;
  v_existing public.fiscal_documents%rowtype;
  v_doc public.fiscal_documents%rowtype;
  v_missing text[];
  v_number bigint;
begin
  select * into v_sale from public.sales where id = p_sale_id;
  if not found then
    raise exception 'SALE_NOT_FOUND' using errcode = 'P0001';
  end if;

  if public.current_org_id() is not null
     and v_sale.org_id <> public.current_org_id() then
    raise exception 'FORBIDDEN' using errcode = '42501';
  end if;

  select * into v_existing from public.fiscal_documents where sale_id = p_sale_id;
  if found then
    return jsonb_build_object(
      'document_id', v_existing.id,
      'number', v_existing.number,
      'series', v_existing.series,
      'status', v_existing.status,
      'existing', true
    );
  end if;

  v_settings := private.ensure_fiscal_settings(v_sale.org_id);
  v_missing := public.fiscal_missing_fields(v_settings);

  if coalesce(array_length(v_missing, 1), 0) > 0 then
    raise exception 'FISCAL_NOT_CONFIGURED:%', array_to_string(v_missing, ', ') using errcode = 'P0001';
  end if;

  if not v_settings.emission_enabled then
    raise exception 'FISCAL_EMISSION_DISABLED' using errcode = 'P0001';
  end if;

  v_number := private.allocate_fiscal_number(v_sale.org_id);

  insert into public.fiscal_documents (
    org_id, sale_id, model, series, number, status, environment, is_test, payload
  ) values (
    v_sale.org_id, v_sale.id, 65, v_settings.series, v_number, 'queued',
    v_settings.environment, p_is_test, private.fiscal_payload(v_sale.id)
  ) returning * into v_doc;

  insert into public.fiscal_queue (org_id, document_id, operation)
  values (v_sale.org_id, v_doc.id, 'emit');

  update public.sales set fiscal_status = 'pending' where id = v_sale.id;

  return jsonb_build_object(
    'document_id', v_doc.id,
    'number', v_doc.number,
    'series', v_doc.series,
    'status', v_doc.status,
    'environment', v_doc.environment,
    'existing', false
  );
end;
$$;

-- 2. Dinheiro: o valor recebido precisa cobrir o valor aplicado na venda.
create or replace function public.validate_cash_tendered()
returns trigger
language plpgsql
set search_path = public, pg_temp
as $$
begin
  if new.method = 'dinheiro' and new.tendered < new.amount then
    raise exception 'TENDERED_BELOW_AMOUNT' using errcode = '22023';
  end if;
  return new;
end;
$$;

drop trigger if exists payments_validate_cash on public.payments;
create trigger payments_validate_cash
  before insert on public.payments
  for each row execute function public.validate_cash_tendered();

-- 3. Uma despesa paga em dinheiro só pode ter uma saída de caixa.
create unique index if not exists cash_movements_expense_despesa_uniq
  on public.cash_movements (expense_id)
  where expense_id is not null and movement_type = 'despesa';

create unique index if not exists cash_movements_expense_estorno_uniq
  on public.cash_movements (expense_id)
  where expense_id is not null and movement_type = 'estorno';

create or replace function public.sync_expense_cash_movement()
returns trigger
language plpgsql
security definer
set search_path = public, pg_temp
as $$
begin
  if new.movement_type = 'despesa' and new.expense_id is not null then
    update public.cash_movements
       set amount = new.amount,
           description = new.description,
           staff_id = new.staff_id
     where expense_id = new.expense_id
       and movement_type = 'despesa';
    if found then
      return null; -- já existe: atualiza em vez de duplicar
    end if;
  end if;
  return new;
end;
$$;

drop trigger if exists cash_movements_sync_expense on public.cash_movements;
create trigger cash_movements_sync_expense
  before insert on public.cash_movements
  for each row execute function public.sync_expense_cash_movement();

-- 4. Cancelamento de despesa: preserva o histórico e deixa o efeito líquido zero.
create or replace function public.cancel_expense(p_id uuid)
returns void
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_org uuid := public.current_org_id();
  v_expense public.expenses%rowtype;
  v_staff uuid;
begin
  if v_org is null or not public.has_any_role(array['owner', 'admin', 'manager', 'finance']) then
    raise exception 'FORBIDDEN' using errcode = '42501';
  end if;

  select * into v_expense from public.expenses
   where id = p_id and org_id = v_org
   for update;

  if not found then
    raise exception 'EXPENSE_NOT_FOUND' using errcode = 'P0001';
  end if;

  if v_expense.status = 'cancelled' then
    return;
  end if;

  select s.id into v_staff from public.staff s
   where s.user_id = auth.uid() and s.active limit 1;

  if v_expense.status = 'paid' then
    insert into public.finance_entries (
      org_id, entry_type, amount, description, expense_id, created_by
    )
    select
      v_org, 'estorno', v_expense.amount,
      'Estorno de despesa: ' || v_expense.description,
      v_expense.id, v_staff
    where not exists (
      select 1 from public.finance_entries
       where expense_id = v_expense.id and entry_type = 'estorno'
    );

    if v_expense.payment_method = 'dinheiro' then
      insert into public.cash_movements (
        org_id, session_id, movement_type, amount, description, expense_id, staff_id
      )
      select
        v_org, cs.id, 'estorno', v_expense.amount,
        'Estorno de despesa: ' || v_expense.description,
        v_expense.id, v_staff
      from public.cash_sessions cs
      where cs.org_id = v_org
        and cs.status = 'open'
        and exists (
          select 1 from public.cash_movements cm
           where cm.expense_id = v_expense.id and cm.movement_type = 'despesa'
        )
        and not exists (
          select 1 from public.cash_movements cm
           where cm.expense_id = v_expense.id and cm.movement_type = 'estorno'
        )
      order by cs.opened_at desc
      limit 1;
    end if;
  end if;

  update public.expenses
     set status = 'cancelled'
   where id = v_expense.id;
end;
$$;

-- 5. Cancelamento fiscal: só conclui como cancelado se a SEFAZ aceitou.
create or replace function public.fiscal_complete_job(
  p_token text,
  p_job_id bigint,
  p_status text,
  p_result jsonb default '{}'::jsonb
)
returns jsonb
language plpgsql
security definer
set search_path = public, private, pg_temp
as $$
declare
  v_org uuid := private.device_org(p_token);
  v_job public.fiscal_queue%rowtype;
  v_doc public.fiscal_documents%rowtype;
  v_doc_status text;
  v_retry interval;
begin
  if v_org is null then
    raise exception 'INVALID_DEVICE_TOKEN' using errcode = '42501';
  end if;

  if p_status not in ('done', 'error') then
    raise exception 'INVALID_STATUS' using errcode = '22023';
  end if;

  select * into v_job from public.fiscal_queue
   where id = p_job_id and org_id = v_org
   for update;

  if not found then
    raise exception 'JOB_NOT_FOUND' using errcode = 'P0001';
  end if;

  select * into v_doc from public.fiscal_documents where id = v_job.document_id;

  if p_status = 'error' then
    v_retry := make_interval(secs => least(900, 30 * greatest(1, v_job.attempts)));
    update public.fiscal_queue
       set status = case when v_job.attempts >= v_job.max_attempts then 'error' else 'queued' end,
           next_attempt_at = now() + v_retry,
           locked_at = null,
           locked_by = null,
           last_error = left(coalesce(p_result ->> 'error', 'Erro desconhecido'), 2000),
           result = p_result
     where id = v_job.id;

    if v_job.operation = 'emit' then
      update public.fiscal_documents
         set status = case when v_job.attempts >= v_job.max_attempts then 'error' else 'queued' end,
             rejection_code = left(coalesce(p_result ->> 'code', ''), 20),
             rejection_message = left(coalesce(p_result ->> 'error', ''), 2000)
       where id = v_doc.id;
    end if;

    return jsonb_build_object('job_id', v_job.id, 'status', 'error', 'retry', v_job.attempts < v_job.max_attempts);
  end if;

  update public.fiscal_queue
     set status = 'done',
         locked_at = null,
         locked_by = null,
         last_error = null,
         result = p_result,
         next_attempt_at = now()
   where id = v_job.id;

  if v_job.operation = 'emit' then
    v_doc_status := coalesce(p_result ->> 'status', 'rejected');

    if v_doc_status not in ('authorized', 'rejected', 'contingency') then
      v_doc_status := 'rejected';
    end if;

    update public.fiscal_documents
       set status = v_doc_status,
           access_key = coalesce(nullif(p_result ->> 'access_key', ''), access_key),
           protocol = coalesce(nullif(p_result ->> 'protocol', ''), protocol),
           rejection_code = case when v_doc_status = 'authorized' then null else left(coalesce(p_result ->> 'code', ''), 20) end,
           rejection_message = case when v_doc_status = 'authorized' then null else left(coalesce(p_result ->> 'message', ''), 2000) end,
           xml_content = coalesce(nullif(p_result ->> 'xml', ''), xml_content),
           qr_code = coalesce(nullif(p_result ->> 'qr_code', ''), qr_code),
           qr_url = coalesce(nullif(p_result ->> 'qr_url', ''), qr_url),
           issued_at = coalesce(issued_at, now()),
           authorized_at = case when v_doc_status = 'authorized' then coalesce(authorized_at, now()) else authorized_at end
     where id = v_doc.id;

    update public.sales
       set fiscal_status = case
         when v_doc_status = 'authorized' then 'authorized'
         when v_doc_status = 'contingency' then 'contingency'
         else 'rejected'
       end
     where id = v_doc.sale_id;
  elsif v_job.operation = 'cancel' then
    if coalesce(p_result ->> 'status', '') = 'cancelled' then
      update public.fiscal_documents
         set status = 'cancelled',
             cancelled_at = now(),
             cancel_reason = coalesce(nullif(p_result ->> 'reason', ''), cancel_reason)
       where id = v_doc.id;

      update public.sales set fiscal_status = 'cancelled' where id = v_doc.sale_id;
    else
      -- SEFAZ não aceitou o evento: a NFC-e continua autorizada.
      update public.fiscal_documents
         set status = 'authorized',
             rejection_code = left(coalesce(p_result ->> 'code', ''), 20),
             rejection_message = left(coalesce(p_result ->> 'message', 'Cancelamento não autorizado'), 2000)
       where id = v_doc.id;

      update public.sales set fiscal_status = 'authorized' where id = v_doc.sale_id;
    end if;
  elsif v_job.operation = 'status' then
    update public.fiscal_settings
       set last_status = p_result,
           last_status_at = now(),
           certificate_subject = coalesce(nullif(p_result ->> 'certificate_subject', ''), certificate_subject),
           certificate_valid_until = coalesce(nullif(p_result ->> 'certificate_valid_until', '')::date, certificate_valid_until),
           certificate_checked_at = now()
     where org_id = v_org;
  end if;

  return jsonb_build_object('job_id', v_job.id, 'status', 'done');
end;
$$;

commit;
