// main.swift — SideDock 应用入口
// 依据对 SideDock 1.1 (arm64) 的静态逆向证据重建:
//   AppDelegate / 状态栏菜单 / 全局与本地事件监听 / TCC 引导
// 应用委托本体在 AppDelegate.swift;这里只做装配
// 注:无 nib 的 AppKit 应用需手动装配 delegate(不适用 @main 默认装配)
import AppKit

let app = NSApplication.shared
let appDelegate = AppDelegate()
app.delegate = appDelegate
app.run()
