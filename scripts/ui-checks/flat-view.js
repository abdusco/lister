/// <reference path="./test-bridge.d.ts" />
await (async () => {
  let failed = false;
  const check = (condition, message) => {
    console.log(`${condition ? "ok" : "FAIL"}\t${message}`);
    if (!condition) failed = true;
  };
  const pane = lister.panes[0];
  const names = () => pane.items.map(item => item.name).sort();
  const flat = names();

  __test.setFlatView("mixedNoFolders", "left");
  __test.waitIdle(0.6);
  const flattened = names();

  const sent = __test.action("cycleFlatView");
  __test.waitIdle(0.6);
  const cycled = __test.paneState("left").flatView;

  __test.setFlatView("off", "left");
  __test.waitIdle(0.6);

  check(flat.includes("Alpha") && !flat.includes("inner.txt"), "flat view off shows one level");
  check(flattened.includes("inner.txt") && !flattened.includes("Alpha"),
        "flat view shows nested files and no folders");
  check(sent && cycled === "off", "the cycle command leaves Mixed (No Folders) for Off");
  check(names().join(",") === flat.join(","), "turning flat view off restores the folder");

  if (failed) throw new Error("flat-view checks failed");
})();
