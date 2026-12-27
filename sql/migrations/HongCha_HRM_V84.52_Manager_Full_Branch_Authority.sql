-- HongCha HRM V84.52 - Manager TOAN QUYEN trong chi nhanh minh
--
-- Mo hinh quyen (chot 30/10/2026):
--   Tang 1 - Chu phan mem (Owner): tao/xoa chi nhanh, cap Manager, xem moi chi nhanh,
--            chuyen nhan vien giua chi nhanh.
--   Tang 2 - Manager chi nhanh: TOAN QUYEN trong chi nhanh minh, ke ca tao/tinh/chot/tra
--            ky luong, dat don gia, sua STK, duyet yeu cau sua ho so.
--   Tang 3 - Nhan vien: chi du lieu cua minh.
--
-- Thay doi trong file nay:
--   1) Them khoa quyen thu 13: payroll_manage (tao/tinh/chot/tra ky luong)
--   2) Mac dinh BAT HET 13 khoa cho moi chi nhanh (chu phan mem co the tat lai sau)
--   3) owner_save_manager_permissions_v2: whitelist them payroll_manage
--   4) owner_get_manager_permissions: bo sung payroll_manage vao bo mac dinh
--   5) Go chan Owner-only cho 12 ham nghiep vu (patch TAI CHO bang pg_get_functiondef,
--      KHONG ghi de than ham dang chay bang ban cu trong dump)
--
-- Bang quyen:  owner_create_payroll_period / owner_calculate_payroll / owner_set_payroll_status
--               -> payroll_manage
--              owner_add_payroll_adjustment / owner_review_payroll_adjustment_guarded
--               / owner_assign_queued_payroll_advances / owner_generate_payroll_penalties
--               -> payroll_adjust
--              owner_set_employee_salary / owner_review_employee_profile_change
--               / owner_save_employee_bank_details -> employee_edit
--              owner_get_employee_bank_details -> payroll_view
--              close_shift_registration_window -> schedule_manage
--
-- VAN CHI OWNER (nha cung cap): create_branch, owner_save_manager_permissions_v2,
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
--    Dong thoi bat lai 12 khoa cu (chu phan mem co the tat lai trong Quan tri).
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
  -- owner_save_manager_permissions_v2 : them 'payroll_manage' vao danh sach hop le
  SELECT pg_get_functiondef(p.oid) INTO v_def
  FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
  WHERE n.nspname = 'public' AND p.proname = 'owner_save_manager_permissions_v2';
  IF v_def IS NULL THEN
    RAISE EXCEPTION 'MISSING_FUNCTION: owner_save_manager_permissions_v2';
  END IF;
  IF position('payroll_manage' in v_def) = 0 THEN
    v_new := regexp_replace(v_def, $re$'payroll_view'(\s*\))$re$,
                           $rp$'payroll_view',
         'payroll_manage'\1$rp$);
    IF v_new = v_def THEN
      RAISE EXCEPTION 'UNEXPECTED_BODY: owner_save_manager_permissions_v2';
    END IF;
    EXECUTE v_new;
  END IF;

  -- owner_get_manager_permissions : mac dinh bat het (employee_create, payroll_view, payroll_manage)
  SELECT pg_get_functiondef(p.oid) INTO v_def
  FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
  WHERE n.nspname = 'public' AND p.proname = 'owner_get_manager_permissions';
  IF v_def IS NULL THEN
    RAISE EXCEPTION 'MISSING_FUNCTION: owner_get_manager_permissions';
  END IF;
  IF position('payroll_manage' in v_def) = 0 THEN
    v_new := replace(v_def, '(''employee_create'', false)', '(''employee_create'', true)');
    v_new := regexp_replace(v_new, $re$\('payroll_view',\s*(true|false)\)$re$,
                            $rp$('payroll_view', true),
      ('payroll_manage', true)$rp$);
    IF v_new = v_def THEN
      RAISE EXCEPTION 'UNEXPECTED_BODY: owner_get_manager_permissions';
    END IF;
    EXECUTE v_new;
  END IF;
END;
$patchperm$;

-- ---------------------------------------------------------------------------
-- 3) Go chan Owner-only — patch TAI CHO than ham dang chay
--    (khong ghi de bang ban cu trong dump => khong lam mat cac ban va sau nay)
-- ---------------------------------------------------------------------------
DO $patch$
DECLARE
  v_def text;
  v_new text;
  v_rec record;
  v_pat text;
  v_rep text;
BEGIN
  FOR v_rec IN
    SELECT * FROM (VALUES
      ('owner_create_payroll_period',              'payroll_manage',  'g1', false),
      ('owner_calculate_payroll',                  'payroll_manage',  'g1', false),
      ('owner_set_payroll_status',                 'payroll_manage',  'g1', false),
      ('owner_add_payroll_adjustment',             'payroll_adjust',  'g1', false),
      ('close_shift_registration_window',          'schedule_manage', 'g1', false),
      ('owner_review_payroll_adjustment_guarded',  'payroll_adjust',  'g3', false),
      ('owner_assign_queued_payroll_advances',     'payroll_adjust',  'g3', false),
      ('owner_generate_payroll_penalties',         'payroll_adjust',  'g3', false),
      ('owner_get_employee_bank_details',          'payroll_view',    'g4', false),
      ('owner_save_employee_bank_details',         'employee_edit',   'g4', false),
      ('owner_set_employee_salary',                'employee_edit',   'g2', false),
      ('owner_prepare_payroll_bonuses_v1',         'payroll_manage',  'g3', true),
      ('owner_assign_standalone_payroll_adjustments','payroll_adjust', 'g3', true)
    ) AS t(fn, perm, kind, optional)
  LOOP
    v_def := NULL;
    SELECT pg_get_functiondef(p.oid) INTO v_def
    FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
    WHERE n.nspname = 'public' AND p.proname = v_rec.fn;

    IF v_def IS NULL THEN
      IF v_rec.optional THEN
        RAISE NOTICE 'BO QUA (khong tim thay ham): %', v_rec.fn;
        CONTINUE;
      END IF;
      RAISE EXCEPTION 'MISSING_FUNCTION: %', v_rec.fn;
    END IF;

    IF position('current_user_has_manager_permission' in v_def) > 0 THEN
      RAISE NOTICE 'DA AP DUNG TU TRUOC: %', v_rec.fn;
      CONTINUE;
    END IF;

    IF v_rec.kind = 'g1' THEN
      v_pat := 'if\s+v_role\s*<>\s*''owner''\s+then\s+raise exception\s+''FORBIDDEN'';\s*end if;';
      v_rep := format('if not (v_role=''owner'' or (v_role=''manager'' and public.current_user_has_manager_permission(''%s''))) then raise exception ''FORBIDDEN''; end if;', v_rec.perm);
    ELSIF v_rec.kind = 'g3' THEN
      v_pat := 'and\s+p\.role\s*=\s*''owner''::public\.user_role\s+and\s+p\.employment_status\s*=\s*''active''::public\.employment_status';
      v_rep := format('and p.employment_status = ''active''::public.employment_status%s    and (p.role = ''owner''::public.user_role%s         or (p.role = ''manager''::public.user_role%s             and public.current_user_has_manager_permission(''%s'')))', chr(10), chr(10), chr(10), v_rec.perm);
    ELSIF v_rec.kind = 'g4' THEN
      v_pat := 'where\s+id=auth\.uid\(\)\s+and\s+role=''owner''\s+and\s+employment_status=''active''';
      v_rep := format('where id=auth.uid() and employment_status=''active'' and (role=''owner'' or (role=''manager'' and public.current_user_has_manager_permission(''%s'')))', v_rec.perm);
    ELSIF v_rec.kind = 'g2' THEN
      v_pat := 'if\s+public\.my_role\(\)\s*<>\s*''owner''\s+then\s+raise exception\s+''FORBIDDEN'';\s*end if;';
      v_rep := 'if public.my_role()<>''owner'' then' || chr(10) ||
               '    if not (public.my_role()=''manager'' and public.current_user_has_manager_permission(''employee_edit'')) then' || chr(10) ||
               '      raise exception ''FORBIDDEN'';' || chr(10) ||
               '    end if;' || chr(10) ||
               '    select store_id into v_store from public.profiles where id=p_employee_id and role=''employee'';' || chr(10) ||
               '    if v_store is not null and v_store is distinct from (select store_id from public.profiles where id=auth.uid()) then' || chr(10) ||
               '      raise exception ''FORBIDDEN'';' || chr(10) ||
               '    end if;' || chr(10) ||
               '  end if;';
    END IF;

    v_new := regexp_replace(v_def, v_pat, v_rep);

    -- Ham khong co trong dump (optional): thu mau guard g1 neu g3 khong khop
    IF v_new = v_def AND v_rec.optional AND v_rec.kind = 'g3' THEN
      v_pat := 'if\s+v_role\s*<>\s*''owner''\s+then\s+raise exception\s+''FORBIDDEN'';\s*end if;';
      v_rep := format('if not (v_role=''owner'' or (v_role=''manager'' and public.current_user_has_manager_permission(''%s''))) then raise exception ''FORBIDDEN''; end if;', v_rec.perm);
      v_new := regexp_replace(v_def, v_pat, v_rep);
    END IF;

    IF v_new = v_def THEN
      IF v_rec.optional THEN
        RAISE NOTICE 'BO QUA (mau guard khac, can xem lai): %', v_rec.fn;
        CONTINUE;
      END IF;
      RAISE EXCEPTION 'UNEXPECTED_BODY: %', v_rec.fn;
    END IF;

    EXECUTE v_new;
    RAISE NOTICE 'DA SUA: % -> %', v_rec.fn, v_rec.perm;
  END LOOP;
END;
$patch$;


-- ---------------------------------------------------------------------------
-- 4) Duyet yeu cau sua ho so nhan vien (tab "Ho so cho duyet")
-- ---------------------------------------------------------------------------
DO $patchprofile$
DECLARE
  v_def text;
  v_new text;
BEGIN
  SELECT pg_get_functiondef(p.oid) INTO v_def
  FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
  WHERE n.nspname = 'public' AND p.proname = 'owner_review_employee_profile_change';
  IF v_def IS NULL THEN
    RAISE NOTICE 'BO QUA: khong tim thay owner_review_employee_profile_change';
    RETURN;
  END IF;
  IF position('current_user_has_manager_permission' in v_def) > 0 THEN
    RAISE NOTICE 'DA AP DUNG TU TRUOC: owner_review_employee_profile_change';
    RETURN;
  END IF;

  v_new := regexp_replace(v_def,
    'if\s+not\s+exists\(select 1 from public\.profiles where id=auth\.uid\(\) and role::text=''owner''\)\s+then\s+raise exception\s+''OWNER_REQUIRED'';\s+end if;',
    'if not exists(select 1 from public.profiles where id=auth.uid() and role::text=''owner'') then' || chr(10) ||
    '    if not (public.my_role()=''manager'' and public.current_user_has_manager_permission(''employee_edit'')) then' || chr(10) ||
    '      raise exception ''OWNER_REQUIRED'';' || chr(10) ||
    '    end if;' || chr(10) ||
    '  end if;');

  v_new := regexp_replace(v_new,
    'if\s+not\s+public\.is_store_owner\(v_request\.store_id\)\s+then\s+raise exception\s+''BRANCH_ACCESS_DENIED'';\s+end if;',
    'if not (public.is_store_owner(v_request.store_id)' || chr(10) ||
    '          or (public.my_role()=''manager''' || chr(10) ||
    '              and public.current_user_has_manager_permission(''employee_edit'')' || chr(10) ||
    '              and exists(select 1 from public.profiles me where me.id=auth.uid() and me.store_id=v_request.store_id))) then' || chr(10) ||
    '    raise exception ''BRANCH_ACCESS_DENIED'';' || chr(10) ||
    '  end if;');

  IF v_new = v_def THEN
    RAISE NOTICE 'BO QUA (mau guard khac, can xem lai): owner_review_employee_profile_change';
    RETURN;
  END IF;
  EXECUTE v_new;
  RAISE NOTICE 'DA SUA: owner_review_employee_profile_change -> employee_edit';
END;
$patchprofile$;

COMMIT;

-- ---------------------------------------------------------------------------
-- KIEM TRA SAU KHI CHAY
--   da_ap_dung = true  => Manager co quyen (theo khoa quyen tuong ung)
--   expected_manager   = false => ham thuoc ve Chu phan mem (Owner)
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

-- 13 khoa quyen cua moi chi nhanh phai deu enabled = true
select s.name as store_name, count(*) filter (where mp.enabled) as so_quyen_bat,
       count(*) as tong_so_quyen
from public.stores s
left join public.manager_permissions mp on mp.store_id = s.id
group by s.name
order by s.name;

