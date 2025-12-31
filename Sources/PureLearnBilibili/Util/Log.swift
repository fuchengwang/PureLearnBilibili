import os

// 中文说明：只在关键路径打点（导入、播放页加载、进度入库、脚本通信）。
// 不追求“到处都是日志”，而是保证出bug时有抓手。

enum Log {
    static let app = Logger(subsystem: "com.purelearn.bilibili", category: "app")
    static let web = Logger(subsystem: "com.purelearn.bilibili", category: "web")
    static let data = Logger(subsystem: "com.purelearn.bilibili", category: "data")
}
