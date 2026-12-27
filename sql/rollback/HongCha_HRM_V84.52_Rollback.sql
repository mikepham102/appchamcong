-- HongCha HRM - ROLLBACK V84.52
-- Tra cac ham nghiep vu ve chi-Owner, xoa khoa payroll_manage.
-- Dung cung cach "thay dieu kien role" nhu migration (dao nguoc).

BEGIN;

DO $rollback$
DECLARE
  v_def text;
  v_new text;
  v_rec record;
BEGIN
  FOR v_rec IN
    SELECT * FROM (VALUES
      ('owner_create_payroll_period'),('owner_calculate_payroll'),('owner_set_payroll_status'),
      ('owner_add_payroll_adjustment'),('close_shift_registration_window'),
      ('owner_review_payroll_adjustment_guarded'),('owner_assign_queued_payroll_advances'),
      ('owner_generate_payroll_penalties'),('owner_get_employee_bank_details'),
      ('owner_save_employee_bank_details'),('owner_set_employee_salary'),
      ('owner_prepare_payroll_bonuses_v1'),('owner_assign_standalone_payroll_adjustments'),
      ('owner_review_employee_profile_change')
    ) AS t(fn)
  LOOP
    v_def := NULL;
    SELECT pg_get_functiondef(p.oid) INTO v_def
    FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
    WHERE n.nspname = 'public' AND p.proname = v_rec.fn;
    IF v_def IS NULL THEN
      RAISE NOTICE 'BO QUA (khong co ham): %', v_rec.fn;
      CONTINUE;
    END IF;

    v_new := v_def;
    -- go phan chen cho owner_set_employee_salary
    v_new := regexp_replace(v_new,
      ' if public\.my_role\(\)=''manager'' and v_store is not null and v_store is distinct from \(select store_id from public\.profiles where id=auth\.uid\(\)\) then raise exception ''FORBIDDEN''; end if;',
      '');
    v_new := regexp_replace(v_new,
      'not \(v_role=''owner'' or \(v_role=''manager'' and public\.current_user_has_manager_permission\(''[a-z_]+''\)\)\)',
      'v_role<>''owner''');
    v_new := regexp_replace(v_new,
      'not \(public\.my_role\(\)=''owner'' or \(public\.my_role\(\)=''manager'' and public\.current_user_has_manager_permission\(''[a-z_]+''\)\)\)',
      'public.my_role()<>''owner''');
    v_new := regexp_replace(v_new,
      '\(public\.is_owner\(\) or public\.current_user_has_manager_permission\(''[a-z_]+''\)\)',
      'public.is_owner()');
    v_new := regexp_replace(v_new,
      '\(public\.is_store_owner\(([^()]*)\) or \(public\.current_user_has_manager_permission\(''[a-z_]+''\) and exists\(select 1 from public\.profiles me where me\.id=auth\.uid\(\) and me\.store_id=\1\)\)\)',
      'public.is_store_owner(\1)');
    v_new := regexp_replace(v_new,
      '\(role::text=''owner'' or \(role::text=''manager'' and public\.current_user_has_manager_permission\(''[a-z_]+''\)\)\)',
      'role::text=''owner''');
    v_new := regexp_replace(v_new,
      'where id\s*=\s*auth\.uid\(\) and employment_status\s*=\s*''active'' and \(role\s*=\s*''owner'' or \(role\s*=\s*''manager'' and public\.current_user_has_manager_permission\(''[a-z_]+''\)\)\)',
      'where id=auth.uid() and role=''owner'' and employment_status=''active''');
    v_new := regexp_replace(v_new,
      '\(p\.role = ''owner''::public\.user_role or \(p\.role = ''manager''::public\.user_role and public\.current_user_has_manager_permission\(''[a-z_]+''\)\)\)',
      'p.role = ''owner''::public.user_role');

    IF v_new = v_def THEN
      RAISE NOTICE 'KHONG KHOP MAU (bo qua): %', v_rec.fn;
      CONTINUE;
    END IF;
    EXECUTE v_new;
    RAISE NOTICE 'DA HOAN TAC: %', v_rec.fn;
  END LOOP;
END;
$rollback$;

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
