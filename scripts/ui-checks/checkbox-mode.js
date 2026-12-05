/// <reference path="./test-bridge.d.ts" />
await (async () => {
  let failed = false;
  const check = (condition, message) => {
    console.log(`${condition ? "ok" : "FAIL"}\t${message}`);
    if (!condition) failed = true;
  };

  const root = __test.tempDir("checkbox");
  try {
    for (const name of ["a.txt", "b.txt"]) {
      lister.fs.writeTextSync(lister.path.join(root, name), name);
    }

    const pane = lister.activePane;
    pane.view = "details";
    await pane.go(root);

    lister.opus("Set CHECKBOXMODE=on");
    check(__test.paneState().checkboxMode, "checkbox: Set CHECKBOXMODE=on enables it");
    check(__test.checkboxCell(0).visible, "checkbox: every row has a visible checkbox");

    __test.selectRows([0]);
    __test.action("toggleQuickLook");
    check(__test.paneState().checkedCount === 1 && __test.checkboxCell(0).checked,
          "checkbox: Space checks the selected row");

    pane.selectAll();
    check(__test.paneState().checkedCount === 2, "checkbox: Select All checks every item");
    pane.invertSelection();
    check(__test.paneState().checkedCount === 0, "checkbox: Invert Selection changes the check states");

    __test.selectRows([0]);
    __test.action("toggleQuickLook");
    __test.action("checkboxesToSelection");
    check(pane.selection.map(item => item.name).join(",") === "a.txt",
          "checkbox: Checkboxes to Selection selects the checked rows");
    __test.action("selectionToCheckboxes");
    check(__test.paneState().checkedCount === 1,
          "checkbox: Selection to Checkboxes copies the selection");

    __test.setPref("checkboxModeExit", "select");
    lister.opus("Set CHECKBOXMODE=off");
    check(!__test.paneState().checkboxMode && __test.paneState().checkedCount === 0,
          "checkbox: turning it off clears the checks");
    check(pane.selection.map(item => item.name).join(",") === "a.txt",
          "checkbox: turning it off selects the checked items");
    check(!__test.checkboxCell(0).visible, "checkbox: the checkboxes disappear");

    const probe = __test.probeCheckboxButton();
    check(probe.checked && probe.fired,
          "checkbox: a checkbox click toggles it and sends its action");

    lister.opus("Set CHECKBOXMODE=toggle");
    check(__test.paneState().checkboxMode, "checkbox: CHECKBOXMODE=toggle enables it again");
    __test.selectRows([0]);
    __test.action("toggleQuickLook");
    check(__test.paneState().checkedCount === 1,
          "checkbox: the row is checked before switching views");

    pane.view = "list";
    __test.waitIdle();
    const listCell = __test.checkboxCell(0);
    check(listCell.visible, "checkbox: list mode also shows checkboxes");
    check(listCell.checked, "checkbox: switching views keeps the checked state");

    pane.view = "icons";
    __test.waitIdle();
    const iconCell = __test.checkboxCell(0);
    check(iconCell.visible, "checkbox: icon mode also shows checkboxes");
    check(iconCell.checked, "checkbox: icon mode keeps the checked state");

    // Space must repaint the chosen rows, not rebuild every hidden view.
    // A large folder makes the difference between the two obvious.
    const many = lister.path.join(root, "many");
    lister.fs.mkdirSync(many);
    const allRows = [];
    for (let i = 0; i < 600; i++) {
      lister.fs.writeTextSync(lister.path.join(many, `item-${i}.txt`), "");
      allRows.push(i);
    }
    pane.view = "details";
    await pane.go(many);
    __test.selectRows(allRows);
    const started = Date.now();
    __test.action("toggleQuickLook");
    const elapsed = Date.now() - started;
    check(__test.paneState().checkedCount === 600, "checkbox: Space checks a large selection");
    check(elapsed < 200, `checkbox: checking a multi-row selection is immediate (${elapsed} ms)`);
  } finally {
    __test.removeDir(root);
  }

  if (failed) throw new Error("checkbox-mode checks failed");
})();
