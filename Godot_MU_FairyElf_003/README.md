# Fairy Elf (Tiên Nữ): trình xem nhân vật 003

Xem nhân vật Fairy Elf (class bậc 4: Noble Elf) dạng 3D: thay từng món đồ, chỉnh cấp +0 đến +15, xem skill và chụp ảnh 4K. Làm bằng Godot 4.7.

## Chạy
Mở `bin\MU_FairyElf_Godot.exe` (27 MB). File `MU_FairyElf_Godot.pck` (30 MB) phải nằm cùng thư mục với exe.

Mở bằng Godot: **Import** → chọn `project.godot` → **F5**.

## Trang bị
Chọn ở bảng bên trái, mỗi ô có cấp riêng.

| Ô | Số món | Mặc định |
|---|---|---|
| Mũ | 28 | Lightning Elf Helm |
| Áo | 29 | Lightning Elf Armor |
| Quần | 28 | Lightning Elf Pants |
| Găng tay | 28 | Lightning Elf Gloves |
| Giày | 28 | Lightning Elf Boots |
| Tay phải | 39 | (trống) |
| Tay trái | 50 | Lightning Bow |
| Cánh | 11 | Wing of Illusion |

Ánh sáng theo cấp đồ:

| Cấp | Hiệu ứng |
|---|---|
| +3, +4 | Ngả đỏ, nhấp nháy |
| +5, +6 | Ngả xanh, nhấp nháy |
| +7, +8 | Một lớp ánh kim |
| +9, +10 | Hai lớp ánh kim |
| +11, +12 | Ba lớp, thêm lớp bóng |
| +13 đến +15 | Ba lớp, lớp bóng mạnh nhất |

## Skill
| Skill | Khóa (dùng với `--skill`) |
|---|---|
| Triple Shot | `triple_shot` |
| Multi Shot | `multi_shot` |
| Ice Arrow | `ice_arrow` |
| Penetration | `penetration` |
| Greater Defense | `greater_defense` |
| Greater Damage | `greater_damage` |

## Phím tắt
| Phím | Chức năng |
|---|---|
| Enter | Thi triển skill đang chọn |
| S | Trình diễn: đứng 5 giây rồi lần lượt mọi skill |
| Space | Dừng / chạy tiếp |
| E | Bật/tắt hiệu ứng đồ |
| G | Bật/tắt bloom (game gốc không có) |
| B | Bật/tắt bóng đổ |
| M | Bật/tắt cách trộn màu giống client |
| A | Tự xoay camera |
| R | Đặt lại camera |
| T hoặc F1 | Ẩn/hiện toàn bộ chữ và bảng |
| U | Ẩn/hiện riêng bảng |
| H | Ẩn/hiện dòng hướng dẫn |
| F12 | Chụp ảnh 4K vào thư mục dữ liệu của app (`%APPDATA%\Godot\app_userdata\`) |
| Esc | Thoát |
| Chuột | Kéo trái: xoay · kéo phải/giữa: dời · lăn: thu phóng |

## Tham số dòng lệnh
Viết sau dấu `--`:

```
bin\MU_FairyElf_Godot.exe -- --nohud --level=15 --skill=triple_shot
```

| Tham số | Ý nghĩa |
|---|---|
| `--nohud` | Ẩn chữ và bảng |
| `--level=<0-15>` | Cấp đồ |
| `--equip=slot:id,slot:id` | Chọn đồ, ví dụ `right:4_67` |
| `--skill=<khóa>` | Thi triển skill |
| `--yaw=<độ>` | Góc xoay camera |
| `--showcase` | Vào chế độ trình diễn |
| `--shadow=0\|1`, `--gamma=0\|1`, `--bloom=0\|1` | Bật/tắt bóng, màu client, bloom |
| `--autoshot=<png>` | Chụp ảnh rồi thoát; kèm `--frames=<số khung>` hoặc `--t=<giây>` |

## Cấu trúc
| Thư mục / file | Nội dung |
|---|---|
| `main.tscn`, `scripts/main.gd` | Cảnh chính: giao diện, camera, phím tắt |
| `scripts/mu_character.gd` | Ghép nhân vật từ các món đồ, ánh sáng theo cấp |
| `scripts/mub.gd` | Đọc file dữ liệu `.mub` |
| `scripts/mu_shadow.gd`, `mu_gamma.gd` | Bóng đổ, trộn màu giống client |
| `scripts/fx/` | Hiệu ứng skill; của class này là `fx_ELF.gd` |
| `shaders/` | Shader thân, ánh kim, cộng sáng, sprite, bóng |
| `data/` | `catalog.json` (danh sách đồ và skill), model, animation, texture |
| `branding/` | Icon và màn hình khởi động |
| `bin/` | Bản chạy |

Code giống hệt `Godot_MU_DarkWizard_001` (project gốc), chỉ khác dữ liệu trong `data/`. Muốn sửa code thì sửa ở 001 rồi chép sang.

Cảnh render ở 3840×2160 với MSAA 8x rồi thu về cửa sổ 1920×1080, nên máy yếu có thể chậm.

## Đóng gói lại exe
```
python D:/MU-Online/_analysis/build_godot_project.py D:/MU-Online/Godot_MU_FairyElf_003
```
Kết quả ghi vào `bin/`. Exe được nén bằng UPX; thêm `--no-upx` nếu không muốn nén.

## Bản quyền
Model, texture, animation và tên gọi lấy từ MU Online, thuộc về Webzen. Project này chỉ để xem và học cá nhân; không phát tán hay bán `data/` và `bin/` khi chưa được Webzen cho phép.
