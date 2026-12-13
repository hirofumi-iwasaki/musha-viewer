import Cocoa
import FlutterMacOS

@main
class AppDelegate: FlutterAppDelegate {
  let finderOpen = FinderOpenReceiver()

  override func application(_ application: NSApplication, open urls: [URL]) {
    finderOpen.receive(urls)
    if let window = application.windows.first(where: { $0 is MainFlutterWindow }) {
      window.deminiaturize(nil)
      window.makeKeyAndOrderFront(nil)
      application.activate(ignoringOtherApps: true)
    }
  }

  override func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
    return true
  }

  override func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool {
    return true
  }
}

/// Keeps the original URL and any explicitly started scope until Dart finishes.
final class FinderOpenReceiver {
  private let extensions: Set<String> = [
    "jpg", "jpeg", "png", "gif", "webp", "bmp", "heic", "heif",
    "tif", "tiff", "psd", "eps", "dng", "nef", "avif",
    "arw", "cr2", "cr3", "raf", "rw2", "orf"
  ]
  private var nextID = 0
  private var pending: [[String: Any]] = []
  private var scopes: [Int: URL] = [:]
  private var channel: FlutterMethodChannel?

  func register(with messenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(name: "musha_viewer/finder_open", binaryMessenger: messenger)
    self.channel = channel
    channel.setMethodCallHandler { [weak self] call, result in
      guard let self = self else { result(nil); return }
      switch call.method {
      case "takePending":
        let events = self.pending
        self.pending.removeAll()
        result(events)
      case "release":
        if let id = call.arguments as? Int, let url = self.scopes.removeValue(forKey: id) {
          url.stopAccessingSecurityScopedResource()
        }
        result(nil)
      default:
        result(FlutterMethodNotImplemented)
      }
    }
  }

  func receive(_ urls: [URL]) {
    nextID += 1
    let id = nextID
    var event: [String: Any] = ["id": id]
    if urls.count == 1, let url = urls.first, url.isFileURL,
       extensions.contains(url.pathExtension.lowercased()) {
      let scoped = url.startAccessingSecurityScopedResource()
      let values = try? url.resourceValues(forKeys: [.isRegularFileKey])
      if values?.isRegularFile == true {
        if scoped { scopes[id] = url }
        event["path"] = url.path
      } else if scoped {
        url.stopAccessingSecurityScopedResource()
      }
    }
    pending.append(event)
    channel?.invokeMethod("available", arguments: nil)
  }

  deinit {
    for url in scopes.values { url.stopAccessingSecurityScopedResource() }
  }
}
