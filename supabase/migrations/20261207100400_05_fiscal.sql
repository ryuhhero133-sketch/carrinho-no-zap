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
