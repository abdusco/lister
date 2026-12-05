/// <reference path="./test-bridge.d.ts" />
await (async () => {
  let failed = false;
  const check = (condition, message) => {
    console.log(`${condition ? "ok" : "FAIL"}\t${message}`);
    if (!condition) failed = true;
  };
  const [left, right] = lister.panes;
  const originalSort = left.sort;
  const sortKey = s => `${s.key}:${s.ascending}:${s.foldersFirst}`;
  try {
    lister.opus("Set STATE=Source");
    left.sort = { key: "size", ascending: false };

    const leftPath = left.path;
    const rightPath = right.path;
    const leftCount = left.items.length;
    const rightCount = right.items.length;
    const leftSort = sortKey(left.sort);
    const rightSort = sortKey(right.sort);
    const tabsBefore = `${left.tabs.length},${right.tabs.length}`;

    const started = Date.now();
    __test.action("swapPanes");
    const elapsed = Date.now() - started;
    const tabsAfter = `${left.tabs.length},${right.tabs.length}`;

    check(left.path === rightPath && right.path === leftPath, "swapping exchanges the folders");
    check(left.items.length === rightCount && right.items.length === leftCount && leftCount !== rightCount,
          "swapping shows the other listing at once, with no reload");
    check(sortKey(left.sort) === rightSort && sortKey(right.sort) === leftSort,
          "swapping exchanges each pane's sort order");
    check(tabsBefore === "2,1" && tabsAfter === "1,2", "swapping exchanges the tabs");
    check(elapsed < 250, `swapping is a redraw, not a directory read (${elapsed} ms)`);

    __test.action("swapPanes");
    await lister.wait(500);
    check(left.path === leftPath && right.path === rightPath, "swapping twice restores the layout");
  } finally {
    left.sort = originalSort;
  }

  if (failed) throw new Error("swap checks failed");
})();
