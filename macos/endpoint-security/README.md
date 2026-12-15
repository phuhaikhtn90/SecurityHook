# Scan Slack attachments with Endpoint Security

The development build can deny file reads by Slack Desktop when macOS reports an `AUTH_OPEN` event. The filter identifies Slack and Slack Helper by their code signatures. It scans supported text files, PDFs, Word documents (`.docx`), Excel workbooks (`.xlsx`), and PowerPoint presentations (`.pptx`) in the Slack user's Desktop, Documents, and Downloads folders. The scanner uses the SecurityHook [rules catalog](../../secret-guard/rules.json) and [Slack policy](../../secret-guard/policy.json).

Development signing requires a provisioning profile for the app (`vn.securityhook.slack-desktop`) with the System Extension entitlement and a profile for the extension (`vn.securityhook.slack-desktop.endpointsecurity`) with the Endpoint Security entitlement. Both profiles must belong to the same Apple Developer team and include the test Mac.

Run this command from the project root.

```bash
bash macos/build-endpoint-security.sh \
  "$HOME/Downloads/SecurityHook_Endpoint_Security_Development.provisionprofile" \
  "$HOME/Downloads/SecurityHook_App_Development.provisionprofile"
```

The build is available at `macos/.build/endpoint-security/SecurityHook.app`. The signed bundle includes both provisioning profiles, which contain test device information. Keep it on the development Mac.

## Activate and test

1. Quit any running copy of SecurityHook. Copy the signed build to `/Applications`, open it, and select **Enable Slack attachment scanning…** from the shield menu. Approve the system extension in System Settings and grant it **Full Disk Access** when macOS prompts you.
2. Run `systemextensionsctl list` to check the extension. The log message **Slack file-open protection is running.** confirms that the extension created an Endpoint Security client and subscribed to events.
3. In Downloads, create one test file containing `Meeting agenda` and another containing `password=DEMO_ONLY_123`. In a Slack DM with yourself, try both **+ → Upload from your computer** and dragging the files from Finder. Slack should accept the clean file and show a read error for the sensitive file. A blocked event should also appear in the log. You can discard the test draft before clicking **Send**.
4. To stop the test, select **Disable Slack attachment scanning…** from the shield menu.

```bash
log show --last 10m --predicate 'subsystem == "vn.securityhook.slack-desktop.endpointsecurity"'
```

If macOS rejects the development build, use the error code from the menu or the log to distinguish signing, distribution, and permission problems. [Install system extensions and drivers](https://developer.apple.com/documentation/systemextensions/installing-system-extensions-and-drivers)

## Supported files and limits

- Text files support UTF-8 and UTF-16 with a byte-order mark, up to 512 KiB per file. If a file within scope cannot be read or the scan times out, the extension denies the read.
- The scanner reads the PDF text layer, up to 5 MiB, 30 pages, and 512 KiB of extracted text. It blocks locked or malformed PDFs, files that exceed those limits, and PDFs with pages whose text cannot be read. OCR for text in images embedded in PDF pages is outside its scope.
- Office files support up to 5 MiB per file, 2 MiB of XML, and 512 KiB of extracted text. The scanner reads Word text and comments, Excel cell values, and PowerPoint slide text and notes.
- Images, embedded Office files, legacy Office formats, standalone archives, clipboard content, and files outside the supported folders are outside the scan's scope.
- Endpoint Security can deny new file opens in scope. Data that Slack has already read stays available to Slack. Test each upload method on the Slack version you use.
- The log records result types and omits file names, file contents, and matched values.
