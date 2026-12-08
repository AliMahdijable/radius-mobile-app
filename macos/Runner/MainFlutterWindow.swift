import Cocoa
import FlutterMacOS
import Network
import WebKit

class MainFlutterWindow: NSWindow {
  override func awakeFromNib() {
    let flutterViewController = FlutterViewController()
    self.contentViewController = flutterViewController

    // Same window as the Windows build: 1280×820 centred, never below 420×640
    // (the phone-sized layout clips under that), shrunk to fit small screens.
    let visible = NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
    let width = min(1280, visible.width * 0.92)
    let height = min(820, visible.height * 0.92)
    self.setFrame(
      NSRect(x: visible.midX - width / 2, y: visible.midY - height / 2, width: width, height: height),
      display: true)
    self.minSize = NSSize(width: 420, height: 640)
    self.title = "MyServices Pro"

    RegisterGeneratedPlugins(registry: flutterViewController)

    // صفحة الجهاز عبر «الدرع» (٨ ديسمبر ٢٠٢٦): متصفّح الصفحة إلى وسيطها المحلّيّ (SOCKS5 على 127.0.0.1) ما دامت مفتوحة —
    // macOS 14 فما فوق؛ الأقدم false فتبقى مباشرةً. القناة نفسها التي يكلّمها أندرويد والآيفون. lib/core/net/web_proxy.dart.
    let proxy = FlutterMethodChannel(
      name: "com.mysvcs.rad_mysvcs/webproxy", binaryMessenger: flutterViewController.engine.binaryMessenger)
    proxy.setMethodCallHandler { call, result in
      let args = call.arguments as? [String: Any]
      switch call.method {
      case "set":
        result(DeviceWebProxy.set(port: (args?["port"] as? Int) ?? 0))
      case "clear":
        DeviceWebProxy.clear()
        result(nil)
      default:
        result(FlutterMethodNotImplemented)
      }
    }

    super.awakeFromNib()
  }
}

/// صفحة الجهاز عبر «الدرع»: مخزن الويب الافتراضيّ (الذي يستعمله متصفّح الصفحة) إلى وسيط التطبيق المحلّيّ ما دامت مفتوحة.
enum DeviceWebProxy {
  static func set(port: Int) -> Bool {
    guard port > 0, port < 65536, let p = NWEndpoint.Port(rawValue: UInt16(port)) else { return false }
    if #available(macOS 14.0, *) {
      let endpoint = NWEndpoint.hostPort(host: NWEndpoint.Host("127.0.0.1"), port: p)
      WKWebsiteDataStore.default().proxyConfigurations = [ProxyConfiguration(socksv5Proxy: endpoint)]
      return true
    }
    return false
  }

  static func clear() {
    if #available(macOS 14.0, *) {
      WKWebsiteDataStore.default().proxyConfigurations = []
    }
  }
}
