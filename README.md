# SecurityHook

SecurityHook quét mật khẩu, cookie và token ngay khi bạn bấm **Send** trong Slack. Tin nhắn thông thường được Slack gửi dưới tài khoản của bạn. Khi phát hiện dữ liệu nhạy cảm, tiện ích chặn thao tác gửi, giữ bản nháp và chỉ hiện loại thông tin phát hiện. Việc quét diễn ra trên máy.

## Chọn cách dùng

| Bạn muốn làm gì? | Dùng cách nào? | Khi nào văn bản được quét? |
| --- | --- | --- |
| Chặn tin nhắn nhạy cảm trong app Slack trên Mac | SecurityHook chạy nền trong `macos/` | Khi bạn bấm nút **Send now** của Slack |
| Chặn tin nhắn nhạy cảm trong Slack Web | Tiện ích Chrome trong `slack-extension/` | Khi bạn bấm nút **Send** của Slack |
| Tự động kiểm tra prompt trong Codex desktop hoặc CLI | Hook `UserPromptSubmit` | Sau khi Codex cục bộ nhận prompt, trước khi model xử lý |
| Che dữ liệu trước khi dán vào Codex, ChatGPT Web hoặc Work | **Sao chép văn bản đã quét** trong `compose.py` | Trước khi bạn dán nội dung vào ứng dụng |

## Bật tiện ích trong app Slack trên Mac

1. Từ thư mục dự án, chạy `bash macos/build.sh` bằng Xcode Command Line Tools và Python 3. Sau khi kiểm thử bộ quét, lệnh in ra đường dẫn ứng dụng đã ký cục bộ tại `macos/.build/SecurityHook.app`.
2. Mở ứng dụng. Trong biểu tượng chiếc khiên trên thanh menu, chọn **Cấp quyền Accessibility…**. Bật **SecurityHook** trong **System Settings → Privacy & Security → Accessibility**. Quyền này cho phép ứng dụng đọc ô soạn tin và chặn lần bấm nút Send khi cần. Nếu menu chưa cập nhật, thoát và mở lại SecurityHook.
3. Mở Slack desktop và kiểm tra menu chiếc khiên báo **Đang theo dõi nút Send của Slack**. Trong DM với chính bạn, thử bấm nút **Send now** với `password=DEMO_ONLY_123`. Xác nhận cảnh báo hiện lên, bản nháp vẫn còn và lịch sử chat không có tin đó. Đổi thành `password=[REDACTED]`, bấm lại và kiểm tra tin được gửi. Lặp lại với kênh hoặc thread thử trước khi dùng trong hội thoại thật.

Phiên bản macOS chỉ quét văn bản Slack cung cấp qua Accessibility khi bấm chuột hoặc trackpad vào nút **Send now** trong giao diện tiếng Anh. Phím tắt gửi, gửi theo lịch, đích của liên kết có nhãn và nội dung tệp đính kèm nằm ngoài phạm vi. Nếu nhận diện được nút gửi mà không đọc được bản nháp, SecurityHook cho thao tác đi tiếp và ghi trạng thái trong menu chiếc khiên. Hãy thử lại bằng dữ liệu giả nếu Slack cập nhật giao diện. Bản nháp được xử lý trong bộ nhớ và nội dung không được ghi log hoặc gửi ra ngoài.

[Quản lý quyền Accessibility trên macOS](https://support.apple.com/guide/mac-help/mh43185/mac)

## Bật tiện ích trong Slack Web

1. Trong Chrome, mở `chrome://extensions`, bật **Developer mode**, bấm **Load unpacked** và chọn thư mục `slack-extension` trong dự án.
2. Mở hoặc tải lại [Slack Web](https://app.slack.com/). Soạn và bấm **Send** trong kênh, DM hoặc thread như bình thường.
3. Để thử, dùng tin nhắn riêng cho chính bạn. Bấm **Send** với `password=DEMO_ONLY_123` và kiểm tra rằng cảnh báo xuất hiện, bản nháp vẫn còn và lịch sử chat không có tin đó. Đổi thành `password=[REDACTED]` rồi bấm **Send** để kiểm tra luồng gửi bình thường.

Tiện ích Chrome áp dụng cho **nút Send trong Slack Web**. Phím tắt gửi trực tiếp từ ô soạn tin, gửi theo lịch và nội dung bên trong tệp đính kèm nằm ngoài phạm vi. Tiện ích dựa vào cấu trúc giao diện của Slack Web, nên hãy chạy lại bước thử bằng dữ liệu giả nếu Slack cập nhật ô soạn tin.

[Cài tiện ích Chrome từ thư mục](https://developer.chrome.com/docs/extensions/get-started/tutorial/hello-world#load-unpacked)

## Che văn bản trước khi dán vào Codex hoặc ChatGPT

Giải nén gói vào một thư mục cố định. Mở Terminal tại thư mục `secret-guard`. Cửa sổ soạn tin cần Python 3.9 trở lên có Tk.

```bash
python3 -m tkinter
python3 compose.py
```

Lệnh đầu mở cửa sổ thử Tk. Đóng cửa sổ thử rồi chạy lệnh thứ hai. Để kiểm tra nhanh, nhập `password=DEMO_ONLY_123` và bấm **Kiểm tra**. Bạn sẽ thấy cảnh báo **Mật khẩu / token có nhãn**.

Để lấy bản đã che, bấm **Sao chép văn bản đã quét**. Công cụ đưa `password=[REDACTED]` vào clipboard. Rà lại nội dung trước khi dán vào Codex hoặc ChatGPT.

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
