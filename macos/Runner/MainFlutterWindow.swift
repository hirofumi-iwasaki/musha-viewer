import Cocoa
import FlutterMacOS
import ImageIO
import UniformTypeIdentifiers

class MainFlutterWindow: NSWindow {
  private let folderAccess = FolderAccess()

  override func awakeFromNib() {
    let flutterViewController = FlutterViewController()
    let windowFrame = self.frame
    self.contentViewController = flutterViewController
    self.setFrame(windowFrame, display: true)

    RegisterGeneratedPlugins(registry: flutterViewController)
    folderAccess.register(with: flutterViewController.engine.binaryMessenger, window: self)
    (NSApp.delegate as? AppDelegate)?.finderOpen.register(with: flutterViewController.engine.binaryMessenger)

    let previewQueue = DispatchQueue(label: "musha-viewer.image-preview")
    let previewChannel = FlutterMethodChannel(
      name: "musha_viewer/image_preview", binaryMessenger: flutterViewController.engine.binaryMessenger)
    previewChannel.setMethodCallHandler { call, result in
      guard call.method == "decode", let input = call.arguments as? FlutterStandardTypedData else {
        result(FlutterMethodNotImplemented)
        return
      }
      previewQueue.async {
        let output: Data? = autoreleasepool {
          let maxBytes = 64 * 1024 * 1024
          guard input.data.count <= maxBytes,
                let source = CGImageSourceCreateWithData(input.data as CFData, nil),
                let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
                let width = properties[kCGImagePropertyPixelWidth] as? Int,
                let height = properties[kCGImagePropertyPixelHeight] as? Int,
                width > 0, height > 0 else { return nil }
          let longest = Double(max(width, height))
          let scale = min(1.0, sqrt(40_000_000.0 / Double(width) / Double(height)))
          let maxDimension = max(1, Int(min(40_000_000.0, floor(longest * scale))))
          guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                  kCGImageSourceCreateThumbnailFromImageAlways: true,
                  kCGImageSourceCreateThumbnailWithTransform: true,
                  kCGImageSourceThumbnailMaxPixelSize: maxDimension
                ] as CFDictionary) else { return nil }
          let data = NSMutableData()
          guard let destination = CGImageDestinationCreateWithData(
            data, UTType.png.identifier as CFString, 1, nil) else { return nil }
          CGImageDestinationAddImage(destination, image, nil)
          guard CGImageDestinationFinalize(destination), data.length <= maxBytes else { return nil }
          return data as Data
        }
        DispatchQueue.main.async {
          if let output = output {
            result(FlutterStandardTypedData(bytes: output))
          } else {
            result(FlutterError(code: "preview_unavailable", message: "ImageIO preview unavailable or exceeds limits", details: nil))
          }
        }
      }
    }

    super.awakeFromNib()
  }
}

/// Remembers folders the user granted through the open panel, using
/// read-only, app-scoped security-scoped bookmarks. Granting a folder also
/// covers every folder inside it, so a single grant of a parent folder makes
/// adjacent-image navigation work there without further prompts.
final class FolderAccess {
  private static let defaultsKey = "folderAccessBookmarks"
  private var active: [URL] = []

  func register(with messenger: FlutterBinaryMessenger, window: NSWindow) {
    let channel = FlutterMethodChannel(name: "musha_viewer/folder_access", binaryMessenger: messenger)
    channel.setMethodCallHandler { [weak self, weak window] call, result in
      guard let self = self else {
        result(FlutterMethodNotImplemented)
        return
      }
      switch call.method {
      case "isAvailableOffline":
        let path = (call.arguments as? [String: Any])?["path"] as? String
        guard let path = path,
              let values = try? URL(fileURLWithPath: path).resourceValues(forKeys: [
                .isUbiquitousItemKey, .ubiquitousItemDownloadingStatusKey
              ]), let ubiquitous = values.isUbiquitousItem else {
          result(false)
          return
        }
        result(!ubiquitous || values.ubiquitousItemDownloadingStatus == .current)
      case "restore":
        result(self.restore())
      case "request":
        let args = call.arguments as? [String: Any]
        self.request(
          initialDirectory: args?["initialDirectory"] as? String,
          message: args?["message"] as? String,
          prompt: args?["prompt"] as? String,
          window: window,
          result: result)
      default:
        result(FlutterMethodNotImplemented)
      }
    }
  }

  private func storedBookmarks() -> [Data] {
    UserDefaults.standard.array(forKey: Self.defaultsKey) as? [Data] ?? []
  }

  private func bookmark(for url: URL) -> Data? {
    try? url.bookmarkData(
      options: [.withSecurityScope, .securityScopeAllowOnlyReadAccess],
      includingResourceValuesForKeys: nil, relativeTo: nil)
  }

  private func activate(_ url: URL) {
    let path = url.standardizedFileURL.path
    if active.contains(where: { $0.standardizedFileURL.path == path }) { return }
    if url.startAccessingSecurityScopedResource() {
      active.append(url)
    }
  }

  /// Resolves the stored bookmarks, starts access for the rest of the process
  /// lifetime, refreshes stale bookmarks and drops ones that no longer resolve.
  private func restore() -> [String] {
    var kept: [Data] = []
    var paths: [String] = []
    for data in storedBookmarks() {
      var stale = false
      guard let url = try? URL(
        resolvingBookmarkData: data, options: [.withSecurityScope],
        relativeTo: nil, bookmarkDataIsStale: &stale) else { continue }
      activate(url)
      let refreshed = stale ? (bookmark(for: url) ?? data) : data
      if !paths.contains(url.standardizedFileURL.path) {
        kept.append(refreshed)
        paths.append(url.standardizedFileURL.path)
      }
    }
    UserDefaults.standard.set(kept, forKey: Self.defaultsKey)
    return paths
  }

  private func request(
    initialDirectory: String?, message: String?, prompt: String?, window: NSWindow?,
    result: @escaping FlutterResult
  ) {
    let panel = NSOpenPanel()
    panel.canChooseFiles = false
    panel.canChooseDirectories = true
    panel.allowsMultipleSelection = false
    panel.canCreateDirectories = false
    if let initialDirectory = initialDirectory {
      panel.directoryURL = URL(fileURLWithPath: initialDirectory, isDirectory: true)
    }
    if let message = message { panel.message = message }
    if let prompt = prompt { panel.prompt = prompt }
    let completion: (NSApplication.ModalResponse) -> Void = { [weak self] response in
      guard response == .OK, let url = panel.url, let self = self else {
        result(nil)
        return
      }
      if let initialDirectory = initialDirectory {
        let selected = url.standardizedFileURL.pathComponents
        let requested = URL(fileURLWithPath: initialDirectory, isDirectory: true).standardizedFileURL.pathComponents
        guard requested.starts(with: selected) else {
          result(nil)
          return
        }
      }
      self.activate(url)
      if let added = self.bookmark(for: url) {
        let path = url.standardizedFileURL.path
        var bookmarks = self.storedBookmarks().filter { stored in
          var stale = false
          let existing = try? URL(
            resolvingBookmarkData: stored, options: [.withSecurityScope, .withoutUI],
            relativeTo: nil, bookmarkDataIsStale: &stale)
          return existing?.standardizedFileURL.path != path
        }
        bookmarks.append(added)
        UserDefaults.standard.set(bookmarks, forKey: Self.defaultsKey)
      }
      result(url.standardizedFileURL.path)
    }
    if let window = window {
      panel.beginSheetModal(for: window, completionHandler: completion)
    } else {
      completion(panel.runModal())
    }
  }
}
