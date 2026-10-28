// Column view: one pane, each folder opening the next column, like Finder.
//
// A folder is picked in the first column so the second one has contents to show.

const pane = lister.activePane;
lister.isDual = false;
await pane.go(root + "/Projects");
pane.view = "columns";
await pane.loaded();
pane.select(pane.items.filter(item => item.name === "Photography"));
