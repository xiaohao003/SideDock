// stores.test.cjs — 待办存储:改标题(renameTodo)与落盘。数据目录用系统临时目录下的新目录,不碰真实数据
'use strict';
const test = require('node:test');
const assert = require('node:assert');
const fs = require('node:fs');
const os = require('os');
const path = require('path');
const stores = require('../src/stores.js');

stores.setDataDir(fs.mkdtempSync(path.join(os.tmpdir(), 'sidedock-store-test-')));

test('改标题:去掉首尾空白,只动文字,不碰到期时间和完成状态,并落盘', () => {
  const items = [];
  const it = stores.addTodo(items, '第一条', '2026-12-07T10:00:00.000Z');
  assert.equal(stores.renameTodo(items, it.id, '  改好的标题 \n'), true);
  assert.equal(it.title, '改好的标题');
  assert.equal(it.due, '2026-12-07T10:00:00.000Z');
  assert.equal(it.done, false);
  assert.deepEqual(stores.loadTodos().map((x) => x.title), ['改好的标题']);
});

test('改标题:换行并成一个空格(标题只有一行)', () => {
  const items = [];
  const it = stores.addTodo(items, '原标题', null);
  assert.equal(stores.renameTodo(items, it.id, ' 两行 \r\n 标题 \n\n '), true);
  assert.equal(it.title, '两行 标题');
});

test('改标题:空串 / 没变化 / 找不到条目都不写', () => {
  const items = [];
  const it = stores.addTodo(items, '原标题', null);
  const before = JSON.stringify(items);
  assert.equal(stores.renameTodo(items, it.id, ' \n\t'), false);
  assert.equal(stores.renameTodo(items, it.id, '原标题'), false);
  assert.equal(stores.renameTodo(items, 'no-such-id', '新标题'), false);
  assert.equal(JSON.stringify(items), before);
});
