// Finder tags for the demo folder.
//
// They are written by the app rather than by the fixture script, so the shots
// show the same tags Lister itself sets, colours and all. Run before the scenes;
// files carry their tags with them, so every scene sees the same labels.

const projects = root + "/Projects";
const labels = [
  ["/Brand guidelines.pdf", ["Red"]],
  ["/Homepage mockup.png", ["Green"]],
  ["/Launch checklist.md", ["Yellow"]],
  ["/Team offsite.jpg", ["Purple"]],
  ["/Website Redesign", ["Blue"]],
  ["/App Icons", ["Purple"]],
  ["/Photography", ["Green"]],
];

for (const [name, tags] of labels) lister.fs.tag([projects + name], tags, "replace");
