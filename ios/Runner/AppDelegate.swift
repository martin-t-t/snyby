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
    if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "SnyBySystemVolume") {
      SystemVolumeChannel.register(with: registrar)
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
        MediaLibraryChannel.export(id: id, dest: dest) { path, error in
          DispatchQueue.main.async {
            if let path = path {
              result(path)
            } else {
              result(FlutterError(
                code: "export_failed", message: error ?? "This song could not be copied",
                details: nil))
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

  /// One way to copy a song: an export preset, the file type it writes,
  /// and that type's extension.
  private struct ExportPlan {
    let preset: String
    let type: AVFileType
    let ext: String
  }

  /// Fastest first. The audio as it is, in an .m4a (AAC, ALAC); as it is,
  /// in a QuickTime .mov (MP3 and the others: only re-wrapped, mpv reads
  /// it); and only when neither works, converted to AAC (slow: the whole
  /// song is re-encoded).
  private static let plans: [ExportPlan] = [
    ExportPlan(preset: AVAssetExportPresetPassthrough, type: .m4a, ext: "m4a"),
    ExportPlan(preset: AVAssetExportPresetPassthrough, type: .mov, ext: "mov"),
    ExportPlan(preset: AVAssetExportPresetAppleM4A, type: .m4a, ext: "m4a"),
  ]

  /// Copies the song [id] next to [dest]: [dest] itself (.m4a), or [dest]
  /// with the extension of the type written (.mov). Calls [done] with the
  /// path written, or nil and why it failed.
  private static func export(
    id: String, dest: String, done: @escaping (String?, String?) -> Void
  ) {
    guard MPMediaLibrary.authorizationStatus() == .authorized else {
      done(nil, "No access to the Music library")
      return
    }
    DispatchQueue.global(qos: .userInitiated).async {
      guard let song = MediaLibraryChannel.findItem(withID: id),
        MediaLibraryChannel.isLocal(song), let url = song.assetURL
      else {
        done(nil, "This song is no longer in the Music library")
        return
      }
      let asset = AVURLAsset(url: url)
      let destURL = URL(fileURLWithPath: dest)
      try? FileManager.default.createDirectory(
        at: destURL.deletingLastPathComponent(), withIntermediateDirectories: true)
      MediaLibraryChannel.run(
        asset: asset, plans: MediaLibraryChannel.plans[...], dest: destURL, failure: nil,
        done: done)
    }
  }

  /// Tries each plan in turn until one makes the file.
  private static func run(
    asset: AVURLAsset, plans: ArraySlice<ExportPlan>, dest: URL, failure: String?,
    done: @escaping (String?, String?) -> Void
  ) {
    guard let plan = plans.first else {
      done(nil, failure ?? "This song cannot be copied")
      return
    }
    let rest = plans.dropFirst()
    guard let session = AVAssetExportSession(asset: asset, presetName: plan.preset),
      session.supportedFileTypes.contains(plan.type)
    else {
      MediaLibraryChannel.run(
        asset: asset, plans: rest, dest: dest, failure: failure, done: done)
      return
    }
    let target = dest.deletingPathExtension().appendingPathExtension(plan.ext)
    let part = target.deletingLastPathComponent()
      .appendingPathComponent(".\(target.lastPathComponent).part.\(plan.ext)")
    let files = FileManager.default
    try? files.removeItem(at: part)
    session.outputURL = part
    session.outputFileType = plan.type
    session.exportAsynchronously {
      guard session.status == .completed else {
        try? files.removeItem(at: part)
        MediaLibraryChannel.run(
          asset: asset, plans: rest, dest: dest,
          failure: session.error?.localizedDescription ?? failure, done: done)
        return
      }
      do {
        if files.fileExists(atPath: target.path) { try files.removeItem(at: target) }
        try files.moveItem(at: part, to: target)
        done(target.path, nil)
      } catch {
        try? files.removeItem(at: part)
        done(nil, error.localizedDescription)
      }
    }
  }
}

/// The iPhone's media volume is the app's volume (lib/player/system_volume.dart):
/// read from AVAudioSession.outputVolume, its changes (volume buttons,
/// Control Center) sent as they happen; set through the slider of an
/// MPVolumeView, the only public way, kept off-screen while it is used.
final class SystemVolumeChannel: NSObject, FlutterStreamHandler {
  private static var shared: SystemVolumeChannel?

  private var sink: FlutterEventSink?
  private var observation: NSKeyValueObservation?
  private var activeObserver: NSObjectProtocol?
  private var volumeView: MPVolumeView?
  private var detach: DispatchWorkItem?
  private var target: Float = 0

  static func register(with registrar: FlutterPluginRegistrar) {
    let instance = SystemVolumeChannel()
    shared = instance
    let methods = FlutterMethodChannel(
      name: "snyby/volume", binaryMessenger: registrar.messenger())
    methods.setMethodCallHandler { call, result in
      switch call.method {
      case "get":
        result(Double(AVAudioSession.sharedInstance().outputVolume))
      case "set":
        guard let value = call.arguments as? NSNumber else {
          result(FlutterError(code: "bad_args", message: "a level from 0 to 1 needed", details: nil))
          return
        }
        instance.setVolume(min(max(value.floatValue, 0), 1))
        result(nil)
      default:
        result(FlutterMethodNotImplemented)
      }
    }
    let events = FlutterEventChannel(
      name: "snyby/volume/changes", binaryMessenger: registrar.messenger())
    events.setStreamHandler(instance)
  }

  func onListen(withArguments arguments: Any?, eventSink events: @escaping FlutterEventSink)
    -> FlutterError?
  {
    sink = events
    let session = AVAudioSession.sharedInstance()
    observation = session.observe(\.outputVolume, options: [.new]) { [weak self] session, _ in
      let level = Double(session.outputVolume)
      DispatchQueue.main.async { self?.sink?(level) }
    }
    // Changed while SnyBy was in the background.
    activeObserver = NotificationCenter.default.addObserver(
      forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main
    ) { [weak self] _ in
      self?.sink?(Double(AVAudioSession.sharedInstance().outputVolume))
    }
    events(Double(session.outputVolume))
    return nil
  }

  func onCancel(withArguments arguments: Any?) -> FlutterError? {
    observation?.invalidate()
    observation = nil
    if let observer = activeObserver {
      NotificationCenter.default.removeObserver(observer)
    }
    activeObserver = nil
    sink = nil
    return nil
  }

  /// Moves the hidden MPVolumeView's slider to [value]. The view stays in
  /// the window (off-screen, so the system volume HUD does not cover the
  /// app's slider) until 2 s after the last change.
  private func setVolume(_ value: Float) {
    target = value
    let view = volumeView ?? MPVolumeView(frame: CGRect(x: -2000, y: -2000, width: 1, height: 1))
    volumeView = view
    var delay = 0.01
    if view.superview == nil, let window = SystemVolumeChannel.keyWindow() {
      window.addSubview(view)
      // Its slider is ready a moment after it joins the window.
      delay = 0.05
    }
    detach?.cancel()
    let work = DispatchWorkItem { [weak view] in view?.removeFromSuperview() }
    detach = work
    DispatchQueue.main.asyncAfter(deadline: .now() + 2, execute: work)
    DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self, weak view] in
      guard let self = self,
        let slider = view?.subviews.compactMap({ $0 as? UISlider }).first
      else { return }
      slider.value = self.target
    }
  }

  private static func keyWindow() -> UIWindow? {
    let windows = UIApplication.shared.connectedScenes
      .compactMap { $0 as? UIWindowScene }
      .flatMap { $0.windows }
    return windows.first { $0.isKeyWindow } ?? windows.first
  }
}
