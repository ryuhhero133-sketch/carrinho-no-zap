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
