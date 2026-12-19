# MU Online trên Godot

Sáu project Godot 4.7 hiển thị nhân vật MU Online trên Windows, dùng cá nhân:

- **001–005:** trình xem nhân vật, mỗi class một project.
- **006:** nhân vật sống trên màn hình desktop, có quái và cảnh map.

## Danh sách project

| # | Project | Nội dung | File chạy | Dung lượng chạy |
|---|---|---|---|---|
| 001 | [Dark Wizard](Godot_MU_DarkWizard_001/README.md) | Phù Thủy, 10 skill | `Godot_MU_DarkWizard_001\bin\MU_DarkWizard_Godot.exe` | remove |
| 002 | [Dark Knight](Godot_MU_DarkKnight_002/README.md) | Chiến Binh, 5 skill | `Godot_MU_DarkKnight_002\bin\MU_DarkKnight_Godot.exe` | remove |
| 003 | [Fairy Elf](Godot_MU_FairyElf_003/README.md) | Tiên Nữ, 6 skill | `Godot_MU_FairyElf_003\bin\MU_FairyElf_Godot.exe` | remove |
| 004 | [Magic Gladiator](Godot_MU_MagicGladiator_004/README.md) | Đấu Sĩ, 6 skill | `Godot_MU_MagicGladiator_004\bin\MU_MagicGladiator_Godot.exe` | remove |
| 005 | [Dark Lord](Godot_MU_DarkLord_005/README.md) | Chúa Tể, 5 skill | `Godot_MU_DarkLord_005\bin\MU_DarkLord_Godot.exe` | remove |
| 006 | [Desktop Live](Godot_MU_DesktopLive/README.md) | Cả 5 class, 25 loài quái, 8 map | `Godot_MU_DesktopLive_006\bin\MU_DesktopLive.exe` | 157 MB |

Chi tiết phím tắt, cài đặt và tham số nằm trong README của từng project.

## Bắt đầu nhanh

| Bạn muốn | Làm thế này |
|---|---|
| Xem kỹ một nhân vật, thử đồ, thử skill | Mở exe của class đó (001–005). Chọn đồ ở bảng bên trái, **Enter** để ra skill, **S** để trình diễn |
| Chụp ảnh 4K | Trong 001–005, nhấn **T** để ẩn chữ rồi **F12** |
| Cho nhân vật đứng trên màn hình | Mở exe của 006 |
| Dùng cảnh map làm hình nền | 006 → Cài đặt → tab **Thế giới** → chọn "Phong cảnh MU" |
| Thoát 006 | Biểu tượng ở khay hệ thống → **Thoát** |

File `.pck` phải luôn nằm cùng thư mục với exe. Riêng 006 cần thêm `mu_pet_helper.exe`.

## 001–005 và 006 khác nhau ở đâu

| | 001–005 | 006 |
|---|---|---|
| Kiểu chạy | Cửa sổ 1920×1080 | Phủ màn hình phía trên taskbar |
| Nhân vật | Một class | Đổi qua lại cả 5 class |
| Chọn đồ | Từng món, cấp +0 đến +15 | Như trên, thêm chọn cả bộ |
| Skill | Bấm để xem | Nhân vật tự dùng khi đánh quái |
| Quái, map | Không | Có |

## Quan hệ giữa các project

- **Code:** 001 là bản gốc của bộ 001–005. Sửa ở 001 rồi chép `scripts/` và `shaders/` sang 002–005. 006 dùng lại phần nhân vật, hiệu ứng và bóng của 001, cộng code riêng trong `scripts/pet/`.
- **Dữ liệu:** `data/` của 006 gộp từ 001–005, thêm quái và map.

## Cấu trúc thư mục

| Thư mục / file | Nội dung |
|---|---|
| `Godot_MU_*_00N/` | Sáu project. `bin/` là bản chạy, `data/` là dữ liệu, `scripts/` và `shaders/` là mã nguồn |
| `_analysis/` | Script Python, tài liệu thiết kế, ảnh chụp kiểm tra |
| `_analysis/desktop_live/` | Thiết kế của 006 (`DESIGN.md`, `DESIGN2.md`) và mã nguồn `mu_pet_helper` |
| `_analysis/fx_specs/` | Ghi chú kỹ thuật về skill, quái, địa hình |
| `_archive/` | Bản cũ: trình xem GLB đầu tiên |
| `_dl/` | Công cụ và tài liệu tải về, gồm Godot 4.7.2 |
| `Webzen/` | Client MU Online đã cài |
| `MU_Model_Catalog.md`, `.xlsx` | Danh mục model |
| `MU_DarkWizard_Lightning.glb` | Model Dark Wizard dạng GLB |

Các exe chạy độc lập, không cần `_analysis/`, `_dl/` hay `Webzen/`.

## Đóng gói lại exe

```
python D:/MU-Online/_analysis/build_godot_project.py D:/MU-Online/<thư mục project>
```

Cần Python và Godot 4.7.2 trong `_dl/godot/`. Kết quả ghi vào `bin/` của project.

## Bản quyền

Model, texture, animation, map và tên gọi lấy từ MU Online, thuộc về Webzen. Chỉ dùng cá nhân; không phát tán hay bán `data/`, `bin/` khi chưa được Webzen cho phép.
