const test = require('node:test');
const assert = require('node:assert/strict');
const timing = require('../editor_timing.js');

function applyInsert(times, afterIndex) {
  const rows = times.map((time) => ({ time }));
  const plan = timing.planLineInsert(rows, afterIndex);
  for (let index = plan.insertAt; index < rows.length; index += 1) {
    rows[index].time = timing.roundTime(rows[index].time + plan.slot);
  }
  rows.splice(plan.insertAt, 0, { time: plan.insertedTime });
  return rows.map((row) => row.time);
}

function applyDelete(times, index) {
  const rows = times.map((time) => ({ time }));
  const plan = timing.planLineDelete(rows, index);
  rows.splice(index, 1);
  for (let rowIndex = index; rowIndex < rows.length; rowIndex += 1) {
    rows[rowIndex].time = timing.roundTime(rows[rowIndex].time - plan.slot);
  }
  return rows.map((row) => row.time);
}

test('插入一句会给新句分配完整时槽并整体后移后续歌词', () => {
  assert.deepEqual(applyInsert([0, 5, 10], 0), [0, 5, 10, 15]);
});

test('删除刚插入的一句会精确恢复原时间轴', () => {
  const inserted = applyInsert([0, 5, 10], 0);
  assert.deepEqual(applyDelete(inserted, 1), [0, 5, 10]);
});

test('删除原歌词会让其下方所有歌词前移被删除句的时槽', () => {
  assert.deepEqual(applyDelete([0, 4, 9, 15], 1), [0, 4, 10]);
});

test('整段串烧保留段内相对时间并为后续原歌词腾出完整区间', () => {
  const existing = [0, 5, 10].map((time) => ({ time }));
  const source = [10, 12, 15].map((time) => ({ time }));
  const plan = timing.planMashupInsert(existing, 0, source);
  assert.deepEqual(plan, {
    afterIndex: 0,
    insertAt: 1,
    insertStart: 5,
    blockSpan: 7.5,
    insertedTimes: [5, 7, 10],
  });
  assert.deepEqual(existing.slice(plan.insertAt).map((row) => row.time + plan.blockSpan), [12.5, 17.5]);
});
