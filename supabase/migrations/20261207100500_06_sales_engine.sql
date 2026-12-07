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
