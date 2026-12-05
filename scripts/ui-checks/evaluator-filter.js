/// <reference path="./test-bridge.d.ts" />
await (async () => {
  await lister.wait(500);
  let failed = false;
  const check = (condition, message) => {
    console.log(`${condition ? "ok" : "FAIL"}\t${message}`);
    if (!condition) failed = true;
  };
  const pane = lister.activePane;
  try {
    pane.filter = '=ext == "txt" and size > 0';
    __test.waitIdle(0.5);
    check(pane.items.length > 0 && pane.items.every(item => item.name.endsWith(".txt")),
          "an = filter runs as an evaluator expression");

    __test.saveFilter("texty");
    pane.filter = "";
    __test.waitIdle(0.5);
    const everything = pane.items.length;

    pane.filter = "?texty";
    __test.waitIdle(0.5);
    check(pane.items.length < everything && pane.items.every(item => item.name.endsWith(".txt")),
          "?name applies a saved filter");

    pane.filter = '=name ~< "zzz"';
    __test.waitIdle(0.5);
    check(pane.items.length === 0, "an expression nothing matches shows nothing");

    pane.filter = "";
    __test.selectExpression('ext == "md"');
    const selected = pane.selection.map(item => item.name).join(",");
    const expected = pane.items.filter(item => item.name.endsWith(".md")).map(item => item.name).join(",");
    check(selected === expected && pane.selection.length > 0,
          "Select FILTER with an expression selects the matches");
  } finally {
    __test.removeSavedFilter("texty");
  }

  if (failed) throw new Error("evaluator-filter checks failed");
})();
