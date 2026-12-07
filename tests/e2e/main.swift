// tests/e2e/main.swift — 待办标题就地编辑:键盘端到端(真实 AppDelegate + 真实面板)
// (顶层启动代码只能放在名为 main.swift 的文件里,所以单独一个目录)
//
// tests/main.swift 的无头用例覆盖不到「面板成为 key 窗口之后」的行为:输入框能不能自动聚焦、
// 按键能不能到达、回车 / Esc / 失焦各走哪条路。这里起真实的 App 委托和面板,走真实的事件循环来测。
// 由 tests/e2e.sh 编译成独立 .app(独立包标识 + SIDEDOCK_DATA_DIR 空目录)后运行,不碰正式实例。
//
//   构建机(CI=true)      直接开始:那台机器前没有人,面板可以放心取键盘焦点
//   本机                  先等用户空闲 ≥ 20 秒才开始(等待期间不显示任何界面);运行中用户一碰键鼠,
//                        立刻让出键盘并中止(退出码 3,空闲后重跑即可)
//   SIDEDOCK_E2E_AX=1     进入编辑改由外部辅助功能客户端按真实按钮触发(axtool;驱动脚本在
//                        SIDEDOCK_E2E_DIR 里放 go-1…go-5 信号文件)。不设时由本进程直接调进入编辑的那两步
// 产物:SIDEDOCK_E2E_DIR(默认 /tmp/sidedock-e2e)里的截图 e2e-*.png(真实面板画进位图)
// 退出码:0 全过 / 1 有失败项 / 2 开始后 60 秒没跑完 / 3 用户回来操作了,没跑完
import AppKit
import IOKit
import SwiftUI

/// 测试里的 ⌘C 只写这块私有剪贴板:不覆盖用户真实剪贴板,也不会被正式实例记进它的剪贴板历史
enum PrivatePasteboard {
    static let board = NSPasteboard(name: NSPasteboard.Name("com.xiaohao003.SideDock.e2e.pasteboard"))
    static func install() {
        let sel = #selector(getter: NSPasteboard.general)
        guard let m = class_getClassMethod(NSPasteboard.self, sel) else {
            print("[FAIL] 找不到 generalPasteboard 方法"); return
        }
        let block: @convention(block) (AnyClass) -> NSPasteboard = { _ in board }
        method_setImplementation(m, imp_implementationWithBlock(block))
    }
}

/// 启动后要(在本机)等用户空闲,这期间不该有任何界面:把「把窗口提到最前」换成空实现,
/// 开始测试时再换回来。正式启动路径里的把手、货架条都走 orderFrontRegardless
enum QuietLaunch {
    static var original: IMP?
    static func mute() {
        guard let m = class_getInstanceMethod(NSWindow.self, #selector(NSWindow.orderFrontRegardless)) else { return }
        original = method_getImplementation(m)
        let noop: @convention(block) (NSWindow) -> Void = { _ in }
        method_setImplementation(m, imp_implementationWithBlock(noop))
    }
    static func unmute() {
        guard let m = class_getInstanceMethod(NSWindow.self, #selector(NSWindow.orderFrontRegardless)),
              let original else { return }
        method_setImplementation(m, original)
        self.original = nil
    }
}

PrivatePasteboard.install()
QuietLaunch.mute()
let app = NSApplication.shared
let appDelegate = AppDelegate()
app.delegate = appDelegate
// 无缓冲:进程崩了日志也在
setvbuf(stdout, nil, _IONBF, 0)
DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
    // 走到这里 applicationDidFinishLaunching 早已返回。此刻才置「渲染模式」开关:
    // AppDelegate 里那段「渲染模式 → 跑 promoshot」不会再触发,而之后各处「渲染模式不落盘 /
    // 不排通知 / 不弹通知权限框」的判断都生效——测试数据不会写通知中心,也不会弹系统权限框
    setenv("SIDEDOCK_PROMOSHOT", "1", 1)
    TodoEditE2E(appDelegate).start()
}
app.run()

final class TodoEditE2E {
    let delegate: AppDelegate
    let dir: String
    /// 入口由外部辅助功能客户端按真实按钮触发(本机专用;构建机上申请不到辅助功能权限)
    let ax: Bool
    /// 本机运行:先等用户空闲,运行中挂看门狗
    let gated: Bool
    /// 构建机上是否已把别的应用切到前台(见 bringOtherAppFront)
    var otherAppFront = false
    /// 第一次取 key 之前的前台应用:之后面板成为 key,它必须还在前台
    var frontBefore = ""
    var failures: [String] = []
    var passes = 0
    var watchdog: Timer?
    var finished = false
    let started = Date()
    let numerals = ["一", "二", "三", "四", "五"]

    init(_ d: AppDelegate) {
        delegate = d
        let env = ProcessInfo.processInfo.environment
        dir = env["SIDEDOCK_E2E_DIR"] ?? "/tmp/sidedock-e2e"
        ax = env["SIDEDOCK_E2E_AX"] != nil
        gated = env["CI"] != "true"
    }
    var state: AppState { delegate.state }
    var panel: SidebarPanel { delegate.sidebar!.panel }
    var items: [TodoItem] { state.todos.items }
    /// 正在编辑的是第几行
    var editingRow: Int? { state.ui.todoEditingID.flatMap { id in items.firstIndex { $0.id == id } } }

    func log(_ text: String) { print("[\(String(format: "%5.1f", Date().timeIntervalSince(started)))s] \(text)") }
    func check(_ ok: Bool, _ name: String) {
        print("[\(ok ? "PASS" : "FAIL")] \(name)")
        if ok { passes += 1 } else { failures.append(name) }
    }
    func after(_ t: Double, _ block: @escaping () -> Void) {
        DispatchQueue.main.asyncAfter(deadline: .now() + t, execute: block)
    }

    // MARK: 截图与现场信息

    /// 把真实面板(含输入框这个 AppKit 子视图的当前内容)画进位图。
    /// 构建机上再让系统截一张这个窗口在屏幕上的成像(带光标闪烁层等 cacheDisplay 画不出来的东西;
    /// 那台机器上没有别的窗口可拍,截不到也不影响断言)
    func render(_ name: String) {
        if let view = panel.contentView,
           let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(view.bounds.width * 2),
                                      pixelsHigh: Int(view.bounds.height * 2), bitsPerSample: 8,
                                      samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                      colorSpaceName: .calibratedRGB, bytesPerRow: 0, bitsPerPixel: 0) {
            rep.size = view.bounds.size
            view.cacheDisplay(in: view.bounds, to: rep)
            if let png = rep.representation(using: .png, properties: [:]) {
                try? png.write(to: URL(fileURLWithPath: "\(dir)/\(name).png"))
            }
        }
        if !gated {
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
            p.arguments = ["-x", "-o", "-l\(panel.windowNumber)", "\(dir)/\(name)-screen.png"]
            try? p.run()
            p.waitUntilExit()
        }
        log("截图 \(name).png  窗口 frame=\(panel.frame) 屏数=\(NSScreen.screens.count)")
    }

    /// 当前第一响应者:标题输入框聚焦时是它的 field editor(NSTextView)
    func fieldEditor() -> NSTextView? { panel.firstResponder as? NSTextView }

    /// 正在编辑的那个标题输入框(SwiftUI 的 TextField 背后是一个 NSTextField)
    func editingTextField() -> NSTextField? {
        var found: [NSTextField] = []
        func walk(_ v: NSView) {
            if let tf = v as? NSTextField, tf.currentEditor() != nil { found.append(tf) }
            for s in v.subviews { walk(s) }
        }
        walk(panel.contentView!)
        return found.first
    }

    /// 「添加待办」那个输入框(= 没有在编辑状态的第一个 NSTextField)
    func otherTextField() -> NSTextField? {
        var found: [NSTextField] = []
        func walk(_ v: NSView) {
            if let tf = v as? NSTextField { found.append(tf) }
            for s in v.subviews { walk(s) }
        }
        walk(panel.contentView!)
        return found.first { $0.currentEditor() == nil }
    }

    func logFocus(_ label: String) {
        let fr = panel.firstResponder
        let fe = fieldEditor()
        log("\(label): isKey=\(panel.isKeyWindow) appActive=\(NSApp.isActive) 第一响应者=\(fr.map { String(describing: type(of: $0)) } ?? "nil") isFieldEditor=\(fe?.isFieldEditor ?? false) 文字=\(fe?.string ?? "-") 选区=\(fe.map { $0.selectedRange() } ?? NSRange(location: -1, length: -1))")
    }

    /// 输入框背后的 AppKit 设置:有没有系统自带的聚焦环 / 边框 / 底色(有就会和自绘的边框重叠)
    func logTextField() {
        guard let tf = editingTextField() else { log("输入框背后的 NSTextField:没找到"); return }
        let f = tf.convert(tf.bounds, to: nil)
        log("输入框背后的 NSTextField: 窗口内位置=(\(String(format: "%.1f", f.minX)),\(String(format: "%.1f", f.minY))) 尺寸=\(String(format: "%.1f", f.width))×\(String(format: "%.1f", f.height)) 聚焦环=\(tf.focusRingType == .none ? "无" : "有(\(tf.focusRingType.rawValue))") 边框=\(tf.isBordered) 浮雕=\(tf.isBezeled) 自带底色=\(tf.drawsBackground) 字体=\(tf.font?.fontName ?? "?") \(tf.font?.pointSize ?? 0) 单行=\(tf.usesSingleLineMode)")
    }

    func signal(_ name: String) {
        try? "\(Date())".write(to: URL(fileURLWithPath: "\(dir)/\(name)"), atomically: true, encoding: .utf8)
    }

    // MARK: 等待、超时、收尾

    /// 轮询等条件成立(成立后缓一拍再继续,让焦点 / 状态落定);超时算失败并收尾
    func wait(_ name: String, timeout: Double = 20, until cond: @escaping () -> Bool, then: @escaping () -> Void) {
        let t0 = Date()
        func tick() {
            guard !finished else { return }
            if cond() { after(0.3) { then() }; return }
            if Date().timeIntervalSince(t0) > timeout {
                check(false, "\(name)(等了 \(Int(timeout)) 秒没等到)")
                logFocus("超时时的焦点")
                end(aborted: false)
                return
            }
            after(0.1) { tick() }
        }
        tick()
    }

    func end(aborted: Bool) {
        guard !finished else { return }
        finished = true
        watchdog?.invalidate()
        if panel.isKeyWindow { releaseKey() }
        panel.orderOut(nil)
        state.music.stopWatch()
        signal("END")
        print("SUMMARY pass=\(passes) fail=\(failures.count)\(failures.isEmpty ? "" : " 失败项:\(failures.joined(separator: " / "))")")
        print(aborted ? "E2E-ABORTED" : (failures.isEmpty ? "E2E-DONE" : "E2E-FAILED"))
        exit(aborted ? 3 : (failures.isEmpty ? 0 : 1))
    }

    // MARK: 不打扰用户(本机):只在用户空闲时取 key;用户一碰键鼠立刻让出

    static let idleGate: TimeInterval = 20

    /// 用户距上一次真实键鼠操作过了多久(IOKit HID 空闲时间;本测试壳自己合成的按键不计入)
    func hidIdleSeconds() -> Double {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOHIDSystem"))
        guard service != 0 else { return -1 }
        defer { IOObjectRelease(service) }
        guard let unmanaged = IORegistryEntryCreateCFProperty(service, "HIDIdleTime" as CFString, kCFAllocatorDefault, 0),
              let value = unmanaged.takeUnretainedValue() as? NSNumber else { return -2 }
        return Double(value.int64Value) / 1_000_000_000
    }

    /// 等到用户空闲够久再开始;最多等 30 分钟
    func waitForIdle(waited: Double = 0) {
        let idle = hidIdleSeconds()
        if idle >= Self.idleGate { log("用户已空闲 \(String(format: "%.0f", idle))s,开始"); begin(); return }
        if waited.truncatingRemainder(dividingBy: 60) < 1 {
            log("[info] 等用户空闲:当前 \(String(format: "%.0f", idle))s,需 ≥ \(Self.idleGate)s;App 激活=\(NSApp.isActive) key 窗口=\(NSApp.windows.filter { $0.isKeyWindow }.count) 可见窗口=\(NSApp.windows.filter { $0.isVisible }.count)")
        }
        guard waited < 1800 else {
            print("USER-ACTIVE: 等了 30 分钟用户一直在操作,放弃"); end(aborted: true); return
        }
        after(1.0) { self.waitForIdle(waited: waited + 1) }
    }

    /// 全程每 50ms 看一眼:用户碰了键鼠就立刻让出并中止(最多吞掉他 1 个键)
    func startWatchdog() {
        watchdog?.invalidate()
        let t = Timer(timeInterval: 0.05, repeats: true) { [weak self] _ in
            guard let self, !self.finished else { return }
            if self.hidIdleSeconds() < 0.04 {
                self.releaseKey()
                print("USER-ACTIVE: 用户回来操作了,测试中止(已让出键盘焦点)")
                self.end(aborted: true)
            }
        }
        t.tolerance = 0
        RunLoop.main.add(t, forMode: .common)
        watchdog = t
    }

    /// 让面板成为 key 窗口。注意:程序化 makeKey 会顺带把本 App 置为激活(NSApp.isActive 变 true),
    /// 这一点本机和构建机一致;用户真实点击 nonactivating 面板时不会这样。
    /// 构建机上没有人在用、也没有别的应用在前台时,第一次没成就直接激活本 App 再取
    func makeKey() -> Bool {
        let before = "isKey=\(panel.isKeyWindow) appActive=\(NSApp.isActive)"
        panel.makeKeyAndOrderFront(nil)
        if !panel.isKeyWindow && !gated && !otherAppFront {
            NSApp.activate(ignoringOtherApps: true)
            panel.makeKeyAndOrderFront(nil)
        }
        log("[info] makeKey 前 \(before) → 后 isKey=\(panel.isKeyWindow) appActive=\(NSApp.isActive) 屏数=\(NSScreen.screens.count) 主屏=\(NSScreen.main?.frame ?? .zero)")
        return panel.isKeyWindow
    }

    /// 交还键盘焦点:orderOut 会让面板放弃 key 状态
    func releaseKey() {
        guard panel.isKeyWindow else { return }
        panel.orderOut(nil)
        panel.orderFrontRegardless()
    }

    /// 按键入队(走真实事件循环:每个事件一轮,和真实键盘一致);面板须已是 key
    func post(_ keyCode: UInt16, _ chars: String) {
        for type: NSEvent.EventType in [.keyDown, .keyUp] {
            let e = NSEvent.keyEvent(with: type, location: .zero, modifierFlags: [],
                                     timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: panel.windowNumber,
                                     context: nil, characters: chars, charactersIgnoringModifiers: chars,
                                     isARepeat: false, keyCode: keyCode)!
            NSApp.postEvent(e, atStart: false)
        }
    }

    // MARK: 流程

    func start() {
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        try? "\(getpid())".write(to: URL(fileURLWithPath: "\(dir)/pid"), atomically: true, encoding: .utf8)
        // 菜单栏图标与「正在播放」监听测试里用不上:拿掉,等待期间不给用户的菜单栏添第二个图标
        if let item = delegate.statusItem { NSStatusBar.system.removeStatusItem(item); delegate.statusItem = nil }
        state.music.stopWatch()
        var s = state.settings
        s.panelOriginX = 40; s.panelOriginY = 120; s.handleCenterY = 1280   // 展开后摆在屏幕左侧,别挡右缘的正式面板
        s.pinned = true; s.themeMode = .dark; s.themeIsDark = true
        s.panelWidth = 472; s.panelHeight = 519; s.musicCardVisible = false
        s.shelfBarVisible = false
        s.tab = .todo
        s.hotkey = nil   // 测试域里若留过全局快捷键,别让它把回车 / Esc 截走
        state.settings = s
        let today18 = Calendar.current.date(bySettingHour: 18, minute: 0, second: 0, of: Date())
        state.todos.items = (1...5).map { TodoItem(title: "第\(numerals[$0 - 1])条待办", due: today18) }
        state.ui.todoFilter = 1
        // 等用户空闲期间不占屏
        panel.orderOut(nil)
        log("启动完成:窗口数=\(NSApp.windows.count) tab=\(state.settings.tab) 条目=\(state.todos.items.count) 模式=\(gated ? "本机(等空闲)" : "构建机(直接开始)")\(ax ? "+辅助功能入口" : "")")
        if gated {
            waitForIdle()
        } else {
            bringOtherAppFront { self.begin() }
        }
    }

    /// 构建机上起初没有别的前台应用,面板一成为 key 本 App 就跟着被激活。真实使用中用户的前台应用是别的 App,
    /// nonactivating 面板成为 key 时本 App 不被激活——输入框在这种条件下能不能聚焦才是要回答的问题,
    /// 所以先把访达切到前台,按真实条件测。切不过去就如实记下(此时「本 App 不被激活」的断言不查)
    func bringOtherAppFront(then: @escaping () -> Void) {
        guard let finder = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.finder").first else {
            log("[info] 构建机上没有访达进程,按「没有别的前台应用」测"); after(0.3) { then() }; return
        }
        let requested = finder.activate(options: [])
        func settle(_ tries: Int) {
            let front = NSWorkspace.shared.frontmostApplication
            if front?.bundleIdentifier == "com.apple.finder" || tries >= 30 {
                otherAppFront = front?.bundleIdentifier == "com.apple.finder"
                log("[info] 把访达切到前台:请求=\(requested) 第 \(tries) 次查看 前台=\(front?.bundleIdentifier ?? "无") 本 App 激活=\(NSApp.isActive)")
                after(0.3) { then() }
                return
            }
            after(0.1) { settle(tries + 1) }
        }
        settle(0)
    }

    func begin() {
        QuietLaunch.unmute()
        delegate.sidebar?.show()
        delegate.sidebar?.expand()
        // 开始后 60 秒还没跑完(某一步卡死):留现场并退出,别让构建挂住
        after(60) {
            guard !self.finished else { return }
            self.logFocus("超时时的焦点")
            print("E2E-TIMEOUT: 开始后 60 秒没跑完")
            self.end(aborted: false)
        }
        after(1.5) {
            self.log("展开后 isKey=\(self.panel.isKeyWindow) appActive=\(NSApp.isActive) frame=\(self.panel.frame) 第一响应者=\(self.panel.firstResponder.map { String(describing: type(of: $0)) } ?? "nil")")
            if self.gated { self.startWatchdog() }
            self.frontBefore = self.frontmost()
            guard self.makeKey() else { self.check(false, "面板成为 key 窗口"); self.end(aborted: false); return }
            self.settleActivation {
                self.logFocus("刚成为 key")
                self.render("e2e-00-list")
                self.enter(0, go: "go-1", what: "点标题") { self.step1() }
            }
        }
    }

    /// 面板成为 key 之后缓半秒,确认前台应用没有被抢走。
    /// NSApp.isActive 不能当判据:nonactivating 面板成为 key 后它就是 true(本机、构建机一致),而 Workspace
    /// 报的前台应用仍是别的应用——这才是「没抢前台」的证据(构建机实测:访达在前台,面板成为 key 后前台仍是访达)。
    /// 反过来 deactivate 会让面板直接丢掉 key,「面板是 key、NSApp.isActive 为 false」的状态不存在,不用另外模拟
    func settleActivation(then: @escaping () -> Void) {
        after(0.3) {
            self.log("[info] 成为 key 半秒后: 前台应用=\(self.frontmost()) NSApp.isActive=\(NSApp.isActive) isKey=\(self.panel.isKeyWindow)")
            self.checkFrontmostKept("面板成为 key 时")
            then()
        }
    }

    func frontmost() -> String { NSWorkspace.shared.frontmostApplication?.bundleIdentifier ?? "无" }

    /// 前台应用还是取 key 之前的那个(它要是就是本 App,说明这个环境里没有别的前台应用可比,只记录不断言)
    func checkFrontmostKept(_ label: String) {
        let front = frontmost()
        guard !frontBefore.isEmpty, frontBefore != Bundle.main.bundleIdentifier, !frontBefore.contains("SideDock") else {
            log("[info] \(label): 前台应用=\(front)(取 key 之前是 \(frontBefore.isEmpty ? "没记到" : frontBefore),没有别的前台应用可比,不断言)")
            return
        }
        check(front == frontBefore, "\(label)没有抢走前台应用(前台仍是 \(frontBefore))")
    }

    func enter(_ row: Int, go: String, what: String, then: @escaping () -> Void) {
        if ax {
            signal(go)
            wait("\(what)后进入编辑", timeout: 120, until: { self.editingRow == row && self.fieldEditor() != nil }, then: then)
            return
        }
        let ok = TodoTitleEdit.begin(items[row], ui: state.ui, store: state.todos)
        let before = "isKey=\(panel.isKeyWindow) appActive=\(NSApp.isActive)"
        (NSApp.windows.first { $0 is SidebarPanel })?.makeKey()
        log("[info] \(what): begin=\(ok) makeKey 前 \(before) → 后 isKey=\(panel.isKeyWindow) NSApp.isActive=\(NSApp.isActive)")
        wait("\(what)后进入编辑", until: { self.editingRow == row && self.fieldEditor() != nil }, then: then)
    }

    /// 进入编辑后先看一眼初始状态:哪条、草稿、焦点、光标选区、输入框的系统设置
    func checkEntered(_ row: Int, _ label: String) {
        check(editingRow == row && state.ui.todoEditDraft == "第\(numerals[row])条待办",
              "\(label):进入编辑,草稿 = 原标题(\(state.ui.todoEditDraft))")
        logFocus("\(label) 进入编辑后")
        logTextField()
        check(fieldEditor() != nil, "\(label):输入框自动成为第一响应者(直接可打字)")
        check((editingTextField()?.focusRingType ?? .default) == .none, "\(label):输入框没有系统自带的聚焦环(只有自绘边框)")
        let selected = fieldEditor()?.selectedRange() ?? NSRange(location: -1, length: -1)
        check(selected.location == 0 && selected.length == (fieldEditor()?.string ?? "").utf16.count,
              "\(label):原标题全选(直接打字即整体替换;选区 \(selected.location)+\(selected.length))")
        check(panel.isKeyWindow, "\(label):面板是 key 窗口")
    }

    /// 1. 点标题 → 进入编辑、自动聚焦、真实按键到达、回车写回
    func step1() {
        checkEntered(0, "点标题")
        render("e2e-01-editing")
        let before = state.ui.todoEditDraft
        post(51, "\u{7F}")   // 退格:走真实按键事件,和输入法无关
        after(0.4) {
            let afterText = self.state.ui.todoEditDraft
            self.check(afterText != before, "真实按键到达输入框:按退格后草稿变了(\(before) → \(afterText))")
            // 往文本输入系统直接插字(不经过键盘,和当前输入法无关)
            if let fe = self.fieldEditor() { fe.insertText("补的字", replacementRange: fe.selectedRange()) }
            self.after(0.4) {
                let draft = self.state.ui.todoEditDraft
                self.check(draft.hasSuffix("补的字"), "输入的文字进了草稿(\(draft))")
                self.render("e2e-02-typed")
                self.post(36, "\r")   // 回车
                self.after(0.5) {
                    self.check(self.editingRow == nil && self.items[0].title == draft,
                               "回车:退出编辑,新标题写回(\(self.items[0].title))")
                    self.logFocus("回车后")
                    self.render("e2e-03-after-enter")
                    self.enter(1, go: "go-2", what: "点第 2 条标题") { self.step2() }
                }
            }
        }
    }

    /// 2. Esc:放弃草稿
    func step2() {
        checkEntered(1, "第 2 条")
        if let fe = fieldEditor() { fe.insertText("不要的名字", replacementRange: fe.selectedRange()) }
        after(0.4) {
            self.check(self.state.ui.todoEditDraft.contains("不要的名字"), "第 2 条:草稿已改(\(self.state.ui.todoEditDraft))")
            self.post(53, "\u{1b}")   // Esc
            self.after(0.5) {
                self.check(self.editingRow == nil && self.items[1].title == "第二条待办",
                           "Esc:退出编辑,标题保持原样(\(self.items[1].title))")
                self.step3()
            }
        }
    }

    /// 3. 面板不是 key 时进入编辑(右键菜单「编辑待办」就是这种情况):面板要自己成为 key,打字才进得来
    func step3() {
        releaseKey()
        after(0.4) {
            self.log("进入前 isKey=\(self.panel.isKeyWindow) appActive=\(NSApp.isActive)")
            self.enter(2, go: "go-3", what: "面板不是 key 时进入编辑") {
                self.checkEntered(2, "面板不是 key 时进入编辑")
                self.checkFrontmostKept("面板不是 key 时成为 key")
                self.render("e2e-04-nonkey-editing")
                if let fe = self.fieldEditor() { fe.insertText("改的", replacementRange: fe.selectedRange()) }
                self.after(0.4) {
                    self.post(36, "\r")
                    self.after(0.5) {
                        self.check(self.editingRow == nil && self.items[2].title.hasSuffix("改的"),
                                   "面板不是 key 时进入的编辑:回车写回(\(self.items[2].title))")
                        self.step4()
                    }
                }
            }
        }
    }

    /// 4. 焦点移到别的输入框(等同点了上面的「添加待办」)→ 草稿保存
    func step4() {
        enter(3, go: "go-4", what: "点第 4 条标题") { self.step4b() }
    }

    func step4b() {
        checkEntered(3, "第 4 条")
        if let fe = fieldEditor() { fe.insertText("点了别处之前打的", replacementRange: fe.selectedRange()) }
        after(0.4) {
            let other = self.otherTextField()
            let ok = other.map { self.panel.makeFirstResponder($0) } ?? false
            self.log("把第一响应者换成:\(other.map { String(describing: type(of: $0)) } ?? "nil(没找到别的输入框)") 结果=\(ok)")
            self.after(0.5) {
                self.check(self.editingRow == nil && self.items[3].title.hasSuffix("点了别处之前打的"),
                           "焦点移到别的输入框:草稿保存(\(self.items[3].title))")
                self.step5()
            }
        }
    }

    /// 5. 悬停行尾的铅笔进入编辑;Esc 退出
    func step5() {
        state.ui.todoHover[items[4].id] = true
        after(0.4) {
            self.render("e2e-05-hover")
            self.enter(4, go: "go-5", what: "行尾铅笔") {
                self.checkEntered(4, "行尾铅笔")
                self.render("e2e-06-pencil-editing")
                self.post(53, "\u{1b}")
                self.after(0.4) {
                    self.state.ui.todoHover = [:]
                    self.check(self.editingRow == nil && self.items[4].title == "第五条待办",
                               "Esc 退出编辑,第 5 条标题没变")
                    self.render("e2e-07-final")
                    self.check(self.items[1].title == "第二条待办" && self.items[4].title == "第五条待办", "收尾:被 Esc 取消的两条自始至终没被改")
                    self.check(self.items.filter { $0.done }.isEmpty, "收尾:没有条目被误标完成")
                    self.end(aborted: false)
                }
            }
        }
    }
}
