(function (root, factory) {
  const api = factory();
  if (typeof module === 'object' && module.exports) module.exports = api;
  if (root) root.LyricTiming = api;
}(typeof globalThis !== 'undefined' ? globalThis : this, function () {
  function roundTime(value) {
    return Math.round(Number(value) * 100) / 100;
  }

  function inferTailSlot(rows, endIndex = rows.length - 1) {
    const gaps = [];
    const first = Math.max(1, endIndex - 7);
    for (let index = first; index <= endIndex; index += 1) {
      const gap = Number(rows[index]?.time) - Number(rows[index - 1]?.time);
      if (Number.isFinite(gap) && gap >= 0.1 && gap <= 30) gaps.push(gap);
    }
    if (!gaps.length) return 3;
    gaps.sort((a, b) => a - b);
    const middle = Math.floor(gaps.length / 2);
    const median = gaps.length % 2 ? gaps[middle] : (gaps[middle - 1] + gaps[middle]) / 2;
    return roundTime(Math.min(12, Math.max(0.5, median)));
  }

  function slotAfter(rows, index) {
    const current = rows[index];
    const next = rows[index + 1];
    if (current && next) {
      const exact = roundTime(Number(next.time) - Number(current.time));
      if (exact > 0) return exact;
    }
    return inferTailSlot(rows, index);
  }

  function planLineInsert(rows, afterIndex) {
    if (!Array.isArray(rows) || !rows.length) {
      return {safeIndex: -1, insertAt: 0, slot: 0, insertedTime: 0};
    }
    const safeIndex = Math.max(0, Math.min(afterIndex, rows.length - 1));
    const slot = slotAfter(rows, safeIndex);
    return {
      safeIndex,
      insertAt: safeIndex + 1,
      slot,
      insertedTime: roundTime(Number(rows[safeIndex].time) + slot),
    };
  }

  function planLineDelete(rows, index) {
    if (!Array.isArray(rows) || index < 0 || index >= rows.length) {
      throw new RangeError('歌词行不存在');
    }
    const current = rows[index];
    const next = rows[index + 1];
    const slot = next
      ? Math.max(0, roundTime(Number(next.time) - Number(current.time)))
      : 0;
    return {index, slot, hasFollowingRows: Boolean(next)};
  }

  function planMashupInsert(existingRows, selectedIndex, sourceRows) {
    if (!Array.isArray(sourceRows) || !sourceRows.length) {
      throw new RangeError('串烧歌词为空');
    }
    const afterIndex = existingRows.length
      ? Math.max(0, Math.min(selectedIndex, existingRows.length - 1))
      : -1;
    const insertAt = afterIndex + 1;
    const firstSourceTime = Number(sourceRows[0].time);
    const relativeTimes = sourceRows.map(row => roundTime(Number(row.time) - firstSourceTime));
    const tailSlot = inferTailSlot(sourceRows, sourceRows.length - 1);
    const blockSpan = roundTime(relativeTimes[relativeTimes.length - 1] + tailSlot);
    const insertStart = afterIndex < 0
      ? 0
      : (existingRows[afterIndex + 1]?.time
        ?? roundTime(Number(existingRows[afterIndex].time) + inferTailSlot(existingRows, afterIndex)));
    return {
      afterIndex,
      insertAt,
      insertStart: roundTime(insertStart),
      blockSpan,
      insertedTimes: relativeTimes.map(time => roundTime(Number(insertStart) + time)),
    };
  }

  return {
    roundTime,
    inferTailSlot,
    slotAfter,
    planLineInsert,
    planLineDelete,
    planMashupInsert,
  };
}));
