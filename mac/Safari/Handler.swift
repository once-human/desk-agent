import Foundation
import SafariServices

/// Safari hands every message from the extension to this small sandboxed
/// program, which passes two fields on to the agent on this Mac: a host name
/// and whether YouTube is making sound. The agent checks both again.
@objc(Handler) final class Handler: NSObject, NSExtensionRequestHandling {
    func beginRequest(with context: NSExtensionContext) {
        let item = context.inputItems.first as? NSExtensionItem
        if let m = item?.userInfo?[SFExtensionMessageKey] as? [String: Any] {
            Bridge.send(host: m["host"] as? String ?? "", youtube: m["youtubeAudible"] as? Bool ?? false)
        }
        context.completeRequest(returningItems: [], completionHandler: nil)
    }
}
