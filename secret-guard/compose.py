"""Local text redaction helper for Codex and ChatGPT."""
import tkinter as tk
from tkinter import ttk

from guard import scan


class Composer:
    def __init__(self, root):
        self.root = root
        self.status = tk.StringVar(value="Sẵn sàng")
        root.title("Kiểm tra thông tin nhạy cảm")
        root.minsize(540, 365)
        frame = ttk.Frame(root, padding=16)
        frame.pack(fill="both", expand=True)
        frame.columnconfigure(0, weight=1)
        frame.rowconfigure(2, weight=1)

        ttk.Label(frame, text="Che thông tin trước khi dán vào Codex hoặc ChatGPT").grid(
            row=0, sticky="w", pady=(0, 12),
        )
        ttk.Label(frame, text="Nội dung").grid(row=1, sticky="w", pady=(8, 4))

        self.draft = tk.Text(frame, wrap="word", height=12, undo=False)
        self.draft.grid(row=2, sticky="nsew")
        self.draft.focus_set()
        buttons = ttk.Frame(frame)
        buttons.grid(row=3, sticky="ew", pady=10)
        self.check = ttk.Button(buttons, text="Kiểm tra", command=self.check_draft)
        self.check.pack(side="left")
        self.copy = ttk.Button(buttons, text="Sao chép văn bản đã quét", command=self.copy_draft)
        self.copy.pack(side="left", padx=6)
        ttk.Label(frame, textvariable=self.status, wraplength=500).grid(
            row=4, sticky="w",
        )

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


if __name__ == "__main__":
    root = tk.Tk()
    Composer(root)
    root.mainloop()
