import Flutter
import UIKit
import UniformTypeIdentifiers

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  private let statementPicker = StatementPicker()
  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    let channel = FlutterMethodChannel(
      name: "br.com.mypeer.financas/vault",
      binaryMessenger: engineBridge.applicationRegistrar.messenger()
    )
    channel.setMethodCallHandler { [weak self] call, result in
      if call.method == "pickStatement" {
        guard let self else {
          result(FlutterError(code: "file", message: nil, details: nil))
          return
        }
        self.statementPicker.open(result)
        return
      }
      guard call.method == "vaultDirectory" else {
        result(FlutterMethodNotImplemented)
        return
      }
      do {
        let manager = FileManager.default
        var directory = try manager.url(
          for: .applicationSupportDirectory, in: .userDomainMask,
          appropriateFor: nil, create: true
        ).appendingPathComponent("MyPeerVault", isDirectory: true)
        try manager.createDirectory(at: directory, withIntermediateDirectories: true,
          attributes: [.protectionKey: FileProtectionType.complete])
        var attributes = URLResourceValues()
        attributes.isExcludedFromBackup = true
        try directory.setResourceValues(attributes)
        result(directory.path)
      } catch {
        result(FlutterError(code: "vault_directory", message: "Cofre indisponível.", details: nil))
      }
    }
  }
}

private final class StatementPicker: NSObject, UIDocumentPickerDelegate {
  private var pending: FlutterResult?

  func open(_ result: @escaping FlutterResult) {
    guard pending == nil,
      let window = UIApplication.shared.connectedScenes
        .compactMap({ $0 as? UIWindowScene })
        .flatMap({ $0.windows })
        .first(where: { $0.isKeyWindow }),
      var controller = window.rootViewController
    else {
      result(FlutterError(code: "file", message: nil, details: nil))
      return
    }
    while let presented = controller.presentedViewController { controller = presented }
    pending = result
    let picker = UIDocumentPickerViewController(forOpeningContentTypes: [.data], asCopy: false)
    picker.delegate = self
    controller.present(picker, animated: true)
  }

  func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
    complete(nil)
  }

  func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
    guard let url = urls.first else { complete(nil); return }
    DispatchQueue.global(qos: .userInitiated).async { [weak self] in
      let output = Self.read(url)
      DispatchQueue.main.async { self?.complete(output) }
    }
  }

  private func complete(_ value: Any?) {
    let result = pending
    pending = nil
    result?(value)
  }

  private static func read(_ url: URL) -> Any {
    let ext = url.pathExtension.lowercased()
    let limit: Int
    switch ext {
    case "csv", "ofx": limit = 2 * 1024 * 1024
    case "xlsx": limit = 8 * 1024 * 1024
    case "pdf": limit = 10 * 1024 * 1024
    default: return FlutterError(code: "format", message: nil, details: nil)
    }
    let access = url.startAccessingSecurityScopedResource()
    defer { if access { url.stopAccessingSecurityScopedResource() } }
    do {
      let attributes = try url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
      guard attributes.isRegularFile == true else {
        return FlutterError(code: "file", message: nil, details: nil)
      }
      guard (attributes.fileSize ?? 0) <= limit else {
        return FlutterError(code: "size", message: nil, details: nil)
      }
      let handle = try FileHandle(forReadingFrom: url)
      defer { try? handle.close() }
      var bytes = Data()
      while let part = try handle.read(upToCount: 64 * 1024), !part.isEmpty {
        guard part.count <= limit - bytes.count else {
          return FlutterError(code: "size", message: nil, details: nil)
        }
        bytes.append(part)
      }
      guard !bytes.isEmpty else { return FlutterError(code: "size", message: nil, details: nil) }
      return ["extension": ext, "bytes": FlutterStandardTypedData(bytes: bytes)]
    } catch {
      return FlutterError(code: "file", message: nil, details: nil)
    }
  }
}
