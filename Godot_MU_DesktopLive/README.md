# MU Desktop Live 006

Nhân vật MU sống trên màn hình Windows: đứng và đi lại phía trên taskbar, thỉnh thoảng có quái kéo tới và nhân vật tự dùng skill đánh lại. Có thể bật cảnh map làm hình nền động. Làm bằng Godot 4.7, chỉ chạy trên Windows (Direct3D 12).

## Chạy
Mở `bin\MU_DesktopLive.exe`. Ba file sau phải nằm cùng thư mục:

| File | Dung lượng | Vai trò |
|---|---|---|
| `MU_DesktopLive.exe` | 27 MB | Chương trình chính |
| `MU_DesktopLive.pck` | 130 MB | Dữ liệu |
| `mu_pet_helper.exe` | 9 KB | Lo phần Windows: click xuyên, ẩn khỏi taskbar, gắn làm hình nền, khởi động cùng Windows |

Thoát bằng biểu tượng ở khay hệ thống → **Thoát**.

## Hai chế độ hiển thị
| | Trong suốt (mặc định) | Phong cảnh MU |
|---|---|---|
| Vị trí | Nổi trên mọi cửa sổ | Hình nền, dưới icon desktop |
| Nền | Trong suốt | Một vùng map |
| Chuột | Xuyên qua, trừ trên người nhân vật | Dùng desktop như thường |
| Mở menu | Chuột phải vào nhân vật, hoặc khay hệ thống | Khay hệ thống |

Cả hai đều phủ từ mép trên taskbar lên hết màn hình. Khi thoát hoặc đổi chế độ, hình nền Windows tự trở lại.

## Điều khiển
| Thao tác trên nhân vật | Kết quả |
|---|---|
| Kéo chuột trái | Dời chỗ đứng |
| Lăn chuột | Phóng to / thu nhỏ |
| Nhấp đúp | Thi triển một skill |
| Chuột phải | Mở menu: cài đặt, gọi quái, đổi chế độ, dạo chơi, thoát |

## Cài đặt
| Tab | Tùy chọn |
|---|---|
| **Nhân vật** | Class (5 class của 001–005), cả bộ đồ hoặc từng món, cấp +0 đến +15, hiệu ứng |
| **Thế giới** | Chế độ hiển thị, bản đồ, địa điểm, dạo chơi |
| **Hiển thị** | Kích thước, vị trí, màn hình, FPS, góc nhìn 15–55°, hướng nhân vật, bóng và độ đậm (mặc định 100%), bloom, số sát thương, thanh máu |
| **Quái vật** | Tự gọi quái, thời gian giữa các đợt (mặc định 40–110 giây), số quái (5), tỉ lệ boss (20%), tỉ lệ quái vàng (10%), chọn map quái, gọi ngay |
| **Hệ thống** | Khởi động cùng Windows, hướng dẫn, thoát |

Cài đặt lưu ở `%APPDATA%\Godot\app_userdata\MU Desktop Live 006\settings.cfg`. Xóa file này để về mặc định.

## Nội dung
**Phong cảnh (8 map, 12 địa điểm)**

| Map | Địa điểm |
|---|---|
| Noria (mặc định) | Đồng hoa Noria, Cánh đồng hoa phía Tây |
| Lorencia | Hàng rào ngoài thành, Đồng cỏ phía Bắc |
| Atlans | Rạn san hô đáy biển |
| Devias | Cánh đồng tuyết |
| Aida | Rừng Aida |
| Elbeland | Bãi lau sậy, Làng Elbeland |
| Karutan | Hẻm núi Karutan |
| Tarkan | Phế tích sa mạc, Ốc đảo Tarkan |

**Quái (45 loài, cấp cao)** thuộc Lost Tower, Atlans, Tarkan, Icarus, Kalima, Vùng Đất Thử Thách, Aida, Crywolf, Kanturu, Raklion, Đầm Lầy Yên Tĩnh, sự kiện xâm lược (Rồng Đỏ, Phù Thủy Trắng) và Quái Vàng. Mỗi đợt kéo tới từ 2–4 hướng; thỉnh thoảng boss của map (Kundun, Balgass, Medusa, Selupan, Nightmare, Erohim, Hell Maine…) xuất hiện cuối đợt, kèm hào quang dưới chân; đôi khi một con quái vàng chen vào đợt.

**Dạo chơi** (mặc định tắt): không có quái, nhân vật đi quanh mỗi địa điểm khoảng 60–90 giây rồi sang nơi khác.

## Cấu trúc
| Thư mục / file | Nội dung |
|---|---|
| `scripts/pet/pet_main.gd` | Cửa sổ, camera, menu, đổi chế độ |
| `scripts/pet/pet_battle.gd` | Đợt quái, AI nhân vật và quái, sát thương, dạo chơi |
| `scripts/pet/pet_settings.gd`, `pet_settings_ui.gd` | Lưu cài đặt, cửa sổ cài đặt |
| `scripts/mu_character.gd`, `mu_monster.gd` | Nhân vật, quái |
| `scripts/mu_terrain.gd`, `mu_terrain_fx.gd` | Địa hình, vật thể, cá, bướm, chim |
| `scripts/fx/` | Hiệu ứng skill của nhân vật và quái |
| `shaders/` | Shader nhân vật, quái, địa hình, cỏ, bóng |
| `scenes/` | Cảnh thử riêng: quái, địa hình |
| `data/` | Đồ trang bị (91 MB), map (30 MB), quái, hiệu ứng |
| `tools/` | `mu_pet_helper.exe` (mã nguồn: `_analysis/desktop_live/helper/`) |

Tài liệu thiết kế: `D:\src\Desktop-live\_analysis\desktop_live\DESIGN.md` và `DESIGN2.md`.

## Tham số thử nghiệm
Viết sau dấu `--`:

```
bin\MU_DesktopLive.exe -- --class=DK --scenery=1 --terrain_map=lorencia --wave
```

| Tham số | Ý nghĩa |
|---|---|
| `--class=DW\|DK\|ELF\|MG\|DL` | Chọn class |
| `--scenery=0\|1` | Trong suốt / phong cảnh |
| `--terrain_map=`, `--spot=` | Map và địa điểm (khóa trong `data/maps/maps.json`) |
| `--walk=1` | Dạo chơi |
| `--wave` (kèm `--map=`) | Gọi ngay một đợt quái |
| `--monster=kundun,medusa` | Gọi ngay những con quái này (khóa trong `data/monsters/monsters.json`) |
| `--pitch=`, `--size_px=`, `--shadow_alpha=` | Góc nhìn, kích thước, độ đậm bóng (0–1) |
| `--wing=12_40`, `--right=0_14`, `--left=6_14`, `--mount=darkhorse` | Đeo thử cánh/áo choàng, vũ khí, thú cưỡi (`none` để bỏ); không lưu |
| `--hero_yaw=` | Hướng nhân vật (độ, 0 = nhìn về phía người xem) |
| `--settings` | Mở sẵn cài đặt |
| `--shots=4,8 --shot_prefix=D:/x/s` | Chụp ở giây 4 và 8 rồi thoát |

Đổi cài đặt trong lúc chạy thử sẽ lưu luôn các giá trị này.

## Đóng gói lại exe
```
python D:/src/Desktop-live/_analysis/build_godot_project.py D:/src/Desktop-live/MU_DesktopLive
```
Phải giữ driver Direct3D 12: với Vulkan, nền trong suốt thành màu đen.

## Hạn chế đã biết
- Màu Devias, Karutan, Atlans lệch so với ảnh chụp game bản mới.
- Thiếu khói, lá rơi và ánh kim trên vài vật thể; viền lá cây còn cứng.
- Cây che trận đánh sẽ tự mờ đi; game gốc không có điều này.
- Chế độ phong cảnh mới được kiểm tra bằng lệnh hệ thống, chưa nhìn trực tiếp trên desktop.
- Log có lỗi "image is empty", chưa tìm nguyên nhân; chưa thấy ảnh hưởng gì.

## Bản quyền
Model, texture, animation, map và tên gọi lấy từ MU Online, thuộc về Webzen. Chương trình chỉ để dùng cá nhân; không phát tán hay bán `data/`, `bin/` hoặc `bin.zip` khi chưa được Webzen cho phép.
