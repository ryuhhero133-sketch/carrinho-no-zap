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
