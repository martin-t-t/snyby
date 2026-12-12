import AVFoundation
import Flutter
import MediaPlayer
import UIKit

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "SnyByBackground") {
      BackgroundTaskChannel.register(with: registrar)
    }
    if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "SnyByMediaLibrary") {
      MediaLibraryChannel.register(with: registrar)
    }
  }
}

/// Lets a running sync finish after the app leaves the foreground
/// (lib/sync/ios_background.dart).
enum BackgroundTaskChannel {
  static func register(with registrar: FlutterPluginRegistrar) {
    let channel = FlutterMethodChannel(
      name: "snyby/background", binaryMessenger: registrar.messenger())
    channel.setMethodCallHandler { call, result in
      switch call.method {
      case "begin":
        var task = UIBackgroundTaskIdentifier.invalid
        task = UIApplication.shared.beginBackgroundTask(withName: "SnyBy sync") {
          UIApplication.shared.endBackgroundTask(task)
        }
        result(task.rawValue)
      case "end":
        if let raw = call.arguments as? Int {
          UIApplication.shared.endBackgroundTask(UIBackgroundTaskIdentifier(rawValue: raw))
        }
        result(nil)
      default:
        result(FlutterMethodNotImplemented)
      }
    }
  }
}

/// The iPhone's own Music library (lib/library/device_music_library.dart):
/// lists the songs stored on the iPhone without DRM and copies one to a
/// file. Songs without an asset URL (Apple Music, DRM), cloud songs and
/// protected ones are never listed nor read.
enum MediaLibraryChannel {
  static func register(with registrar: FlutterPluginRegistrar) {
    let channel = FlutterMethodChannel(
      name: "snyby/media_library", binaryMessenger: registrar.messenger())
    channel.setMethodCallHandler { call, result in
      switch call.method {
      case "authorizationStatus":
        result(MediaLibraryChannel.statusName(MPMediaLibrary.authorizationStatus()))
      case "requestAuthorization":
        MPMediaLibrary.requestAuthorization { status in
          DispatchQueue.main.async { result(MediaLibraryChannel.statusName(status)) }
        }
      case "lastModified":
        guard MPMediaLibrary.authorizationStatus() == .authorized else {
          result(nil)
          return
        }
        let date = MPMediaLibrary.default().lastModifiedDate
        result(Int64(date.timeIntervalSince1970 * 1000))
      case "artwork":
        guard let args = call.arguments as? [String: Any],
          let id = args["persistentID"] as? String
        else {
          result(FlutterError(code: "bad_args", message: "persistentID needed", details: nil))
          return
        }
        let maxSize = (args["maxSize"] as? NSNumber)?.doubleValue ?? 512
        guard MPMediaLibrary.authorizationStatus() == .authorized else {
          result(nil)
          return
        }
        DispatchQueue.global(qos: .utility).async {
          let data = MediaLibraryChannel.artwork(id: id, maxSize: maxSize)
          DispatchQueue.main.async {
            if let data = data {
              result(FlutterStandardTypedData(bytes: data))
            } else {
              result(nil)
            }
          }
        }
      case "songs":
        guard MPMediaLibrary.authorizationStatus() == .authorized else {
          result(FlutterError(code: "denied", message: "No access to the Music library", details: nil))
          return
        }
        DispatchQueue.global(qos: .utility).async {
          let list = MediaLibraryChannel.songs()
          DispatchQueue.main.async { result(list) }
        }
      case "export":
        guard let args = call.arguments as? [String: Any],
          let id = args["persistentID"] as? String,
          let dest = args["destPath"] as? String
        else {
          result(FlutterError(code: "bad_args", message: "persistentID and destPath needed", details: nil))
          return
        }
        MediaLibraryChannel.export(id: id, dest: dest) { error in
          DispatchQueue.main.async {
            if let error = error {
              result(FlutterError(code: "export_failed", message: error, details: nil))
            } else {
              result(dest)
            }
          }
        }
      default:
        result(FlutterMethodNotImplemented)
      }
    }
  }

  private static func statusName(_ status: MPMediaLibraryAuthorizationStatus) -> String {
    switch status {
    case .authorized: return "authorized"
    case .denied: return "denied"
    case .restricted: return "restricted"
    case .notDetermined: return "notDetermined"
    @unknown default: return "denied"
    }
  }

  /// Stored on this iPhone, without DRM.
  private static func isLocal(_ item: MPMediaItem) -> Bool {
    return item.assetURL != nil && !item.isCloudItem && !item.hasProtectedAsset
  }

  private static func songs() -> [[String: Any]] {
    guard let items = MPMediaQuery.songs().items else { return [] }
    var out: [[String: Any]] = []
    out.reserveCapacity(items.count)
    for item in items where MediaLibraryChannel.isLocal(item) {
      let seconds = item.playbackDuration
      out.append([
        "persistentID": String(item.persistentID),
        "title": item.title ?? "",
        "artist": item.artist ?? "",
        "albumTitle": item.albumTitle ?? "",
        "albumArtist": item.albumArtist ?? "",
        "trackNumber": item.albumTrackNumber,
        "playbackDuration": seconds.isFinite ? Int((seconds * 1000).rounded()) : 0,
      ])
    }
    return out
  }

  private static func findItem(withID id: String) -> MPMediaItem? {
    guard let pid = UInt64(id) else { return nil }
    let query = MPMediaQuery.songs()
    query.addFilterPredicate(
      MPMediaPropertyPredicate(
        value: NSNumber(value: pid), forProperty: MPMediaItemPropertyPersistentID))
    return query.items?.first
  }

  /// The artwork of the song [id] as JPEG, at most [maxSize] on its longer
  /// side, or nil when it has none.
  private static func artwork(id: String, maxSize: Double) -> Data? {
    guard let item = MediaLibraryChannel.findItem(withID: id),
      let art = item.artwork
    else { return nil }
    let bounds = art.bounds.size
    var size = CGSize(width: maxSize, height: maxSize)
    if bounds.width > 0 && bounds.height > 0 {
      let scale = min(1, maxSize / Double(max(bounds.width, bounds.height)))
      size = CGSize(width: Double(bounds.width) * scale, height: Double(bounds.height) * scale)
    }
    guard let image = art.image(at: size) else { return nil }
    // Drawn at maxSize pixels (scale 1), aspect fit: image(at:) is in
    // points and may come back at the screen's scale.
    let px = CGSize(
      width: image.size.width * image.scale, height: image.size.height * image.scale)
    guard px.width > 0 && px.height > 0 else { return nil }
    let fit = min(1, CGFloat(maxSize) / max(px.width, px.height))
    let target = CGSize(
      width: max(1, (px.width * fit).rounded()), height: max(1, (px.height * fit).rounded()))
    let format = UIGraphicsImageRendererFormat()
    format.scale = 1
    format.opaque = true
    let renderer = UIGraphicsImageRenderer(size: target, format: format)
    let resized = renderer.image { _ in
      image.draw(in: CGRect(origin: .zero, size: target))
    }
    return resized.jpegData(compressionQuality: 0.85)
  }

  /// Copies the song [id] to [dest] (.m4a): as it is when possible, else
  /// converted to AAC. Calls [done] with nil, or why it failed.
  private static func export(id: String, dest: String, done: @escaping (String?) -> Void) {
    guard MPMediaLibrary.authorizationStatus() == .authorized else {
      done("No access to the Music library")
      return
    }
    DispatchQueue.global(qos: .userInitiated).async {
      guard let song = MediaLibraryChannel.findItem(withID: id),
        MediaLibraryChannel.isLocal(song), let url = song.assetURL
      else {
        done("This song is no longer in the Music library")
        return
      }
      let asset = AVURLAsset(url: url)
      let destURL = URL(fileURLWithPath: dest)
      let folder = destURL.deletingLastPathComponent()
      let partURL = folder.appendingPathComponent(".\(destURL.lastPathComponent).part.m4a")
      try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
      MediaLibraryChannel.run(
        asset: asset, presets: [AVAssetExportPresetPassthrough, AVAssetExportPresetAppleM4A],
        part: partURL, dest: destURL, done: done)
    }
  }

  /// Tries each preset in turn until one makes the file.
  private static func run(
    asset: AVURLAsset, presets: [String], part: URL, dest: URL,
    done: @escaping (String?) -> Void
  ) {
    guard let preset = presets.first else {
      done("This song cannot be copied")
      return
    }
    let rest = Array(presets.dropFirst())
    guard let session = AVAssetExportSession(asset: asset, presetName: preset),
      session.supportedFileTypes.contains(.m4a)
    else {
      MediaLibraryChannel.run(asset: asset, presets: rest, part: part, dest: dest, done: done)
      return
    }
    let files = FileManager.default
    try? files.removeItem(at: part)
    session.outputURL = part
    session.outputFileType = .m4a
    session.exportAsynchronously {
      guard session.status == .completed else {
        try? files.removeItem(at: part)
        if rest.isEmpty {
          done(session.error?.localizedDescription ?? "This song could not be copied")
        } else {
          MediaLibraryChannel.run(
            asset: asset, presets: rest, part: part, dest: dest, done: done)
        }
        return
      }
      do {
        if files.fileExists(atPath: dest.path) { try files.removeItem(at: dest) }
        try files.moveItem(at: part, to: dest)
        done(nil)
      } catch {
        try? files.removeItem(at: part)
        done(error.localizedDescription)
      }
    }
  }
}
