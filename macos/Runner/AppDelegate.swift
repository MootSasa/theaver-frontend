import Cocoa
import FlutterMacOS

@main
class AppDelegate: FlutterAppDelegate {
  private var deepLinksChannel: FlutterMethodChannel?
  private var pendingInitialLink: String?

  override func applicationDidFinishLaunching(_ notification: Notification) {
    super.applicationDidFinishLaunching(notification)
    if let controller = mainFlutterWindow?.contentViewController as? FlutterViewController {
      let channel = FlutterMethodChannel(
        name: "app.theaver.messenger/native_notifications",
        binaryMessenger: controller.engine.binaryMessenger
      )
      channel.setMethodCallHandler { call, result in
        switch call.method {
        case "setBadgeCount":
          let args = call.arguments as? [String: Any]
          let count = (args?["count"] as? NSNumber)?.intValue ?? 0
          DispatchQueue.main.async {
            NSApp.dockTile.badgeLabel = count > 0 ? (count > 999 ? "999+" : "\(count)") : nil
          }
          result(nil)
        case "cancelAll":
          DispatchQueue.main.async {
            NSApp.dockTile.badgeLabel = nil
          }
          result(nil)
        default:
          result(nil)
        }
      }

      let linksChannel = FlutterMethodChannel(
        name: "app.theaver.messenger/deep_links",
        binaryMessenger: controller.engine.binaryMessenger
      )
      linksChannel.setMethodCallHandler { [weak self] call, result in
        if call.method == "getInitialLink" {
          let initial = self?.pendingInitialLink
          self?.pendingInitialLink = nil
          result(initial)
        } else {
          result(FlutterMethodNotImplemented)
        }
      }
      self.deepLinksChannel = linksChannel
    }
  }

  override func application(_ application: NSApplication, open urls: [URL]) {
    guard let url = urls.first else { return }
    let raw = url.absoluteString
    if let channel = deepLinksChannel {
      channel.invokeMethod("onDeepLink", arguments: raw)
    } else {
      pendingInitialLink = raw
    }
  }

  override func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
    return true
  }

  override func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool {
    return true
  }
}
