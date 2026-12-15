import AppKit
import SystemExtensions

final class EndpointExtension: NSObject, OSSystemExtensionRequestDelegate {
    private static let bundleID = "vn.securityhook.slack-desktop.endpointsecurity"
    private var pending: OSSystemExtensionRequest?
    private let report: (String) -> Void

    static var isEmbedded: Bool {
        let url = Bundle.main.bundleURL
            .appendingPathComponent("Contents/Library/SystemExtensions")
            .appendingPathComponent(bundleID + ".systemextension")
        return FileManager.default.fileExists(atPath: url.path)
    }

    init(report: @escaping (String) -> Void) {
        self.report = report
    }

    func activate() {
        submit(OSSystemExtensionRequest.activationRequest(forExtensionWithIdentifier: Self.bundleID, queue: .main))
    }

    func deactivate() {
        submit(OSSystemExtensionRequest.deactivationRequest(forExtensionWithIdentifier: Self.bundleID, queue: .main))
    }

    private func submit(_ request: OSSystemExtensionRequest) {
        guard pending == nil else { return }
        pending = request
        request.delegate = self
        report("Slack attachments · Waiting for macOS")
        OSSystemExtensionManager.shared.submitRequest(request)
    }

    func requestNeedsUserApproval(_ request: OSSystemExtensionRequest) {
        report("Slack attachments · Approval required in System Settings")
    }

    func request(_ request: OSSystemExtensionRequest, didFinishWithResult result: OSSystemExtensionRequest.Result) {
        pending = nil
        if result == .willCompleteAfterReboot {
            report("Slack attachments · Restart required")
        } else {
            report("Slack attachments · Request complete. Check permissions in System Settings.")
        }
    }

    func request(_ request: OSSystemExtensionRequest, didFailWithError error: Error) {
        pending = nil
        let message = (error as NSError).localizedDescription
        report("Slack attachments · macOS reported an error: \(message)")
    }

    func request(
        _ request: OSSystemExtensionRequest,
        actionForReplacingExtension existing: OSSystemExtensionProperties,
        withExtension extensionProperties: OSSystemExtensionProperties
    ) -> OSSystemExtensionRequest.ReplacementAction {
        let comparison = extensionProperties.bundleVersion.compare(existing.bundleVersion, options: .numeric)
        return comparison == .orderedDescending ? .replace : .cancel
    }
}
