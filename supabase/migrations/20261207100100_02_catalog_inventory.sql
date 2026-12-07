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
