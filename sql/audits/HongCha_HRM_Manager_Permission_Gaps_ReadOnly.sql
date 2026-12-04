-- HongCha HRM — AUDIT (CHỈ ĐỌC): hàm nào còn chặn Manager dù Owner đã bật quyền?
--
-- Mục đích: sau khi Owner bật quyền trong Quản trị → Quyền Manager, nếu Manager
-- vẫn bị "FORBIDDEN" thì chạy file này để biết chính xác hàm nào còn hard-code
-- role = 'owner'. Không sửa gì, chỉ đọc.
--
-- Cách đọc kết quả:
--   * owner_only = true  → hàm chỉ cho Owner, Manager luôn bị từ chối.
--   * can_manage_devices_perm = true → hàm có kiểm tra manager_permissions.
--   * Nếu owner_only = true mà chức năng đó Manager cần dùng → cần migration mới.

-- 1) Tổng quan: những hàm còn nhắc 'owner' mà KHÔNG nhắc 'manager'
select p.proname as function_name,
       true as owner_only,
       position('current_user_has_manager_permission' in coalesce(p.prosrc,'')) > 0
         or position('manager_permissions' in coalesce(p.prosrc,'')) > 0 as checks_manager_permission,
       p.prosecdef as security_definer
from pg_proc p
join pg_namespace n on n.oid = p.pronamespace
where n.nspname = 'public'
  and p.prosrc is not null
  and position('''owner''' in p.prosrc) > 0
  and position('''manager''' in p.prosrc) = 0
order by p.proname;

-- 2) Danh sách 12 khoá quyền Manager đang bật cho từng chi nhánh
select s.name as store_name,
       mp.permission_key,
       mp.enabled,
       mp.updated_at
from public.manager_permissions mp
join public.stores s on s.id = mp.store_id
order by s.name, mp.permission_key;

-- 3) Quyền thực tế của từng Manager (profile.store_id + store_memberships)
select pr.full_name as manager_name,
       s.name as store_name,
       sm.role as membership_role,
       sm.is_active as membership_active,
       pr.employment_status
from public.profiles pr
left join public.store_memberships sm on sm.user_id = pr.id
left join public.stores s on s.id = sm.store_id
where pr.role = 'manager'
order by pr.full_name, s.name;

-- 4) Kiểm tra 2 hàm V84.50 đã được áp dụng chưa
select p.proname,
       position('current_user_has_manager_permission' in coalesce(p.prosrc,'')) > 0 as v8450_applied
from pg_proc p
join pg_namespace n on n.oid = p.pronamespace
where n.nspname = 'public'
  and p.proname in ('save_shift_registration_settings','open_shift_registration_window')
order by p.proname;

-- 5) TRIGGER chặn ghi bảng (nguyên nhân "lưu không được" dù RPC đã cho phép)
--    v8451_applied = false  → Manager sẽ bị FORBIDDEN_OWNER_CONFIGURATION /
--    FORBIDDEN_OWNER_REGISTRATION_SETTINGS khi lưu mẫu ca, mẫu tuần, giờ đăng ký.
select t.tgname as trigger_name,
       c.relname as table_name,
       p.proname as function_name,
       position('schedule_manage' in coalesce(p.prosrc,'')) > 0 as v8451_applied
from pg_trigger t
join pg_class c on c.oid = t.tgrelid
join pg_proc p on p.oid = t.tgfoid
join pg_namespace n on n.oid = c.relnamespace
where n.nspname = 'public'
  and not t.tgisinternal
  and p.proname in ('guard_owner_schedule_configuration','guard_registration_window_write')
order by c.relname, t.tgname;

