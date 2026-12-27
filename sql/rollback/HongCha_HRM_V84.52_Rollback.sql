-- HongCha HRM - ROLLBACK V84.52
-- Tra cac ham nghiep vu ve chi-Owner, xoa khoa payroll_manage.
-- Luu y: khong the khoi phuc chinh xac trang thai bat/tat cua 12 khoa cu
--       (V84.52 bat tat ca len true) — rollback tra 2 khoa von mac dinh false ve false.

BEGIN;

DO $rollback$
DECLARE
  v_def text;
  v_new text;
  v_rec record;
BEGIN
  FOR v_rec IN
    SELECT * FROM (VALUES
      ('owner_create_payroll_period','g1'),
      ('owner_calculate_payroll','g1'),
      ('owner_set_payroll_status','g1'),
      ('owner_add_payroll_adjustment','g1'),
      ('close_shift_registration_window','g1'),
      ('owner_prepare_payroll_bonuses_v1','g1'),
      ('owner_assign_standalone_payroll_adjustments','g1'),
      ('owner_review_payroll_adjustment_guarded','g3'),
      ('owner_assign_queued_payroll_advances','g3'),
      ('owner_generate_payroll_penalties','g3'),
      ('owner_get_employee_bank_details','g4'),
      ('owner_save_employee_bank_details','g4'),
      ('owner_set_employee_salary','g2')
    ) AS t(fn, kind)
  LOOP
    v_def := NULL;
    SELECT pg_get_functiondef(p.oid) INTO v_def
    FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
    WHERE n.nspname = 'public' AND p.proname = v_rec.fn;
    IF v_def IS NULL THEN
      RAISE NOTICE 'BO QUA (khong co ham): %', v_rec.fn;
      CONTINUE;
    END IF;

    IF v_rec.kind = 'g1' THEN
      v_new := regexp_replace(v_def,
        'if\s+not\s+\(v_role=''owner''\s+or\s+\(v_role=''manager''\s+and\s+public\.current_user_has_manager_permission\(''[a-z_]+''\)\)\)\s+then\s+raise exception\s+''FORBIDDEN'';\s+end if;',
        'if v_role<>''owner'' then raise exception ''FORBIDDEN''; end if;');
    ELSIF v_rec.kind = 'g3' THEN
      v_new := regexp_replace(v_def,
        'and\s+p\.employment_status\s*=\s*''active''::public\.employment_status\s+and\s+\(p\.role\s*=\s*''owner''::public\.user_role\s+or\s+\(p\.role\s*=\s*''manager''::public\.user_role\s+and\s+public\.current_user_has_manager_permission\(''[a-z_]+''\)\)\)',
        'and p.role = ''owner''::public.user_role' || chr(10) || '    and p.employment_status = ''active''::public.employment_status');
    ELSIF v_rec.kind = 'g4' THEN
      v_new := regexp_replace(v_def,
        'where\s+id=auth\.uid\(\)\s+and\s+employment_status=''active''\s+and\s+\(role=''owner''\s+or\s+\(role=''manager''\s+and\s+public\.current_user_has_manager_permission\(''[a-z_]+''\)\)\)',
        'where id=auth.uid() and role=''owner'' and employment_status=''active''');
    ELSIF v_rec.kind = 'g2' THEN
      v_new := regexp_replace(v_def,
        'if\s+public\.my_role\(\)<>''owner''\s+then\s+if\s+not\s+\(public\.my_role\(\)=''manager''\s+and\s+public\.current_user_has_manager_permission\(''employee_edit''\)\)\s+then\s+raise exception\s+''FORBIDDEN'';\s+end if;\s+select store_id into v_store from public\.profiles where id=p_employee_id and role=''employee'';\s+if v_store is not null and v_store is distinct from\s+\(select store_id from public\.profiles where id=auth\.uid\(\)\)\s+then\s+raise exception\s+''FORBIDDEN'';\s+end if;\s+end if;',
        'if public.my_role()<>''owner'' then raise exception ''FORBIDDEN''; end if;');
    END IF;

    IF v_new = v_def THEN
      RAISE NOTICE 'KHONG KHOP MAU (bo qua): %', v_rec.fn;
      CONTINUE;
    END IF;
    EXECUTE v_new;
    RAISE NOTICE 'DA HOAN TAC: %', v_rec.fn;
  END LOOP;

  -- owner_review_employee_profile_change
  v_def := NULL;
  SELECT pg_get_functiondef(p.oid) INTO v_def
  FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
  WHERE n.nspname = 'public' AND p.proname = 'owner_review_employee_profile_change';
  IF v_def IS NOT NULL THEN
    v_new := regexp_replace(v_def,
      'if\s+not\s+exists\(select 1 from public\.profiles where id=auth\.uid\(\) and role::text=''owner''\)\s+then\s+if\s+not\s+\(public\.my_role\(\)=''manager''\s+and\s+public\.current_user_has_manager_permission\(''employee_edit''\)\)\s+then\s+raise exception\s+''OWNER_REQUIRED'';\s+end if;\s+end if;',
      'if not exists(select 1 from public.profiles where id=auth.uid() and role::text=''owner'') then' || chr(10) || '    raise exception ''OWNER_REQUIRED'';' || chr(10) || '  end if;');
    v_new := regexp_replace(v_new,
      'if\s+not\s+\(public\.is_store_owner\(v_request\.store_id\)\s+or\s+\(public\.my_role\(\)=''manager''\s+and\s+public\.current_user_has_manager_permission\(''employee_edit''\)\s+and\s+exists\(select 1 from public\.profiles me where me\.id=auth\.uid\(\) and me\.store_id=v_request\.store_id\)\)\)\s+then\s+raise exception\s+''BRANCH_ACCESS_DENIED'';\s+end if;',
      'if not public.is_store_owner(v_request.store_id) then raise exception ''BRANCH_ACCESS_DENIED''; end if;');
    IF v_new = v_def THEN
      RAISE NOTICE 'KHONG KHOP MAU (bo qua): owner_review_employee_profile_change';
    ELSE
      EXECUTE v_new;
      RAISE NOTICE 'DA HOAN TAC: owner_review_employee_profile_change';
    END IF;
  END IF;
END;
$rollback$;

-- Khoa quyen: xoa payroll_manage, tra 2 khoa von mac dinh false ve false
DELETE FROM public.manager_permissions WHERE permission_key = 'payroll_manage';
UPDATE public.manager_permissions SET enabled = false, updated_at = now()
WHERE permission_key IN ('employee_create','payroll_view');

COMMIT;

-- Sau rollback: da_ap_dung phai = false
select p.proname,
       position('current_user_has_manager_permission' in coalesce(p.prosrc,'')) > 0 as da_ap_dung
from pg_proc p join pg_namespace n on n.oid = p.pronamespace
where n.nspname = 'public'
  and p.proname in ('owner_create_payroll_period','owner_calculate_payroll','owner_set_payroll_status',
                    'owner_add_payroll_adjustment','owner_review_payroll_adjustment_guarded',
                    'owner_assign_queued_payroll_advances','owner_generate_payroll_penalties',
                    'owner_set_employee_salary','owner_get_employee_bank_details',
                    'owner_save_employee_bank_details','close_shift_registration_window',
                    'owner_review_employee_profile_change')
order by p.proname;

