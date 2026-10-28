// One pane of thumbnails, where the picture files are: what Lister does with a
// folder of images.

const pane = lister.activePane;
lister.isDual = false;
await pane.go(root + "/Projects/Photography");
pane.view = "thumbnails";
await pane.loaded();
