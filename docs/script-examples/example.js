// Example Lister script: copy into the Scripts folder (Scripts → Open Scripts Folder).
// Adds a command, a column and an event listener.

lister.commands.register({
  id: "select-large-images",
  title: "Select Large Images",
  run: () => {
    const picked = lister.activePane.select(
      lister.activePane.items.filter(f => ["jpg", "png", "heic"].includes(f.ext) && f.size > 5_000_000));
    lister.ui.toast(`${picked.length} large image${picked.length === 1 ? "" : "s"}`);
  },
});

lister.columns.add({
  id: "kb",
  title: "KB",
  align: "right",
  width: 70,
  value: f => f.isDir ? "" : Math.ceil(f.size / 1024),
});

lister.on("navigate", event => {
  if (event.path.endsWith("/Downloads")) event.pane.sort = { key: "modified", ascending: false };
});

lister.on("fileOperation", event => {
  if (event.failed.length > 0) lister.ui.toast(`${event.kind}: ${event.failed.length} failed`, 4000);
});
