/// The public scripting API, built in JavaScript on top of `__native`.
///
/// Keep this in step with `docs/scripting.md`.
enum ScriptPrelude {
    static let source = #"""
(function (native) {
  "use strict";

  const paths = files => (Array.isArray(files) ? files : [files])
    .filter(f => f != null)
    .map(f => typeof f === "string" ? f : String(f.path));
  const pathOf = target => target && typeof target === "object" ? String(target.path) : String(target);
  const item = info => Object.freeze(info);

  class Pane {
    constructor(index) { this.index = index; Object.freeze(this); }
    get side() { return this.index === 0 ? "left" : "right"; }
    get path() { return native.path(this.index); }
    get isActive() { return native.activeIndex() === this.index; }
    get items() { return native.items(this.index, false).map(item); }
    get selection() { return native.items(this.index, true).map(item); }
    set selection(files) { native.select(this.index, paths(files)); }
    get view() { return native.view(this.index, null); }
    set view(mode) { native.view(this.index, String(mode)); }
    get filter() { return native.filter(this.index, null); }
    set filter(text) { native.filter(this.index, String(text ?? "")); }
    get sort() { return Object.freeze(native.sort(this.index, null, null, null)); }
    set sort(order) {
      const { key, ascending, foldersFirst } = typeof order === "string" ? { key: order } : (order ?? {});
      native.sort(this.index, key == null ? null : String(key),
                  ascending == null ? null : !!ascending, foldersFirst == null ? null : !!foldersFirst);
    }
    get statusBar() { return native.statusBar(this.index, null); }
    set statusBar(shown) { native.statusBar(this.index, !!shown); }
    // Details view columns in order, by id: built-in ("size", "modified", …) or "script.<id>".
    get columns() { return Object.freeze(native.columns(this.index, null)); }
    set columns(ids) { native.columns(this.index, (Array.isArray(ids) ? ids : [ids]).map(String)); }

    select(files) { this.selection = files; return this.selection; }
    selectWhere(test) { return this.select(this.items.filter(test)); }
    selectAll() { native.selection(this.index, "all"); }
    selectNone() { native.selection(this.index, "none"); }
    invertSelection() { native.selection(this.index, "invert"); }
    // Wildcards (*.jpg) or, with { regexp: true }, a regular expression; adds to the selection.
    selectPattern(pattern, options = {}) {
      native.selectPattern(this.index, String(pattern), {
        regexp: !!options.regexp, caseSensitive: !!options.caseSensitive,
        deselect: !!options.deselect, only: options.only == null ? "" : String(options.only) });
      return this.selection;
    }
    get grouping() { const g = native.group(this.index, false, null, true, null); return g ? Object.freeze(g) : null; }
    set grouping(group) {
      if (group == null || group === false) { native.group(this.index, true, null, true, null); return; }
      const { key, ascending, foldersOwnGroup } = typeof group === "string" ? { key: group } : group;
      native.group(this.index, true, String(key), ascending !== false,
                   foldersOwnGroup == null ? null : !!foldersOwnGroup);
    }
    collapseGroups(collapse = true) { native.collapseGroups(this.index, !!collapse); }
    activate() { native.step(this.index, "activate"); return this; }

    go(path, options = {}) {
      const placement = options.newWindow ? "window" : options.newTab ? "tab" : "pane";
      native.go(this.index, String(path), placement);
      return options.newWindow ? Promise.resolve(this) : this.loaded();
    }
    up() { native.step(this.index, "up"); return this.loaded(); }
    back() { native.step(this.index, "back"); return this.loaded(); }
    forward() { native.step(this.index, "forward"); return this.loaded(); }
    refresh() { native.step(this.index, "refresh"); return this.loaded(); }
    loaded() { return native.whenLoaded(this.index).then(() => this); }
    toString() { return `[Pane ${this.side} ${this.path}]`; }
    toJSON() {
      return { side: this.side, path: this.path, isActive: this.isActive, view: this.view,
               filter: this.filter, items: native.items(this.index, false).length,
               selected: native.items(this.index, true).length };
    }
  }

  const panes = Object.freeze([new Pane(0), new Pane(1)]);

  const operate = (kind, files, to, options = {}) =>
    native.operate(kind, paths(files), to == null ? "" : pathOf(to), String(options.onConflict ?? "ask"));

  const format = value => {
    if (typeof value === "string") return value;
    if (value instanceof Error) return `${value.name}: ${value.message}`;
    try { return JSON.stringify(value) ?? String(value); } catch (_) { return String(value); }
  };
  const log = (...values) => native.log(values.map(format).join(" "));

  const eventNames = ["navigate", "selectionChange", "activate", "fileOperation"];
  const listeners = new Map(eventNames.map(name => [name, []]));
  const syncListening = () => native.events(dispatch, eventNames.filter(name => listeners.get(name).length > 0));
  const report = (name, error) => log(`${name} listener failed: ${format(error)}`);
  function dispatch(name, payload) {
    const event = Object.freeze(Object.assign({ type: name }, payload,
      typeof payload.pane === "number" ? { pane: panes[payload.pane] } : {}));
    for (const listener of listeners.get(name).slice()) {
      try {
        const result = listener(event);
        if (result && typeof result.then === "function") result.then(null, error => report(name, error));
      } catch (error) { report(name, error); }
    }
  }
  const off = (name, listener) => {
    const list = listeners.get(name);
    if (!list) return;
    const at = list.indexOf(listener);
    if (at >= 0) { list.splice(at, 1); syncListening(); }
  };
  const on = (name, listener) => {
    if (!listeners.has(name)) throw new TypeError(`unknown event ${name}; events are ${eventNames.join(", ")}`);
    if (typeof listener !== "function") throw new TypeError("a listener must be a function");
    listeners.get(name).push(listener);
    syncListening();
    return () => off(name, listener);
  };

  const execArguments = (args, options) => {
    if (!Array.isArray(args) || args.length === 0) throw new TypeError("exec takes an array: [program, ...arguments]");
    const opts = Object.assign({}, options);
    if (opts.input !== undefined && opts.input !== null) opts.input = String(opts.input);
    return [args.map(String), opts];
  };
  const checked = (argv, opts, result) => {
    const out = Object.freeze(Object.assign({ args: argv }, result));
    if (opts.check && !out.ok) {
      const why = out.timedOut ? "timed out" : out.signal !== null ? `was killed by signal ${out.signal}` : `exited with code ${out.code}`;
      const error = new Error(`${argv[0]} ${why}${out.stderr ? ": " + out.stderr.trim() : ""}`);
      error.result = out;
      throw error;
    }
    return out;
  };

  const lister = Object.freeze({
    version: 1,
    get panes() { return panes; },
    get activePane() { return panes[native.activeIndex()]; },
    get otherPane() { return panes[1 - native.activeIndex()]; },
    get isDual() { return native.isDual(); },
    set isDual(on) { native.windowState("dual", !!on); },
    get showsTree() { return native.windowState("tree", null); },
    set showsTree(on) { native.windowState("tree", !!on); },
    get showsHidden() { return native.windowState("hidden", null); },
    set showsHidden(on) { native.windowState("hidden", !!on); },

    fs: Object.freeze({
      copy: (files, to, options) => operate("copy", files, to, options),
      move: (files, to, options) => operate("move", files, to, options),
      link: (files, to) => operate("symlink", files, to, { onConflict: "keepBoth" }),
      trash: files => operate("trash", files, null),
      // Files must be shown in the active pane. Resolves once the pane has reloaded.
      rename: (files, options = {}) =>
        native.rename(paths(files), Object.assign({}, options))
          .then(report => lister.activePane.loaded().then(() => report)),
      setAttributes: (files, options = {}) =>
        native.setAttributes(paths(files), Object.assign({}, options))
          .then(result => lister.activePane.loaded().then(() => result)),
      // mode: "replace" (default) | "add" | "toggle"; returns paths that failed.
      tag: (files, names, mode = "replace") =>
        native.tag(paths(files), (Array.isArray(names) ? names : [names]).map(String), String(mode)),
      // Synchronous; relative paths start at the active pane's folder.
      exists: path => native.file("exists", String(path), {}),
      stat: path => native.file("stat", String(path), {}),
      list: (path = ".", options = {}) => native.file("list", String(path), { hidden: !!options.hidden }),
      readText: path => native.file("readText", String(path), {}),
      // Refuses to replace an existing file unless `overwrite` or `append` is set.
      writeText: (path, text, options = {}) =>
        native.file("writeText", String(path), { text: String(text), overwrite: !!options.overwrite, append: !!options.append }),
      mkdir: (path, options = {}) => native.file("mkdir", String(path), { recursive: options.recursive !== false }),
    }),

    ui: Object.freeze({
      alert: (message, detail) => native.alert(String(message), detail == null ? null : String(detail)),
      confirm: (message, detail) => native.confirm(String(message), detail == null ? null : String(detail)),
      prompt: (message, initial) => native.prompt(String(message), initial == null ? null : String(initial)),
      // A message that fades after `timeout` ms (default 2000, kept within 500–10000).
      toast: (text, timeout) => { native.toast(format(text), Number(timeout) || 0); },
      get clipboard() { return native.clipboard(null); },
      set clipboard(text) { native.clipboard(String(text)); },
    }),

    opus: text => native.opus(String(text)),
    commands: Object.freeze({
      register(command) {
        const { id, title, run } = command ?? {};
        if (typeof id !== "string" || !/^[A-Za-z0-9._-]+$/.test(id)) throw new TypeError("a command needs an id of letters, digits, '.', '_' or '-'");
        if (typeof run !== "function") throw new TypeError(`command ${id} needs a run function`);
        if (!native.register(id, String(title ?? id), run)) throw new Error("only scripts in the Scripts folder can register commands");
      },
    }),
    columns: Object.freeze({
      // value(item) returns text, a number, a Date, null or a promise of one.
      add(column) {
        const { id, title, value, width, align } = column ?? {};
        if (typeof id !== "string" || !/^[A-Za-z0-9._-]+$/.test(id)) throw new TypeError("a column needs an id of letters, digits, '.', '_' or '-'");
        if (typeof value !== "function") throw new TypeError(`column ${id} needs a value function`);
        const text = v => v == null ? "" : v instanceof Date ? v.toLocaleString() : typeof v === "object" ? format(v) : String(v);
        const call = info => {
          const result = value(item(info));
          return result && typeof result.then === "function" ? result.then(text) : text(result);
        };
        if (!native.addColumn(id, String(title ?? id), Number(width) || 100, String(align ?? "left"), call)) {
          throw new Error("only scripts in the Scripts folder can add columns");
        }
      },
    }),
    wait: milliseconds => native.wait(Number(milliseconds) || 0),
    exec: (args, options) => {
      const [argv, opts] = execArguments(args, options);
      return native.exec(argv, opts, false)
        .then(result => checked(argv, opts, result), message => { throw new Error(message); });
    },
    execSync: (args, options) => {
      const [argv, opts] = execArguments(args, options);
      return checked(argv, opts, native.exec(argv, opts, true));
    },
    // Read on request only, so printing `lister` never shows the environment.
    get env() { return Object.freeze(Object.assign({}, native.env)); },
    log,
    on,
    off,
    toast: (text, timeout) => lister.ui.toast(text, timeout),
    // What the console shows for `lister`: a summary, not every file and setting.
    toJSON() {
      return { version: 1, isDual: native.isDual(), activePane: panes[native.activeIndex()],
               otherPane: panes[1 - native.activeIndex()],
               api: ["panes", "activePane", "otherPane", "fs", "ui", "commands", "columns", "opus", "wait", "exec", "execSync", "env", "log", "toast", "on", "off"] };
    },
  });

  Object.defineProperty(globalThis, "lister", { value: lister, enumerable: true });
  globalThis.console = Object.freeze({ log, info: log, warn: log, error: log });
  try { delete globalThis.__native; } catch (_) {}
})(__native);
"""#
}
