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
