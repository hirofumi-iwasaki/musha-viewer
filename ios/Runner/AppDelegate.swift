import Flutter
import ImageIO
import UIKit
import UniformTypeIdentifiers

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  private let documentAccess = DocumentAccess()

  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    guard let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "MushaViewer") else {
      return
    }
    let messenger = registrar.messenger()
    documentAccess.register(with: messenger)
    ImagePreview.register(with: messenger)
  }
}

/// Decodes the first image of TIFF/PSD/EPS-preview data with ImageIO, scaled to
/// at most 24 megapixels, and returns PNG. Matches the macOS channel, with a
/// lower pixel limit for mobile memory.
enum ImagePreview {
  private static let queue = DispatchQueue(label: "musha-viewer.image-preview")

  static func register(with messenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(name: "musha_viewer/image_preview", binaryMessenger: messenger)
    channel.setMethodCallHandler { call, result in
      guard call.method == "decode", let input = call.arguments as? FlutterStandardTypedData else {
        result(FlutterMethodNotImplemented)
        return
      }
      queue.async {
        let output: Data? = autoreleasepool { decode(input.data) }
        DispatchQueue.main.async {
          if let output = output {
            result(FlutterStandardTypedData(bytes: output))
          } else {
            result(FlutterError(code: "preview_unavailable", message: "ImageIO preview unavailable or exceeds limits", details: nil))
          }
        }
      }
    }
  }

  static func decode(_ data: Data) -> Data? {
    let maxBytes = 64 * 1024 * 1024
    let maxPixels = 24_000_000.0
    guard data.count <= maxBytes,
          let source = CGImageSourceCreateWithData(data as CFData, nil),
          let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
          let width = properties[kCGImagePropertyPixelWidth] as? Int,
          let height = properties[kCGImagePropertyPixelHeight] as? Int,
          width > 0, height > 0 else { return nil }
    let longest = Double(max(width, height))
    let scale = min(1.0, sqrt(maxPixels / Double(width) / Double(height)))
    let maxDimension = max(1, Int(min(maxPixels, floor(longest * scale))))
    guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxDimension,
          ] as CFDictionary) else { return nil }
    let output = NSMutableData()
    guard let destination = CGImageDestinationCreateWithData(
      output, UTType.png.identifier as CFString, 1, nil) else { return nil }
    CGImageDestinationAddImage(destination, image, nil)
    guard CGImageDestinationFinalize(destination), output.length <= maxBytes else { return nil }
    return output as Data
  }
}

/// Opens files and folders through the document picker without copying them,
/// so the original folder can be used for previous/next navigation.
///
/// Like the macOS App Sandbox, iOS grants only what the user picked. Folder
/// grants are remembered as bookmarks and re-activated at launch; granting a
/// parent folder covers the folders inside it. The opened file's security
/// scope stays active until another file is opened.
final class DocumentAccess: NSObject, UIDocumentPickerDelegate {
  private static let defaultsKey = "folderAccessBookmarks"
  private var activeFolders: [URL] = []
  private var activeFile: URL?
  private var candidates: [String: (url: URL, requested: String, prepared: Bool)] = [:]
  private var pending: FlutterResult?
  private var pickingFolder = false
  private var requestedDirectory: String?

  func register(with messenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(name: "musha_viewer/folder_access", binaryMessenger: messenger)
    channel.setMethodCallHandler { [weak self] call, result in
      guard let self = self else {
        result(FlutterMethodNotImplemented)
        return
      }
      let args = call.arguments as? [String: Any]
      switch call.method {
      case "restore":
        result(self.restore())
      case "request":
        self.present(folder: true, initialDirectory: args?["initialDirectory"] as? String, extensions: [], result: result)
      case "finishFolderAccess":
        guard let token = args?["token"] as? String,
              let accept = args?["accept"] as? Bool else {
          result(false)
          return
        }
        result(self.finish(token: token, accept: accept))
      case "openFile":
        self.present(folder: false, initialDirectory: nil, extensions: args?["extensions"] as? [String] ?? [], result: result)
      case "isAvailableOffline":
        result(self.isAvailableOffline(args?["path"] as? String))
      default:
        result(FlutterMethodNotImplemented)
      }
    }
  }

  // MARK: Bookmarks

  private func storedBookmarks() -> [Data] {
    UserDefaults.standard.array(forKey: Self.defaultsKey) as? [Data] ?? []
  }

  @discardableResult
  private func activate(_ url: URL) -> Bool {
    let path = url.standardizedFileURL.path
    if activeFolders.contains(where: { $0.standardizedFileURL.path == path }) { return true }
    if url.startAccessingSecurityScopedResource() {
      activeFolders.append(url)
      return true
    }
    return false
  }

  private func restore() -> [String] {
    var kept: [Data] = []
    var paths: [String] = []
    for data in storedBookmarks() {
      var stale = false
      guard let url = try? URL(resolvingBookmarkData: data, options: [.withoutUI], relativeTo: nil, bookmarkDataIsStale: &stale) else {
        continue
      }
      let alreadyActive = activeFolders.contains { $0.standardizedFileURL.path == url.standardizedFileURL.path }
      guard activate(url) else { continue }
      guard let refreshed = stale ? (try? url.bookmarkData(options: [], includingResourceValuesForKeys: nil, relativeTo: nil)) : data else {
        if !alreadyActive {
          url.stopAccessingSecurityScopedResource()
          activeFolders.removeAll { $0.standardizedFileURL.path == url.standardizedFileURL.path }
        }
        continue
      }
      let path = url.standardizedFileURL.path
      if !paths.contains(path) {
        kept.append(refreshed)
        paths.append(path)
      }
    }
    UserDefaults.standard.set(kept, forKey: Self.defaultsKey)
    return paths
  }

  private func covers(_ url: URL, requested: String) -> Bool {
    guard !requested.isEmpty else { return false }
    let parentURL = URL(fileURLWithPath: requested, isDirectory: true)
    guard (try? parentURL.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true else { return false }
    let selected = url.standardizedFileURL.resolvingSymlinksInPath().pathComponents
    let parent = parentURL.standardizedFileURL.resolvingSymlinksInPath().pathComponents
    return parent.starts(with: selected)
  }

  private func finish(token: String, accept: Bool) -> Bool {
    guard let candidate = candidates[token] else { return false }
    guard accept, covers(candidate.url, requested: candidate.requested) else {
      candidates.removeValue(forKey: token)
      candidate.url.stopAccessingSecurityScopedResource()
      return false
    }
    if !candidate.prepared {
      candidates[token] = (candidate.url, candidate.requested, true)
      return true
    }
    candidates.removeValue(forKey: token)
    defer { candidate.url.stopAccessingSecurityScopedResource() }
    guard let added = try? candidate.url.bookmarkData(options: [], includingResourceValuesForKeys: nil, relativeTo: nil) else {
      return false
    }
    let path = candidate.url.standardizedFileURL.path
    var bookmarks = storedBookmarks().filter { stored in
      var stale = false
      let existing = try? URL(resolvingBookmarkData: stored, options: [.withoutUI], relativeTo: nil, bookmarkDataIsStale: &stale)
      return existing?.standardizedFileURL.path != path
    }
    guard activate(candidate.url) else { return false }
    bookmarks.append(added)
    UserDefaults.standard.set(bookmarks, forKey: Self.defaultsKey)
    return true
  }

  // MARK: Picker

  private func present(folder: Bool, initialDirectory: String?, extensions: [String], result: @escaping FlutterResult) {
    guard pending == nil, let presenter = Self.topViewController() else {
      result(FlutterError(code: "busy", message: "A picker is already open", details: nil))
      return
    }
    let types: [UTType]
    if folder {
      types = [.folder]
    } else {
      let matched = extensions.compactMap { UTType(filenameExtension: $0) }
      types = matched.isEmpty ? [.image] : matched
    }
    let picker = UIDocumentPickerViewController(forOpeningContentTypes: types, asCopy: false)
    picker.allowsMultipleSelection = false
    picker.delegate = self
    if let initialDirectory = initialDirectory {
      picker.directoryURL = URL(fileURLWithPath: initialDirectory, isDirectory: true)
    }
    pending = result
    pickingFolder = folder
    requestedDirectory = folder ? initialDirectory : nil
    presenter.present(picker, animated: true)
  }

  func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
    guard let result = pending else { return }
    pending = nil
    let requestedDirectory = self.requestedDirectory
    self.requestedDirectory = nil
    guard let url = urls.first else {
      result(nil)
      return
    }
    if pickingFolder {
      guard let requested = requestedDirectory, url.startAccessingSecurityScopedResource() else {
        result(nil)
        return
      }
      guard covers(url, requested: requested) else {
        url.stopAccessingSecurityScopedResource()
        result(nil)
        return
      }
      let token = UUID().uuidString
      candidates[token] = (url, requested, false)
      result(token)
      return
    } else {
      if let previous = activeFile, previous != url {
        previous.stopAccessingSecurityScopedResource()
        activeFile = nil
      }
      if activeFile != url, url.startAccessingSecurityScopedResource() {
        activeFile = url
      }
    }
    result(url.standardizedFileURL.path)
  }

  func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
    pending?(nil)
    pending = nil
    requestedDirectory = nil
  }

  private static func topViewController() -> UIViewController? {
    let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
    let window = scenes.flatMap { $0.windows }.first { $0.isKeyWindow } ?? scenes.first?.windows.first
    var top = window?.rootViewController
    while let presented = top?.presentedViewController {
      top = presented
    }
    return top
  }

  // MARK: iCloud

  /// False for iCloud Drive items that are not downloaded, so adjacent-image
  /// prefetching does not start downloads.
  private func isAvailableOffline(_ path: String?) -> Bool {
    guard let path = path else { return false }
    let url = URL(fileURLWithPath: path)
    guard let values = try? url.resourceValues(forKeys: [.isUbiquitousItemKey, .ubiquitousItemDownloadingStatusKey]) else { return false }
    guard values.isUbiquitousItem == true else { return true }
    return values.ubiquitousItemDownloadingStatus == .current
  }
}
