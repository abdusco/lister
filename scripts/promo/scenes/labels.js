// Labels: the project folder with its Finder tags, the Tags column showing them
// in words and the coloured dots beside the names.

const pane = lister.activePane;
lister.isDual = false;
await pane.go(root + "/Projects");
pane.columns = ["name", "ext", "size", "modified", "tags"];
await pane.refresh();
