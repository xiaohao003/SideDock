// hittest.swift — 完成勾选圈可点区域的实测(设了 SIDEDOCK_HITTEST=1 时由 main.swift 末尾调用)
// 背景:未完成状态是描边圆圈,SwiftUI 里描边形状只有那一圈线本身可点、圆心点不中;
//      17pt 的圈实际只剩约 1/3 的面积可点,是「鼠标点完成很费劲」的根因。
// 量法:NSHostingView.acceptsFirstMouse(for: event) 会按事件位置在 SwiftUI 内部做命中判定,
//      点在可交互内容上返回 true —— 用它当探针,另配一个实心圆按钮校准探针有效。
// 安全:激活策略 .prohibited(系统层面不能被激活、拿不到键盘焦点);窗口从不 orderFront;
//      不投递任何鼠标 / 键盘事件。本机跑之前仍按「会建窗口的测试」对待:
//      等用户停手 ≥12 秒再开始,运行中一碰键鼠即中止(exit 4)。
import AppKit
import IOKit
import SwiftUI

private func hidIdleSeconds() -> Double {
    let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOHIDSystem"))
    guard service != 0 else { return -1 }
    defer { IOObjectRelease(service) }
    guard let raw = IORegistryEntryCreateCFProperty(service, "HIDIdleTime" as CFString, kCFAllocatorDefault, 0),
          let number = raw.takeUnretainedValue() as? NSNumber else { return -1 }
    return number.doubleValue / 1e9
}

/// 校准用:实心圆按钮(与已完成状态同款画法),整个圆面都应可点
private struct FilledCircleRef: View {
    let theme: ThemeColors
    var body: some View {
        Button {} label: {
            ZStack {
                Circle().fill(theme.accent)
                AppIcon("check", 9).foregroundStyle(.white)
            }
            .frame(width: 17, height: 17)
        }
        .buttonStyle(.plain)
    }
}

/// 把控件放进一个从不显示的窗口,问「圆圈中心偏移 (dx,dy) 处点不点得到」
private final class HitProbe {
    let window: NSWindow
    let host: NSHostingView<AnyView>
    let cx: CGFloat, cy: CGFloat

    init(_ view: some View, center: (CGFloat, CGFloat)) {
        cx = center.0
        cy = center.1
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: cx * 2, height: cy * 2),
                          styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        // 控件居中放在 (cx, cy):探针坐标以圆圈中心为原点
        host = NSHostingView(rootView: AnyView(view.frame(width: cx * 2, height: cy * 2, alignment: .center)))
        host.frame = NSRect(x: 0, y: 0, width: cx * 2, height: cy * 2)
        window.contentView = host
        for _ in 0..<40 { RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.025)) }   // 等 SwiftUI 排版
    }

    func clickable(_ dx: Int, _ dy: Int) -> Bool {
        if hidIdleSeconds() >= 0 && hidIdleSeconds() < 0.04 {
            print("HITTEST ABORTED 用户碰了键鼠,中止")
            fflush(stdout)
            exit(4)
        }
        let p = NSPoint(x: cx + CGFloat(dx), y: cy * 2 - (cy + CGFloat(dy)))
        let event = NSEvent.mouseEvent(with: .leftMouseDown, location: p, modifierFlags: [],
                                       timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                                       context: nil, eventNumber: 1, clickCount: 1, pressure: 1)!
        return host.acceptsFirstMouse(for: event)
    }

    /// 以圆圈中心为原点、half 为半边长的整数网格里可点到的点
    func clickablePoints(half: Int) -> [(Int, Int)] {
        var out: [(Int, Int)] = []
        for dy in -half...half {
            for dx in -half...half where clickable(dx, dy) { out.append((dx, dy)) }
        }
        return out
    }
}

func runCheckboxHitTest() -> Int {
    let failuresBefore = failures
    let idle = hidIdleSeconds()
    if idle >= 0 {
        // 空闲门禁:用户在用电脑就等(最多 10 分钟),等不到就跳过本次
        var waited = 0.0
        while hidIdleSeconds() < 12 && waited < 600 { Thread.sleep(forTimeInterval: 0.5); waited += 0.5 }
        guard hidIdleSeconds() >= 12 else {
            print("SKIP  勾选圈命中区实测:用户一直在操作电脑,本次不跑")
            return failures
        }
    }

    let app = NSApplication.shared
    app.setActivationPolicy(.prohibited)
    let theme = Theme.colors(dark: true)

    // 校准:实心圆按钮整个圆面可点 —— 这一步不过说明当前环境里探针无效,后面的断言没有意义
    let filled = HitProbe(FilledCircleRef(theme: theme), center: (30, 30))
    let disc = filled.clickablePoints(half: 12).filter { $0.0 * $0.0 + $0.1 * $0.1 <= 8 * 8 }.count
    let calibrated = filled.clickable(0, 0) && disc >= 190
    expect(calibrated, "命中区·校准:实心圆按钮整个圆面可点(半径 8 内 \(disc) 个点,探针有效)")
    guard calibrated else { return failures - failuresBefore }

    let probe = HitProbe(TodoCheckbox(done: false, scale: 1, theme: theme) {}, center: (30, 30))
    expect(probe.clickable(0, 0), "命中区:勾选圈圆心可点(v1.4.0 的描边圆圈这里点不中)")
    for (dx, dy) in [(13, 0), (-13, 0), (0, 13), (0, -13), (13, 13), (-13, -13), (13, -13), (-13, 13)] {
        expect(probe.clickable(dx, dy), "命中区:圆心偏移(\(dx),\(dy)) 可点")
    }
    for (dx, dy) in [(15, 0), (-15, 0), (0, 15), (0, -15), (20, 0), (0, 20)] {
        expect(!probe.clickable(dx, dy), "命中区:圆心偏移(\(dx),\(dy)) 在可点方框之外")
    }
    let points = probe.clickablePoints(half: 16)
    let xs = points.map { $0.0 }, ys = points.map { $0.1 }
    let side = 17 + Int(TodoCheckbox.hitInset * 2)
    let isBox = xs.min() == -side / 2 && xs.max() == side / 2 - 1 && ys.min() == -side / 2 && ys.max() == side / 2 - 1
    expect(points.count == side * side && isBox, "命中区:可点范围是 \(side)×\(side) 的方框(\(points.count)/\(side * side) 个点;v1.4.0 描边圆圈只有 76 个)")
    expect(!app.isActive && !probe.window.isKeyWindow && !probe.window.isVisible,
           "命中区·安全:测试窗口始终未显示、未成为 key,App 未激活")
    return failures - failuresBefore
}
