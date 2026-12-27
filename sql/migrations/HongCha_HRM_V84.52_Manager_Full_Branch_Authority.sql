-- HongCha HRM V84.52 - Manager TOAN QUYEN trong chi nhanh minh
--
-- Mo hinh quyen (chot 30/10/2026):
--   Tang 1 - Chu phan mem (Owner): tao/xoa chi nhanh, cap Manager, xem moi chi nhanh,
--            chuyen nhan vien giua chi nhanh, doi vai tro.
--   Tang 2 - Manager chi nhanh: TOAN QUYEN trong chi nhanh minh, ke ca tao/tinh/chot/tra
--            ky luong, dat don gia, sua STK, duyet yeu cau sua ho so.
--   Tang 3 - Nhan vien: chi du lieu cua minh.
--
-- Thay doi:
--   1) Them khoa quyen thu 13: payroll_manage
--   2) Mac dinh BAT HET 13 khoa cho moi chi nhanh
--   3) owner_save_manager_permissions_v2: whitelist them payroll_manage
--   4) owner_get_manager_permissions: bo mac dinh bat het
--   5) Go chan Owner-only cho 14 ham nghiep vu (patch TAI CHO bang pg_get_functiondef)
--
-- CACH PATCH (V84.52 rev 2): KHONG doi ca cau lenh `if ... then ... end if;`
--   ma chi thay DIEU KIEN ROLE ben trong, vi du:
--     v_role <> 'owner'                 -> not (v_role='owner' or (v_role='manager' and has_perm))
--     public.my_role() <> 'owner'       -> not (public.my_role()='owner' or ...)
--     public.is_owner()                 -> (public.is_owner() or ...)
--     public.is_store_owner(...)        -> (public.is_store_owner(...) or ...)
--     p.role = 'owner'::public.user_role-> (p.role='owner' usr or (p.role='manager' usr and ...))
--   => khong phu thuoc cach viet khoang trang / xuong dong cua than ham.
--
--   Ham nao khong khop mau nao: chi RAISE NOTICE va bo qua (KHONG abort), cuoi file co
--   truy van in ra guard snippet cua dung ham do de xu ly tiep.
--
-- VAN CHI OWNER: create_branch, owner_save_manager_permissions_v2,
--   owner_get_manager_permissions, owner_set_manager_branches, transfer_employee_branch.
--
-- Khong doi du lieu nghiep vu. Chay sau V84.31 / V84.34 / V84.50 / V84.51.

BEGIN;

DO $preflight$
DECLARE
  v_n integer;
BEGIN
  IF to_regprocedure('public.current_user_has_manager_permission(text)') IS NULL
     OR to_regprocedure('public.my_role()') IS NULL THEN
    RAISE EXCEPTION 'REQUIRED_FUNCTION_MISSING';
  END IF;
  IF to_regclass('public.manager_permissions') IS NULL THEN
    RAISE EXCEPTION 'REQUIRED_TABLE_MISSING: manager_permissions';
  END IF;
  SELECT count(*) INTO v_n
  FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
  WHERE n.nspname = 'public'
    AND p.proname IN ('owner_create_payroll_period','owner_calculate_payroll','owner_set_payroll_status',
                      'owner_add_payroll_adjustment','owner_review_payroll_adjustment_guarded',
                      'owner_assign_queued_payroll_advances','owner_generate_payroll_penalties',
                      'owner_set_employee_salary','owner_get_employee_bank_details',
                      'owner_save_employee_bank_details','close_shift_registration_window',
                      'owner_review_employee_profile_change',
                      'owner_save_manager_permissions_v2','owner_get_manager_permissions');
  IF v_n < 12 THEN
    RAISE EXCEPTION 'REQUIRED_FUNCTION_MISSING: chi tim thay % / 14 ham', v_n;
  END IF;
END;
$preflight$;

-- ---------------------------------------------------------------------------
-- 1) Khoa quyen thu 13: payroll_manage — mac dinh BAT cho moi chi nhanh
-- ---------------------------------------------------------------------------
INSERT INTO public.manager_permissions (store_id, permission_key, enabled)
SELECT s.id, k.key, true
FROM public.stores s
CROSS JOIN (VALUES
  ('attendance_process'),('schedule_manage'),('shift_registration'),('leave_manage'),
  ('employee_basic'),('employee_create'),('employee_edit'),('device_manage'),
  ('payroll_adjust'),('branch_gps'),('audit_view'),('payroll_view'),('payroll_manage')
) AS k(key)
ON CONFLICT (store_id, permission_key)
DO UPDATE SET enabled = true, updated_at = now();

-- ---------------------------------------------------------------------------
-- 2) Whitelist 13 khoa + bo mac dinh bat het
-- ---------------------------------------------------------------------------
DO $patchperm$
DECLARE
  v_def text;
  v_new text;
BEGIN
  SELECT pg_get_functiondef(p.oid) INTO v_def
  FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
  WHERE n.nspname = 'public' AND p.proname = 'owner_save_manager_permissions_v2';
  IF v_def IS NULL THEN
    RAISE NOTICE 'BO QUA (khong co ham): owner_save_manager_permissions_v2';
  ELSIF position('payroll_manage' in v_def) = 0 THEN
    v_new := regexp_replace(v_def, $re$'payroll_view'(\s*\))$re$,
                           $rp$'payroll_view',
         'payroll_manage'\1$rp$);
    IF v_new = v_def THEN
      RAISE NOTICE 'KHONG KHOP MAU whitelist: owner_save_manager_permissions_v2';
    ELSE
      EXECUTE v_new;
      RAISE NOTICE 'DA SUA: owner_save_manager_permissions_v2 (whitelist)';
    END IF;
  END IF;

  SELECT pg_get_functiondef(p.oid) INTO v_def
  FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
  WHERE n.nspname = 'public' AND p.proname = 'owner_get_manager_permissions';
  IF v_def IS NULL THEN
    RAISE NOTICE 'BO QUA (khong co ham): owner_get_manager_permissions';
  ELSIF position('payroll_manage' in v_def) = 0 THEN
    v_new := replace(v_def, '(''employee_create'', false)', '(''employee_create'', true)');
    v_new := regexp_replace(v_new, $re$\('payroll_view',\s*(true|false)\)$re$,
                            $rp$('payroll_view', true),
      ('payroll_manage', true)$rp$);
    IF v_new = v_def THEN
      RAISE NOTICE 'KHONG KHOP MAU mac dinh: owner_get_manager_permissions';
    ELSE
      EXECUTE v_new;
      RAISE NOTICE 'DA SUA: owner_get_manager_permissions (mac dinh)';
    END IF;
  END IF;
END;
$patchperm$;


-- ---------------------------------------------------------------------------
-- 3) Go chan Owner-only — thay DIEN KIEN ROLE trong than ham dang chay
--    (khong phu thuoc cach viet khoang trang; ham nao khong khop -> NOTICE)
-- ---------------------------------------------------------------------------
DO $patch$
DECLARE
  v_def text;
  v_new text;
  v_rec record;
  v_p text;
  v_rep_role text;
  v_rep_myrole text;
  v_rep_isowner text;
  v_rep_storeowner text;
  v_rep_roletext text;
  v_rep_prole text;
  v_rep_where text;
  v_rep_salary text;
BEGIN
  FOR v_rec IN
    SELECT * FROM (VALUES
      ('owner_create_payroll_period',              'payroll_manage'),
      ('owner_calculate_payroll',                  'payroll_manage'),
      ('owner_set_payroll_status',                 'payroll_manage'),
      ('owner_add_payroll_adjustment',             'payroll_adjust'),
      ('close_shift_registration_window',          'schedule_manage'),
      ('owner_review_payroll_adjustment_guarded',  'payroll_adjust'),
      ('owner_assign_queued_payroll_advances',     'payroll_adjust'),
      ('owner_generate_payroll_penalties',         'payroll_adjust'),
      ('owner_get_employee_bank_details',          'payroll_view'),
      ('owner_save_employee_bank_details',         'employee_edit'),
      ('owner_set_employee_salary',                'employee_edit'),
      ('owner_prepare_payroll_bonuses_v1',         'payroll_manage'),
      ('owner_assign_standalone_payroll_adjustments','payroll_adjust'),
      ('owner_review_employee_profile_change',     'employee_edit')
    ) AS t(fn, perm)
  LOOP
    v_def := NULL;
    SELECT pg_get_functiondef(p.oid) INTO v_def
    FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
    WHERE n.nspname = 'public' AND p.proname = v_rec.fn;

    IF v_def IS NULL THEN
      RAISE NOTICE 'BO QUA (khong co ham): %', v_rec.fn;
      CONTINUE;
    END IF;
    IF position('current_user_has_manager_permission' in v_def) > 0 THEN
      RAISE NOTICE 'DA AP DUNG TU TRUOC: %', v_rec.fn;
      CONTINUE;
    END IF;

    v_p := v_rec.perm;
    v_rep_role := format('not (v_role=''owner'' or (v_role=''manager'' and public.current_user_has_manager_permission(''%s'')))', v_p);
    v_rep_myrole := format('not (public.my_role()=''owner'' or (public.my_role()=''manager'' and public.current_user_has_manager_permission(''%s'')))', v_p);
    v_rep_isowner := format('(public.is_owner() or public.current_user_has_manager_permission(''%s''))', v_p);
    v_rep_storeowner := format('(public.is_store_owner(\1) or (public.current_user_has_manager_permission(''%s'') and exists(select 1 from public.profiles me where me.id=auth.uid() and me.store_id=\1)))', v_p);
    v_rep_roletext := format('(role::text=''owner'' or (role::text=''manager'' and public.current_user_has_manager_permission(''%s'')))', v_p);
    v_rep_prole := format('(p.role = ''owner''::public.user_role or (p.role = ''manager''::public.user_role and public.current_user_has_manager_permission(''%s'')))', v_p);
    v_rep_where := format('where id=auth.uid() and employment_status=''active'' and (role=''owner'' or (role=''manager'' and public.current_user_has_manager_permission(''%s'')))', v_p);

    v_new := v_def;
    v_new := regexp_replace(v_new, 'v_role\s*(?:<>|!=)\s*''owner''', v_rep_role);
    v_new := regexp_replace(v_new, 'v_role\s+is\s+distinct\s+from\s+''owner''', v_rep_role);
    v_new := regexp_replace(v_new, 'v_role\s+not\s+in\s*\(\s*''owner''\s*\)', v_rep_role);
    v_new := regexp_replace(v_new, 'public\.my_role\(\)\s*(?:<>|!=)\s*''owner''', v_rep_myrole);
    v_new := regexp_replace(v_new, 'public\.is_owner\(\)', v_rep_isowner);
    v_new := regexp_replace(v_new, 'public\.is_store_owner\(([^()]*)\)', v_rep_storeowner);
    v_new := regexp_replace(v_new, 'role::text\s*=\s*''owner''', v_rep_roletext);
    v_new := regexp_replace(v_new, 'where\s+id\s*=\s*auth\.uid\(\)\s+and\s+role\s*=\s*''owner''\s+and\s+employment_status\s*=\s*''active''', v_rep_where);
    v_new := regexp_replace(v_new, 'p\.role\s*=\s*''owner''::public\.user_role', v_rep_prole);

    -- rieng owner_set_employee_salary: Manager chi duoc doi don gia NV cung chi nhanh
    IF v_rec.fn = 'owner_set_employee_salary' THEN
      v_rep_salary := 'select store_id into v_store from public.profiles where id=p_employee_id and role=''employee''; ' ||
        'if public.my_role()=''manager'' and v_store is not null and v_store is distinct from ' ||
        '(select store_id from public.profiles where id=auth.uid()) then raise exception ''FORBIDDEN''; end if;';
      v_new := regexp_replace(v_new,
        'select\s+store_id\s+into\s+v_store\s+from\s+public\.profiles\s+where\s+id=p_employee_id\s+and\s+role=''employee'';',
        v_rep_salary);
    END IF;

    IF v_new = v_def THEN
      RAISE NOTICE 'KHONG KHOP MAU (bo qua): %', v_rec.fn;
      CONTINUE;
    END IF;

    EXECUTE v_new;
    RAISE NOTICE 'DA SUA: % -> %', v_rec.fn, v_p;
  END LOOP;
END;
$patch$;


COMMIT;

-- ---------------------------------------------------------------------------
-- KIEM TRA SAU KHI CHAY
--   1) 14 ham nghiep vu: da_ap_dung = true | 5 ham nha cung cap: false
--   2) Ham nao da_ap_dung = false -> in guard_snippet de xu ly tiep
--   3) Moi chi nhanh: so_quyen_bat = 13
-- ---------------------------------------------------------------------------
select p.proname,
       position('current_user_has_manager_permission' in coalesce(p.prosrc,'')) > 0 as da_ap_dung
from pg_proc p join pg_namespace n on n.oid = p.pronamespace
where n.nspname = 'public'
  and p.proname in ('owner_create_payroll_period','owner_calculate_payroll','owner_set_payroll_status',
                    'owner_add_payroll_adjustment','owner_review_payroll_adjustment_guarded',
                    'owner_assign_queued_payroll_advances','owner_generate_payroll_penalties',
                    'owner_set_employee_salary','owner_get_employee_bank_details',
                    'owner_save_employee_bank_details','close_shift_registration_window',
                    'owner_review_employee_profile_change',
                    'owner_prepare_payroll_bonuses_v1','owner_assign_standalone_payroll_adjustments',
                    'owner_save_manager_permissions_v2','owner_get_manager_permissions',
                    'create_branch','owner_set_manager_branches','transfer_employee_branch')
order by p.proname;

-- Ham CHUA sua duoc (da_ap_dung = false) -> xem guard_snippet, gui lai de viet tiep
select p.proname,
       substring(p.prosrc from greatest(1, position('owner' in p.prosrc) - 160) for 320) as guard_snippet
from pg_proc p join pg_namespace n on n.oid = p.pronamespace
where n.nspname = 'public'
  and p.proname in ('owner_create_payroll_period','owner_calculate_payroll','owner_set_payroll_status',
                    'owner_add_payroll_adjustment','owner_review_payroll_adjustment_guarded',
                    'owner_assign_queued_payroll_advances','owner_generate_payroll_penalties',
                    'owner_set_employee_salary','owner_get_employee_bank_details',
                    'owner_save_employee_bank_details','close_shift_registration_window',
                    'owner_review_employee_profile_change',
                    'owner_prepare_payroll_bonuses_v1','owner_assign_standalone_payroll_adjustments')
  and position('current_user_has_manager_permission' in coalesce(p.prosrc,'')) = 0
order by p.proname;

select s.name as store_name,
       count(*) filter (where mp.enabled) as so_quyen_bat,
       count(*) as tong_so_quyen
from public.stores s
left join public.manager_permissions mp on mp.store_id = s.id
group by s.name
order by s.name;

