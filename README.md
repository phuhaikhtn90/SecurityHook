# SecurityHook

Kiểm tra mật khẩu, cookie và token trong bản nháp trước khi gửi. SecurityHook quét văn bản trên máy bằng `guard.py`. Công cụ không ghi bản nháp, bot token hoặc kết quả quét ra tệp. Cảnh báo chỉ nêu loại dữ liệu phát hiện.

## Chọn cách dùng

| Bạn muốn làm gì? | Dùng cách nào? | Khi nào văn bản được quét? |
| --- | --- | --- |
| Gửi tin nhắn Slack bằng bot | **Gửi Slack** trong `compose.py` | Trước khi cửa sổ soạn tin gọi Slack API |
| Tự động kiểm tra prompt trong Codex desktop hoặc CLI | Hook `UserPromptSubmit` | Sau khi Codex cục bộ nhận prompt, trước khi model xử lý |
| Che dữ liệu trước khi dán vào Codex, ChatGPT Web hoặc Work | **Sao chép văn bản đã quét** trong `compose.py` | Trước khi bạn dán nội dung vào ứng dụng |

## Mở cửa sổ soạn tin

Giải nén gói vào một thư mục cố định. Mở Terminal tại thư mục `secret-guard`. Cửa sổ soạn tin cần Python 3.9 trở lên có Tk.

```bash
python3 -m tkinter
python3 compose.py
```

Lệnh đầu mở cửa sổ thử Tk. Đóng cửa sổ thử rồi chạy lệnh thứ hai. Để kiểm tra nhanh, nhập `password=DEMO_ONLY_123` và bấm **Kiểm tra**. Bạn sẽ thấy cảnh báo **Mật khẩu / token có nhãn**.

Để lấy bản đã che, bấm **Sao chép văn bản đã quét**. Công cụ đưa `password=[REDACTED]` vào clipboard. Rà lại nội dung trước khi dán vào Slack, Codex hoặc ChatGPT. Hai nút này hoạt động mà không cần điền thông tin Slack.

## Gửi tin nhắn Slack

1. Tạo bot tại [Slack Apps](https://api.slack.com/apps). Thêm quyền **Bot Token Scopes → chat:write**, cài app vào workspace và mời bot vào kênh thử.
2. Trong cửa sổ soạn tin, điền ID kênh và bot token bắt đầu bằng `xoxb-`. Token được dùng trong phiên đang mở. Tin nhắn hiển thị dưới tên bot.
3. Nhập văn bản và bấm **Gửi Slack**. Nếu nội dung khớp mẫu nhạy cảm, **Không** sẽ hủy gửi và giữ bản nháp. **Có** sẽ gửi bản gốc. Nội dung không khớp mẫu được gửi ngay khi bấm nút.
4. Để thử cửa sổ xác nhận mà không đăng tin, dùng `password=DEMO_ONLY_123` và chọn **Không**. Muốn gửi bản đã che, hãy sao chép bản đã quét và dán lại vào ô soạn tin. Kiểm tra nội dung trước khi gửi.

SecurityHook chỉ kiểm tra văn bản gửi từ cửa sổ này. Nút **Send** trong Slack, tin nhắn đã gửi và tệp đính kèm nằm ngoài phạm vi. Slack Enterprise+ có DLP riêng để kiểm tra nội dung đã gửi theo chính sách của tổ chức.

[Slack chat.postMessage](https://docs.slack.dev/reference/methods/chat.postMessage/) · [Slack DLP](https://slack.com/help/articles/12914005852819-Slack-data-loss-prevention)

## Bật hook trong Codex

1. Mở Terminal tại thư mục `secret-guard` và chạy lệnh dưới đây. Cấu hình JSON in ra có đường dẫn tuyệt đối tới Python và `guard.py`.

   ```bash
   python3 guard.py hook-config
   ```

2. Thêm cấu hình vào `~/.codex/hooks.json` cho tài khoản macOS hiện tại hoặc `<repo>/.codex/hooks.json` cho dự án đã được tin cậy. Nếu tệp đã có hook, thêm phần tử mới vào mảng `hooks.UserPromptSubmit` và giữ các mục hiện có. Tạo lại cấu hình nếu di chuyển thư mục.
3. Mở **Settings → Hooks** hoặc **Review hooks** nếu có trong ứng dụng Codex. Trong CLI, dùng `/hooks`. Duyệt và tin cậy hook.
4. Trong chat thử, gửi `password=DEMO_ONLY_123` để xác nhận hook chặn prompt và báo loại phát hiện. Sau đó gửi `password=[REDACTED]` để kiểm tra lượt bình thường.

Hook chỉ quét văn bản của prompt. Các hook khác có thể nhận cùng prompt. Tệp đính kèm, ảnh và nội dung công cụ đọc sau đó nằm ngoài phạm vi quét. ChatGPT Work dùng môi trường quản lý riêng. Để che dữ liệu trước khi ứng dụng nhận prompt, dùng **Sao chép văn bản đã quét**.

[Codex Hooks](https://learn.chatgpt.com/docs/hooks) · [Phạm vi cấu hình Codex](https://learn.chatgpt.com/docs/developer-settings?surface=cli)

## Dữ liệu nào được nhận diện?

- Mật khẩu, API key, token và mã phiên có nhãn.
- Header `Cookie` và `Set-Cookie`, cùng một số dạng truyền cookie qua `curl`.
- Token Bearer, JWT và một số định dạng token của Slack, GitHub và OpenAI.
- Khóa riêng PEM và mật khẩu trong URL.

Bộ quét dựa trên mẫu. Giá trị đứng riêng hoặc có định dạng khác có thể bị bỏ sót. Dữ liệu minh họa cũng có thể kích hoạt cảnh báo.
