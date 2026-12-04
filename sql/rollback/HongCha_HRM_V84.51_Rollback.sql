-- HongCha HRM - ROLLBACK V84.51
-- Khoi phuc 2 ham guard ve ban chi-Owner (nhu truoc V84.51).
-- Khong doi du lieu, khong doi trigger.

BEGIN;

CREATE OR REPLACE FUNCTION public.guard_owner_schedule_configuration() RETURNS trigger
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'public'
    AS $function$
declare
  v_uid uuid := auth.uid();
  v_store_id uuid;
begin
  if v_uid is null then
    if tg_op = 'DELETE' then return old; end if;
    return new;
  end if;

  v_store_id := coalesce(new.store_id, old.store_id);
  if exists (
    select 1 from public.profiles p
    where p.id = v_uid
      and p.role = 'owner'
      and p.employment_status = 'active'
      and p.store_id = v_store_id
  ) then
    if tg_op = 'DELETE' then return old; end if;
    return new;
  end if;

  raise exception 'FORBIDDEN_OWNER_CONFIGURATION';
end;
$function$;

CREATE OR REPLACE FUNCTION public.guard_registration_window_write() RETURNS trigger
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'public'
    AS $function$
declare
  v_uid uuid := auth.uid();
  v_auto_open text := current_setting('app.hr_registration_auto_open', true);
begin
  if v_uid is null then
    if tg_op = 'DELETE' then return old; end if;
    return new;
  end if;

  if exists (
    select 1 from public.profiles p
    where p.id = v_uid
      and p.role = 'owner'
      and p.employment_status = 'active'
      and p.store_id = coalesce(new.store_id, old.store_id)
  ) then
    if tg_op = 'DELETE' then return old; end if;
    return new;
  end if;

  if v_auto_open = 'on'
     and exists (
       select 1 from public.profiles p
       where p.id = v_uid and p.role = 'employee'
         and p.employment_status = 'active'
         and p.store_id = coalesce(new.store_id, old.store_id)
     )
     and tg_op <> 'DELETE'
     and new.status = 'open' then
    return new;
  end if;

  raise exception 'FORBIDDEN_OWNER_REGISTRATION_SETTINGS';
end;
$function$;

COMMIT;

-- Sau rollback: dong duoi day phai co da_ap_dung = false
select p.proname,
       position('current_user_has_manager_permission' in coalesce(p.prosrc,'')) > 0 as da_ap_dung
from pg_proc p join pg_namespace n on n.oid = p.pronamespace
where n.nspname = 'public'
  and p.proname in ('guard_owner_schedule_configuration','guard_registration_window_write')
order by p.proname;
