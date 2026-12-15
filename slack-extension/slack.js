(() => {
  const sendSelector = 'button[data-qa="texty_send_button"], button[data-qa="send_message_button"]';
  const editorSelector = [
    '[data-qa="texty_input"][contenteditable="true"]',
    '[data-qa="texty_input"] [contenteditable="true"]',
    '[data-qa="message_input"][contenteditable="true"]',
    '[data-qa="message_input"] [contenteditable="true"]',
    '.ql-editor[contenteditable="true"]',
  ].join(", ");

  let warning;

  function editorFor(button) {
    // Resolve the editor from this button on each click. A channel and its thread
    // can have independent drafts, so never use the first editor on the page.
    const boundary = button.closest(".c-wysiwyg_container")?.parentElement ?? document.body;
    for (let parent = button.parentElement; parent && parent !== boundary; parent = parent.parentElement) {
      const sends = [...parent.querySelectorAll(sendSelector)].filter((element) => element.getClientRects().length);
      if (sends.length !== 1) return null;
      const editors = [...parent.querySelectorAll(editorSelector)].filter((element) => element.getClientRects().length);
      if (editors.length) return editors.length === 1 ? editors[0] : null;
    }
    return null;
  }

  function clearWarning() {
    if (!warning) return;
    warning.observer.disconnect();
    warning.element.remove();
    warning = undefined;
  }

  function warn(editor, kinds) {
    clearWarning();
    const element = document.createElement("div");
    element.className = "securityhook-slack-warning";
    element.setAttribute("role", "alert");
    element.textContent = `SecurityHook blocked this message after detecting ${kinds.join(", ")}. Redact or remove sensitive values before sending again.`;
    document.body.append(element);

    const observer = new MutationObserver(() => {
      if (!editor.isConnected || !editor.getClientRects().length) clearWarning();
    });
    observer.observe(document.body, { childList: true, subtree: true });
    warning = { editor, element, observer };
  }

  window.addEventListener("click", (event) => {
    const button = event.target instanceof Element && event.target.closest(sendSelector);
    if (!button || button.disabled || button.getAttribute("aria-disabled") === "true") return;

    const editor = editorFor(button);
    if (!editor) return;

    const links = [...editor.querySelectorAll("a[href]")].map((link) => link.getAttribute("href"));
    const kinds = findSensitiveKinds([editor.innerText, ...links]);
    if (!kinds.length) {
      clearWarning();
      return;
    }

    event.preventDefault();
    event.stopImmediatePropagation();
    warn(editor, kinds);
  }, { capture: true });

  window.addEventListener("input", (event) => {
    if (warning?.editor.contains(event.target)) clearWarning();
  }, { capture: true });
})();
