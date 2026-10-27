// Run by scripts/run-ui-checks.sh with LISTER_FIXTURE set to a folder holding
// Alpha/, Beta/, one.txt and two.txt.
let failed = false;
const check = (condition, message) => {
  console.log(`${condition ? "ok" : "FAIL"}\tscripting: ${message}`);
  if (!condition) failed = true;
};

const fixture = lister.env.LISTER_FIXTURE;
check(typeof fixture === "string" && fixture.length > 0, "the fixture path is in lister.env");

const pane = lister.activePane;
check(pane.isActive && lister.otherPane !== pane, "there is an active and an other pane");

await pane.go(fixture);
check(pane.path === fixture, "go() resolves once the folder is shown");
const names = pane.items.map(f => f.name).sort();
check(JSON.stringify(names) === JSON.stringify(["Alpha", "Beta", "one.txt", "two.txt"]), "items lists the folder");
check(pane.items.find(f => f.name === "Alpha").isDir === true, "items know folders");
check(pane.items.find(f => f.name === "one.txt").size === 1 && pane.items[0].modified instanceof Date, "items carry size and dates");

pane.selectWhere(f => f.ext === "txt");
check(pane.selection.map(f => f.name).sort().join() === "one.txt,two.txt", "selectWhere selects by a predicate");
pane.invertSelection();
check(pane.selection.map(f => f.name).sort().join() === "Alpha,Beta", "invertSelection");
pane.selectNone();
check(pane.selection.length === 0, "selectNone");

await pane.go("Alpha");
check(pane.path === `${fixture}/Alpha`, "relative paths resolve against the pane");
await pane.up();
check(pane.path === fixture, "up()");

pane.view = "list";
check(pane.view === "list", "the view can be set");
pane.view = "details";

pane.sort = { key: "size", ascending: false };
check(pane.sort.key === "size" && pane.sort.ascending === false, "the sort order can be set");
pane.sort = "name";
check(pane.sort.key === "name" && pane.sort.ascending === true, "a new sort key starts ascending");
let badSort = false;
try {
  // @ts-expect-error: an invalid key on purpose
  pane.sort = "colour";
} catch (_) { badSort = true; }
check(badSort, "an unknown sort key throws");
lister.opus("Set SORTBY=size SORTREVERSE=on");
check(pane.sort.key === "size" && pane.sort.ascending === false, "Opus Set SORTBY reaches the same sort");
pane.sort = "name";

pane.statusBar = false;
check(pane.statusBar === false, "the status bar can be hidden");
pane.statusBar = true;

const columnsBefore = pane.columns;
pane.columns = ["name", "size", "kind"];
check(pane.columns.join() === "name,size,kind", "pane.columns sets the Details columns");
let badColumn = false;
try { pane.columns = ["name", "nonsense"]; } catch (_) { badColumn = true; }
check(badColumn, "an unknown column throws");
pane.columns = columnsBefore;

const hidden = lister.showsHidden;
lister.showsHidden = !hidden;
check(lister.showsHidden === !hidden, "hidden files can be toggled");
lister.showsHidden = hidden;

const other = lister.otherPane;
await other.go(`${fixture}/Beta`);
const copied = await lister.fs.copy(pane.items.filter(f => f.name === "one.txt"), other);
check(copied.succeeded.length === 1 && !copied.cancelled, "fs.copy resolves with the job's report");
await other.refresh();
check(other.items.some(f => f.name === "one.txt"), "the copy arrives in the other pane");

const opus = lister.opus("Select ALL");
check(pane.selection.length === 4 && /Select/.test(opus), "lister.opus runs Opus commands");

check(lister.ui.confirm("Proceed?") === false, "prompts are answered no in a self-test");
lister.ui.clipboard = "from a script";
check(lister.ui.clipboard === "from a script", "the clipboard can be read and written");

let threw = false;
try { await lister.fs.copy("/definitely/not/here", other, { onConflict: "skip" }).then(r => { threw = r.failed.length > 0; }); } catch (_) { threw = true; }
check(threw, "a failed copy reports its failure");

await pane.go(fixture);
pane.selectNone();
pane.selectPattern("*.txt");
check(pane.selection.map(f => f.name).sort().join() === "one.txt,two.txt", "selectPattern selects by wildcard");
pane.selectNone();
pane.selectPattern("^o", { regexp: true, only: "files" });
check(pane.selection.map(f => f.name).join() === "one.txt", "selectPattern takes a regexp and a scope");
lister.opus("Select NONE");
lister.opus("Select *.txt");
check(pane.selection.length === 2, "Opus pattern Select reaches the same selection");

pane.grouping = "ext";
check(pane.grouping && pane.grouping.key === "extensionName", "grouping can be set");
pane.grouping = null;
check(pane.grouping === null, "grouping can be turned off");
lister.opus("Set GROUPBY=size");
check(pane.grouping && pane.grouping.key === "size", "Opus Set GROUPBY reaches the same grouping");
pane.grouping = null;

const renamed = await lister.fs.rename(pane.items.filter(f => f.name === "two.txt"), { from: "two.*", to: "three.*" });
check(renamed.succeeded.length === 1 && pane.items.some(f => f.name === "three.txt"), "fs.rename renames and the pane shows it");
const cased = await lister.fs.rename(`${fixture}/three.txt`, { case: "upper" });
check(pane.items.some(f => f.name === "THREE.TXT") && cased.failed.length === 0, "fs.rename changes case");

const when = new Date(2001, 1, 3, 4, 5, 6);
const attrs = await lister.fs.setAttributes(`${fixture}/one.txt`, { modified: when });
const one = pane.items.find(f => f.name === "one.txt");
check(attrs.failed.length === 0 && one && Math.abs(one.modified.getTime() - when.getTime()) < 2000, "fs.setAttributes sets the modified time");

const tagFailures = lister.fs.tag(`${fixture}/one.txt`, ["Red"]);
await pane.refresh();
check(tagFailures.length === 0 && pane.items.find(f => f.name === "one.txt").tags.includes("Red"), "fs.tag applies Finder tags");

const seen = [];
const stopNavigate = lister.on("navigate", e => seen.push(`navigate ${e.pane.side} ${e.path}`));
lister.on("selectionChange", e => seen.push(`selection ${e.pane.side} ${e.pane.selection.length}`));
lister.on("fileOperation", e => seen.push(`${e.kind} ${e.succeeded.length}`));
lister.on("navigate", () => { throw new Error("listener on purpose"); });
await pane.go(`${fixture}/Alpha`);
check(seen.includes(`navigate ${pane.side} ${fixture}/Alpha`), "navigate fires once the folder is shown");
await pane.refresh();
check(seen.filter(s => s.startsWith("navigate")).length === 1, "a refresh is not a navigation");
await pane.up();
seen.length = 0;
pane.selectAll();
await lister.wait(50);
check(seen.filter(s => s.startsWith("selection")).length === 1 && seen.includes(`selection ${pane.side} ${pane.items.length}`),
      "selectionChange fires once per change");
await lister.fs.copy(`${fixture}/one.txt`, `${fixture}/Alpha`);
check(seen.includes("copy 1"), "fileOperation reports a finished job");
stopNavigate();
seen.length = 0;
await pane.go(`${fixture}/Beta`);
check(!seen.some(s => s.startsWith("navigate")), "the function returned by on() removes the listener");
let badEvent = false;
try {
  // @ts-expect-error: an invalid event on purpose
  lister.on("explode", () => {});
} catch (_) { badEvent = true; }
check(badEvent, "an unknown event throws");
await pane.go(fixture);

if (failed) throw new Error("scripting checks failed");
// @ts-ignore: a script is an async function body, so it may return a value
return "all scripting checks ran";
