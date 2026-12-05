/// <reference path="./test-bridge.d.ts" />
await (async () => {
  await lister.wait(500);
  let failed = false;
  const check = (condition, message) => {
    console.log(`${condition ? "ok" : "FAIL"}\t${message}`);
    if (!condition) failed = true;
  };
  const bound = (selector, key, modifiers) => {
    const item = __test.menuKey(selector);
    if (!item) return false;
    return item.key === key && item.modifiers.join(",") === modifiers.join(",");
  };

  check(bound("zoomIn:", "=", ["command"])
        && bound("zoomOut:", "-", ["command"])
        && bound("zoomReset:", "0", ["command"]),
        "zoom is on ⌘= ⌘- ⌘0");
  check(bound("selectByPattern:", "=", ["option"])
        && bound("deselectByPattern:", "-", ["option"]),
        "select and deselect by pattern are on ⌥= ⌥-");

  const base = __test.detailsMetrics("fresh.txt");

  __test.action("zoomIn");
  __test.action("zoomIn");
  __test.waitIdle();
  check(__test.getPref("displayZoom") === 1.25, "zoom in steps the saved zoom");
  const zoomed = __test.detailsMetrics("fresh.txt");
  check(zoomed.rowHeight > base.rowHeight, "zooming in makes rows taller");
  check(zoomed.fontSize > base.fontSize, "zooming in makes names larger");

  __test.action("zoomOut");
  __test.waitIdle();
  check(__test.getPref("displayZoom") === 1.125, "zoom out steps back");

  __test.action("zoomReset");
  __test.waitIdle();
  const reset = __test.detailsMetrics("fresh.txt");
  check(__test.getPref("displayZoom") === 1 && reset.rowHeight === base.rowHeight,
        "actual size restores the standard rows");

  if (failed) throw new Error("zoom checks failed");
})();
