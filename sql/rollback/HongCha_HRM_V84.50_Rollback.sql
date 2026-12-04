-- HongCha HRM - ROLLBACK V84.50
-- Khoi phuc 2 ham cai dat dang ky ca ve ban chi-Owner (nhu truoc V84.50).
-- Khong doi du lieu.

BEGIN;

CREATE OR REPLACE FUNCTION public.save_shift_registration_settings(p_open_weekday integer, p_open_time time without time zone, p_close_weekday integer, p_close_time time without time zone, p_auto_open boolean DEFAULT true, p_auto_approve boolean DEFAULT true) RETURNS jsonb
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
declare
  v_uid uuid := auth.uid();
  v_store uuid;
  v_role text;
  v_rule public.shift_registration_recurring_rules%rowtype;
  v_week date;
  d integer;
  x record;
begin
  select store_id,role::text into v_store,v_role
  from public.profiles
  where id=v_uid and employment_status='active';

  if v_role <> 'owner' then raise exception 'FORBIDDEN'; end if;
  if p_open_weekday not between 1 and 7
     or p_close_weekday not between 1 and 7
     or p_open_time is null
     or p_close_time is null then
    raise exception 'THOI_GIAN_DANG_KY_KHONG_HOP_LE';
  end if;

  if p_open_weekday=p_close_weekday and p_close_time<=p_open_time then
    raise exception 'THOI_GIAN_DANG_KY_KHONG_HOP_LE';
  end if;

  insert into public.shift_registration_recurring_rules(
    store_id,open_weekday,open_time,close_weekday,close_time,
    is_active,auto_open,auto_approve,updated_at
  )
  values(
    v_store,p_open_weekday,p_open_time,p_close_weekday,p_close_time,
    true,coalesce(p_auto_open,true),coalesce(p_auto_approve,true),now()
  )
  on conflict(store_id) do update set
    open_weekday=excluded.open_weekday,
    open_time=excluded.open_time,
    close_weekday=excluded.close_weekday,
    close_time=excluded.close_time,
    is_active=true,
    auto_open=excluded.auto_open,
    auto_approve=excluded.auto_approve,
    updated_at=now()
  returning * into v_rule;

  -- Materialize current + next 8 weeks. This creates the durable time windows;
  -- the actual work slots are created only when auto-open reaches the opening time.
  for d in 0..8 loop
    v_week := date_trunc('week',(now() at time zone 'Asia/Ho_Chi_Minh')::date)::date + d*7;
    select * into x from public.registration_window_times(
      v_week,v_rule.open_weekday,v_rule.open_time,v_rule.close_weekday,v_rule.close_time
    );

    insert into public.shift_registration_windows(
      store_id,week_start,open_at,close_at,status
    )
    values(v_store,v_week,x.open_at,x.close_at,'open')
    on conflict(store_id,week_start) do update set
      open_at=case when public.shift_registration_windows.status='finalized'
                   then public.shift_registration_windows.open_at else excluded.open_at end,
      close_at=case when public.shift_registration_windows.status='finalized'
                    then public.shift_registration_windows.close_at else excluded.close_at end;
  end loop;

  return jsonb_build_object(
    'id',v_rule.id,
    'open_weekday',v_rule.open_weekday,
    'open_time',v_rule.open_time,
    'close_weekday',v_rule.close_weekday,
    'close_time',v_rule.close_time,
    'auto_open',v_rule.auto_open,
    'auto_approve',v_rule.auto_approve
  );
end;
$$;
CREATE OR REPLACE FUNCTION public.open_shift_registration_window(p_week_start date) RETURNS jsonb
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
declare
  v_uid uuid:=auth.uid();
  v_store uuid;
  v_role text;
  v_rule public.shift_registration_recurring_rules%rowtype;
  v_week date:=date_trunc('week',p_week_start)::date;
  x record;
  v_window public.shift_registration_windows%rowtype;
  v_created integer:=0;
begin
  select store_id,role::text into v_store,v_role
  from public.profiles
  where id=v_uid and employment_status='active';

  if v_role<>'owner' then raise exception 'FORBIDDEN'; end if;

  select * into v_rule
  from public.shift_registration_recurring_rules
  where store_id=v_store and is_active=true;

  if not found then raise exception 'DANG_KY_CHUA_CAI'; end if;

  select * into x
  from public.registration_window_times(
    v_week,v_rule.open_weekday,v_rule.open_time,
    v_rule.close_weekday,v_rule.close_time
  );

  insert into public.shift_registration_windows(
    store_id,week_start,open_at,close_at,status,closed_at,closed_by,finalized_at,finalized_by
  )
  values(
    v_store,v_week,x.open_at,x.close_at,'open',null,null,null,null
  )
  on conflict(store_id,week_start) do update set
    open_at=excluded.open_at,
    close_at=excluded.close_at,
    status='open',
    closed_at=null,
    closed_by=null,
    finalized_at=null,
    finalized_by=null
  returning * into v_window;

  v_created:=coalesce(
    (public.materialize_weekly_registration_slots(v_store,v_week)->>'created_slots')::integer,
    0
  );

  return jsonb_build_object(
    'id',v_window.id,
    'week_start',v_week,
    'open_at',v_window.open_at,
    'close_at',v_window.close_at,
    'status','open',
    'generated_slots',v_created
  );
end;
$$;

COMMIT;

-- Sau rollback: dong duoi day phai co da_ap_dung = false
select p.proname,
       position('current_user_has_manager_permission' in coalesce(p.prosrc,'')) > 0 as da_ap_dung
from pg_proc p join pg_namespace n on n.oid = p.pronamespace
where n.nspname = 'public'
  and p.proname in ('save_shift_registration_settings','open_shift_registration_window')
order by p.proname;
