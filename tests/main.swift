// main.swift — 待办分组 / 笔记模型与存储的无头测试(不启动 App)
// 运行: SIDEDOCK_PROMOSHOT=1 SIDEDOCK_DATA_DIR=<空目录> \
//   swiftc Sources/{AppState,Stores,Downloads,PasteHelper,MusicController,ShelfBarController,Panel,Views,IconFont}.swift \
//         tests/main.swift tests/hittest.swift -o /tmp/todo-test && /tmp/todo-test
// 末尾两项勾选圈实测(见 hittest.swift):画出来的大小 + 整行与 v1.4.0 逐像素比对(离屏渲染,总是跑);
// 再加 SIDEDOCK_HITTEST=1 会接着实测可点区域(会建一个从不显示的窗口)。
import Foundation

// 数据必须落在隔离的空目录:用例会增删待办和笔记,没设 SIDEDOCK_DATA_DIR 会直接读写
// 真实的 ~/Library/Application Support/SideDock;目录不空则上一次跑剩下的条目会让计数用例失败
func isolatedDataDirOK() -> Bool {
    guard let dir = ProcessInfo.processInfo.environment["SIDEDOCK_DATA_DIR"], !dir.isEmpty else { return false }
    var isDirectory: ObjCBool = false
    guard FileManager.default.fileExists(atPath: dir, isDirectory: &isDirectory) else { return true }   // 还不存在 = 空目录
    return isDirectory.boolValue && ((try? FileManager.default.contentsOfDirectory(atPath: dir))?.isEmpty ?? false)
}
if !isolatedDataDirOK() {
    print("REFUSE  请把 SIDEDOCK_DATA_DIR 指向一个不存在的或空的目录(测试会增删数据,不能指向已有数据的目录)")
    exit(2)
}

var failures = 0
func expect(_ cond: Bool, _ name: String) {
    print((cond ? "PASS  " : "FAIL  ") + name)
    fflush(stdout)   // 进程要是崩了,CI 日志里也看得到跑到了哪一条
    if !cond { failures += 1 }
}

let cal = Calendar.current
let today = cal.startOfDay(for: Date())

// 到期预设
let d1 = TodoStore.dueDate(forPreset: 1)!
expect(cal.isDateInToday(d1), "预设 今日 → 到期在今天")
let d2 = TodoStore.dueDate(forPreset: 2)!
expect(cal.isDateInTomorrow(d2), "预设 明日 → 到期在明天")
let d3 = TodoStore.dueDate(forPreset: 3)!
expect(d3 > cal.date(byAdding: .day, value: 1, to: today)!, "预设 一周 → 至少在明天的开始之后")
let weekWindowEnd = cal.date(byAdding: .day, value: 8, to: today)!
expect(d3 < weekWindowEnd, "预设 一周 → 落在一周视图窗口内(旧算法 now+7×24h 会越界)")

// 五类样本全部可见(无日期 → 长期分组,不再混进今日)
let store = TodoStore()
store.add("今日任务", due: d1)
store.add("明日任务", due: d2)
store.add("一周任务", due: d3)
store.add("逾期任务", due: cal.date(byAdding: .day, value: -1, to: today))
store.add("无日期任务", due: nil)
expect(store.count(for: 1) == 1, "今日计数 = 1(仅今日)")
expect(store.count(for: 2) == 1, "明日计数 = 1")
expect(store.count(for: 3) == 2, "一周计数 = 2(一周 + 逾期未完成)")
expect(store.count(for: 5) == 1, "长期计数 = 1(无日期任务)")
expect(store.count(for: 4) == 0, "历史计数 = 0")
let unfinished = store.items.filter { !$0.done }.count
let bucketed = (1...3).reduce(0) { $0 + store.count(for: $1) } + store.count(for: 5)
expect(bucketed == unfinished, "每个未完成条目恰好落在一个分组(\(bucketed)/\(unfinished)),不存在看不见的任务")

// 长期预设:无到期时间
expect(TodoStore.dueDate(forPreset: 5) == nil, "预设 长期 → 无到期时间")

// 行尾状态:逾期按「日」判断(用户实测:昨天加的「明日」待办,今天 09:00 一过全是「已逾期」)
func at(_ y: Int, _ m: Int, _ d: Int, _ h: Int, _ min: Int) -> Date {
    cal.date(from: DateComponents(year: y, month: m, day: d, hour: h, minute: min))!
}
// 12-06 16:25 加的「明日」待办 → 到期 12-07 09:00
let tomorrowDue = TodoStore.dueDate(forPreset: 2, now: at(2026, 12, 6, 16, 25), calendar: cal)!
expect(tomorrowDue == at(2026, 12, 7, 9, 0), "预设 明日 → 明天 09:00(固定时刻)")
expect(TodoStore.dueStatus(tomorrowDue, now: at(2026, 12, 6, 17, 0), calendar: cal) == .none,
       "行尾状态:加上当天不显示角标")
expect(TodoStore.dueStatus(tomorrowDue, now: at(2026, 12, 7, 8, 0), calendar: cal) == .soon(at(2026, 12, 7, 9, 0)),
       "行尾状态:到期前 2 小时内显示铃铛时间")
expect(TodoStore.dueStatus(tomorrowDue, now: at(2026, 12, 7, 10, 47), calendar: cal) == .none,
       "行尾状态:到期当天过了时刻不显示任何角标,更不算逾期(旧规则这里显示「已逾期」)")
expect(TodoStore.dueStatus(tomorrowDue, now: at(2026, 12, 7, 23, 59), calendar: cal) == .none,
       "行尾状态:到期当天最后一分钟仍不算逾期")
expect(TodoStore.dueStatus(tomorrowDue, now: at(2026, 12, 8, 0, 0), calendar: cal) == .overdue,
       "行尾状态:到期日过完仍未完成 → 已逾期")
// 晚上 18 点后加的「今日」待办(到期时刻已经过去)不能一加上就逾期
let eveningDue = TodoStore.dueDate(forPreset: 1, now: at(2026, 12, 7, 21, 0), calendar: cal)!
expect(TodoStore.dueStatus(eveningDue, now: at(2026, 12, 7, 21, 0), calendar: cal) == .none,
       "行尾状态:晚上加的「今日」待办一加上不是「已逾期」")
expect(TodoStore.dueStatus(eveningDue, now: at(2026, 12, 8, 9, 0), calendar: cal) == .overdue,
       "行尾状态:次日仍未完成 → 已逾期")
// 其余分支不变
expect(TodoStore.dueStatus(at(2026, 12, 7, 18, 0), now: at(2026, 12, 7, 17, 0), calendar: cal) == .soon(at(2026, 12, 7, 18, 0)),
       "行尾状态:1 小时后到期 → 铃铛时间")
expect(TodoStore.dueStatus(at(2026, 12, 7, 18, 0), now: at(2026, 12, 7, 15, 0), calendar: cal) == .none,
       "行尾状态:3 小时后到期 → 不显示")
expect(TodoStore.dueStatus(nil, now: at(2026, 12, 7, 9, 0), calendar: cal) == .none,
       "行尾状态:长期待办(无到期时间)不显示")

// 用户踩到的原始场景:now+7×24h 生成的任务必须可见
let legacy = TodoItem(title: "旧算法一周任务", due: Date().addingTimeInterval(7 * 86400))
expect(store.matches(legacy, filter: 3), "旧算法生成的 7 天后任务在\"一周\"视图可见")

// 完成流转:当天完成留在原分组,次日归档历史
let first = store.items[0]
store.toggle(first.id)
expect(store.count(for: 1) == 1, "当天完成的今日任务仍留在\"今日\"分组(计数不变)")
expect(store.count(for: 4) == 0, "当天完成不立即进历史")
let after = (1...3).reduce(0) { $0 + store.count(for: $1) } + store.count(for: 5)
expect(after == unfinished, "完成未归档仍计入分组计数")
store.toggle(first.id)
expect(store.count(for: 1) == 1 && store.count(for: 4) == 0, "取消完成恢复正常")
// 长期任务完成:当天留长期,次日进历史
var longDone = TodoItem(title: "长期任务", due: nil)
expect(store.bucket(of: longDone) == 5, "长期任务在长期分组")
longDone.done = true
longDone.doneAt = Date()
expect(store.bucket(of: longDone) == 5, "当天完成的长期任务仍留在\"长期\"分组")
longDone.doneAt = cal.date(byAdding: .day, value: -1, to: Date())
expect(store.bucket(of: longDone) == 4, "昨日完成的长期任务进入历史")
// 昨天完成的 → 历史
var oldDone = store.items[0]
oldDone.done = true
oldDone.doneAt = cal.date(byAdding: .day, value: -1, to: Date())
expect(store.bucket(of: oldDone) == 4, "昨日完成的任务进入历史")
// doneAt 缺失的旧数据 → 保守按历史
var legacyDone = store.items[1]
legacyDone.done = true
legacyDone.doneAt = nil
expect(store.bucket(of: legacyDone) == 4, "无完成时间的已完成条目按历史处理")

// 删除
let removed = store.items[1]
store.remove(removed.id)
expect(!store.items.contains(removed), "删除条目从 store 移除")

// 笔记:首行 = 标题,正文摘要不含空行;空笔记判定
var note = Note(text: "标题\n\n第二段\n \n第三段")
expect(note.title == "标题", "笔记:首个非空行作标题")
expect(note.body == "第二段\n第三段", "笔记:正文摘要是其后的非空行(空白行不显示)")
note.text = "\n\n标题在空行之后\n正文"
expect(note.title == "标题在空行之后" && note.body == "正文", "笔记:开头的空行跳过")
note.text = " \n\t\n"
expect(note.isBlank, "笔记:只有空白 = 空笔记")
expect(!Note(text: "x").isBlank, "笔记:有内容不算空笔记")

// 笔记存储:编辑即保存并记 updatedAt;文字没变不刷新;空笔记重新加载时不保留
let notes = NotesStore()
let target = Note(text: "第一版")
notes.notes = [target]
notes.update(target.id, text: "第一版\n第二行")
expect(notes.notes[0].text == "第一版\n第二行", "笔记存储:编辑写回内容")
expect(notes.notes[0].updatedAt != nil, "笔记存储:编辑后记 updatedAt")
let editedAt = notes.notes[0].updatedAt
notes.update(target.id, text: "第一版\n第二行")
expect(notes.notes[0].updatedAt == editedAt, "笔记存储:文字没变不刷新 updatedAt")
let kept = notes.notes[0]
notes.notes = [Note(text: " \n"), kept]
expect(NotesStore().notes.count == 1 && NotesStore().notes[0].text == kept.text, "笔记存储:落盘后可读回,空白笔记重新加载时不保留")
notes.remove(kept.id)
expect(notes.notes.allSatisfy(\.isBlank) && NotesStore().notes.isEmpty, "笔记存储:删除后落盘")

// 待办标题就地编辑(v1.4.4 用户"待办内容不能编辑只能删除,未完成的需要可以编辑"):
// 会话逻辑在 TodoTitleEdit,回车 / 失焦走 commit,Esc 走 cancel;已完成的条目不给改
do {
    let todos = TodoStore()
    todos.items = [TodoItem(title: "第一条", due: d1), TodoItem(title: "第二条"), TodoItem(title: "已完成的那条")]
    todos.items[2].done = true
    todos.items[2].doneAt = Date()
    let ui = UIState()

    // 改标题:去首尾空白;空串 / 没变化 / 找不到条目都不动
    todos.rename(todos.items[0].id, title: "  改好的标题 \n")
    expect(todos.items[0].title == "改好的标题" && todos.items[0].due == d1 && !todos.items[0].done,
           "改标题:写回去掉首尾空白,到期时间和完成状态不变")
    todos.rename(todos.items[0].id, title: " \n\t")
    expect(todos.items[0].title == "改好的标题", "改标题:改成空白 → 保持原标题")
    todos.rename(todos.items[0].id, title: "改好的标题")
    expect(todos.items[0].title == "改好的标题", "改标题:文字没变化 → 不动")
    todos.rename(todos.items[0].id, title: " 两行 \r\n 标题 \n\n ")
    expect(todos.items[0].title == "两行 标题", "改标题:换行并成一个空格(标题只有一行)")
    todos.rename(todos.items[0].id, title: "改好的标题")
    todos.rename(UUID(), title: "无此条目")
    expect(todos.items.count == 3 && todos.items[0].title == "改好的标题", "改标题:找不到条目不崩、不动别的")

    // 会话(条目取改名之后的)
    let one = todos.items[0], two = todos.items[1], finished = todos.items[2]

    // 会话
    expect(ui.todoEditingID == nil && !TodoTitleEdit.isEditing(one, ui: ui), "标题编辑:没在编辑时 isEditing 为假")
    TodoTitleEdit.commit(ui: ui, store: todos)
    expect(todos.items[0].title == "改好的标题", "标题编辑:没在编辑时 commit 什么都不做")
    expect(!TodoTitleEdit.begin(finished, ui: ui, store: todos) && ui.todoEditingID == nil, "标题编辑:已完成的条目不给改")
    expect(TodoTitleEdit.begin(one, ui: ui, store: todos) && ui.todoEditingID == one.id && ui.todoEditDraft == "改好的标题",
           "标题编辑:进入后记下是哪条,草稿 = 原标题")
    expect(TodoTitleEdit.isEditing(one, ui: ui) && !TodoTitleEdit.isEditing(two, ui: ui), "标题编辑:isEditing 只认正在改的那条")
    ui.todoEditDraft = "打了一半"
    expect(TodoTitleEdit.begin(one, ui: ui, store: todos) && ui.todoEditDraft == "打了一半", "标题编辑:同一条重复进入不清草稿")
    expect(TodoTitleEdit.begin(two, ui: ui, store: todos) && todos.items[0].title == "打了一半" && ui.todoEditingID == two.id
           && ui.todoEditDraft == "第二条", "标题编辑:换一条编辑时,上一条的草稿先写回")
    ui.todoEditDraft = "  "
    TodoTitleEdit.commit(ui: ui, store: todos)
    expect(ui.todoEditingID == nil && todos.items[1].title == "第二条", "标题编辑:草稿改空 → 保持原标题")
    _ = TodoTitleEdit.begin(one, ui: ui, store: todos)
    ui.todoEditDraft = "不想要的名字"
    TodoTitleEdit.cancel(ui: ui)
    expect(ui.todoEditingID == nil && todos.items[0].title == "打了一半", "标题编辑:Esc 取消丢弃草稿")
    _ = TodoTitleEdit.begin(one, ui: ui, store: todos)
    ui.todoEditDraft = " 回车保存 "
    TodoTitleEdit.commit(ui: ui, store: todos)
    TodoTitleEdit.commit(ui: ui, store: todos)
    expect(todos.items[0].title == "回车保存" && ui.todoEditingID == nil, "标题编辑:回车写回;编辑框移除时的第二次 commit 不出事")
    // 改到一半直接点勾选圈:先存标题再标记完成
    _ = TodoTitleEdit.begin(two, ui: ui, store: todos)
    ui.todoEditDraft = "完成前改的名"
    TodoTitleEdit.commit(ui: ui, store: todos)
    todos.toggle(two.id)
    expect(todos.items[1].title == "完成前改的名" && todos.items[1].done, "标题编辑:改到一半点勾选圈 → 新标题 + 已完成")
    // 条目完成后即使 id 对上也不算在编辑
    ui.todoEditingID = finished.id
    expect(!TodoTitleEdit.isEditing(finished, ui: ui), "标题编辑:已完成的条目即使 id 对上也不算编辑态")
}

// 勾选圈画出来的大小 + 整行与 v1.4.0 逐像素比对:离屏渲染,不建窗口,所以总是跑
failures += runCheckboxSizeTest()

// 待办页整页渲染(标题就地编辑的三种状态):同样离屏,不建窗口
failures += runTodoTabRenderTest()

// 勾选圈可点区域的实测:只在设了 SIDEDOCK_HITTEST=1 时跑(会建一个从不显示的窗口)
if ProcessInfo.processInfo.environment["SIDEDOCK_HITTEST"] == "1" {
    failures += runCheckboxHitTest()
}

if failures == 0 {
    print("ALL PASS")
    exit(0)
}
print("\(failures) FAILURES")
exit(1)
