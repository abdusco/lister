/// <reference path="./test-bridge.d.ts" />
await (async () => {
  let failed = false;
  const check = (condition, message) => {
    console.log(`${condition ? "ok" : "FAIL"}\t${message}`);
    if (!condition) failed = true;
  };
  const linkTarget = path => __test.fileInfo(path).symlinkTarget;

  const root = __test.fileInfo(__test.tempDir("lister-links")).realPath;
  const left = lister.path.join(root, "left");
  const right = lister.path.join(root, "right");
  const source = lister.path.join(left, "notes.txt");
  try {
    lister.fs.mkdirSync(left);
    lister.fs.mkdirSync(right);
    lister.fs.writeTextSync(source, "notes");
    const sourcePath = __test.fileInfo(source).realPath;

    lister.isDual = true;
    const pane = lister.activePane;
    const other = lister.otherPane;
    await pane.go(left);
    await other.go(right);
    await lister.wait(500);

    const selectNotes = async () => {
      pane.selectNone();
      pane.selectPattern("notes.txt");
      await lister.wait(100);
    };

    await selectNotes();
    __test.action("makeAlias");
    await lister.wait(800);
    check(__test.fileInfo(lister.path.join(left, "notes.txt alias")).isAlias,
          "links: Make Alias puts a Finder alias beside the file");

    await selectNotes();
    __test.action("makeSymbolicLink");
    await lister.wait(800);
    check(linkTarget(lister.path.join(left, "notes link.txt")) === sourcePath,
          "links: Make Symbolic Link puts a link beside the file");

    await selectNotes();
    __test.action("makeAliasInOtherPane");
    await lister.wait(800);
    check(lister.fs.existsSync(lister.path.join(right, "notes.txt alias")),
          "links: Make Alias in Other Pane makes the alias in the destination");

    await selectNotes();
    __test.action("makeSymbolicLinkInOtherPane");
    await lister.wait(800);
    check(linkTarget(lister.path.join(right, "notes.txt")) === sourcePath,
          "links: Make Symbolic Link in Other Pane keeps the original's name");

    __test.action("undo");
    await lister.wait(800);
    check(linkTarget(lister.path.join(right, "notes.txt")) === null,
          "links: Undo removes the last link");

    __test.removeDir(lister.path.join(right, "notes.txt alias"));
    await selectNotes();
    lister.opus("Copy MAKELINK");
    await lister.wait(800);
    check(linkTarget(lister.path.join(right, "notes.txt")) === sourcePath,
          "links: Copy MAKELINK links into the destination");

    // Show Original from the link in the other pane jumps to the file.
    await other.go(right);
    await lister.wait(500);
    other.selectNone();
    other.selectPattern("notes.txt");
    await lister.wait(100);
    __test.action("showOriginal", other.side);
    await lister.wait(800);
    check(__test.fileInfo(other.path).realPath === __test.fileInfo(left).realPath,
          "links: Show Original opens the original's folder");
    check(other.selection.map(item => item.name).join(",") === "notes.txt",
          "links: Show Original selects the original");
  } finally {
    __test.removeDir(root);
  }

  if (failed) throw new Error("links checks failed");
})();
