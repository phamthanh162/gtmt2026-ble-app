# Hướng dẫn build App GTMT 2026 cho iPhone (.ipa) & Android (.apk) bằng GitHub Actions

## Bước 1: Đưa code lên GitHub (miễn phí)
1. Tạo 1 repository mới trên [GitHub](https://github.com/new) (ví dụ: `gtmt2026-ble-app`).
2. Giải nén file `gtmt2026_mobile_app.zip` vào một thư mục trên Windows, mở PowerShell trong thư mục đó và đẩy lên GitHub:
   ```powershell
   git init
   git add .
   git commit -m "GTMT 2026 Flutter BLE App"
   git branch -M main
   git remote add origin https://github.com/<TEN_TAI_KHOAN>/gtmt2026-ble-app.git
   git push -u origin main
   ```

## Bước 2: Tải file cài đặt từ GitHub Actions
1. Vào tab **Actions** trên repo GitHub của bạn -> chọn workflow **Build iOS (.ipa) and Android (.apk)** (chờ ~3-5 phút cho cả 2 job chạy xong dấu tích xanh).
2. Kéo xuống mục **Artifacts** ở cuối trang:
   - **`gtmt2026-ios-ipa`** -> tải về và giải nén ra file `gtmt2026_ios_unsigned.ipa` (dùng cho iPhone).
   - **`gtmt2026-android-apk`** -> tải về giải nén ra file `app-release.apk` (dùng cho Android nếu cần).

## Bước 3: Cài lên iPhone từ Windows 11 bằng Sideloadly (Miễn phí)
1. Cài **iTunes** (bản tải trực tiếp từ Apple, không phải Microsoft Store) và **[Sideloadly](https://sideloadly.io/)** trên Windows 11.
2. Cắm iPhone vào máy tính bằng cáp USB -> bấm **Tin cậy (Trust)** trên iPhone.
3. Mở **Sideloadly**:
   - Kéo thả file `gtmt2026_ios_unsigned.ipa` vào ô IPA.
   - Nhập **Apple ID** của bạn -> bấm **Start**.
4. Trên iPhone: vào **Cài đặt -> Cài đặt chung -> Quản lý VPN & Thiết bị -> Tin cậy Apple ID** vừa nhập là mở app chạy ngay!

## Mẹo test ngay ở nhà khi mới có 1 Kit (Node 1)
- Bấm **Quét BLE**: Tab **Cảm biến (Câu 1)** sẽ hiện dữ liệu thực từ `GTMT_N1` (Nhiệt độ, Độ ẩm, Ánh sáng, RSSI).
- Gạt công tắc **Demo 3N** ở góc phải trên để giả lập thêm Node 2 & Node 3 -> sang Tab **Định vị (Câu 2)** xem trước bản đồ 4 phòng và thuật toán Kalman + Tam giác đạc hoạt động!
