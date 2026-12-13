import Cocoa
import FlutterMacOS

class MainFlutterWindow: NSWindow {
  override func awakeFromNib() {
    let controller = FlutterViewController()
    let frame = self.frame
    self.contentViewController = controller
    self.setFrame(frame, display: true)
    RegisterGeneratedPlugins(registry: controller)

    FlutterMethodChannel(
      name: "com.animeget/system_files",
      binaryMessenger: controller.engine.binaryMessenger
    ).setMethodCallHandler { call, result in
      let raw = (call.arguments as? [String: Any])?["path"] as? String ?? ""
      guard !raw.isEmpty else { return result(false) }
      let url = URL(fileURLWithPath: raw).standardizedFileURL
      switch call.method {
      case "openFile":
        result(NSWorkspace.shared.open(url))
      case "showInFolder":
        var isDir: ObjCBool = false
        if FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir) {
          if isDir.boolValue { result(NSWorkspace.shared.open(url)) }
          else { NSWorkspace.shared.activateFileViewerSelecting([url]); result(true) }
        } else {
          let parent = url.deletingLastPathComponent()
          result(FileManager.default.fileExists(atPath: parent.path) && NSWorkspace.shared.open(parent))
        }
      default:
        result(FlutterMethodNotImplemented)
      }
    }
    super.awakeFromNib()
  }
}
