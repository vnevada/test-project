ĐỒ ÁN SEM4 — PUBLIC PROJECT v2.3.0 | GOOGLE OAUTH
==================================================
Chỉ đăng nhập bằng Google (không có form Register/Password). Visitor vẫn xem Roadmap và Activity History công khai. SEM4 Team được cấp quyền theo email Google đã xác minh; Manager cấp/thu hồi quyền trong Web Tools.

CÀI ĐẶT / NÂNG CẤP DỰ ÁN CŨ
1. Sao lưu Supabase hiện tại. Chạy toàn bộ database.sql trong SQL Editor của project hiện tại (hoặc project mới). Script giữ nguyên phases, tasks và audit cũ, chỉ tạo mẫu nếu cài mới. Bảng Discord cũ reborn_team_members được giữ lại nhưng không cấp quyền nữa.
2. Cấp Manager: sửa email thật trong câu INSERT cuối database.sql, bỏ dấu -- trên các dòng SQL rồi chạy riêng. Cấp lại các thành viên cũ bằng email thật; không tự suy đoán ánh xạ Discord sang Gmail. Có thể xem bảng Discord cũ trong SQL Editor.
3. Google Cloud Console: tạo/cấu hình OAuth consent screen, thêm test users nếu ứng dụng ở Testing. Tạo OAuth Client ID loại Web application. Authorized redirect URI là callback chính xác do Supabase cung cấp (thường https://<project-ref>.supabase.co/auth/v1/callback).
4. Supabase Dashboard > Authentication > Sign In / Providers: bật Google, nhập Client ID và Client Secret. Tắt Discord, Email/password và các provider không dùng. Cho phép tạo user mới qua OAuth (không phải form đăng ký). Thu hồi các phiên Discord cũ nếu đã có, đặc biệt với tài khoản liên kết nhiều provider; yêu cầu người dùng đăng nhập lại bằng Google. SQL xác minh Google identity thuộc auth.uid() và email đã xác thực, không dựa trên metadata người dùng tự sửa.
5. Authentication > URL Configuration: Site URL và Redirect URLs phải trỏ đúng URL website (ví dụ https://username.github.io/repo/ và URL index.html nếu truy cập qua đó). Với localhost, dùng đúng URL và port. Xem https://supabase.com/docs/guides/auth/social-login/auth-google
6. Điền supabaseUrl và supabasePublicKey trong config.js. Chỉ dùng publishable/anon key. Không đưa OAuth Client Secret hoặc service_role key vào source/frontend.
7. Storage: database.sql tạo bucket PRIVATE reborn-previews và policy đọc theo quyền SEM4 Team. Upload 6 HTML trong thư mục Private Preview Upload ở cấp ngoài vào root bucket, không upload vào thư mục con. Nếu bucket cũ đã có preview đúng thì có thể giữ nguyên hoặc thay bằng bản mới. Không publish preview nội bộ trên GitHub Pages.
8. Deploy CHỈ nội dung thư mục Public Project lên hosting static. Không deploy Private Preview Sources, Private Preview Upload hoặc Local Project. Nếu đã public preview trên hosting cũ, xóa các file đó khỏi bản deploy cũ (và xử lý lịch sử repo nếu từng công khai nội dung nhạy cảm).
9. Test 3 vai trò: Visitor xem Roadmap và history đã lọc brief; Google không có quyền vẫn Visitor; Manager và SEM4 Team xem nội bộ, sửa task. Manager mở Web Tools để thêm email và thu hồi quyền. F5 và Alt+Tab giữ phiên; token refresh không tự reset trang.

GHI CHÚ
- Google login tự tạo auth user ở lần đăng nhập đầu tiên. Không tạo trang đăng ký.
- Public history chỉ trả trường công khai và ẩn tên actor; team xem đầy đủ lịch sử.
- Preview nội bộ được đóng gói thành HTML độc lập; cần internet cho các CDN font/icon sẵn có trong demo.
- Chưa kiểm thử OAuth/SQL trên Supabase thật vì không có credentials. Kiểm tra bằng project staging trước production.
