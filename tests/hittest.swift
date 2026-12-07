// hittest.swift — 完成勾选圈的两项实测(由 main.swift 末尾调用)
// 1) 视觉尺寸(总是跑):离屏渲染成位图后量圆圈画出来的直径,并把整行与 v1.4.0 逐像素比对。
//    v1.4.1 只量了"哪里能点"没量"画成了多大",把 28×28 的框套在整个容器上,圆圈被撑到 28pt。
//    ImageRenderer 不建窗口、不实例化 NSApplication,所以不受空闲门禁限制。
// 2) 可点区域(设了 SIDEDOCK_HITTEST=1 才跑):NSHostingView.acceptsFirstMouse(for: event) 会按事件位置
//    在 SwiftUI 内部做命中判定,点在可交互内容上返回 true —— 用它当探针,另配一个实心圆按钮校准探针有效。
//    背景:未完成状态是描边圆圈,SwiftUI 里描边形状只有那一圈线本身可点、圆心点不中;
//    17pt 的圈实际只剩约 1/3 的面积可点,是「鼠标点完成很费劲」的根因。
// 安全:激活策略 .prohibited(系统层面不能被激活、拿不到键盘焦点);窗口从不 orderFront;
//      不投递任何鼠标 / 键盘事件。本机跑之前仍按「会建窗口的测试」对待:
//      等用户停手 ≥12 秒再开始,运行中一碰键鼠即中止(exit 4)。
import AppKit
import IOKit
import SwiftUI

// MARK: - 视觉尺寸

/// v1.4.0 的待办行原样(git 1f5834f):17pt 圆圈、行内边距 12/6、与标题间距 10
private struct LegacyTodoRow: View {
    let done: Bool
    let scale: CGFloat
    let theme: ThemeColors

    var body: some View {
        HStack(spacing: 10) {
            Button {} label: {
                ZStack {
                    if done {
                        Circle().fill(theme.accent)
                        AppIcon("check", 9).foregroundStyle(.white)
                    } else {
                        Circle().strokeBorder(theme.text3, lineWidth: 1.6)
                    }
                }
                .frame(width: 17 * scale, height: 17 * scale)
            }
            .buttonStyle(.plain)
            Text("待办标题").font(.app(14, weight: .medium)).strikethrough(done)
                .foregroundStyle(done ? theme.text3 : theme.text)
            Spacer()
        }
        .padding(.horizontal, 12).padding(.vertical, 6)
        .background(RoundedRectangle(cornerRadius: 12).fill(theme.card))
    }
}

/// 现在的行布局(与 todoRow 相同的参数):可点框占位,行内边距与间距相应收窄 hitInset。
/// 行里写的是 `10 - TodoCheckbox.hitInset` 这类补偿值,前提是勾选框的占位 = 圆圈 + 四周各 hitInset、圆圈居中。
private struct CurrentTodoRow: View {
    let done: Bool
    let scale: CGFloat
    let theme: ThemeColors

    var body: some View {
        HStack(spacing: 10 - TodoCheckbox.hitInset) {
            TodoCheckbox(done: done, scale: scale, theme: theme) {}
            Text("待办标题").font(.app(14, weight: .medium)).strikethrough(done)
                .foregroundStyle(done ? theme.text3 : theme.text)
            Spacer()
        }
        .padding(.leading, 12 - TodoCheckbox.hitInset)
        .padding(.trailing, 12)
        .padding(.vertical, 6 - TodoCheckbox.hitInset)
        .background(RoundedRectangle(cornerRadius: 12).fill(theme.card))
    }
}

/// 2x 位图的 RGBA 字节
private struct Bitmap {
    let w: Int, h: Int, data: [UInt8]

    /// alpha > 128 的像素外接框的边长(pt)
    var opaqueSide: CGFloat? {
        var x0 = w, y0 = h, x1 = -1, y1 = -1
        for y in 0..<h { for x in 0..<w where data[(y * w + x) * 4 + 3] > 128 {
            x0 = min(x0, x); x1 = max(x1, x); y0 = min(y0, y); y1 = max(y1, y) } }
        return x1 < 0 ? nil : CGFloat(max(x1 - x0 + 1, y1 - y0 + 1)) / 2
    }
}

@MainActor
private func bitmap<V: View>(_ view: V) -> Bitmap? {
    let renderer = ImageRenderer(content: view)
    renderer.scale = 2
    guard let image = renderer.cgImage else { return nil }
    let w = image.width, h = image.height
    var data = [UInt8](repeating: 0, count: w * h * 4)
    let context = CGContext(data: &data, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                            space: CGColorSpaceCreateDeviceRGB(),
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    context.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
    return Bitmap(w: w, h: h, data: data)
}

/// 两张同尺寸位图里颜色明显不同的像素数(尺寸不同记 -1)
private func differingPixels(_ a: Bitmap, _ b: Bitmap) -> Int {
    guard a.w == b.w, a.h == b.h else { return -1 }
    var count = 0
    for i in 0..<(a.w * a.h) {
        let p = i * 4
        if (0..<4).contains(where: { abs(Int(a.data[p + $0]) - Int(b.data[p + $0])) > 16 }) { count += 1 }
    }
    return count
}

func runCheckboxSizeTest() -> Int {
    MainActor.assumeIsolated {
        let failuresBefore = failures
        let theme = Theme.colors(dark: true)

        // 圆圈本身仍是 17×scale:点击框外扩出来的部分必须是透明的
        for scale in [CGFloat(1), 1.4, 0.8] {
            let side = 17 * scale + TodoCheckbox.hitInset * 2
            for done in [false, true] {
                let drawn = bitmap(TodoCheckbox(done: done, scale: scale, theme: theme) {}.frame(width: side, height: side))?.opaqueSide
                expect(drawn.map { abs($0 - 17 * scale) <= 0.5 } ?? false,
                       "视觉尺寸:\(done ? "已完成" : "未完成")圆圈画出来是 17×\(scale)pt(实测 \(drawn.map { String(format: "%.1f", $0) } ?? "渲染失败")pt;v1.4.1 被撑成了 \(side)pt)")
            }
        }

        // 整行外观不变:与 v1.4.0 的行逐像素一致(行高、圆圈与标题的位置都不许动)
        for scale in [CGFloat(1), 1.4] {
            for done in [false, true] {
                let legacy = bitmap(LegacyTodoRow(done: done, scale: scale, theme: theme).frame(width: 240))
                let current = bitmap(CurrentTodoRow(done: done, scale: scale, theme: theme).frame(width: 240))
                var diff: Int?
                if let legacy, let current { diff = differingPixels(legacy, current) }
                let diffText = diff.map(String.init) ?? "渲染失败"
                expect(diff == 0,
                       "行外观:\(done ? "已完成" : "未完成")行与 v1.4.0 逐像素一致(scale \(scale),差异 \(diffText)px,行高 \(current.map { "\($0.h)" } ?? "?")px)")
            }
        }

        expect(NSApp == nil, "视觉尺寸·安全:全程离屏渲染,没有实例化 NSApplication、没有建窗口")
        return failures - failuresBefore
    }
}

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
