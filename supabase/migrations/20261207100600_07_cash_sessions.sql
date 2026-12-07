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
