import AppKit
import SwiftData
import SwiftUI

// 中文说明：
// 这个项目当前是 SwiftPM 的 executable target。
// 在这种形态下，有时应用会以“非正常 App”方式启动（没有 Dock 图标、窗口不弹出），看起来像卡在 Running。
// 这里显式设置 activationPolicy 为 .regular，并把应用激活到前台，避免“运行但看不见”的情况。

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
    }
}

@main
struct PureLearnBilibiliApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    // 中文说明：SwiftData 的容器在这里创建并注入到整个 SwiftUI 层级。
    // 这个项目会持续演进数据模型，所以把容器放在入口处最直观。
    private let container: ModelContainer

    init() {
        do {
            let schema = Schema([
                LearningFolder.self,
                LearningItem.self,
            ])
            let configuration = ModelConfiguration(schema: schema, isStoredInMemoryOnly: false)
            self.container = try ModelContainer(for: schema, configurations: [configuration])
        } catch {
            // 关键 debug：如果数据模型/迁移出问题，这里能立刻暴露。
            fatalError("SwiftData 初始化失败：\(error)")
        }
    }

    var body: some Scene {
        WindowGroup {
            ContentView()
                .modelContainer(container)
        }
    }
}
