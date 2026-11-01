// Run by scripts/run-ui-checks.sh with LISTER_FIXTURE set to a folder holding
// Alpha/, Beta/, one.txt and two.txt.
let failed = false;
const check = (condition, message) => {
  console.log(`${condition ? "ok" : "FAIL"}\tscripting: ${message}`);
  if (!condition) failed = true;
};

const fixture = lister.env.LISTER_FIXTURE;
check(typeof fixture === "string" && fixture.length > 0, "the fixture path is in lister.env");

check(btoa("hello") === "aGVsbG8=" && atob("aGVsbG8=") === "hello", "btoa and atob round-trip");
let latin1 = "";
for (let i = 0; i < 256; i++) latin1 += String.fromCharCode(i);
check(atob(btoa(latin1)) === latin1, "btoa and atob handle every byte");
check(atob(" aGVs\nbG8 ") === "hello" && atob("aGVsbG8") === "hello", "atob ignores whitespace and missing padding");
let badBase64 = false;
try { atob("a$bc"); } catch (e) { badBase64 = e.name === "InvalidCharacterError"; }
check(badBase64, "atob rejects invalid characters");
let wideBase64 = false;
try { btoa("€"); } catch (e) { wideBase64 = e.name === "InvalidCharacterError"; }
check(wideBase64, "btoa rejects characters outside Latin-1");

const utf8 = lister.text.encodeUtf8("héllo");
check(utf8 instanceof Uint8Array && Array.from(utf8).join() === "104,195,169,108,108,111",
      "text.encodeUtf8 gives UTF-8 bytes");
check(lister.text.decodeUtf8(utf8) === "héllo", "text.decodeUtf8 decodes UTF-8");
check(lister.text.decodeUtf8(new Uint8Array([0xff])) === "\uFFFD", "text.decodeUtf8 replaces invalid bytes");
check(btoa(String.fromCharCode(...utf8)) === "aMOpbGxv", "text.encodeUtf8 bytes can feed btoa");
let badUtf8 = false;
try {
  // @ts-expect-error: a string is not a byte array on purpose
  lister.text.decodeUtf8("nope");
} catch (e) { badUtf8 = e instanceof TypeError; }
check(badUtf8, "text.decodeUtf8 needs bytes");

const pane = lister.activePane;
check(pane.isActive && lister.otherPane !== pane, "there is an active and an other pane");

await pane.go(fixture);
check(pane.path === fixture, "go() resolves once the folder is shown");
check(lister.path.join("Alpha", "fs", "note.txt") === "Alpha/fs/note.txt", "path.join joins parts");
check(lister.path.join("Alpha", "..", "Beta/./x") === "Beta/x", "path.join normalizes");
check(lister.path.normalize("a//b/../c") === "a/c", "path.normalize");
check(lister.path.dirname("/a/b.txt") === "/a" && lister.path.dirname("a") === "." &&
      lister.path.dirname("/") === "/", "path.dirname");
check(lister.path.basename("/a/b.txt") === "b.txt" && lister.path.basename("/a/b.txt", ".txt") === "b",
      "path.basename");
check(lister.path.extension("/a/b.TXT") === "TXT" && lister.path.extension(".bashrc") === "" &&
      lister.path.extension("a.") === "", "path.extension");
check(lister.path.isAbsolute("/a") && !lister.path.isAbsolute("a"), "path.isAbsolute");
check(lister.path.resolve("Alpha") === `${fixture}/Alpha`, "path.resolve uses the active pane's folder");
check(lister.path.resolve("../one.txt", `${fixture}/Alpha`) === `${fixture}/one.txt`,
      "path.resolve uses an explicit base");
check(lister.path.relative("/a/b", "/a/c/d") === "../c/d" && lister.path.relative("Alpha", "Alpha/Beta") === "Beta",
      "path.relative");
check(lister.path.isInside("/a", "/a/b") && !lister.path.isInside("/a", "/ab") &&
      !lister.path.isInside("/a", "/a") && lister.path.isInside(".", "a"), "path.isInside");
check(lister.path.isInside("/a", "/a", { includeSelf: true }) && !lister.path.isInside("/a", "b"),
      "path.isInside can include itself and needs matching roots");
const names = pane.items.map(f => f.name).sort();
check(JSON.stringify(names) === JSON.stringify(["Alpha", "Beta", "one.txt", "two.txt"]), "items lists the folder");
check(pane.items.find(f => f.name === "Alpha").isDir === true, "items know folders");
check(pane.items.find(f => f.name === "one.txt").size === 1 && pane.items[0].modified instanceof Date, "items carry size and dates");

check(lister.fs.existsSync("one.txt") && !lister.fs.existsSync("missing.txt"), "fs.existsSync resolves against the pane");
check(lister.fs.statSync("Alpha").isDir === true, "fs.statSync describes a file");
const made = lister.fs.mkdirSync("Alpha/fs/deep");
check(made === `${fixture}/Alpha/fs/deep` && lister.fs.statSync(made).isDir, "fs.mkdirSync creates missing parents");
check(lister.fs.mkdirSync("Alpha/fs/deep") === made, "fs.mkdirSync accepts an existing folder");
lister.fs.writeTextSync("Alpha/fs/note.txt", "héllo\n");
let refused = false;
try { lister.fs.writeTextSync("Alpha/fs/note.txt", "x"); } catch { refused = true; }
check(refused && lister.fs.readTextSync("Alpha/fs/note.txt") === "héllo\n", "fs.writeTextSync won't replace a file by default");
lister.fs.writeTextSync("Alpha/fs/note.txt", "more", { append: true });
check(lister.fs.readTextSync("Alpha/fs/note.txt") === "héllo\nmore", "fs.writeTextSync appends");
lister.fs.writeTextSync("Alpha/fs/note.txt", "new", { overwrite: true });
check(lister.fs.readTextSync("Alpha/fs/note.txt") === "new", "fs.writeTextSync overwrites when asked");
check(lister.fs.listSync("Alpha/fs").map(f => f.name).join() === "deep,note.txt", "fs.listSync lists a folder");
let unreadable = false;
try { lister.fs.readTextSync("missing.txt"); } catch (e) { unreadable = /missing\.txt/.test(e.message); }
check(unreadable, "fs.readTextSync throws with the path");

pane.select(pane.items.filter(f => f.ext === "txt"));
check(pane.selection.map(f => f.name).sort().join() === "one.txt,two.txt", "select takes filtered items");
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

const tabs = [];
const stopOpen = lister.on("tabOpen", e => tabs.push(`open ${e.pane.side} ${e.path}`));
const stopClose = lister.on("tabClose", e => tabs.push(`close ${e.pane.side} ${e.path}`));
await pane.go(`${fixture}/Alpha`, { newTab: true });
check(tabs.includes(`open ${pane.side} ${fixture}/Alpha`), "tabOpen fires for a new tab");
lister.opus("Close TAB");
check(tabs.includes(`close ${pane.side} ${fixture}/Alpha`), "tabClose fires when a tab closes");
stopOpen(); stopClose();
await pane.go(fixture);

const tabCount = pane.tabs.length;
check(tabCount >= 1 && pane.tabs.filter(t => t.isActive).length === 1 && pane.tabs.every((t, i) => t.index === i),
      "tabs lists the strip with one active tab");
check(pane.tabs.find(t => t.isActive).path === fixture, "the active tab shows the pane's folder");
await pane.openTab(`${fixture}/Alpha`);
check(pane.tabs.length === tabCount + 1 && pane.tabs[tabCount].isActive && pane.tabs[tabCount].path === `${fixture}/Alpha`,
      "openTab opens and shows a tab on a folder");
await pane.openTab();
check(pane.tabs.length === tabCount + 2 && pane.tabs[tabCount + 1].path === `${fixture}/Alpha`,
      "openTab without a path duplicates the folder");
await pane.activateTab(0);
check(pane.tabs[0].isActive && pane.path === fixture, "activateTab shows that tab's folder");
let activateMissing = false;
try { await pane.activateTab(99); } catch (e) { activateMissing = e instanceof RangeError; }
check(activateMissing, "activateTab throws a RangeError for a missing tab");
let closeMissing = false;
try { pane.closeTab(99); } catch (e) { closeMissing = e instanceof RangeError; }
check(closeMissing, "closeTab throws a RangeError for a missing tab");
check(pane.closeTab(tabCount + 1) === true && pane.tabs.length === tabCount + 1, "closeTab closes a tab by index");
check(pane.tabs[0].isActive, "closing another tab keeps the shown tab");
check(pane.closeTab(tabCount) === true && pane.tabs.length === tabCount, "closeTab closes the last tab");
await pane.openTab(`${fixture}/Beta`);
check(pane.closeTab() === true && pane.tabs.length === tabCount && pane.path === fixture, "closeTab without an index closes the shown tab");
await pane.go(fixture);

const asked = [];
const stopBefore = lister.on("beforeFileOperation", e => {
  asked.push(`${e.kind} ${e.sources.length} ${e.onConflict}`);
  if (e.sources.some(p => p.endsWith("two.txt"))) return false;
  if (e.destination && e.destination.endsWith("/Alpha")) return { destination: `${fixture}/Beta`, onConflict: "replace" };
});
const blocked = await lister.fs.copy(`${fixture}/two.txt`, `${fixture}/Alpha`);
check(blocked.cancelled === true && !lister.fs.existsSync("Alpha/two.txt"), "beforeFileOperation can cancel an operation");
const redirected = await lister.fs.copy(`${fixture}/one.txt`, `${fixture}/Alpha`, { onConflict: "skip" });
check(redirected.succeeded.length === 1 && lister.fs.existsSync("Beta/one.txt") && asked.includes("copy 1 skip"),
      "beforeFileOperation can change the destination");
stopBefore();

const bin = new Uint8Array([9, 8, 7, 6, 5]);
check(lister.fs.writeBytesSync("Alpha/fs/data.bin", bin.subarray(1)).endsWith("data.bin"), "fs.writeBytesSync writes a typed array");
check(Array.from(lister.fs.readBytesSync("Alpha/fs/data.bin")).join() === "8,7,6,5", "fs.readBytesSync honours a subarray's offset");
check(Array.from(lister.fs.readBytesSync("Alpha/fs/data.bin", { offset: 1, length: 2 })).join() === "7,6", "fs.readBytesSync reads part of a file");
lister.fs.writeJSONSync("Alpha/fs/data.json", { list: [1, "two"] });
check(lister.fs.readJSONSync("Alpha/fs/data.json").list[1] === "two", "fs.writeJSONSync and readJSONSync round-trip");
lister.fs.writeTextSync("Alpha/fs/hello.txt", "hello");
check(await lister.fs.hash("Alpha/fs/hello.txt") === "2cf24dba5fb0a30e26e83b2ac5b9e29e1b161e5c1fa7425e73043362938b9824", "fs.hash gives SHA-256");
check(await lister.fs.hash("Alpha/fs/hello.txt", "md5") === "5d41402abc4b2a76b9719d911017c592", "fs.hash gives MD5");
const helloBytes = new Uint8Array([0, 104, 101, 108, 108, 111]).subarray(1);
check(await lister.fs.hash(helloBytes) === "2cf24dba5fb0a30e26e83b2ac5b9e29e1b161e5c1fa7425e73043362938b9824",
      "fs.hash hashes bytes in memory");
check(await lister.fs.hash(helloBytes.buffer.slice(1)) === "2cf24dba5fb0a30e26e83b2ac5b9e29e1b161e5c1fa7425e73043362938b9824",
      "fs.hash hashes an ArrayBuffer");
let badHashValue = false;
try {
  // @ts-expect-error: a number is neither a path nor bytes on purpose
  await lister.fs.hash(42);
} catch (e) { badHashValue = /path, a Uint8Array/.test(e.message); }
check(badHashValue, "fs.hash rejects other values");
const fs = lister.fs;
check(await fs.exists("Alpha/fs/hello.txt") && !(await fs.exists("Alpha/fs/none.txt")), "fs.exists answers later");
check(await fs.readText("Alpha/fs/hello.txt") === "hello", "fs.readText reads a file");
check((await fs.stat("Alpha/fs/hello.txt")).size === 5, "fs.stat describes a file");
check((await fs.list("Alpha/fs")).some(f => f.name === "hello.txt"), "fs.list lists a folder");
await fs.writeText("Alpha/fs/later.txt", "a");
await fs.writeText("Alpha/fs/later.txt", "b", { append: true });
check(fs.readTextSync("Alpha/fs/later.txt") === "ab", "fs.writeText appends");
let laterRefused = false;
try { await fs.writeText("Alpha/fs/later.txt", "c"); } catch (e) { laterRefused = e instanceof Error && /later\.txt/.test(e.message); }
check(laterRefused, "fs.writeText rejects with an Error instead of replacing a file");
await fs.writeJSON("Alpha/fs/later.json", { n: 1 });
check((await fs.readJSON("Alpha/fs/later.json")).n === 1, "fs.writeJSON and readJSON round-trip");
await fs.mkdir("Alpha/fs/later/a/b");
check(fs.existsSync("Alpha/fs/later/a/b"), "fs.mkdir creates parents");
const laterBytes = new Uint8Array([1, 2, 3, 4]);
await fs.writeBytes("Alpha/fs/later.bin", laterBytes);
laterBytes.fill(0);
check(Array.from(await fs.readBytes("Alpha/fs/later.bin")).join() === "1,2,3,4", "fs.writeBytes copies its bytes");
check(Array.from(await fs.readBytes("Alpha/fs/later.bin", { offset: 1, length: 2 })).join() === "2,3", "fs.readBytes reads part of a file");
let missingLater = false;
try { await fs.readText("Alpha/fs/none.txt"); } catch (e) { missingLater = e instanceof Error && /none\.txt/.test(e.message); }
check(missingLater, "fs.readText rejects for a missing file");
const walked = await lister.fs.walk("Alpha");
check(walked.some(f => f.relativePath === "fs/deep" && f.depth === 2) && walked.some(f => f.relativePath === "fs/hello.txt"),
      "fs.walk lists a tree with relative paths");
const shallow = await lister.fs.walk("Alpha", { maxDepth: 1, filter: f => f.isDir });
check(shallow.map(f => f.name).join() === "fs", "fs.walk honours maxDepth and filter");
let tooMany = false;
try { await lister.fs.walk("Alpha", { limit: 2 }); } catch (e) { tooMany = /more than 2/.test(e.message); }
check(tooMany, "fs.walk stops at its limit");

let badScheme = false;
try { await lister.http("ftp://example.com/"); } catch (e) { badScheme = /http or https/.test(e.message); }
check(badScheme, "http rejects other URL schemes");
check(lister.ui.choose(["a", { title: "b", detail: "c" }]) === null, "ui.choose answers null when cancelled");
check(lister.ui.form([{ id: "name" }, { id: "on", type: "checkbox" }]) === null, "ui.form answers null when cancelled");
let badField = false;
try {
  // @ts-expect-error: a field without an id on purpose
  lister.ui.form([{ label: "no id" }]);
} catch (_) { badField = true; }
check(badField, "ui.form needs field ids");

const echoed = lister.execSync(["echo", "hi", "there"]);
check(echoed.ok && echoed.code === 0 && echoed.stdout === "hi there\n", "execSync captures output");
const here = await lister.exec(["pwd"]);
check(here.stdout.trim().endsWith(fixture.split("/").pop()), "exec runs in the active pane's folder");
const piped = await lister.exec(["/bin/cat"], { input: "fed in", env: { LISTER_X: "1" } });
check(piped.stdout === "fed in", "exec passes standard input");
const envd = lister.execSync(["/bin/sh", "-c", "echo $LISTER_X; echo oops >&2; exit 3"], { env: { LISTER_X: "42" } });
check(envd.stdout === "42\n" && envd.stderr === "oops\n" && envd.code === 3 && !envd.ok, "exec reports env, stderr and exit codes");
const slow = await lister.exec(["sleep", "5"], { timeout: 200 });
check(slow.timedOut && !slow.ok, "exec stops a program at its timeout");
let checkedFail = false;
try { await lister.exec(["false"], { check: true }); } catch (e) { checkedFail = /exited with code 1/.test(e.message); }
check(checkedFail, "exec with check rejects on failure");
let missing = false;
try { lister.execSync(["no-such-program-xyz"]); } catch (e) { missing = /not found/.test(e.message); }
check(missing, "a missing program throws");

if (failed) throw new Error("scripting checks failed");
// @ts-ignore: a script is an async function body, so it may return a value
return "all scripting checks ran";
