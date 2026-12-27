# Mô hình phân quyền — HongCha HRM

Chốt ngày 30/10/2026. Mục tiêu: **mỗi chi nhánh có 1 Manager toàn quyền vận hành nhân sự tại chi nhánh đó**; các cài đặt sâu của hệ thống chỉ Owner.

## 1. Ba tầng quyền

| Tầng | Ai | Phạm vi |
|---|---|---|
| Chủ phần mềm | **Owner** | Tạo/xóa chi nhánh, gán Manager vào chi nhánh, bật/tắt quyền, chuyển nhân viên giữa chi nhánh |
| Chi nhánh | **Manager** | **Toàn quyền trong chi nhánh mình** — kể cả tạo/tính/chốt/trả kỳ lương, đơn giá, STK, duyệt hồ sơ (bật/tắt được theo chi nhánh) |
| Tự phục vụ | **Employee** | Chỉ dữ liệu của chính mình |

Nguyên tắc: **mọi quyền phải chặn ở database** (RLS hoặc RPC), không chỉ ẩn nút trên giao diện.

## 2. Bảng quyền (12 khoá, 6 nhóm)

| # | Nhóm | Mã quyền | Manager | Nội dung |
|---|---|---|---|---|
| 1 | Nhân sự | `employee_basic` | ✅ | Xem danh sách NV, hồ sơ cơ bản, lịch sử công (**chỉ xem** — sửa hồ sơ cần `employee_edit`) |
| 2 | Nhân sự | `employee_create` | ✅ | Tạo tài khoản NV + gửi email mời (**V84.33**) |
| 3 | Nhân sự | `employee_edit` | ✅ | Sửa họ tên, SĐT, địa chỉ, trạng thái làm việc + **đặt lại mật khẩu NV** (**V84.34**, mở rộng **V84.50**) |
| 4 | Lịch & ca | `schedule_manage` | ✅ | Mẫu ca, mẫu lịch tuần, xếp ca, **lưu mẫu giờ đăng ký ca** và **mở đăng ký thủ công** (**V84.50**) |
| 5 | Lịch & ca | `shift_registration` | ✅ | Duyệt/hủy đăng ký ca |
| 6 | Chấm công | `attendance_process` | ✅ | Bổ sung công, xử lý quên check-out |
| 7 | Chấm công | `device_manage` | ✅ | Duyệt/thu hồi thiết bị chấm công (**V84.34**) |
| 8 | Nghỉ phép | `leave_manage` | ✅ | Duyệt nghỉ phép, yêu cầu đổi ca/đi trễ |
| 9 | Lương | `payroll_view` | ✅ | Xem bảng lương, xem STK để chi trả |
| 10 | Lương | `payroll_adjust` | ✅ | Phiếu phạt / cộng / tạm ứng (**V84.34**, tách khỏi `leave_manage`) |
| 11 | Chi nhánh | `branch_gps` | ✅ | Sửa địa chỉ + GPS + bán kính chi nhánh mình (**V84.34**) |
| 12 | Kiểm toán | `audit_view` | ✅ | Xem nhật ký thao tác trong chi nhánh |
| 13 | Lương | `payroll_manage` | ✅ | Tạo kỳ lương, tính lương, sinh phiếu phạt kỳ, chốt & trả lương (**V84.52**) |

> **Mặc định của một chi nhánh mua phần mềm: bật HẾT 13 khoá** (V84.52 seed sẵn, đồng thời có nút “Bật tất cả 13 quyền” trong *Quản trị → Quyền Manager* để chủ phần mềm hạ quyền từng chi nhánh khi cần).

## 3. Chỉ chủ phần mềm (Owner) — không cấp cho Manager

| Việc | Lý do |
|---|---|
| Tạo / xóa chi nhánh | Thay đổi phạm vi hệ thống (bán cho chi nhánh mới) |
| Gán Manager vào chi nhánh; bật/tắt quyền Manager | Phân quyền phải do chủ quyết |
| Chuyển nhân viên sang chi nhánh khác | Ảnh hưởng dữ liệu 2 chi nhánh |
| Đổi vai trò tài khoản (employee ↔ manager ↔ owner) | Không thể hoàn tác |

> **Đã mở cho Manager từ V84.52** (trước đây Owner-only): tạo/tính/chốt/trả kỳ lương (`payroll_manage`), đặt đơn giá/giờ (`employee_edit`), sửa số tài khoản ngân hàng (`employee_edit`), duyệt yêu cầu sửa hồ sơ (`employee_edit`), xem STK để chi trả (`payroll_view`) — tất cả **chỉ trong chi nhánh của Manager đó**.

## 4. Quyền gắn với chi nhánh, không gắn với người

`manager_permissions` lưu **theo chi nhánh** (`store_id` + `permission_key`).
Hệ quả: 1 chi nhánh có 2 Manager thì 2 người dùng chung bộ quyền. Đúng với mô hình hiện tại (1 Manager/chi nhánh).

## 5. Preset cấu hình nhanh

| Mức | Bật | Dùng khi |
|---|---|---|
| Cơ bản | `employee_basic`, `schedule_manage`, `shift_registration`, `attendance_process`, `leave_manage`, `audit_view` | Manager mới, thử việc |
| **Vận hành đầy đủ** ⭐ | Cả **13 quyền** ở mục 2 | Manager chi nhánh — **mặc định khi chi nhánh mua phần mềm (V84.52)** |

## 6. Trạng thái triển khai

| Giai đoạn | Nội dung | Trạng thái |
|---|---|---|
| P1 | Sửa `create-employee` cho Manager có `employee_create` | ✅ Xong (V84.33) |
| P2 | Thêm 4 khoá: `employee_edit`, `device_manage`, `payroll_adjust`, `branch_gps` | ✅ Xong code (V84.34) — chờ chạy SQL + deploy frontend |
| P3 | Tách `employee_salary` / `employee_bank_edit`; bổ sung audit log cho các chỗ ghi trực tiếp | ✅ Gộp vào 13 khoá (V84.52) |
| P4 | Nút preset 2 mức + màn hình quyền gọn hơn | ✅ Nút “Bật tất cả 13 quyền” (V84.52) — preset chi tiết chưa làm |
| P5 | Manager toàn quyền chi nhánh (13 khoá, gỡ 14 hàm Owner-only) | ✅ Xong (V84.52) — chờ chạy SQL + push |

### V84.52 — Manager toàn quyền chi nhánh

- Thêm khoá thứ 13 `payroll_manage`; `owner_save_manager_permissions_v2` whitelist 13 khoá; `owner_get_manager_permissions` mặc định bật hết.
- Seed `enabled = true` cho cả 13 khoá ở **mọi chi nhánh** (chủ phần mềm có thể tắt lại từng khoá).
- Gỡ chặn Owner-only cho 14 hàm (patch tại chỗ bằng `pg_get_functiondef`, không ghi đè thân hàm):
  `owner_create_payroll_period`, `owner_calculate_payroll`, `owner_set_payroll_status`,
  `owner_add_payroll_adjustment`, `owner_review_payroll_adjustment_guarded`,
  `owner_assign_queued_payroll_advances`, `owner_generate_payroll_penalties`,
  `owner_set_employee_salary`, `owner_get_employee_bank_details`, `owner_save_employee_bank_details`,
  `close_shift_registration_window`, `owner_review_employee_profile_change`,
  `owner_prepare_payroll_bonuses_v1`, `owner_assign_standalone_payroll_adjustments`.
- Frontend: tab **Hồ sơ chờ duyệt**, nút Sửa hồ sơ + đơn giá + STK, khu vực kỳ lương, tính/chốt/trả lương,
  xuất bảng lương, chi tiết theo ngày — mở theo quyền thay vì chỉ Owner.
- Nút **“Bật tất cả 13 quyền”** trong *Quản trị → Quyền Manager*.

  

### Đã xử lý trong V84.34

- `owner_save_manager_permissions_v2`: whitelist mở rộng 8 → **12 khoá**.
- `owner_get_manager_permissions`: bộ mặc định 12 khoá (4 khoá mới bật sẵn).
- Migration bật sẵn 4 quyền mới cho **mọi chi nhánh đang có** (không ghi đè giá trị cũ).
- `review_attendance_device`: Manager có `device_manage` duyệt/từ chối/thu hồi được.
- `enforce_manager_business_permission`: Manager sửa được hồ sơ nhân viên cùng chi nhánh (chỉ 4 cột: họ tên, SĐT, địa chỉ, trạng thái) khi có `employee_edit`.
- Trigger mới `trg_guard_manager_payroll_adjust`: chặn Manager thêm/sửa/xoá phiếu phạt–cộng–tạm ứng nếu thiếu `payroll_adjust`.
- `manager_update_employee_profile` và `manager_update_branch_gps`: RPC mới, chỉ thao tác trong chi nhánh của chính Manager.
- Frontend: 4 quyền mới trong màn hình cấu hình; tab Thiết bị / Cửa hàng mở cho Manager theo quyền; form cửa hàng khoá các ô ngoài GPS; phiếu phạt/cộng/tạm ứng chuyển sang `payroll_adjust`.
- **Chuyển nhân viên sang chi nhánh khác** nay chỉ Owner (đúng thiết kế mục 3).

