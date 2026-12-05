/// <reference path="./test-bridge.d.ts" />
await (async () => {
  let failed = false;
  const check = (condition, message) => {
    console.log(`${condition ? "ok" : "FAIL"}\t${message}`);
    if (!condition) failed = true;
  };

  const root = __test.tempDir("select-hide");
  try {
    lister.fs.mkdirSync(lister.path.join(root, "Folder"));
    lister.fs.writeTextSync(lister.path.join(root, "one.txt"), "one");
    lister.fs.writeTextSync(lister.path.join(root, "two.txt"), "two");

    const pane = lister.activePane;
    const names = () => pane.items.map(item => item.name).sort().join(",");
    const expected = "Folder,one.txt,two.txt";
    await pane.go(root);

    pane.selectPattern("one*");
    lister.opus("Select HIDESEL NOPATTERN");
    check(names() === "Folder,two.txt" && __test.paneState().hiddenSelectionCount === 1,
          "select: HIDESEL hides the selection");
    lister.opus("Select SHOWHIDDEN");
    check(names() === expected && __test.paneState().hiddenSelectionCount === 0,
          "select: SHOWHIDDEN reveals items hidden by Select");

    pane.selectNone();
    pane.selectPattern("one*");
    lister.opus("Select NOPATTERN HIDEUNSEL");
    check(names() === "one.txt", "select: HIDEUNSEL leaves only the selection showing");
    lister.opus("Select SHOWHIDDEN=files");
    check(names() === "one.txt,two.txt" && __test.paneState().hiddenSelectionCount === 1,
          "select: SHOWHIDDEN=files reveals files but leaves folders hidden");
    lister.opus("Select SHOWHIDDEN=dirs");
    check(names() === expected, "select: SHOWHIDDEN=dirs reveals folder items");

    pane.selectNone();
    lister.opus("Select *.txt HIDESEL");
    check(names() === "Folder", "select: a pattern hides matching items");
    lister.opus("Select SHOWHIDDEN");

    pane.selectPattern("Folder");
    lister.opus("Select HIDESEL=dirs NOPATTERN");
    check(names() === "one.txt,two.txt", "select: HIDESEL=dirs ignores files");

    await pane.go(lister.path.join(root, "Folder"));
    await pane.go(root);
    check(__test.paneState().hiddenSelectionCount === 0,
          "select: re-reading the folder reveals hidden items");

    pane.selectNone();
    pane.selectPattern("one*");
    lister.opus("Select NONE");
    check(pane.selection.length === 0, "select: NONE clears the selection");
    lister.opus("Select RESELECT");
    check(pane.selection.map(item => item.name).join(",") === "one.txt",
          "select: RESELECT restores what the last command deselected");
    lister.opus("Select NOPATTERN MAKEVISIBLE");
    check(pane.selection.map(item => item.name).join(",") === "one.txt",
          "select: MAKEVISIBLE keeps the selection");

    await pane.go(root);
    pane.selectPattern("*.txt");
    __test.action("filterSelection");
    check(names() === "one.txt,two.txt", "filter selection: shows only the selected items");
    __test.action("filterSelection");
    check(names() === expected, "filter selection: a second use shows everything again");
  } finally {
    __test.removeDir(root);
  }

  if (failed) throw new Error("select-visibility checks failed");
})();
