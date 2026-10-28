// The hero shot: the project folder on the left, the folder it opens on the
// right, and a second tab on the right so the tab strip has something to say.
//
// The new tab is opened last so it is the one showing; `go` with `newTab` makes
// the new tab current, which is what a person sees after opening a folder that
// way.

const [left, right] = lister.panes;

await left.go(root + "/Projects");
await right.go(root + "/Downloads");
await right.go(root + "/Projects/Website Redesign", { newTab: true });

left.select(left.items.filter(item => ["App Icons", "Homepage mockup.png", "Launch checklist.md"].includes(item.name)));
right.select(right.items.filter(item => item.name === "Hero image.jpg"));
left.activate();
