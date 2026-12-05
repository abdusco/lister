/// <reference path="./test-bridge.d.ts" />
await (async () => {
  let failed = false;
  const check = (condition, message) => {
    console.log(`${condition ? "ok" : "FAIL"}\t${message}`);
    if (!condition) failed = true;
  };
  const same = (a, b) => lister.path.normalize(a) === lister.path.normalize(b);

  const root = __test.tempDir("navlock");
  const left = lister.path.join(root, "Left");
  const right = lister.path.join(root, "Right");
  try {
    for (const folder of [
      lister.path.join(left, "Alpha/Beta"),
      lister.path.join(right, "Alpha/Beta"),
      lister.path.join(right, "Alpha/Inner"),
      lister.path.join(left, "Extra/Inner"),
    ]) {
      lister.fs.mkdirSync(folder);
    }

    const [leftPane, rightPane] = lister.panes;
    await leftPane.go(left);
    await rightPane.go(right);

    lister.opus("Set NAVLOCK=on");
    check(__test.navLock().enabled, "navlock: Set NAVLOCK=on enables it");

    await leftPane.go(lister.path.join(left, "Alpha"));
    __test.waitIdle();
    check(same(rightPane.path, lister.path.join(right, "Alpha")),
          "navlock: navigation is replayed relative to the sync base");

    await leftPane.go(lister.path.join(left, "Alpha/Beta"));
    __test.waitIdle();
    check(same(rightPane.path, lister.path.join(right, "Alpha/Beta")),
          "navlock: deeper folders stay in sync");

    await rightPane.go(lister.path.join(right, "Alpha"));
    __test.waitIdle();
    check(same(leftPane.path, lister.path.join(left, "Alpha")),
          "navlock: either pane can lead the navigation");

    await leftPane.go(lister.path.join(left, "Extra"));
    __test.waitIdle();
    check(__test.navLock().desynced,
          "navlock: a missing counterpart marks the displays out of sync");
    check(same(rightPane.path, lister.path.join(right, "Alpha")),
          "navlock: a missing counterpart leaves the other pane alone");

    __test.action("resetNavigationLockSync");
    await leftPane.go(lister.path.join(left, "Extra/Inner"));
    __test.waitIdle();
    check(same(rightPane.path, lister.path.join(right, "Alpha/Inner")),
          "navlock: reset uses the current folders as the new base");
    check(!__test.navLock().desynced, "navlock: reset clears the out-of-sync state");

    lister.opus("Set NAVLOCK=off");
    check(!__test.navLock().enabled, "navlock: Set NAVLOCK=off disables it");
    await leftPane.go(left);
    __test.waitIdle();
    check(same(rightPane.path, lister.path.join(right, "Alpha/Inner")),
          "navlock: navigation is independent after it is off");

    lister.opus("Set DUAL=off,left");
    __test.waitIdle();
    lister.opus("Set NAVLOCK=on");
    check(!__test.navLock().enabled, "navlock: single display cannot enable it");
  } finally {
    __test.removeDir(root);
  }

  if (failed) throw new Error("navlock checks failed");
})();
