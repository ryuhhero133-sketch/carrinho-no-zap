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
