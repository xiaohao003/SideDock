// logic.test.mjs — 纯逻辑层测试(移植 Rust 版 cargo test 断言)
import { test } from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { createRequire } from 'node:module';
import {
  localDateStr, addDaysISO, dueDateForPreset, bucketOf, countFor, dueStatus,
  generatePassword, formatBytes, downloadGroupOf, clampIntoBounds,
  hotkeyDisplay, hotkeyAccelerator, splitNoteText, noteIsBlank,
} from '../src/logic.js';

// stores.js 是 CommonJS(主进程直接 require):测试里照样加载,数据目录指到系统临时目录
const require = createRequire(import.meta.url);
const stores = require('../src/stores.js');

const DAY = 24 * 3600 * 1000;

function item(title, due, done = false, doneAt = null) {
  return { id: title, title, due, done, done_at: doneAt, created_at: new Date().toISOString() };
}

test('到期预设:今日/明日/一周落在对应日历日,长期无时间', () => {
  const now = new Date();
  const today = localDateStr(now);
  const d1 = new Date(dueDateForPreset(1, now));
  assert.equal(localDateStr(d1), today, '预设 今日 → 到期在今天');
  assert.equal(d1.getHours(), 18, '预设 今日 → 18:00');
  const d2 = new Date(dueDateForPreset(2, now));
  assert.equal(localDateStr(d2), addDaysISO(today, 1), '预设 明日 → 到期在明天');
  const d3 = new Date(dueDateForPreset(3, now));
  const d3s = localDateStr(d3);
  assert.ok(d3s > addDaysISO(today, 1), '预设 一周 → 至少在明天的开始之后');
  assert.ok(d3s < addDaysISO(today, 8), '预设 一周 → 落在一周视图窗口内(旧算法 now+7×24h 会越界)');
  assert.equal(dueDateForPreset(5, now), null, '预设 长期 → 无到期时间');
});

test('五类样本全部可见:无日期进长期,逾期未完成进一周', () => {
  const now = new Date();
  const today = localDateStr(now);
  const store = [
    item('今日任务', dueDateForPreset(1, now)),
    item('明日任务', dueDateForPreset(2, now)),
    item('一周任务', dueDateForPreset(3, now)),
    item('逾期任务', new Date(today + 'T00:00:00').getTime() - DAY ? new Date(Date.now() - DAY).toISOString() : null),
    item('无日期任务', null),
  ];
  assert.equal(countFor(store, 1, today), 1, '今日计数 = 1(仅今日)');
  assert.equal(countFor(store, 2, today), 1, '明日计数 = 1');
  assert.equal(countFor(store, 3, today), 2, '一周计数 = 2(一周 + 逾期未完成)');
  assert.equal(countFor(store, 5, today), 1, '长期计数 = 1(无日期任务)');
  assert.equal(countFor(store, 4, today), 0, '历史计数 = 0');
  const unfinished = store.filter((it) => !it.done).length;
  const bucketed = [1, 2, 3, 5].reduce((acc, f) => acc + countFor(store, f, today), 0);
  assert.equal(bucketed, unfinished, '每个未完成条目恰好落在一个分组,不存在看不见的任务');
});

test('行尾状态:逾期按日判断——昨天加的「明日」待办今天过了 09:00 不算逾期', () => {
  const at = (y, m, d, h, min) => new Date(y, m - 1, d, h, min, 0, 0);
  // 12-06 16:25 加的「明日」待办 → 到期 12-07 09:00
  const tomorrowDue = dueDateForPreset(2, at(2026, 12, 6, 16, 25));
  assert.equal(localDateStr(new Date(tomorrowDue)), '2026-12-07', '预设 明日 → 明天 09:00(固定时刻)');
  assert.equal(new Date(tomorrowDue).getHours(), 9);
  assert.equal(dueStatus(tomorrowDue, at(2026, 12, 6, 17, 0)), '', '加上当天不显示角标');
  assert.equal(dueStatus(tomorrowDue, at(2026, 12, 7, 8, 0)), 'soon', '到期前 2 小时内显示铃铛时间');
  assert.equal(dueStatus(tomorrowDue, at(2026, 12, 7, 10, 47)), '', '到期当天过了时刻不算逾期(旧规则这里显示「已逾期」)');
  assert.equal(dueStatus(tomorrowDue, at(2026, 12, 7, 23, 59)), '', '到期当天最后一分钟仍不算逾期');
  assert.equal(dueStatus(tomorrowDue, at(2026, 12, 8, 0, 0)), 'overdue', '到期日过完仍未完成 → 已逾期');
  // 晚上 18 点后加的「今日」待办(到期时刻已经过去)不能一加上就逾期
  const eveningDue = dueDateForPreset(1, at(2026, 12, 7, 21, 0));
  assert.equal(dueStatus(eveningDue, at(2026, 12, 7, 21, 0)), '', '晚上加的「今日」待办一加上不是「已逾期」');
  assert.equal(dueStatus(eveningDue, at(2026, 12, 8, 9, 0)), 'overdue', '次日仍未完成 → 已逾期');
  // 其余分支不变
  const due18 = at(2026, 12, 7, 18, 0).toISOString();
  assert.equal(dueStatus(due18, at(2026, 12, 7, 17, 0)), 'soon', '1 小时后到期 → 铃铛时间');
  assert.equal(dueStatus(due18, at(2026, 12, 7, 15, 0)), '', '3 小时后到期 → 不显示');
  assert.equal(dueStatus(null, at(2026, 12, 7, 9, 0)), '', '长期待办(无到期时间)不显示');
});

test('旧算法(now+7×24h)生成的 7 天后任务在"一周"视图可见', () => {
  const now = new Date();
  const today = localDateStr(now);
  const legacy = item('旧算法一周任务', new Date(now.getTime() + 7 * DAY).toISOString());
  assert.equal(bucketOf(legacy, today), 3);
});

test('完成流转:当天留原分组,次日归档历史', () => {
  const now = new Date();
  const today = localDateStr(now);
  const first = item('今日任务', dueDateForPreset(1, now));
  const store = [first, item('明日任务', dueDateForPreset(2, now))];
  first.done = true;
  first.done_at = now.toISOString();
  assert.equal(countFor(store, 1, today), 1, '当天完成的今日任务仍留在"今日"分组');
  assert.equal(countFor(store, 4, today), 0, '当天完成不立即进历史');
  first.done = false;
  first.done_at = null;
  assert.equal(countFor(store, 1, today), 1, '取消完成恢复正常');

  // 长期任务:当天完成留长期,昨日完成进历史
  const longDone = item('长期任务', null, true, now.toISOString());
  assert.equal(bucketOf(longDone, today), 5);
  const longOld = item('长期任务', null, true, new Date(now.getTime() - DAY).toISOString());
  assert.equal(bucketOf(longOld, today), 4, '昨日完成的长期任务进入历史');

  // done_at 缺失的旧数据 → 保守按历史
  const legacyDone = item('旧数据', dueDateForPreset(2, now), true, null);
  assert.equal(bucketOf(legacyDone, today), 4, '无完成时间的已完成条目按历史处理');
});

test('随机强密码:长度与字符集', () => {
  const pw = generatePassword(20, true);
  assert.equal(pw.length, 20);
  const letters = generatePassword(64, false);
  assert.equal(letters.length, 64);
  assert.ok(!/[!@#$%&*?]/.test(letters), '无符号模式不含符号');
  // 大样本下验证字符集已去除易混淆字符 l / 1 / I / O / 0(与 Rust 同字符集)
  for (let i = 0; i < 50; i++) {
    const s = generatePassword(64, true);
    assert.ok(!/[l1IO0]/.test(s), `不应出现易混淆字符:${s}`);
  }
});

test('文件大小格式(同 Rust format_bytes)', () => {
  assert.equal(formatBytes(512), '512 B');
  assert.equal(formatBytes(2048), '2.0 KB');
  assert.equal(formatBytes(5 * 1024 * 1024), '5.0 MB');
});

test('下载分组:今天/昨天/本周/更早', () => {
  const now = new Date();
  assert.equal(downloadGroupOf(now.toISOString()), '今天');
  assert.equal(downloadGroupOf(new Date(now.getTime() - 6 * DAY).toISOString()), '本周');
  assert.equal(downloadGroupOf(new Date(now.getTime() - 10 * DAY).toISOString()), '更早');
});

test('位置越界夹回(移植 Rust clamp_into_bounds 测试)', () => {
  const W = 472, H = 519;
  assert.deepEqual(clampIntoBounds(100, 80, W, H, 0, 0, 1920, 1080), [100, 80], '合法位置不动');
  assert.deepEqual(clampIntoBounds(3000, 200, W, H, 0, 0, 1920, 1080), [1920 - 160, 200], '右侧越界 → 至少露出左缘 160');
  assert.deepEqual(clampIntoBounds(-1500, 200, W, H, 0, 0, 1920, 1080), [-(W - 160), 200], '左侧越界 → 夹回');
  assert.deepEqual(clampIntoBounds(1200, -800, W, H, -1920, 0, 3840, 1080), [1200, 96 - H], '多屏负坐标:y 落到桌面上方 → 露出上缘 96');
  assert.equal(clampIntoBounds(NaN, 0, W, H, 0, 0, 100, 100), null, '非法输入 → null(回退停靠)');
  assert.equal(clampIntoBounds(0, Infinity, W, H, 0, 0, 100, 100), null);
  const r = clampIntoBounds(50, 50, W, H, 0, 0, 100, 100);
  assert.ok(Number.isFinite(r[0]), '极小虚拟桌面不 panic');
});

test('快捷键显示与加速键', () => {
  const spec = { ctrl: true, alt: true, shift: false, win: false, code: 'KeyS' };
  assert.equal(hotkeyDisplay(spec), 'Ctrl+Alt+S');
  assert.equal(hotkeyAccelerator(spec), 'Control+Alt+S');
  assert.equal(hotkeyDisplay({ ctrl: true, alt: true, shift: false, win: false, code: 'Space' }), 'Ctrl+Alt+空格');
  assert.equal(hotkeyAccelerator({ ctrl: false, alt: false, shift: false, win: true, code: 'Digit5' }), 'Super+5');
});

test('笔记文本:首个非空行作标题,其后非空行作正文摘要', () => {
  assert.deepEqual(splitNoteText('标题\n第二行\n第三行'), { title: '标题', body: '第二行\n第三行' });
  assert.deepEqual(splitNoteText('标题\n\n第二段\n \n第三段'), { title: '标题', body: '第二段\n第三段' }, '正文里的空行不显示');
  assert.deepEqual(splitNoteText('\n\n标题\n正文'), { title: '标题', body: '正文' }, '前面的空行跳过');
  assert.deepEqual(splitNoteText('标题\r\n正文'), { title: '标题', body: '正文' }, 'CRLF 也认');
  assert.deepEqual(splitNoteText('只有标题'), { title: '只有标题', body: '' });
  assert.deepEqual(splitNoteText('   \n \n'), { title: '', body: '' }, '全是空白 = 没有标题');
  assert.equal(noteIsBlank('  \n \n'), true);
  assert.equal(noteIsBlank('x'), false);
});

test('笔记存储:新建可为空;编辑即保存并记 updated_at;空笔记加载时清掉', () => {
  stores.setDataDir(fs.mkdtempSync(path.join(os.tmpdir(), 'sidedock-test-')));
  const notes = [];
  const blank = stores.addNote(notes, '');
  assert.equal(notes.length, 1, '新建插入一张');
  assert.equal(blank.text, '', '新建的笔记是空的,内容在编辑器里写');

  assert.equal(stores.updateNote(notes, blank.id, '第一行标题\n第二行正文'), true);
  assert.equal(notes[0].text, '第一行标题\n第二行正文', '编辑写回内容');
  assert.ok(notes[0].updated_at, '编辑后记 updated_at(卡片显示「编辑于」用)');
  const editedAt = notes[0].updated_at;

  assert.equal(stores.updateNote(notes, blank.id, '第一行标题\n第二行正文'), false, '文字没变不重复保存');
  assert.equal(notes[0].updated_at, editedAt, '没改动时不刷新 updated_at');
  assert.equal(stores.updateNote(notes, 'no-such-id', 'x'), false, '不存在的 id 不报错');

  stores.addNote(notes, '');                     // 新建后没写字就关掉的那种
  stores.addNote(notes, '   \n ');
  assert.equal(notes.length, 3);
  const reloaded = stores.loadNotes();
  assert.equal(reloaded.length, 1, '空笔记加载时被清掉');
  assert.equal(reloaded[0].text, '第一行标题\n第二行正文');
  const onDisk = JSON.parse(fs.readFileSync(path.join(stores.getDataDir(), 'notes.json'), 'utf8'));
  assert.equal(onDisk.length, 1, '清掉后已回写 notes.json');

  stores.removeNote(notes, blank.id);
  assert.equal(stores.loadNotes().length, 0, '删除后为空');
});
