# SecurityHook

SecurityHook is a macOS menu bar app that scans Slack and ChatGPT drafts for passwords, cookies, tokens, and other sensitive data before supported send actions. When it detects a match, it blocks the send, keeps the draft, and identifies the type of data detected.

## Choose a setup

| Where you work | Component | When it scans |
| --- | --- | --- |
| Slack and ChatGPT on Mac | Menu bar app in `macos/` | When you use a supported send button or keyboard shortcut |
| Slack attachments on Mac | [Endpoint Security](macos/endpoint-security/README.md) | When Slack opens a supported file |
| Slack Web | Chrome extension in `slack-extension/` | When you click **Send** |
| Codex Local and CLI | `UserPromptSubmit` hook | Before the prompt reaches the model |

## Enable the macOS menu bar app

1. Install Xcode Command Line Tools and Python 3. From the project root, run `bash macos/build.sh`. The script runs the scanner tests and prints the path to `macos/.build/SecurityHook.app`.
2. If SecurityHook is running, select **Quit SecurityHook** from the shield menu and open the new build. Select **Grant Accessibility access…** and enable **SecurityHook** in **System Settings → Privacy & Security → Accessibility**. Check the Slack and ChatGPT status indicators in the shield menu. To start SecurityHook at login, add it under **System Settings → General → Login Items & Extensions**.
3. Open a Slack DM with yourself. Enter the sample below and click **Send now**. Confirm that a warning appears, the draft stays in the composer, and the test message is absent from the chat history. Repeat with your Slack send shortcut. In ChatGPT Desktop, repeat the test with the send button and Return.

   ```text
   Here is my password
   password=`DEMO_ONLY_123`
   ```

4. Change the sample to `password=[REDACTED]` and check that sending works. If the menu reports **Send stopped · Could not read the draft**, SecurityHook intercepted the send and could not inspect the draft. If the sample goes through, test the send button and shortcut separately to identify which action the app missed.

SecurityHook scans text drafts exposed through Accessibility. Its keyboard filter checks Return or ⌘Return in supported composers. It preserves Shift+Return and also preserves Return when Slack indicates it inserts a new line. Scheduled sends and other actions that Accessibility does not expose are outside this feature's scope. For supported Slack attachments, use the [Endpoint Security build](macos/endpoint-security/README.md). SecurityHook processes drafts in memory and displays the result and detection type. It keeps draft contents on the device and out of its logs.

[Manage Accessibility access on macOS](https://support.apple.com/guide/mac-help/mh43185/mac) · [Set your Enter key preference in Slack](https://slack.com/help/articles/115005523006-Set-your-Enter-key-preference)

## Enable the Chrome extension for Slack Web

1. In Chrome, open `chrome://extensions`, turn on **Developer mode**, click **Load unpacked**, and select the project's `slack-extension` folder.
2. Open or reload [Slack Web](https://app.slack.com/). Use the **Send** button in a channel, DM, or thread.
3. To test, open a DM with yourself. Click **Send** with `password=DEMO_ONLY_123` and confirm that the warning appears, the draft stays in the composer, and the test message is absent from the chat history. Change it to `password=[REDACTED]` and confirm that sending works.

The Chrome extension covers the **Send** button. Composer shortcuts, scheduled sends, and attachment contents are outside its scope. Repeat the test with sample data after Slack changes the composer interface.

[Load an unpacked Chrome extension](https://developer.chrome.com/docs/extensions/get-started/tutorial/hello-world#load-unpacked)

## Enable the Codex hook

1. Open Terminal in `secret-guard` and run the following command. The generated JSON contains the absolute paths to Python and `guard.py`.

   ```bash
   python3 guard.py hook-config
   ```

2. Add the configuration to `~/.codex/hooks.json` for the current macOS account or to `<repo>/.codex/hooks.json` for a trusted project. If the file already contains hooks, add the new entry to `hooks.UserPromptSubmit` and keep the existing entries. Regenerate the configuration if you move the project folder.
3. Review and trust the hook in **Settings → Hooks** or **Review hooks** in the Codex app, or use `/hooks` in the CLI.
4. In a test chat, send `password=DEMO_ONLY_123` and confirm that the hook blocks the prompt and reports the detection type. Then send `password=[REDACTED]` to confirm that a redacted prompt goes through.

The hook scans prompt text. Other hooks may receive the same prompt. Attachments, images, and content read by tools after submission are outside its scope. Use the menu bar app to scan supported send actions in ChatGPT Desktop.

[Codex hooks](https://learn.chatgpt.com/docs/hooks) · [Codex configuration scopes](https://learn.chatgpt.com/docs/developer-settings?surface=cli)

## Manage Slack and Codex policies

From the project root, run the following command and open the [local settings page](http://127.0.0.1:8765/).

```bash
python3 -B admin/server.py
```

The page displays the [rules catalog](secret-guard/rules.json). Search by name, filter by category, inspect detection patterns, edit alert names, and turn individual rules on or off in the **Slack** and **Codex** columns. The app-level switches pause all rules for each app and preserve your per-rule settings. Click **Save changes** to write the policy to [policy.json](secret-guard/policy.json).

Slack Desktop uses the Slack policy for drafts and supported attachments in the current build. For Slack Web, reload the Chrome extension and the Slack tab after saving. The Codex hook applies the Codex policy to the next prompt it scans. ChatGPT Desktop uses the default catalog. The settings page listens on the local device and does not collect scanned content.

## What SecurityHook detects

The macOS app, Slack Web extension, and Codex hook share a [rules catalog](secret-guard/rules.json). Pattern matching and checksum validation run locally. Alerts show the detection type.

| Category | Examples |
| --- | --- |
| Credentials | Labeled passwords and keys, cookies, HTTP Basic and Bearer credentials, JWTs, PEM private keys, and URLs containing passwords |
| Service keys | Selected token formats for GitHub, GitLab, Slack, OpenAI, AWS, Google, Stripe, npm, PyPI, SendGrid, Hugging Face, Shopify, and DigitalOcean |
| Personal data | Vietnamese citizen ID numbers (CCCD), labeled Vietnamese phone numbers, labeled email addresses, and labeled one-time codes |
| Financial data | Payment card numbers with a valid Luhn checksum, labeled CVV/CVC codes, and labeled bank account numbers |

Some rules need a label to identify the value, such as `CCCD:` for a Vietnamese citizen ID number. Standalone values, new formats, and content in unsupported attachments may go undetected. The Luhn checksum checks the structure of a card number. It can also match test data that follows the expected format.

## Improve and contribute rules

When you find a missed match or false positive, reproduce it with sample data. Preserve details that affect detection, including Vietnamese labels, backticks, newlines, and spacing. Note the app and send action you used. Include only sample data and the expected outcome in an issue or pull request.

1. Edit [rules.json](secret-guard/rules.json). Keep the existing `id` when updating a rule. Use a new `id` for a new rule and include a reference URL when available. Each rule needs at least one `match` example and one `ignore` example.
2. Use named groups such as `(?<value>…)` to isolate the sensitive value. List them in `groups` in the order they appear in the expression. Keep expressions compatible with JavaScript, ICU, and Python. The scanners run the same shared examples.
3. Regenerate the Slack Web catalog and run the checks from the project root.

   ```bash
   python3 -B secret-guard/check_rules.py --write
   node tests/check_web_rules.cjs
   bash macos/build.sh
   ```

4. Include the rules, examples, and `slack-extension/rules.generated.js` in the same pull request. Test an ordinary message to check for false positives. Open the updated macOS build and reload both the Chrome extension and the Slack tab. Codex reads the updated catalog when the hook runs.

The catalog draws on the rule structure of [Gitleaks](https://github.com/gitleaks/gitleaks), the formats listed by [GitHub Secret Scanning](https://docs.github.com/en/code-security/reference/secret-security/supported-secret-scanning-patterns), the context and checksum handling of [Microsoft Presidio](https://microsoft.github.io/presidio/supported_entities/), and the review workflow of [Yelp detect-secrets](https://github.com/Yelp/detect-secrets). Rules improve through test cases and review. SecurityHook does not collect drafts for training or contact service providers to verify keys.
