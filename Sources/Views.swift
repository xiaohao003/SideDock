// Views.swift — 五个面板内容(布局按原版 promoshot 渲染图还原)
// 注:命令行工具链无 SwiftUI 宏插件,瞬时状态统一存于 AppState.ui(UIState)。
import AppKit
import LocalAuthentication
import ServiceManagement
import SwiftUI
import UniformTypeIdentifiers

// MARK: - 内容路由

struct PanelContent: View {
    @ObservedObject var state: AppState

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    switch state.settings.tab {
                    case .todo: TodoTab(state: state)
                    case .notes: NotesTab(state: state)
                    case .downloads: DownloadsTab(state: state)
                    case .shelf: ShelfTab(state: state)
                    case .passwords: PasswordsTab(state: state)
                    case .clipboard: MaccyClipboardList(state: state)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .onChange(of: state.ui.noteEditingID) { id in
                // 进入笔记编辑态:把这张笔记滚到内容区顶部,往下写时不至于写出可视区
                guard let id else { return }
                withAnimation(.easeOut(duration: 0.2)) { proxy.scrollTo(id, anchor: .top) }
            }
        }
    }
}

// MARK: - 通用小组件

struct CountRow<Actions: View>: View {
    let title: String
    @ViewBuilder var actions: () -> Actions

    var body: some View {
        HStack {
            Text(title).font(.app(12)).foregroundStyle(Theme.colors(dark: AppState.shared.settings.themeIsDark).text2)
            Spacer()
            actions()
        }
    }
}

struct ActionLink: View {
    let title: String
    let color: Color
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title).font(.app(12, weight: .medium)).foregroundStyle(color)
        }
        .buttonStyle(.plain)
    }
}

/// 蓝渐变胶囊按钮(渲染证据:笔记"+ 新建"、密码"+ 添加"都是实心胶囊白字)
struct PillButton: View {
    let title: String
    let action: () -> Void

    var body: some View {
        let theme = Theme.colors(dark: AppState.shared.settings.themeIsDark)
        Button(action: action) {
            Text(title)
                .font(.app(12, weight: .semibold)).foregroundStyle(.white)
                .padding(.horizontal, 14).padding(.vertical, 6)
                .background(Capsule().fill(LinearGradient(colors: [theme.accent, theme.accent2],
                                                          startPoint: .leading, endPoint: .trailing)))
                .shadow(color: theme.accent2.opacity(0.32), radius: 3, y: 1)
        }
        .buttonStyle(.plain)
    }
}

/// 分段控件(渲染证据:紧凑灰底圆角容器,左对齐;白底描边选中段,不横向铺满)
/// 颜色全部走主题 token:之前用 Color.primary/Color.white 这类动态系统色,
/// 深色窗口外观下会白字配白底直接隐形。
struct SegmentedBar: View {
    let options: [String]
    let selection: Int
    let onChange: (Int) -> Void

    private var theme: ThemeColors { Theme.colors(dark: AppState.shared.settings.themeIsDark) }
    // 渲染证据:浅色下选中段是白底描边;深色下用浅灰底,避免系统动态色白字白底
    private var dark: Bool { AppState.shared.settings.themeIsDark }

    var body: some View {
        HStack(spacing: 2) {
            ForEach(options.indices, id: \.self) { i in
                Button {
                    onChange(i)
                } label: {
                    Text(options[i])
                        .font(.app(12, weight: i == selection ? .semibold : .regular))
                        .padding(.horizontal, 16)
                        .padding(.vertical, 5)
                        .background(
                            RoundedRectangle(cornerRadius: 6)
                                .fill(i == selection
                                      ? AnyShapeStyle(dark ? Color(hex: 0x3A3A3E) : Color.white)
                                      : AnyShapeStyle(Color.clear))
                                .overlay(RoundedRectangle(cornerRadius: 6)
                                    .stroke(i == selection
                                            ? (dark ? Color(hex: 0x4A4A4E) : Color(hex: 0xD6D6DA))
                                            : .clear, lineWidth: 1))
                                .shadow(color: .black.opacity(i == selection ? 0.08 : 0), radius: 2, y: 1)
                        )
                        .foregroundStyle(i == selection ? theme.text : theme.text2)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(2)
        .background(RoundedRectangle(cornerRadius: 8).fill(dark ? Color(hex: 0x262629) : Color(hex: 0xE4E4E7)))
    }
}

// MARK: - 待办(渲染证据:输入卡+蓝圆加号 / 到期胶囊 / 分组计数胶囊 / 圆形勾选行 + 逾期/提醒角标)

struct TodoTab: View {
    @ObservedObject var state: AppState
    @ObservedObject private var store = AppState.shared.todos

    private var theme: ThemeColors { Theme.colors(dark: state.settings.themeIsDark) }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            // 输入卡(渲染证据:输入行 + 到期胶囊行同处一张灰卡内)
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    // nonactivatingPanel 上 onTapGesture 首点会被吞,统一用 Button
                    Button {
                        add()
                    } label: {
                        Circle()
                            .fill(LinearGradient(colors: [theme.accent, theme.accent2],
                                                 startPoint: .top, endPoint: .bottom))
                            .frame(width: 24, height: 24)
                            .overlay(AppIcon("plus", 13).foregroundStyle(.white))
                    }
                    .buttonStyle(.plain)
                    .help("添加(回车亦可)")
                    TextField("添加待办，回车保存", text: state.uiBind(\.todoDraft))
                        .font(.app(13))
                        .textFieldStyle(.plain)
                        .onSubmit(add)
                }
                // 到期预设(渲染证据:卡内一行"到期:" + 胶囊,默认选中今日)
                HStack(spacing: 6) {
                    Text("到期：").font(.app(12)).foregroundStyle(theme.text2)
                    presetPill("今日", 1)
                    presetPill("明日", 2)
                    presetPill("一周", 3)
                    presetPill("长期", 5)   // 无到期时间
                    presetPill("历史", 4)   // 跳到历史分组
                    Spacer()
                }
            }
            .padding(.horizontal, 12).padding(.vertical, 10)
            .background(RoundedRectangle(cornerRadius: 12).fill(theme.card))

            // 分组筛选(渲染证据:带计数胶囊;长期 = 无到期时间的待办)
            HStack(spacing: 6) {
                groupPill("今日", 1)
                groupPill("明日", 2)
                groupPill("一周", 3)
                groupPill("长期", 5)
                groupPill("历史", 4)
                Spacer()
            }

            let items = filtered
            if items.isEmpty {
                Text("暂无待办").font(.app(12)).foregroundStyle(theme.text3)
                    .frame(maxWidth: .infinity).padding(.vertical, 18)
            }
            // 渲染证据:行间距比卡片间距更紧
            VStack(alignment: .leading, spacing: 6) {
                ForEach(items) { item in
                    todoRow(item)
                }
            }
        }
        .onAppear { store.requestAuthorization() }
        // 离开待办页 / 切分组:正在改的那条可能不在了,先把草稿存掉(延后一拍再改状态,避开视图更新期)
        .onChange(of: state.ui.todoFilter) { _ in DispatchQueue.main.async { commitEdit() } }
        .onDisappear { DispatchQueue.main.async { commitEdit() } }
    }

    private var filtered: [TodoItem] {
        store.items.filter { store.matches($0, filter: state.ui.todoFilter) }
    }

    @ViewBuilder
    private func presetPill(_ title: String, _ idx: Int) -> some View {
        let on = idx != 4 && state.ui.todoPreset == idx
        Button {
            if idx == 4 { state.ui.todoFilter = 4 }   // 历史:跳到历史分组
            else { state.ui.todoPreset = idx }
        } label: {
            Text(title)
                .font(.app(11, weight: on ? .semibold : .regular))
                .padding(.horizontal, 10).padding(.vertical, 5)
                .background(Capsule().fill(on
                    ? AnyShapeStyle(LinearGradient(colors: [theme.accent, theme.accent2], startPoint: .leading, endPoint: .trailing))
                    : AnyShapeStyle(theme.pill)))
                .foregroundStyle(on ? .white : theme.text)
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private func groupPill(_ title: String, _ idx: Int) -> some View {
        let on = state.ui.todoFilter == idx
        Button {
            state.ui.todoFilter = idx
        } label: {
            // 渲染证据:计数是普通文字,不是小胶囊
            Text(title).font(.app(11, weight: on ? .semibold : .regular))
            .padding(.horizontal, 9).padding(.vertical, 5)
            .background(Capsule().fill(on
                ? AnyShapeStyle(LinearGradient(colors: [theme.accent, theme.accent2], startPoint: .leading, endPoint: .trailing))
                : AnyShapeStyle(theme.pill)))
            .foregroundStyle(on ? .white : theme.text)
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private func todoRow(_ item: TodoItem) -> some View {
        let hovering = state.ui.todoHover[item.id] ?? false
        let editing = TodoTitleEdit.isEditing(item, ui: state.ui)
        // 勾选圈的可点区域比圆圈大一圈(TodoCheckbox.hitInset),行内边距相应收窄,
        // 圆圈和标题的视觉位置、行高都与放大前一致
        HStack(spacing: 10 - TodoCheckbox.hitInset) {
            TodoCheckbox(done: item.done, scale: UIState.uiScale, hovered: hovering, theme: theme) {
                // 正在改这条的标题时点了勾选圈:先把标题存下来,再标记完成
                commitEdit()
                store.toggle(item.id)
            }

            if editing {
                // 标题的位置换成输入框:回车 / 失焦保存,Esc 取消
                TodoTitleField(text: state.uiBind(\.todoEditDraft), focusedOnce: state.uiBind(\.todoEditFocusedOnce),
                               theme: theme,
                               onCommit: { commitEdit() }, onCancel: { cancelEdit() })
            } else if item.done {
                titleText(item)
            } else {
                // 未完成的条目:标题可点,就地改(nonactivating 面板上 onTapGesture 首点会被吞,用 Button)
                Button { beginEdit(item) } label: {
                    titleText(item).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("点击编辑")
            }

            Spacer()

            // 编辑时不显示行尾角标和操作钮,输入框可以占满标题这一段
            if !editing {
                if item.done {
                    Button { store.toggle(item.id) } label: {
                        Text("标记为未完成").font(.app(10)).foregroundStyle(theme.text3)
                    }
                    .buttonStyle(.plain)
                } else if let due = item.due {
                    switch TodoStore.dueStatus(due) {
                    // 逾期 = 到期日已过完(到期当天过了时刻不算,见 TodoStore.dueStatus)
                    case .overdue:
                        Text("已逾期").font(.app(11, weight: .medium)).foregroundStyle(theme.danger)
                    // 渲染证据:只对 2 小时内即将到期的行显示铃铛时间
                    case .soon:
                        HStack(spacing: 2) {
                            AppIcon("bell", 10)
                            Text(due.formatted(date: .omitted, time: .shortened)).font(.app(11))
                        }
                        .foregroundStyle(theme.accent)
                    case .none:
                        EmptyView()
                    }
                }

                // 渲染证据:行上不常显操作按钮,悬停才出现
                if hovering {
                    if !item.done {
                        Button { beginEdit(item) } label: {
                            AppIcon("pencil", 9).foregroundStyle(theme.text3.opacity(0.7))
                        }
                        .buttonStyle(.plain)
                        .help("编辑")
                        .accessibilityLabel("编辑")   // 图标按钮没有文字,给读屏和辅助功能客户端一个名字
                    }
                    Button {
                        store.items.removeAll { $0.id == item.id }
                    } label: {
                        AppIcon("x", 9).foregroundStyle(theme.text3.opacity(0.7))
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .padding(.leading, 12 - TodoCheckbox.hitInset)
        .padding(.trailing, 12)
        .padding(.vertical, 6 - TodoCheckbox.hitInset)
        .background(RoundedRectangle(cornerRadius: 12).fill(theme.card))
        .contentShape(Rectangle())
        .onHover { state.ui.todoHover[item.id] = $0 }
        .contextMenu {
            if !item.done {
                Button("编辑待办") { beginEdit(item) }
            }
            Button("删除待办", role: .destructive) {
                state.ui.deleteRequest = DeleteRequest(kind: "待办", title: item.title) {
                    cancelEdit()
                    store.items.removeAll { $0.id == item.id }
                }
            }
        }
    }

    // MARK: 标题就地编辑(会话逻辑在 TodoTitleEdit;这里只把它接到 store / UI 上)

    private func titleText(_ item: TodoItem) -> some View {
        Text(item.title)
            .font(.app(14, weight: .medium))
            .strikethrough(item.done)
            .foregroundStyle(item.done ? theme.text3 : theme.text)
    }

    private func beginEdit(_ item: TodoItem) {
        guard TodoTitleEdit.begin(item, ui: state.ui, store: store) else { return }
        // 面板不是 key(比如从右键菜单进来的)就让它成为 key:nonactivating 面板当 key 不会激活本 App,
        // 但输入框要接到键盘输入必须是 key
        (NSApp.windows.first { $0 is SidebarPanel })?.makeKey()
    }

    private func commitEdit() { TodoTitleEdit.commit(ui: state.ui, store: store) }
    private func cancelEdit() { TodoTitleEdit.cancel(ui: state.ui) }

    private func add() {
        let text = state.ui.todoDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        let due = TodoStore.dueDate(forPreset: state.ui.todoPreset)
        let item = TodoItem(title: text, due: due)
        store.add(text, due: due)
        state.ui.todoDraft = ""
        // 新增后跳到新条目所在分组,保证"添加立刻可见"(否则像没加上一样)
        state.ui.todoFilter = store.bucket(of: item)
    }
}

/// 完成勾选圈(渲染证据:未完成 = 细线圆圈,已完成 = 实心 + 对勾)。
/// 可点区域比圆圈四周各大 hitInset:描边圆圈本身只有那一圈线可点(圆心点不中),
/// 默认又只有 17pt,是「鼠标点完成很费劲」的根因——现在整个 28×28 的方框都能点,
/// 画出来的圆圈仍是 17pt,外扩的部分是透明的。行悬停时描边提亮,提示这里可以点。
struct TodoCheckbox: View {
    let done: Bool
    var scale: CGFloat
    var hovered: Bool = false
    let theme: ThemeColors
    let action: () -> Void

    /// 可点区域在圆圈四周各扩出的距离(17pt 圈 → 28×28)
    static let hitInset: CGFloat = 5.5

    private var circleSide: CGFloat { 17 * scale }
    private var hitSide: CGFloat { circleSide + Self.hitInset * 2 }

    var body: some View {
        Button(action: action) {
            ZStack {
                if done {
                    Circle().fill(theme.accent)
                    AppIcon("check", 9).foregroundStyle(.white)
                } else {
                    Circle().strokeBorder(hovered ? theme.text2 : theme.text3, lineWidth: 1.6)
                }
            }
            // 先钉死圆圈本身的大小。形状会吃满拿到的提议尺寸:把点击框直接套在 ZStack 上,
            // 圆圈会跟着撑到 28pt(v1.4.1 就是这样把圆圈画大了,被用户一眼看出来)。
            .frame(width: circleSide, height: circleSide)
            // 再套透明的点击框:四周各扩 hitInset,布局占位也以它为准
            .frame(width: hitSide, height: hitSide)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(done ? "标记为未完成" : "点击标记完成")
    }
}

/// 待办标题的就地输入框:出现即聚焦;回车保存,Esc 取消,焦点移到别处(比如点了上面的新增输入框)也保存。
/// 字号、颜色与标题文字一致;垫一层浅底 + 强调色描边表示「正在编辑」。
struct TodoTitleField: View {
    @Binding var text: String
    /// 进编辑态后聚焦过没有。出现那一轮如果没能聚焦(面板不是 key),不能把编辑态关掉;
    /// 放在 UIState 里是因为这套工具链没有 @State
    @Binding var focusedOnce: Bool
    let theme: ThemeColors
    var onCommit: () -> Void
    var onCancel: () -> Void
    @FocusState private var focused: Bool

    var body: some View {
        TextField("", text: $text)
            .font(.app(14, weight: .medium))
            .textFieldStyle(.plain)
            .foregroundStyle(theme.text)
            .focused($focused)
            .onSubmit { onCommit() }
            .onExitCommand { onCancel() }
            .onAppear { focused = true }
            .onChange(of: focused) { isFocused in
                if isFocused {
                    focusedOnce = true
                } else if focusedOnce {
                    onCommit()
                }
            }
            .padding(.horizontal, 6)
            .background(RoundedRectangle(cornerRadius: 7).fill(theme.pill))
            .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(theme.accent.opacity(0.55), lineWidth: 1))
            // 垫的这层底向两侧各扩 6pt,但不占布局:文字留在原标题的位置,进出编辑时文字不跳
            .padding(.horizontal, -6)
    }
}

// MARK: - 笔记(点卡片就地展开编辑;悬停 / 右键:复制全文、编辑、删除)

struct NotesTab: View {
    @ObservedObject var state: AppState
    @ObservedObject private var store = AppState.shared.notes

    private var theme: ThemeColors { Theme.colors(dark: state.settings.themeIsDark) }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            CountRow(title: "\(store.notes.count) 张") {
                PillButton(title: "＋ 新建") { beginNewNote() }
            }

            if store.notes.isEmpty {
                Text("还没有笔记").font(.app(12)).foregroundStyle(theme.text3)
                    .frame(maxWidth: .infinity).padding(.vertical, 18)
            }
            ForEach(store.notes) { note in
                if state.ui.noteEditingID == note.id {
                    noteEditor(note)
                } else {
                    noteCard(note)
                }
            }
        }
        .onAppear { installKeyMonitor() }
        .onDisappear {
            removeKeyMonitor()
            // 离开笔记页即收掉编辑态(新建后没写字的空笔记顺手移除);
            // 延后一拍再改状态,避开视图更新期
            DispatchQueue.main.async { Self.closeEditor() }
        }
    }

    // MARK: 卡片(只读预览。整张卡是按钮:nonactivating 面板上 onTapGesture 首点会被吞)

    @ViewBuilder
    private func noteCard(_ note: Note) -> some View {
        let hovering = state.ui.notesHover[note.id] ?? false
        let copied = state.ui.notesCopiedID == note.id
        Button {
            Self.openEditor(note.id)
        } label: {
            VStack(alignment: .leading, spacing: 3) {
                Text(note.title)
                    .font(.app(13, weight: .semibold)).foregroundStyle(theme.text)
                    .lineLimit(note.body.isEmpty ? 3 : 1)
                if !note.body.isEmpty {
                    Text(note.body).font(.app(11)).foregroundStyle(theme.text2).lineLimit(2)
                }
                // 底行:左边时间 / 「已复制」;右边给悬停操作钮常驻占位(钮在 overlay 层,不压文字)
                HStack(spacing: 3) {
                    if copied {
                        AppIcon("check", 10).foregroundStyle(theme.accent)
                        Text("已复制").font(.app(10, weight: .medium)).foregroundStyle(theme.accent)
                    } else {
                        Text((note.updatedAt ?? note.createdAt).formatted(.relative(presentation: .named)))
                            .font(.app(10)).foregroundStyle(theme.text3)
                    }
                    Spacer(minLength: 0)
                }
                .frame(height: 18)
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 14).fill(theme.card))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .overlay(alignment: .bottomTrailing) {
            HStack(spacing: 2) {
                hoverButton("copy", "复制全文(悬停时按 ⌘C 亦可)") { Self.copy(note) }
                hoverButton("pencil", "编辑") { Self.openEditor(note.id) }
                hoverButton("trash", "删除") { requestDelete(note) }
            }
            .padding(12)
            .opacity(hovering ? 1 : 0)
            .allowsHitTesting(hovering)
        }
        .onHover { state.ui.notesHover[note.id] = $0 }
        .help("点击展开编辑 · 悬停时按 ⌘C 复制全文(需先点过面板)")
        .contextMenu {
            Button("复制全文") { Self.copy(note) }
            Button("编辑") { Self.openEditor(note.id) }
            Divider()
            Button("删除笔记", role: .destructive) { requestDelete(note) }
        }
        .id(note.id)
    }

    // MARK: 编辑态(整张卡换成编辑器:可选中文字、⌘C 拷贝选区,改动自动保存)

    private func noteEditor(_ note: Note) -> some View {
        let font = NSFont.systemFont(ofSize: 13 * UIState.uiScale)
        let copied = state.ui.notesCopiedID == note.id
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 10) {
                Text("改动自动保存").font(.app(10)).foregroundStyle(theme.text3)
                Spacer(minLength: 0)
                ActionLink(title: copied ? "已复制" : "复制全文", color: copied ? theme.text : theme.accent) {
                    Self.copy(note)
                }
                Button { Self.closeEditor() } label: {
                    Text("完成").font(.app(11, weight: .semibold)).foregroundStyle(.white)
                        .padding(.horizontal, 11).padding(.vertical, 3)
                        .background(Capsule().fill(LinearGradient(colors: [theme.accent, theme.accent2],
                                                                  startPoint: .leading, endPoint: .trailing)))
                }
                .buttonStyle(.plain)
                .help("收起编辑器(Esc / ⌘⏎)")
            }
            ZStack(alignment: .topLeading) {
                NoteEditor(
                    text: Binding(
                        get: { store.notes.first { $0.id == note.id }?.text ?? "" },
                        set: { store.update(note.id, text: $0) }
                    ),
                    font: font,
                    textColor: NSColor(theme.text),
                    maxHeight: max(120, CGFloat(state.settings.panelHeight) * 0.5),
                    onDone: { Self.closeEditor() },
                    onCopy: { state.clipboard.suppressNextPoll() },
                    onCopyFallback: { Self.copyHovered() }
                )
                if note.text.isEmpty {
                    Text("首行为标题,回车换行;写完按 Esc 或 ⌘⏎")
                        .font(.app(13)).foregroundStyle(theme.text3)
                        .padding(.leading, NoteEditor.inset.width)
                        .padding(.top, NoteEditor.inset.height)
                        .allowsHitTesting(false)
                }
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 14).fill(theme.card))
        .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(theme.accent.opacity(0.55), lineWidth: 1))
        .id(note.id)
    }

    private func hoverButton(_ symbol: String, _ tip: String,
                             action: @escaping () -> Void) -> some View {
        Button(action: action) {
            AppIcon(symbol, 10).foregroundStyle(theme.text2)
                .padding(4)
                .background(Circle().fill(theme.bg.opacity(0.92)))
        }
        .buttonStyle(.plain)
        .help(tip)
    }

    // MARK: 动作

    private func beginNewNote() {
        // 已有一张空笔记在编辑态 → 不再叠一张
        if let id = state.ui.noteEditingID,
           let current = store.notes.first(where: { $0.id == id }), current.isBlank { return }
        Self.closeEditor()
        let note = Note(text: "")
        store.notes.insert(note, at: 0)
        state.ui.noteEditingID = note.id
    }

    private static func openEditor(_ id: UUID) {
        closeEditor()   // 换一张编辑时,上一张若是没写字的空笔记顺手移除
        AppState.shared.ui.noteEditingID = id
    }

    private static func closeEditor() {
        let app = AppState.shared
        guard let id = app.ui.noteEditingID else { return }
        app.ui.noteEditingID = nil
        if let note = app.notes.notes.first(where: { $0.id == id }), note.isBlank {
            app.notes.remove(id)
        }
    }

    /// 复制全文到系统剪贴板 + 1.5s 的「已复制」反馈(不进剪贴板历史,见 AppState.copyPrivately)
    private static func copy(_ note: Note) {
        let app = AppState.shared
        app.copyPrivately(note.text.trimmingCharacters(in: .whitespacesAndNewlines))
        app.ui.notesCopiedID = note.id
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
            if AppState.shared.ui.notesCopiedID == note.id { AppState.shared.ui.notesCopiedID = nil }
        }
    }

    /// 焦点在编辑器里、但没有选区,而鼠标正悬停在别的卡片上:⌘C 复制那张笔记(卡片提示写的就是「悬停时按 ⌘C 复制全文」)。
    /// 返回是否处理了;没处理则编辑器照常拷贝选区
    private static func copyHovered() -> Bool {
        let app = AppState.shared
        guard let target = app.notes.notes.first(where: { app.ui.notesHover[$0.id] == true }),
              target.id != app.ui.noteEditingID else { return false }
        copy(target)
        return true
    }

    private func requestDelete(_ note: Note) {
        state.ui.deleteRequest = DeleteRequest(kind: "笔记", title: note.title) {
            store.remove(note.id)
        }
    }

    // MARK: 键盘(焦点不在文本控件时,⌘C = 拷贝悬停的那张笔记全文)

    private func installKeyMonitor() {
        guard state.ui.noteKeyMonitor == nil else { return }
        state.ui.noteKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { ev in
            let app = AppState.shared
            guard app.settings.tab == .notes, ev.keyCode == 8,
                  ev.modifierFlags.intersection([.command, .option, .control]) == .command else { return ev }
            // 编辑器 / 输入框里 ⌘C 照常拷贝选区(走主菜单「拷贝」),不接管
            if NSApp.keyWindow?.firstResponder is NSTextView { return ev }
            guard let target = app.notes.notes.first(where: { app.ui.notesHover[$0.id] == true }) else {
                return ev
            }
            Self.copy(target)
            return nil
        }
    }

    private func removeKeyMonitor() {
        if let m = state.ui.noteKeyMonitor {
            NSEvent.removeMonitor(m)
            state.ui.noteKeyMonitor = nil
        }
    }
}

// MARK: - 笔记编辑器(NSTextView:随内容长高,超过 maxHeight 后内部滚动)

/// 不用 SwiftUI TextEditor:它高度固定(不随内容长高),放进外层 ScrollView 里一行字也占一大块;
/// 而且 Esc / ⌘⏎ 收尾、拷贝后不进剪贴板历史,都要拿到 NSTextView 本体。
struct NoteEditor: NSViewRepresentable {
    @Binding var text: String
    var font: NSFont
    var textColor: NSColor
    var maxHeight: CGFloat
    var onDone: () -> Void
    var onCopy: () -> Void
    /// 编辑器里没有选区时按了拷贝:先问这里要不要接管(悬停在别的卡片上 = 复制那张全文)
    var onCopyFallback: (() -> Bool)?

    /// 文字四周留白(占位文案按同一值对齐);行内缩进归零,文字紧贴左缘
    static let inset = NSSize(width: 5, height: 8)

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSScrollView {
        // 初始画得足够宽:首版排版行数很少、高度很小,挂进滚动视图后只会长高不会缩高
        // (缩高会触发 AppKit 平移文档原点,见 normalizeScrollGeometry)
        let tv = NoteTextView(frame: NSRect(x: 0, y: 0, width: 4000, height: 40))
        tv.isRichText = false
        tv.importsGraphics = false
        tv.usesFontPanel = false
        tv.drawsBackground = false
        tv.focusRingType = .none
        tv.allowsUndo = true
        // 纯文本:关掉智能引号 / 文本替换 / 拼写订正,连接串和口令不能被系统"好心"改字
        tv.isContinuousSpellCheckingEnabled = false
        tv.isGrammarCheckingEnabled = false
        tv.isAutomaticQuoteSubstitutionEnabled = false
        tv.isAutomaticDashSubstitutionEnabled = false
        tv.isAutomaticTextReplacementEnabled = false
        tv.isAutomaticLinkDetectionEnabled = false
        tv.isAutomaticSpellingCorrectionEnabled = false
        // 纵向随内容长高(文档视图高度 = 排版高度),横向跟随滚动视图宽度
        tv.isVerticallyResizable = true
        tv.isHorizontallyResizable = false
        tv.autoresizingMask = [.width]
        tv.minSize = NSSize(width: 0, height: 0)
        tv.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        tv.textContainer?.containerSize = NSSize(width: 0, height: CGFloat.greatestFiniteMagnitude)
        tv.textContainer?.widthTracksTextView = true
        tv.textContainer?.lineFragmentPadding = 0
        tv.textContainerInset = Self.inset
        tv.delegate = context.coordinator
        tv.menu = Self.editorMenu()
        tv.string = text
        applyStyle(to: tv)

        let scroll = NSScrollView()
        scroll.drawsBackground = false
        scroll.borderType = .noBorder
        scroll.hasVerticalScroller = true
        scroll.hasHorizontalScroller = false
        scroll.autohidesScrollers = true
        // 不做橡皮筋回弹:滚到顶/底后滚轮事件才会交给外层列表,而不是被内层吃掉
        scroll.verticalScrollElasticity = .none
        scroll.horizontalScrollElasticity = .none
        scroll.documentView = tv
        // 挂进滚动视图时 AppKit 会把文档视图的 minSize 设成可视区大小,内容变短时就缩不回去;
        // 这里先撤掉(可视区之后每次变尺寸它还会再设,由 fitHeightToContent 兜底)
        tv.minSize = NSSize(width: 0, height: 0)
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        guard let tv = scroll.documentView as? NoteTextView else { return }
        context.coordinator.parent = self
        tv.onDone = onDone
        tv.onCopy = onCopy
        tv.onCopyFallback = onCopyFallback
        // 面板拖宽/拖窄后字号变了 → 重设字体(顺带更新输入属性)
        if tv.font?.pointSize != font.pointSize { applyStyle(to: tv) }
        if tv.string != text {
            // 外部改动才会走到(正常编辑时文字都由本编辑器写回 store);保住光标/选区
            let sel = tv.selectedRange()
            let len = (text as NSString).length
            let location = min(sel.location, len)
            tv.string = text
            tv.setSelectedRange(NSRange(location: location, length: min(sel.length, len - location)))
        }
        tv.fitHeightToContent()
        tv.normalizeScrollGeometry()
        // sizeThatFits 是按 SwiftUI 给的「提案宽度」量的;落位后实际宽度不同、或实际排版比给的
        // 高度还高(又没到上限)时,请 SwiftUI 重量一次(同一数值只提醒一次,免得来回触发布局)
        let actualWidth = scroll.bounds.width
        let tooShort = tv.frame.height > scroll.bounds.height + 0.5 && tv.frame.height < maxHeight
        let widthDiffers = actualWidth > 20 && abs(context.coordinator.measuredWidth - actualWidth) > 0.5
        if widthDiffers || tooShort {
            let key = tooShort ? tv.frame.height : actualWidth
            if !context.coordinator.remeasured.contains(key) {
                context.coordinator.remeasured.append(key)
                scroll.invalidateIntrinsicContentSize()
            }
        }
    }

    private func applyStyle(to tv: NSTextView) {
        tv.font = font
        tv.textColor = textColor
        tv.insertionPointColor = textColor
        tv.typingAttributes = [.font: font, .foregroundColor: textColor]
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: NSScrollView, context: Context) -> CGSize? {
        let width = proposal.width ?? nsView.bounds.width
        guard width > 20 else { return nil }
        context.coordinator.measuredWidth = width
        let content = Self.contentHeight(text: text, font: font, width: width)
        return CGSize(width: width,
                      height: min(max(content, Self.minHeight(font: font)), maxHeight))
    }

    /// 量高用的独立排版管线(与真实 NSTextView 同一排版引擎、同一宽度/字号/边距 → 换行一致)
    private static let measurer: (storage: NSTextStorage, layout: NSLayoutManager,
                                  container: NSTextContainer) = {
        let storage = NSTextStorage()
        let layout = NSLayoutManager()
        let container = NSTextContainer(size: NSSize(width: 100, height: CGFloat.greatestFiniteMagnitude))
        container.lineFragmentPadding = 0
        storage.addLayoutManager(layout)
        layout.addTextContainer(container)
        return (storage, layout, container)
    }()

    static func contentHeight(text: String, font: NSFont, width: CGFloat) -> CGFloat {
        let m = measurer
        m.storage.setAttributedString(NSAttributedString(string: text, attributes: [.font: font]))
        m.container.size = NSSize(width: max(10, width - inset.width * 2), height: CGFloat.greatestFiniteMagnitude)
        m.layout.ensureLayout(for: m.container)
        // 空文本 / 末尾是换行时,光标所在的最后一行是"额外行片段",不在 usedRect 里
        let height = m.layout.usedRect(for: m.container).height + m.layout.extraLineFragmentRect.height
        return ceil(height) + inset.height * 2 + 2   // +2:取整余量,免得底边被裁掉 1px
    }

    private static func minHeight(font: NSFont) -> CGFloat {
        ceil(font.boundingRectForFont.height) + inset.height * 2 + 2
    }

    /// 编辑器内右键菜单(菜单项不带快捷键:⌘C/⌘V/⌘Z 走主菜单「编辑」,避免两处抢同一按键)
    private static func editorMenu() -> NSMenu {
        let menu = NSMenu()
        // undo:/redo: 不在 NSTextView 的公开 Swift 接口里(运行时它响应这两个选择器),只能写字符串
        menu.addItem(withTitle: "撤销", action: Selector(("undo:")), keyEquivalent: "")
        menu.addItem(withTitle: "重做", action: Selector(("redo:")), keyEquivalent: "")
        menu.addItem(.separator())
        menu.addItem(withTitle: "剪切", action: #selector(NSText.cut(_:)), keyEquivalent: "")
        menu.addItem(withTitle: "拷贝", action: #selector(NSText.copy(_:)), keyEquivalent: "")
        menu.addItem(withTitle: "粘贴", action: #selector(NSText.paste(_:)), keyEquivalent: "")
        menu.addItem(withTitle: "全选", action: #selector(NSText.selectAll(_:)), keyEquivalent: "")
        return menu
    }

    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: NoteEditor
        var measuredWidth: CGFloat = 0   // 最近一次 sizeThatFits 用的宽度
        var remeasured: [CGFloat] = []   // 已提醒 SwiftUI 重量过的宽度/高度,防来回触发
        init(_ parent: NoteEditor) { self.parent = parent }

        func textDidChange(_ notification: Notification) {
            guard let tv = notification.object as? NSTextView else { return }
            parent.text = tv.string   // 自动保存:每次改动直接写回 store(落盘)
        }
    }

    /// 排版是惰性的(视图在可视区外时不会重排),isVerticallyResizable 的自动贴高也不总触发:
    /// 宽度变化、内容变化后主动把自身高度贴合排版结果,否则内层滚动范围会停在旧值。
    ///
    /// didChangeText 是在 AppKit 编辑事务中途被调的,编辑触发的贴高一律挪到下一个事件轮再做,不在事务里排版、改尺寸。
    ///
    /// 撤销粒度:AppKit 默认把一次编辑里连续打的字并成一步(中间停顿、按回车都不拆,⌘Z 一下全没),
    /// 所以在「回车」「停顿 ≥ undoPause 秒再打」「另起一个词」时主动断开,让 ⌘Z 一步一步来。
    final class NoteTextView: NSTextView {
        var onDone: (() -> Void)?
        var onCopy: (() -> Void)?
        var onCopyFallback: (() -> Bool)?
        private var fittedWidth: CGFloat = -1
        private var fitting = false
        private var normalizing = false
        private var fitScheduled = false
        private var lastTypingAt: TimeInterval = 0

        /// 停顿超过这个秒数再打字,撤销另起一步
        static let undoPause: TimeInterval = 2

        /// 这个按键会不会往文本里打字(字母 / 数字 / 标点 / 空格 / 回车,含 ⌥ 组合键)
        static func isTypingKey(_ event: NSEvent) -> Bool {
            if !event.modifierFlags.intersection([.command, .control]).isEmpty { return false }
            guard let scalar = event.characters?.unicodeScalars.first else { return false }
            // 方向键、翻页、功能键这类控制键的「字符」落在私有区 U+F700…U+F8FF
            return !(0xF700...0xF8FF).contains(scalar.value)
        }

        /// 这一键是否另起一步撤销:回车另起一行;光标前是行首或空白 = 另起一个词(⌘Z 按词回退)
        static func startsNewStep(_ event: NSEvent, in textView: NSTextView) -> Bool {
            if event.keyCode == 36 { return true }
            let text = textView.string as NSString
            let i = textView.selectedRange().location
            guard i > 0, let before = UnicodeScalar(text.character(at: i - 1)) else { return true }
            return CharacterSet.whitespacesAndNewlines.contains(before)
        }

        /// 下一个事件轮再贴高 + 归位(多次触发只排一次)
        func scheduleFit() {
            guard !fitScheduled else { return }
            fitScheduled = true
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.fitScheduled = false
                self.fitHeightToContent()
                self.normalizeScrollGeometry()
            }
        }

        func fitHeightToContent() {
            guard !fitting, let lm = layoutManager, let tc = textContainer else { return }
            fitting = true
            defer { fitting = false }
            // 容器宽度先手动对齐当前 frame(widthTracksTextView 要到下一轮才跟上,否则按旧宽度量)
            let textWidth = max(1, frame.width - textContainerInset.width * 2)
            if abs(tc.size.width - textWidth) > 0.5 {
                tc.size = NSSize(width: textWidth, height: CGFloat.greatestFiniteMagnitude)
            }
            lm.ensureLayout(for: tc)
            let needed = ceil(lm.usedRect(for: tc).height + lm.extraLineFragmentRect.height)
                + textContainerInset.height * 2
            guard abs(frame.height - needed) > 0.5 else { return }
            if minSize.height > needed { minSize = NSSize(width: minSize.width, height: 0) }
            setFrameSize(NSSize(width: frame.width, height: needed))
        }

        /// 实测:AppKit 在「已滚到底的文档视图缩高」时会把文档原点一起平移(clip 与文档同时挪),
        /// 之后滚动坐标整体错位(出现大段空白 / 滚不到底)。每次尺寸或排版变化后归位:
        /// 文档原点回 (0,0),滚动位置钳回 [0, 文档高 − 可视高]
        func normalizeScrollGeometry() {
            guard !normalizing else { return }
            normalizing = true
            defer { normalizing = false }
            if frame.origin != .zero { setFrameOrigin(.zero) }
            guard let scroll = enclosingScrollView else { return }
            let clip = scroll.contentView
            let maxY = max(0, frame.height - clip.bounds.height)
            let y = min(max(0, clip.bounds.origin.y), maxY)
            if abs(y - clip.bounds.origin.y) > 0.5 {
                clip.scroll(to: NSPoint(x: 0, y: y))
                scroll.reflectScrolledClipView(clip)
            }
        }

        override func setFrameSize(_ newSize: NSSize) {
            let widthChanged = abs(newSize.width - fittedWidth) > 0.5
            super.setFrameSize(newSize)
            // 挂进滚动视图 / 出现滚动条 / 面板拖宽拖窄:宽度变了,按新宽度重量
            // (这里是 AppKit 自己在调整文档视图时调进来的,同样不在事务里同步排版)
            if widthChanged {
                fittedWidth = newSize.width
                scheduleFit()
            }
        }

        override func didChangeText() {
            super.didChangeText()
            scheduleFit()
        }

        override func viewDidMoveToSuperview() {
            super.viewDidMoveToSuperview()
            scheduleFit()
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            // 进入编辑态即聚焦,直接可打字(等挂到窗口后的下一轮 runloop)
            if window != nil {
                DispatchQueue.main.async { [weak self] in
                    guard let self, let window = self.window else { return }
                    window.makeFirstResponder(self)
                }
            }
        }

        override func keyDown(with event: NSEvent) {
            // 输入法组字中的 Esc / 回车归输入法(取消 / 上屏),不能抢
            if !hasMarkedText() {
                if event.keyCode == 53 { onDone?(); return }                                       // Esc
                if event.keyCode == 36, event.modifierFlags.contains(.command) { onDone?(); return }   // ⌘⏎
            }
            // 撤销拆步(组字中不拆:输入法的中间态不进撤销栈,拆了也没意义)
            if Self.isTypingKey(event) {
                if !hasMarkedText(),
                   Self.startsNewStep(event, in: self) || event.timestamp - lastTypingAt > Self.undoPause {
                    breakUndoCoalescing()
                }
                lastTypingAt = event.timestamp
            }
            super.keyDown(with: event)
        }

        override func copy(_ sender: Any?) {
            // 没有选区、鼠标悬停在别的卡片上:⌘C 复制那张笔记的全文;否则照常拷贝选区
            if selectedRange().length == 0, let fallback = onCopyFallback, fallback() { return }
            super.copy(sender)
            onCopy?()
        }

        override func cut(_ sender: Any?) {
            super.cut(sender)
            onCopy?()
        }
    }
}

// MARK: - 下载(渲染证据:最近|全部 分段 + 搜索胶囊 + 文件夹按钮 / 今天、昨天分组行)

struct DownloadsTab: View {
    @ObservedObject var state: AppState
    @ObservedObject private var store = AppState.shared.downloads

    private var theme: ThemeColors { Theme.colors(dark: state.settings.themeIsDark) }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                SegmentedBar(options: ["最近", "全部"], selection: state.ui.downloadsAll ? 1 : 0) {
                    state.ui.downloadsAll = ($0 == 1)
                    store.recentOnly = !state.ui.downloadsAll
                    store.refresh()
                }
                HStack(spacing: 6) {
                    AppIcon("search", 12).foregroundStyle(theme.text3)
                    TextField("搜索", text: state.uiBind(\.downloadsSearch))
                        .font(.app(12))
                        .textFieldStyle(.plain)
                }
                .padding(.horizontal, 10).padding(.vertical, 6)
                .background(Capsule().fill(theme.pill))
                Button {
                    NSWorkspace.shared.open(DownloadsStore.downloadsURL)
                } label: {
                    AppIcon("folder", 14).foregroundStyle(theme.text2)
                }
                .buttonStyle(.plain).help("打开下载文件夹")
            }

            if store.accessDenied {
                VStack(alignment: .leading, spacing: 6) {
                    Text("无法读取“下载”文件夹").font(.app(12, weight: .semibold))
                    Text("请在 系统设置 → 隐私与安全性 → 文件与文件夹 中允许访问。")
                        .font(.app(11)).foregroundStyle(theme.text2)
                    Button("打开系统设置") {
                        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_FilesAndFolders") {
                            NSWorkspace.shared.open(url)
                        }
                    }
                    .buttonStyle(.link).font(.app(11))
                }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 12).fill(theme.danger.opacity(0.08)))
            } else if shown.isEmpty {
                Text(store.recentOnly ? "最近 3 天没有新下载" : "没有匹配的文件")
                    .font(.app(12)).foregroundStyle(theme.text3)
                    .frame(maxWidth: .infinity).padding(.vertical, 18)
            } else {
                ForEach(grouped.keys.sorted(by: { $0.order < $1.order }), id: \.rawValue) { group in
                    VStack(alignment: .leading, spacing: 6) {
                        Text(group.title).font(.app(11, weight: .medium)).foregroundStyle(theme.text2)
                        ForEach(grouped[group] ?? []) { f in
                            DownloadRow(file: f, state: state, store: store)
                        }
                    }
                }
            }
        }
        .onAppear { store.startWatching() }
    }

    private var shown: [DownloadFile] {
        let q = state.ui.downloadsSearch.lowercased()
        return store.files.filter { q.isEmpty || $0.name.lowercased().contains(q) }
    }

    private var grouped: [DownloadGroup: [DownloadFile]] {
        var out: [DownloadGroup: [DownloadFile]] = [:]
        for f in shown {
            out[DownloadGroup.of(f.date), default: []].append(f)
        }
        return out
    }
}

enum DownloadGroup: String {
    case today = "今天", yesterday = "昨天", week = "本周", earlier = "更早"
    var title: String { rawValue }
    var order: Int {
        switch self {
        case .today: return 0
        case .yesterday: return 1
        case .week: return 2
        case .earlier: return 3
        }
    }
    static func of(_ date: Date) -> DownloadGroup {
        if Calendar.current.isDateInToday(date) { return .today }
        if Calendar.current.isDateInYesterday(date) { return .yesterday }
        if Date().timeIntervalSince(date) < 7 * 86400 { return .week }
        return .earlier
    }
}

struct DownloadRow: View {
    let file: DownloadFile
    @ObservedObject var state: AppState
    @ObservedObject var store: DownloadsStore

    private var theme: ThemeColors { Theme.colors(dark: state.settings.themeIsDark) }

    var body: some View {
        HStack(spacing: 10) {
            Group {
                if let thumb = store.thumbs[file.id] {
                    Image(nsImage: thumb).resizable().aspectRatio(contentMode: .fill)
                } else {
                    Image(nsImage: ThumbnailProvider.shared.icon(for: file.url)).resizable().aspectRatio(contentMode: .fill)
                }
            }
            .frame(width: 40, height: 40)
            .clipShape(RoundedRectangle(cornerRadius: 9))
            .background(RoundedRectangle(cornerRadius: 9).fill(theme.pill))

            VStack(alignment: .leading, spacing: 2) {
                Text(file.name).lineLimit(1).truncationMode(.middle)
                    .font(.app(13, weight: .medium)).foregroundStyle(theme.text)
                HStack(spacing: 5) {
                    if file.isPartial {
                        Text("下载中…").font(.app(10)).foregroundStyle(.orange)
                    }
                    Text(file.size >= 0 ? file.sizeText : "文件夹").font(.app(10)).foregroundStyle(theme.text2)
                    Text("·").font(.app(10)).foregroundStyle(theme.text3)
                    Text(file.date.formatted(.relative(presentation: .named)))
                        .font(.app(10)).foregroundStyle(theme.text2)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 4).padding(.vertical, 6)
        .contentShape(Rectangle())
        .onTapGesture(count: 2) { store.open(file) }
        .contextMenu {
            Button("打开") { store.open(file) }
            Button("在 Finder 中显示") { store.reveal(file) }
            Divider()
            Button("移到废纸篓", role: .destructive) { store.trash(file) }
        }
        .draggable(file.url)
        .onAppear { store.loadThumb(for: file) }
    }
}

// MARK: - 暂存(文件货架;剪贴板已抽为独立 Tab,见 MaccyClipboardList)

struct ShelfTab: View {
    @ObservedObject var state: AppState
    @ObservedObject private var store = AppState.shared.shelf

    private var theme: ThemeColors { Theme.colors(dark: state.settings.themeIsDark) }

    var body: some View {
        filesSegment
    }

    // 文件:两列网格(渲染证据:64 图标 + 居中文件名)
    @ViewBuilder
    private var filesSegment: some View {
        VStack(alignment: .leading, spacing: 10) {
            CountRow(title: "\(store.items.count) 个文件") {
                ActionLink(title: "在 Finder 中显示", color: theme.accent) {
                    NSWorkspace.shared.activateFileViewerSelecting(store.items.map(\.url))
                }
                .disabled(store.items.isEmpty)
                ActionLink(title: "清空", color: theme.accent) { store.items.removeAll() }
                .disabled(store.items.isEmpty)
            }

            if store.items.isEmpty {
                VStack(spacing: 8) {
                    AppIcon("shelf", 24).foregroundStyle(theme.text3)
                    Text("把文件拖到这里暂存").font(.app(12)).foregroundStyle(theme.text3)
                    Text("暂存只记录文件位置,不会复制文件").font(.app(10)).foregroundStyle(theme.text3.opacity(0.8))
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .frame(height: 190)
                .background(
                    RoundedRectangle(cornerRadius: 14)
                        .strokeBorder(style: StrokeStyle(lineWidth: 1.2, dash: [5, 4]))
                        .foregroundStyle(state.ui.shelfDropTargeted ? theme.accent : theme.border)
                )
                // 拖放已上移到面板宿主视图(SideDockHostingView):多文件可靠、
                // 非空状态也可继续拖入,这里不再挂 onDrop
            } else {
                // 渲染证据:360pt 面板下文件网格为 3 列
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8),
                                    GridItem(.flexible(), spacing: 8)],
                          spacing: 8) {
                    ForEach(store.items) { item in
                        VStack(spacing: 6) {
                            Image(nsImage: NSWorkspace.shared.icon(forFile: item.path))
                                .resizable().frame(width: 44, height: 44)
                            Text(item.url.lastPathComponent)
                                .font(.app(11)).foregroundStyle(theme.text)
                                .lineLimit(2, reservesSpace: true)
                                .multilineTextAlignment(.center)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 12).padding(.horizontal, 8)
                        .background(RoundedRectangle(cornerRadius: 14).fill(theme.card))
                        .contentShape(Rectangle())
                        .draggable(item.url)
                        .contextMenu {
                            Button("在 Finder 中显示") {
                                NSWorkspace.shared.activateFileViewerSelecting([item.url])
                            }
                            Divider()
                            Button("从暂存中移除", role: .destructive) { store.remove(item.id) }
                        }
                    }
                }
            }
        }
    }

}

// MARK: - 剪贴板列表(仿 Maccy 2.8.0:搜索 / 固定区+分隔线 / 清除未固定 /
//      来源应用图标 / 键盘导航(↑↓/↩/Esc) / 选中即复制并粘贴到前台应用)

struct MaccyClipboardList: View {
    @ObservedObject var state: AppState
    @ObservedObject private var clips = AppState.shared.clipboard

    private var theme: ThemeColors { Theme.colors(dark: state.settings.themeIsDark) }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            // 搜索(Maccy 占位文案证据:"搜索…";可清除)
            HStack(spacing: 6) {
                AppIcon("search", 12).foregroundStyle(theme.text3)
                TextField("搜索…", text: state.uiBind(\.clipSearch))
                    .textFieldStyle(.plain).font(.app(12))
                if !state.ui.clipSearch.isEmpty {
                    Button {
                        state.ui.clipSearch = ""
                    } label: {
                        AppIcon("x", 11).foregroundStyle(theme.text3)
                    }
                    .buttonStyle(.plain).help("清除搜索")
                }
            }
            .padding(.horizontal, 10).padding(.vertical, 6)
            .background(Capsule().fill(theme.pill))

            // 标题行(Maccy:清除 = 清未固定;⇧/全部清除是增强)
            HStack(spacing: 8) {
                Text("\(clips.entries.count) 条 · 纯本地保存")
                    .font(.app(11)).foregroundStyle(theme.text2)
                if let toast = state.ui.clipToast {
                    Text(toast).font(.app(11, weight: .medium)).foregroundStyle(theme.accent)
                }
                Spacer(minLength: 0)
                ActionLink(title: "清除", color: theme.accent) { clips.clearUnpinned() }
                    .disabled(!clips.entries.contains(where: { !$0.isPinned }))
                ActionLink(title: "全部清除", color: theme.accent) {
                    clips.clearAll()
                    state.ui.clipSearch = ""
                    state.ui.clipSelectedIndex = nil
                }
                .disabled(clips.entries.isEmpty)
            }

            let rows = clips.visible(query: state.ui.clipSearch)
            if rows.isEmpty {
                VStack(spacing: 8) {
                    AppIcon(state.ui.clipSearch.isEmpty ? "clipboard" : "search", 24).foregroundStyle(theme.text3)
                    Text(state.ui.clipSearch.isEmpty ? "剪贴板还是空的" : "没有匹配的复制记录")
                        .font(.app(12)).foregroundStyle(theme.text3)
                    if state.ui.clipSearch.isEmpty {
                        Text("在任何应用里复制文字,都会自动记录到这里")
                            .font(.app(10)).foregroundStyle(theme.text3.opacity(0.8))
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .frame(height: 150)
            } else {
                let pinnedCount = rows.filter(\.isPinned).count
                ForEach(rows.indices, id: \.self) { i in
                    if i == pinnedCount && pinnedCount > 0 && pinnedCount < rows.count {
                        Divider().opacity(0.5).padding(.vertical, 2)
                    }
                    clipRow(rows[i], index: i)
                }
            }
        }
        .onAppear { installKeyMonitor() }
        .onDisappear { removeKeyMonitor() }
    }

    // MARK: 行(点击 bug 修复:行主体用 Button,替代此前不可靠的 onTapGesture)
    // Maccy 行 = 来源应用图标 + 单行预览(换行折为空格)+ 固定标;悬浮显示操作;右键菜单

    @ViewBuilder
    private func clipRow(_ e: ClipEntry, index: Int) -> some View {
        let selected = state.ui.clipSelectedIndex == index
        let hovered = state.ui.clipHover[e.id] ?? false
        HStack(spacing: 0) {
            Button { select(e) } label: {
                HStack(spacing: 8) {
                    if e.isImage {
                        // 图片条目:直接显示缩略图(Maccy 同)
                        if let path = e.imagePath, let img = NSImage(contentsOfFile: path) {
                            Image(nsImage: img)
                                .resizable().aspectRatio(contentMode: .fill)
                                .frame(width: 36, height: 22)
                                .clipShape(RoundedRectangle(cornerRadius: 3))
                                .overlay(RoundedRectangle(cornerRadius: 3)
                                    .strokeBorder(theme.border, lineWidth: 0.5))
                        } else {
                            AppIcon("file", 13).foregroundStyle(theme.text3)
                        }
                    } else if let img = AppIconCache.icon(forBundle: e.sourceBundle) {
                        Image(nsImage: img).resizable().frame(width: 16, height: 16)
                    }
                    if !e.isImage {
                        Text(e.text.replacingOccurrences(of: "\n", with: " "))
                            .font(.app(12)).lineLimit(1).truncationMode(.tail)
                            .foregroundStyle(theme.text)
                    }
                    Spacer(minLength: 0)
                    if e.isPinned {
                        AppIcon("pin", 10).foregroundStyle(theme.accent)
                    }
                }
                .padding(.horizontal, 8).padding(.vertical, 7)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .frame(maxWidth: .infinity)
        }
        .background(RoundedRectangle(cornerRadius: 8)
            .fill(selected ? theme.accent.opacity(0.15)
                           : (hovered ? Color.primary.opacity(0.06) : Color.clear)))
        .overlay(alignment: .trailing) {
            HStack(spacing: 2) {
                hoverButton("pin",
                            e.isPinned ? "取消固定" : "固定") { clips.togglePin(e.id) }
                hoverButton("trash", "删除") { clips.remove(e.id) }
            }
            .padding(.trailing, 4)
            .opacity(hovered ? 1 : 0)
            .allowsHitTesting(hovered)
        }
        .onHover { state.ui.clipHover[e.id] = $0 }
        .contextMenu {
            Button("复制") { clips.copyBack(e) }
            Button("粘贴到最近应用") { select(e) }
            Divider()
            Button(e.isPinned ? "取消固定" : "固定") { clips.togglePin(e.id) }
            Button("删除", role: .destructive) { clips.remove(e.id) }
        }
        .help(e.text)
    }

    private func hoverButton(_ symbol: String, _ tip: String,
                             action: @escaping () -> Void) -> some View {
        Button(action: action) {
            AppIcon(symbol, 10).foregroundStyle(theme.text2)
                .padding(4)
                .background(Circle().fill(theme.bg.opacity(0.92)))
        }
        .buttonStyle(.plain)
        .help(tip)
    }

    // MARK: 选中(Maccy:回写剪贴板 → 按设置向前台应用模拟 ⌘V)

    private func select(_ e: ClipEntry) {
        clips.copyBack(e)
        state.ui.clipSelectedIndex = nil
        if state.settings.autoPasteEnabled {
            if AutoPaste.isTrusted {
                state.ui.clipToast = "已复制并粘贴"
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) {
                    AutoPaste.pasteToFrontmost()
                }
            } else {
                AutoPaste.promptForTrust()   // 引导系统设置授权(每次运行至多弹一次)
                state.ui.clipToast = "已复制(自动粘贴需授权辅助功能)"
            }
        } else {
            state.ui.clipToast = "已复制"
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.6) { state.ui.clipToast = nil }
    }

    // MARK: 键盘导航(证据:_selectionIndex / _hoverSelectionWhileKeyboardNavigating)

    private func installKeyMonitor() {
        guard state.ui.clipKeyMonitor == nil else { return }
        state.ui.clipKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { ev in
            let ui = AppState.shared.ui
            guard AppState.shared.settings.tab == .clipboard else { return ev }
            let rows = AppState.shared.clipboard.visible(query: ui.clipSearch)
            guard !rows.isEmpty else { return ev }
            switch ev.keyCode {
            case 125:   // ↓
                ui.clipSelectedIndex = min((ui.clipSelectedIndex ?? -1) + 1, rows.count - 1)
                return nil
            case 126:   // ↑
                ui.clipSelectedIndex = max((ui.clipSelectedIndex ?? rows.count) - 1, 0)
                return nil
            case 36:    // ↩ 选中(无高亮则选第一个,同 Maccy)
                let idx = ui.clipSelectedIndex ?? 0
                if rows.indices.contains(idx) { select(rows[idx]) }
                return nil
            case 53:    // Esc 仅清高亮,不清搜索
                if ui.clipSelectedIndex != nil { ui.clipSelectedIndex = nil; return nil }
                return ev
            default:
                return ev
            }
        }
    }

    private func removeKeyMonitor() {
        if let m = state.ui.clipKeyMonitor {
            NSEvent.removeMonitor(m)
            state.ui.clipKeyMonitor = nil
        }
    }
}

// MARK: - 密码(渲染证据:"共 N 条" + 添加胶囊 / 浅蓝钥匙块 + 站点/账号 + 眼睛)

struct PasswordsTab: View {
    @ObservedObject var state: AppState
    @ObservedObject private var store = AppState.shared.vault

    private var theme: ThemeColors { Theme.colors(dark: state.settings.themeIsDark) }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            CountRow(title: "共 \(store.entries.count) 条") {
                PillButton(title: "＋ 添加") { state.ui.vaultAdding.toggle() }
            }

            if state.ui.vaultAdding {
                VStack(spacing: 6) {
                    TextField("网站 / 用途", text: state.uiBind(\.vaultSite))
                    TextField("手机号 / 邮箱 / 用户名", text: state.uiBind(\.vaultAccount))
                    TextField("绑定的手机号(可选)", text: state.uiBind(\.vaultPhone))
                    HStack {
                        SecureField("密码(留空 = 稍后在条目上补填)", text: state.uiBind(\.vaultPassword))
                        Button {
                            state.ui.vaultPassword = PasswordGenerator.generate()
                        } label: {
                            AppIcon("wand", 16).foregroundStyle(theme.accent)
                        }
                        .buttonStyle(.plain).help("生成随机强密码")
                    }
                    HStack {
                        Button("保存") { addEntry() }
                            .buttonStyle(.borderedProminent).controlSize(.small)
                            .disabled(state.ui.vaultSite.isEmpty || state.ui.vaultAccount.isEmpty)
                        Button("取消") {
                            state.ui.vaultAdding = false
                            state.ui.vaultSite = ""; state.ui.vaultAccount = ""
                            state.ui.vaultPhone = ""; state.ui.vaultPassword = ""
                        }
                        .controlSize(.small)
                        Spacer()
                    }
                }
                .textFieldStyle(.roundedBorder)
                .font(.app(12))
                .padding(10)
                .background(RoundedRectangle(cornerRadius: 12).fill(theme.card))
            }

            if let toast = state.ui.vaultToast {
                Text(toast).font(.app(11)).foregroundStyle(.green)
            }

            if store.entries.isEmpty {
                Text("暂无保存的密码").font(.app(12)).foregroundStyle(theme.text3)
                    .frame(maxWidth: .infinity).padding(.vertical, 18)
            }
            ForEach(store.entries) { e in
                vaultRow(e)
            }
        }
    }

    @ViewBuilder
    private func vaultRow(_ e: VaultEntry) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 10) {
                ZStack {
                    RoundedRectangle(cornerRadius: 10)
                        .fill(state.settings.themeIsDark ? theme.accent.opacity(0.18) : Color(hex: 0xDDEBFF))
                    AppIcon("lock", 16).foregroundStyle(theme.accent)
                }
                .frame(width: 36, height: 36)

                VStack(alignment: .leading, spacing: 2) {
                    Text(e.site).font(.app(13, weight: .semibold)).foregroundStyle(theme.text)
                    Text(e.account).font(.app(11)).foregroundStyle(theme.text2)
                }
                Spacer(minLength: 0)

                if state.ui.vaultRevealFor == e.id, let text = state.ui.vaultRevealText {
                    Text(text).font(.app(11, design: .monospaced)).foregroundStyle(theme.text)
                        .lineLimit(1).truncationMode(.middle).frame(maxWidth: 120)
                }

                if !hasPassword(e) {
                    Text("未保存密码").font(.app(9)).foregroundStyle(.orange)
                }

                Button { authenticateAndReveal(e) } label: {
                    AppIcon("eye", 14).foregroundStyle(theme.text2)
                }
                .buttonStyle(.plain).help(hasPassword(e) ? "查看(需验证)" : "该条目添加时未填密码")
            }

            if state.ui.vaultEditingFor == e.id {
                HStack {
                    SecureField("重新输入密码", text: state.uiBind(\.vaultEditPassword))
                        .textFieldStyle(.roundedBorder).font(.app(12))
                    Button("保存") {
                        try? store.updatePassword(e.id, state.ui.vaultEditPassword)
                        state.ui.vaultEditingFor = nil
                        state.ui.vaultEditPassword = ""
                    }
                    .controlSize(.small)
                }
            }
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 14).fill(theme.card))
        .contextMenu {
            Button("右键编辑重新输入密码") { state.ui.vaultEditingFor = e.id }
            Divider()
            Button("删除这条记录", role: .destructive) {
                state.ui.deleteRequest = DeleteRequest(kind: "密码", title: e.site) { store.remove(e.id) }
            }
        }
    }

    private func hasPassword(_ e: VaultEntry) -> Bool {
        Keychain.password(for: e.id.uuidString) != nil
    }

    private func addEntry() {
        var entry = VaultEntry(site: state.ui.vaultSite, account: state.ui.vaultAccount)
        entry.phone = state.ui.vaultPhone.isEmpty ? nil : state.ui.vaultPhone
        do {
            try store.add(entry, password: state.ui.vaultPassword.isEmpty ? nil : state.ui.vaultPassword)
            state.ui.vaultSite = ""; state.ui.vaultAccount = ""
            state.ui.vaultPhone = ""; state.ui.vaultPassword = ""
            state.ui.vaultAdding = false
        } catch {
            state.ui.vaultToast = "密码写入钥匙串失败"
        }
    }

    private func copyPassword(_ e: VaultEntry) {
        guard let pw = Keychain.password(for: e.id.uuidString) else {
            state.ui.vaultToast = "该条目添加时未填密码"
            return
        }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(pw, forType: .string)
        state.clipboard.suppressNextPoll()
        state.ui.vaultToast = "已复制,去粘贴吧"
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { state.ui.vaultToast = nil }
    }

    private func authenticateAndReveal(_ e: VaultEntry) {
        guard let pw = Keychain.password(for: e.id.uuidString) else {
            state.ui.vaultToast = "未找到保存的密码"
            return
        }
        let ctx = LAContext()
        var err: NSError?
        guard ctx.canEvaluatePolicy(.deviceOwnerAuthentication, error: &err) else {
            state.ui.vaultRevealFor = e.id
            state.ui.vaultRevealText = pw
            return
        }
        ctx.evaluatePolicy(.deviceOwnerAuthentication,
                           localizedReason: "验证以查看“\(e.site)”的密码") { success, _ in
            DispatchQueue.main.async {
                if success {
                    state.ui.vaultRevealFor = e.id
                    state.ui.vaultRevealText = pw
                    DispatchQueue.main.asyncAfter(deadline: .now() + 12) {
                        if state.ui.vaultRevealFor == e.id {
                            state.ui.vaultRevealFor = nil
                            state.ui.vaultRevealText = nil
                        }
                    }
                } else {
                    state.ui.vaultToast = "验证失败"
                }
            }
        }
    }
}

// MARK: - 设置(渲染证据:外观与行为 / 悬停自动展开 / 点击外部时不收起 / 常驻模式)

struct SettingsView: View {
    @ObservedObject var state: AppState

    var body: some View {
        Form {
            Section("外观与行为") {
                Picker("主题", selection: Binding(
                    get: { state.settings.themeMode },
                    set: { state.applyThemeMode($0) }
                )) {
                    ForEach(ThemeMode.allCases, id: \.self) { mode in
                        Text(mode.title).tag(mode)
                    }
                }
                .pickerStyle(.segmented)
                HStack {
                    Text("背景不透明度")
                    Slider(value: state.ui.settingsBinding(\.backgroundOpacity), in: 0.4...1.0)
                    Text("\(Int(state.settings.backgroundOpacity * 100))%")
                        .monospacedDigit().frame(width: 40)
                }
                Text("跟随系统:随 macOS 浅色/深色外观自动切换;面板、设置窗口与菜单栏剪贴板同步生效")
                    .font(.caption).foregroundStyle(.secondary)
                Toggle("显示底部\"正在播放\"卡片", isOn: state.ui.settingsBinding(\.musicCardVisible))
                Text("关闭后面板内容区占满")
                    .font(.caption).foregroundStyle(.secondary)
            }

            Section("侧边栏") {
                Toggle("悬停自动展开", isOn: state.ui.settingsBinding(\.autoExpand))
                Toggle("常驻模式(不自动收起)", isOn: state.ui.settingsBinding(\.pinned))
                Toggle("点击外部时不收起", isOn: state.ui.settingsBinding(\.clickOutsideKeepsOpen))
                Toggle("显示货架条", isOn: state.ui.settingsBinding(\.shelfBarVisible))
                Button("恢复默认大小与位置") {
                    state.resetPanelGeometry()
                    NotificationCenter.default.post(name: .sideDockGeometryReset, object: nil)
                }
            }

            Section("剪贴板") {
                Toggle("选中历史项后自动粘贴到前台应用", isOn: Binding(
                    get: { state.settings.autoPasteEnabled },
                    set: { state.settings.autoPaste = $0 }
                ))
                Text("Maccy 式行为:点击历史项即复制,并向原前台应用模拟 ⌘V(需在系统设置授予辅助功能权限;未授权时仅复制)")
                    .font(.caption).foregroundStyle(.secondary)
            }

            Section("应用内快捷键") {
                HotkeyRecorder(state: state)
                Text("侧边栏处于焦点时按下即收起")
                    .font(.caption).foregroundStyle(.secondary)
            }

            Section("开机启动") {
                LaunchAtLoginToggle(state: state)
            }
        }
        .formStyle(.grouped)
        .frame(minWidth: 400, minHeight: 480)
    }
}

extension UIState {
    /// Settings 结构字段的便捷绑定
    func settingsBinding<Value>(_ keyPath: WritableKeyPath<Settings, Value>) -> Binding<Value> {
        let app = AppState.shared
        return Binding(
            get: { app.settings[keyPath: keyPath] },
            set: { app.settings[keyPath: keyPath] = $0 }
        )
    }
}

struct LaunchAtLoginToggle: View {
    @ObservedObject var state: AppState

    var body: some View {
        Toggle("开机时启动", isOn: state.uiBind(\.launchAtLoginMirror))
            .onChange(of: state.ui.launchAtLoginMirror) { on in
                do {
                    if on { try SMAppService.mainApp.register() }
                    else { try SMAppService.mainApp.unregister() }
                } catch {
                    state.ui.launchAtLoginMirror.toggle()
                }
            }
            .onAppear {
                state.ui.launchAtLoginMirror = SMAppService.mainApp.status == .enabled
            }
    }
}

// MARK: - 快捷键录入(证据: HotkeyRecorder / recording)

struct HotkeyRecorder: View {
    @ObservedObject var state: AppState

    var body: some View {
        HStack {
            if let hk = state.settings.hotkey {
                Text(hk.display)
                    .padding(.horizontal, 10).padding(.vertical, 4)
                    .background(RoundedRectangle(cornerRadius: 6).fill(.primary.opacity(0.08)))
                    .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Color.primary.opacity(0.15)))
            } else {
                Text("未设置").foregroundStyle(.secondary)
            }
            Button(state.ui.hotkeyRecording ? "按下快捷键…(Esc 取消)" : "录制") {
                state.ui.hotkeyRecording ? stopRecording() : startRecording()
            }
            if state.settings.hotkey != nil {
                Button("清除") { state.settings.hotkey = nil }
            }
        }
    }

    private func startRecording() {
        state.ui.hotkeyRecording = true
        state.ui.hotkeyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            if event.keyCode == 53 {
                stopRecording()
                return nil
            }
            let mods = event.modifierFlags.intersection([.command, .option, .control, .shift])
            guard !mods.isEmpty else { return event }
            state.settings.hotkey = Hotkey(keyCode: event.keyCode, modifiers: mods.rawValue)
            stopRecording()
            return nil
        }
    }

    private func stopRecording() {
        state.ui.hotkeyRecording = false
        if let m = state.ui.hotkeyMonitor {
            NSEvent.removeMonitor(m)
            state.ui.hotkeyMonitor = nil
        }
    }
}
