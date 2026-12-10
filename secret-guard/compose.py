"""Local text composer for Slack and prompt redaction."""
from concurrent.futures import ThreadPoolExecutor
from html import escape
import json
import queue
import re
import tkinter as tk
from tkinter import messagebox, ttk
from urllib.error import HTTPError, URLError
from urllib.request import Request, HTTPRedirectHandler, ProxyHandler, build_opener

from guard import scan


class NoRedirect(HTTPRedirectHandler):
    def redirect_request(self, req, fp, code, msg, headers, newurl):
        return None


def post_message(token, channel, text):
    body = {
        "channel": channel, "text": escape(text, quote=False), "mrkdwn": False,
        "parse": "none", "unfurl_links": False, "unfurl_media": False,
    }
    request = Request(
        "https://slack.com/api/chat.postMessage",
        data=json.dumps(body).encode("utf-8"),
        headers={"Authorization": f"Bearer {token}", "Content-Type": "application/json"},
        method="POST",
    )
    try:
        opener = build_opener(ProxyHandler({}), NoRedirect())
        with opener.open(request, timeout=12) as response:
            outcome = json.loads(response.read(1024 * 1024))
    except HTTPError as error:
        if error.code == 429:
            return "Slack đang giới hạn tốc độ gửi. Hãy đợi rồi thử lại."
        return "Lỗi HTTP. Hãy kiểm tra kênh trước khi thử gửi lại."
    except (OSError, URLError, ValueError):
        return "Không xác nhận được kết quả. Hãy kiểm tra kênh trước khi gửi lại."

    if isinstance(outcome, dict) and outcome.get("ok") is True:
        return None
    code = outcome.get("error") if isinstance(outcome, dict) else None
    if code in ("invalid_auth", "token_revoked", "not_authed", "missing_scope"):
        return "Hãy kiểm tra bot token và quyền chat:write."
    if code in ("channel_not_found", "not_in_channel", "is_archived"):
        return "Hãy kiểm tra ID kênh, trạng thái kênh và quyền tham gia của bot."
    return "Slack từ chối hoặc chưa xác nhận. Hãy kiểm tra kênh trước khi thử lại."


class Composer:
    def __init__(self, root):
        self.root = root
        self.worker = ThreadPoolExecutor(max_workers=1)
        self.results = queue.SimpleQueue()
        self.status = tk.StringVar(value="Sẵn sàng")
        root.title("Kiểm tra thông tin nhạy cảm")
        root.minsize(540, 365)
        frame = ttk.Frame(root, padding=16)
        frame.pack(fill="both", expand=True)
        frame.columnconfigure(1, weight=1)
        frame.rowconfigure(4, weight=1)

        ttk.Label(frame, text="Gửi Slack hoặc che thông tin để dán vào Codex").grid(
            row=0, columnspan=2, sticky="w", pady=(0, 12),
        )
        ttk.Label(frame, text="ID kênh Slack").grid(row=1, column=0, sticky="w", padx=(0, 8))
        self.channel = ttk.Entry(frame)
        self.channel.grid(row=1, column=1, sticky="ew")
        ttk.Label(frame, text="Slack bot token").grid(row=2, column=0, sticky="w")
        self.token = ttk.Entry(frame, show="•")
        self.token.grid(row=2, column=1, sticky="ew", pady=6)
        ttk.Label(frame, text="Nội dung").grid(row=3, columnspan=2, sticky="w", pady=(8, 4))

        self.draft = tk.Text(frame, wrap="word", height=12, undo=False)
        self.draft.grid(row=4, columnspan=2, sticky="nsew")
        self.draft.focus_set()
        buttons = ttk.Frame(frame)
        buttons.grid(row=5, columnspan=2, sticky="ew", pady=10)
        self.check = ttk.Button(buttons, text="Kiểm tra", command=self.check_draft)
        self.check.pack(side="left")
        self.copy = ttk.Button(buttons, text="Sao chép văn bản đã quét", command=self.copy_draft)
        self.copy.pack(side="left", padx=6)
        self.send = ttk.Button(buttons, text="Gửi Slack", command=self.send_draft)
        self.send.pack(side="right")
        ttk.Label(frame, textvariable=self.status, wraplength=500).grid(
            row=6, columnspan=2, sticky="w",
        )
        root.protocol("WM_DELETE_WINDOW", self.close)

    def text(self):
        return self.draft.get("1.0", "end-1c")

    def check_draft(self):
        findings, _ = scan(self.text())
        self.status.set(", ".join(findings) if findings else "Không khớp mẫu bí mật nào.")

    def copy_draft(self):
        text = self.text()
        if not text.strip():
            self.status.set("Chưa có nội dung để sao chép.")
            return
        findings, redacted = scan(text)
        self.root.clipboard_clear()
        self.root.clipboard_append(redacted)
        self.status.set(
            "Đã sao chép bản đã che. Hãy rà soát trước khi dán."
            if findings else "Đã sao chép. Không khớp mẫu bí mật nào, hãy rà soát trước khi dán."
        )

    def send_draft(self):
        channel = self.channel.get().strip()
        token = self.token.get().strip()
        text = self.text()
        if not re.fullmatch(r"[CGD][A-Z0-9]{8,}", channel):
            self.status.set("Hãy nhập ID kênh Slack hợp lệ.")
            return
        if not re.fullmatch(r"xoxb-[A-Za-z0-9-]+", token):
            self.status.set("Hãy nhập Slack bot token bắt đầu bằng xoxb-.")
            return
        if not text.strip() or len(escape(text, quote=False)) > 40_000:
            self.status.set("Hãy nhập nội dung trong giới hạn 40.000 ký tự sau mã hóa.")
            return

        findings, _ = scan(text)
        if findings and not messagebox.askyesno(
            title="Xác nhận gửi nội dung nhạy cảm",
            message=f"Phát hiện {', '.join(findings)}.\n\nGửi bản gốc tới kênh {channel}?",
            detail="Chọn Không để quay lại chỉnh sửa.", default=messagebox.NO, parent=self.root,
        ):
            self.status.set("Đã hủy. Bản nháp vẫn còn.")
            return

        self.send.state(["disabled"])
        self.draft.configure(state="disabled")
        self.status.set("Đang gửi tới Slack…")
        self.worker.submit(self.send_in_background, token, channel, text)
        self.root.after(100, self.poll_result)

    def send_in_background(self, token, channel, text):
        try:
            result = post_message(token, channel, text)
        except Exception:
            result = "Không xác nhận được kết quả. Hãy kiểm tra kênh trước khi gửi lại."
        self.results.put(result)

    def poll_result(self):
        try:
            result = self.results.get_nowait()
        except queue.Empty:
            self.root.after(100, self.poll_result)
            return
        self.draft.configure(state="normal")
        self.send.state(["!disabled"])
        if result is None:
            self.draft.delete("1.0", "end")
        self.status.set(result or "Đã gửi tới Slack.")

    def close(self):
        self.token.delete(0, "end")
        self.worker.shutdown(wait=False)
        self.root.destroy()


if __name__ == "__main__":
    root = tk.Tk()
    Composer(root)
    root.mainloop()
