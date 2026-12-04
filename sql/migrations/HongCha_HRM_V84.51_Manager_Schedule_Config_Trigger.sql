-- HongCha HRM V84.51 - Manager duoc luu mau ca / mau lich tuan / cai dat dang ky ca
--
-- Hien trang (loi thuc te): "Khong the luu mau tuan: FORBIDDEN_OWNER_CONFIGURATION"
--
--   4 TRIGGER (khong phai RPC) chan Manager:
--     trg_owner_shift_templates      -> shift_templates
--     trg_owner_weekly_shift_plan    -> weekly_shift_plan_items
--     trg_owner_registration_rules   -> shift_registration_recurring_rules
--        => guard_owner_schedule_configuration() raise FORBIDDEN_OWNER_CONFIGURATION
--
--     trg_owner_registration_windows -> shift_registration_windows
--        => guard_registration_window_write() raise FORBIDDEN_OWNER_REGISTRATION_SETTINGS
--
--   Hai trigger nay chi cho role='owner', du:
--     * RPC save_shift_template / save_weekly_shift_plan / generate_weekly_schedule_from_plan
--       / save_shift_registration_settings (V84.50) da cho Manager;
--     * trigger enforce_manager_business_permission (V84.31) da cho Manager co
--       schedule_manage tren dung 4 bang tren.
--   => Manager di qua RPC + qua enforce, roi bi guard chan o buoc cuoi.
--
-- Sua:
--   Cho phep Manager co quyen schedule_manage ghi tren DUNG chi nhanh cua minh
--   (store_id cua dong du lieu phai trung profiles.store_id cua Manager).
--   Owner giu nguyen. Cron/he thong (auth.uid() is null) giu nguyen.
--   Nhan vien tu mo cua so dang ky (app.hr_registration_auto_open = on) giu nguyen.
--
-- Khong doi du lieu, khong doi bang, khong doi trigger, khong doi chu ky ham.
-- Chay sau: V84.31, V84.50.

BEGIN;

DO $preflight$
DECLARE
  v_src text;
BEGIN
  IF to_regprocedure('public.current_user_has_manager_permission(text)') IS NULL THEN
    RAISE EXCEPTION 'REQUIRED_FUNCTION_MISSING: current_user_has_manager_permission';
  END IF;

  SELECT p.prosrc INTO v_src
  FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
  WHERE n.nspname = 'public' AND p.proname = 'guard_owner_schedule_configuration';
  IF v_src IS NULL OR position('FORBIDDEN_OWNER_CONFIGURATION' in v_src) = 0 THEN
    RAISE EXCEPTION 'UNEXPECTED_FUNCTION_BODY: guard_owner_schedule_configuration da thay doi, dung lai';
  END IF;

  SELECT p.prosrc INTO v_src
  FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
  WHERE n.nspname = 'public' AND p.proname = 'guard_registration_window_write';
  IF v_src IS NULL OR position('FORBIDDEN_OWNER_REGISTRATION_SETTINGS' in v_src) = 0 THEN
    RAISE EXCEPTION 'UNEXPECTED_FUNCTION_BODY: guard_registration_window_write da thay doi, dung lai';
  END IF;

  IF NOT EXISTS (SELECT 1 FROM pg_trigger WHERE tgname = 'trg_owner_shift_templates' AND NOT tgisinternal)
     OR NOT EXISTS (SELECT 1 FROM pg_trigger WHERE tgname = 'trg_owner_weekly_shift_plan' AND NOT tgisinternal)
     OR NOT EXISTS (SELECT 1 FROM pg_trigger WHERE tgname = 'trg_owner_registration_rules' AND NOT tgisinternal)
     OR NOT EXISTS (SELECT 1 FROM pg_trigger WHERE tgname = 'trg_owner_registration_windows' AND NOT tgisinternal) THEN
    RAISE EXCEPTION 'REQUIRED_TRIGGER_MISSING';
  END IF;
END;
$preflight$;


-- ---------------------------------------------------------------------------
-- 1) guard_owner_schedule_configuration — them nhanh Manager + schedule_manage
-- ---------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.guard_owner_schedule_configuration() RETURNS trigger
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'public'
    AS $function$
declare
  v_uid uuid := auth.uid();
  v_store_id uuid;
  v_role text;
begin
  if v_uid is null then
    if tg_op = 'DELETE' then return old; end if;
    return new;
  end if;

  v_store_id := coalesce(new.store_id, old.store_id);

  select p.role::text
    into v_role
  from public.profiles p
  where p.id = v_uid
    and p.employment_status = 'active'
    and p.store_id = v_store_id;

  if v_role = 'owner' then
    if tg_op = 'DELETE' then return old; end if;
    return new;
  end if;

  -- V84.51: Manager co quyen quan ly lich duoc cau hinh mau ca / mau lich tuan /
  -- gio dang ky ca cho chinh chi nhanh cua minh.
  if v_role = 'manager'
     and public.current_user_has_manager_permission('schedule_manage') then
    if tg_op = 'DELETE' then return old; end if;
    return new;
  end if;

  raise exception 'FORBIDDEN_OWNER_CONFIGURATION';
end;
$function$;

-- ---------------------------------------------------------------------------
-- 2) guard_registration_window_write — them nhanh Manager + schedule_manage
-- ---------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.guard_registration_window_write() RETURNS trigger
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'public'
    AS $function$
declare
  v_uid uuid := auth.uid();
  v_auto_open text := current_setting('app.hr_registration_auto_open', true);
  v_store_id uuid;
  v_role text;
begin
  if v_uid is null then
    if tg_op = 'DELETE' then return old; end if;
    return new;
  end if;

  v_store_id := coalesce(new.store_id, old.store_id);

  select p.role::text
    into v_role
  from public.profiles p
  where p.id = v_uid
    and p.employment_status = 'active'
    and p.store_id = v_store_id;

  if v_role = 'owner' then
    if tg_op = 'DELETE' then return old; end if;
    return new;
  end if;

  -- V84.51: Manager co quyen quan ly lich duoc mo/dong cua so dang ky ca.
  if v_role = 'manager'
     and public.current_user_has_manager_permission('schedule_manage') then
    if tg_op = 'DELETE' then return old; end if;
    return new;
  end if;

  if v_auto_open = 'on'
     and exists (
       select 1 from public.profiles p
       where p.id = v_uid and p.role = 'employee'
         and p.employment_status = 'active'
         and p.store_id = v_store_id
     )
     and tg_op <> 'DELETE'
     and new.status = 'open' then
    return new;
  end if;

  raise exception 'FORBIDDEN_OWNER_REGISTRATION_SETTINGS';
end;
$function$;

COMMIT;

-- ---------------------------------------------------------------------------
-- KIEM TRA SAU KHI CHAY: ca 2 dong phai co da_ap_dung = true
-- ---------------------------------------------------------------------------
select p.proname,
       position('current_user_has_manager_permission' in coalesce(p.prosrc,'')) > 0
       and position('schedule_manage' in coalesce(p.prosrc,'')) > 0 as da_ap_dung
from pg_proc p join pg_namespace n on n.oid = p.pronamespace
where n.nspname = 'public'
  and p.proname in ('guard_owner_schedule_configuration','guard_registration_window_write')
order by p.proname;

