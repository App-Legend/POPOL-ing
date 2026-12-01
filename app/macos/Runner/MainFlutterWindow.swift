import Cocoa
import FlutterMacOS

class MainFlutterWindow: NSWindow {
  override func awakeFromNib() {
    let flutterViewController = FlutterViewController()
    let windowFrame = self.frame
    self.contentViewController = flutterViewController
    self.setFrame(windowFrame, display: true)
    // 더 줄이면 왼쪽 메뉴·운동장 고정 폭 때문에 가운데 목록이 사라진다. Windows win32_window.cpp 와 같은 크기.
    self.minSize = NSSize(width: 960, height: 600)

    // 목업 v2 처럼 앱이 제목 줄을 직접 그린다(사용량 아이콘 자리). 신호등 단추는 그대로 두고 제목만 숨긴다.
    self.titlebarAppearsTransparent = true
    self.titleVisibility = .hidden
    self.styleMask.insert(.fullSizeContentView)
    // 앱이 그린 제목 줄을 끌면 창을 옮기고, 두 번 누르면 시스템 설정대로 키운다.
    FlutterMethodChannel(name: "popoling/window", binaryMessenger: flutterViewController.engine.binaryMessenger)
      .setMethodCallHandler { [weak self] call, result in
        switch call.method {
        case "drag":
          if let event = NSApp.currentEvent { self?.performDrag(with: event) }
        case "zoom":
          self?.performZoom(nil)
        default:
          result(FlutterMethodNotImplemented)
          return
        }
        result(nil)
      }

    RegisterGeneratedPlugins(registry: flutterViewController)

    super.awakeFromNib()
  }

  // 창이 먼저 닫히면 종료 확인 창(FR-12)을 띄울 곳이 없다. 닫기를 앱 종료 요청으로 바꾼다.
  @objc func windowShouldClose(_ sender: NSWindow) -> Bool {
    NSApp.terminate(nil)
    return false
  }
}
