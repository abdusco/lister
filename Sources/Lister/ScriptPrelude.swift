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
  // A native promise rejects with a message; scripts get an Error.
  const later = promise => promise.then(null, message => { throw new Error(message); });

  // Lexical POSIX path helpers. They never touch the disk; `resolve` is the
  // exception and uses Lister's own ~ and relative-path rules.
  function normalizePath(value) {
    const text = String(value ?? "");
    if (text === "") return ".";
    const absolute = text.startsWith("/");
    const home = !absolute && (text === "~" || text.startsWith("~/"));
    const out = [];
    for (const part of text.split("/")) {
      if (part === "" || part === ".") continue;
      if (part === "..") {
        if (out.length > 0 && out[out.length - 1] !== "..") out.pop();
        else if (!absolute && !home) out.push("..");
      } else out.push(part);
    }
    const joined = out.join("/");
    if (home) return joined ? `~/${joined}` : "~";
    return absolute ? `/${joined}` : joined || ".";
  }
  function joinPath(...parts) {
    const text = parts.filter(part => part != null && String(part) !== "").map(String).join("/");
    return normalizePath(text || ".");
  }
  function dirnamePath(value) {
    const raw = String(value ?? "");
    const text = raw.replace(/\/+$/, "");
    if (text === "") return raw.startsWith("/") ? "/" : ".";
    const at = text.lastIndexOf("/");
    return at < 0 ? "." : at === 0 ? "/" : text.slice(0, at);
  }
  function basenamePath(value, suffix) {
    const text = String(value ?? "").replace(/\/+$/, "");
    if (text === "") return "";
    const name = text.slice(text.lastIndexOf("/") + 1);
    if (suffix == null || suffix === "") return name;
    const tail = String(suffix);
    return name.length > tail.length && name.endsWith(tail) ? name.slice(0, -tail.length) : name;
  }
  function extensionPath(value) {
    const name = basenamePath(value);
    const at = name.lastIndexOf(".");
    return at > 0 && at < name.length - 1 ? name.slice(at + 1) : "";
  }
  function relativePath(from, to) {
    const aText = normalizePath(from);
    const bText = normalizePath(to);
    const root = text => text.startsWith("/") ? "/" : text === "~" || text.startsWith("~/") ? "~" : "";
    if (root(aText) !== root(bText)) return bText;
    const parts = text => text.split("/").filter(part => part !== "" && part !== "." && part !== "~");
    const a = parts(aText), b = parts(bText);
    let i = 0;
    while (i < a.length && i < b.length && a[i] === b[i]) i++;
    return [...Array(a.length - i).fill(".."), ...b.slice(i)].join("/") || ".";
  }
  function isInsidePath(parent, child, options = {}) {
    let a = normalizePath(parent).replace(/\/+$/, "");
    const b = normalizePath(child).replace(/\/+$/, "");
    if (a === "") a = "/";
    if (a === b) return options.includeSelf === true;
    if (a === "/") return b.startsWith("/");
    if (a === ".") return b !== ".." && !b.startsWith("../") && !b.startsWith("/");
    return b.startsWith(`${a}/`);
  }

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
    // The folder tabs in strip order. A pane that is hidden (single-pane mode) has none.
    get tabs() {
      const { paths, selected } = native.tabs(this.index);
      return Object.freeze(paths.map((path, index) => Object.freeze({ index, path, isActive: index === selected })));
    }
    // Opens a tab on `path` (the current folder by default), shows it and makes this pane the source.
    openTab(path) { return this.go(path == null ? this.path : path, { newTab: true }); }
    // Shows a tab and makes this pane the source. Throws a RangeError for a tab that doesn't exist.
    activateTab(index) {
      if (!native.activateTab(this.index, Number(index))) throw new RangeError(`no tab ${index} in the ${this.side} pane`);
      return this.loaded();
    }
    // Closes a tab (the shown one by default); false for a locked tab and for the only tab of the
    // only pane. Closing a pane's last tab closes the pane, as the tab's close button does.
    closeTab(index) {
      const { paths, selected } = native.tabs(this.index);
      const tab = index == null ? selected : Number(index);
      if (!Number.isInteger(tab) || tab < 0 || tab >= paths.length) throw new RangeError(`no tab ${index} in the ${this.side} pane`);
      return native.closeTab(this.index, tab);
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

  const eventNames = ["navigate", "selectionChange", "activate", "fileOperation", "beforeFileOperation",
                      "tabOpen", "tabClose", "focusChange", "appStart", "volumeMount",
                      "volumeUnmount"];
  const listeners = new Map(eventNames.map(name => [name, []]));
  const syncListening = () => native.events(dispatch, eventNames.filter(name => listeners.get(name).length > 0));
  const report = (name, error) => log(`${name} listener failed: ${format(error)}`);
  // Listeners answer in turn: false cancels, an object changes sources,
  // destination or onConflict for the listeners after it and for the operation.
  function beforeFileOperation(payload) {
    const current = Object.assign({}, payload);
    let changed = false;
    for (const listener of listeners.get("beforeFileOperation").slice()) {
      try {
        const answer = listener(Object.freeze(Object.assign({ type: "beforeFileOperation" }, current,
          { sources: Object.freeze(current.sources.slice()) })));
        if (answer === false) return { cancel: true };
        if (answer && typeof answer.then === "function") {
          report("beforeFileOperation", new Error("listeners must answer synchronously; the promise was ignored"));
        } else if (answer && typeof answer === "object") {
          if (answer.cancel === true) return { cancel: true };
          if (answer.sources !== undefined) { current.sources = paths(answer.sources); changed = true; }
          if (answer.destination !== undefined) { current.destination = pathOf(answer.destination); changed = true; }
          if (answer.onConflict !== undefined) { current.onConflict = String(answer.onConflict); changed = true; }
        }
      } catch (error) { report("beforeFileOperation", error); }
    }
    return changed ? current : undefined;
  }
  function dispatch(name, payload) {
    if (name === "beforeFileOperation") return beforeFileOperation(payload);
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

    // UTF-8 between strings and bytes; invalid bytes decode to U+FFFD.
    text: Object.freeze({
      encodeUtf8: value => native.encodeUtf8(String(value)),
      decodeUtf8: bytes => {
        if (!ArrayBuffer.isView(bytes) && !(bytes instanceof ArrayBuffer)) {
          throw new TypeError("decodeUtf8 takes a Uint8Array or an ArrayBuffer");
        }
        return native.utf8(bytes);
      },
    }),

    // Paths as text: no folder is read and symbolic links are not followed.
    // resolve is the exception: it expands ~ and uses the active pane's folder.
    path: Object.freeze({
      join: (...parts) => joinPath(...parts),
      normalize: value => normalizePath(value),
      dirname: value => dirnamePath(value),
      basename: (value, suffix) => basenamePath(value, suffix),
      extension: value => extensionPath(value),
      isAbsolute: value => String(value ?? "").startsWith("/"),
      resolve: (value, base) => native.resolvePath(String(value), base == null ? null : String(base)),
      relative: (from, to) => relativePath(from, to),
      isInside: (parent, child, options) => isInsidePath(parent, child, options),
    }),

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
      readJSON: path => JSON.parse(native.file("readText", String(path), {})),
      writeJSON: (path, value, options = {}) =>
        native.file("writeText", String(path), { text: JSON.stringify(value, null, options.indent ?? 2) + "\n",
                                                 overwrite: !!options.overwrite, append: false }),
      // { offset, length } read part of a file, such as a header.
      readBytes: (path, options = {}) =>
        native.readBytes(String(path), Number(options.offset) || 0, options.length == null ? -1 : Math.max(0, Number(options.length) || 0)),
      writeBytes: (path, bytes, options = {}) =>
        native.writeBytes(String(path), bytes, !!options.overwrite, !!options.append),
      // The same calls as above, run in the background and returning promises, so a big
      // file, a big folder or a slow disk doesn't freeze Lister.
      promises: Object.freeze({
        exists: path => later(native.fileAsync("exists", String(path), {})),
        stat: path => later(native.fileAsync("stat", String(path), {})),
        list: (path = ".", options = {}) => later(native.fileAsync("list", String(path), { hidden: !!options.hidden })),
        readText: path => later(native.fileAsync("readText", String(path), {})),
        writeText: (path, text, options = {}) =>
          later(native.fileAsync("writeText", String(path),
                                 { text: String(text), overwrite: !!options.overwrite, append: !!options.append })),
        mkdir: (path, options = {}) => later(native.fileAsync("mkdir", String(path), { recursive: options.recursive !== false })),
        readJSON: path => later(native.fileAsync("readText", String(path), {})).then(text => JSON.parse(text)),
        writeJSON: (path, value, options = {}) =>
          later(native.fileAsync("writeText", String(path),
                                 { text: JSON.stringify(value, null, options.indent ?? 2) + "\n",
                                   overwrite: !!options.overwrite, append: false })),
        readBytes: (path, options = {}) =>
          later(native.readBytesAsync(String(path), Number(options.offset) || 0,
                                      options.length == null ? -1 : Math.max(0, Number(options.length) || 0))),
        writeBytes: (path, bytes, options = {}) =>
          later(native.writeBytesAsync(String(path), bytes, !!options.overwrite, !!options.append)),
      }),
      // Runs in the background: "sha256" (default), "sha1", "md5", "sha384", "sha512".
      // `value` is a path, or bytes as a typed array or ArrayBuffer.
      hash: (value, algorithm = "sha256") =>
        native.hash(value, String(algorithm)).then(null, message => { throw new Error(message); }),
      // Runs in the background; `filter` is applied to the results.
      walk: (path = ".", options = {}) => {
        const { filter, maxDepth, hidden, limit } = options;
        if (filter != null && typeof filter !== "function") throw new TypeError("walk's filter must be a function");
        const native_ = { hidden: !!hidden };
        if (maxDepth != null) native_.maxDepth = Number(maxDepth);
        if (limit != null) native_.limit = Number(limit);
        return native.walk(String(path), native_).then(
          list => (filter ? list.filter(info => filter(item(info))) : list).map(item),
          message => { throw new Error(message); });
      },
    }),

    ui: Object.freeze({
      alert: (message, detail) => native.alert(String(message), detail == null ? null : String(detail)),
      confirm: (message, detail) => native.confirm(String(message), detail == null ? null : String(detail)),
      prompt: (message, initial) => native.prompt(String(message), initial == null ? null : String(initial)),
      // A floating panel with a title, a bar and a status line; see ui.withProgress.
      progress: (options = {}) => {
        const opts = typeof options === "string" ? { title: options } : (options ?? {});
        const state = { title: String(opts.title ?? "Working…"), status: String(opts.status ?? ""),
                        value: Number(opts.value) || 0, total: Number(opts.total) || 0 };
        const id = native.progressOpen(state.title, opts.cancellable !== false);
        let open = true, stopped = false;
        const push = changes => {
          if (!open) return;
          Object.assign(state, changes);
          stopped = native.progressUpdate(id, state) || stopped;
        };
        push({});
        return Object.freeze({
          get title() { return state.title; }, set title(text) { push({ title: String(text) }); },
          get status() { return state.status; }, set status(text) { push({ status: String(text ?? "") }); },
          get value() { return state.value; }, set value(n) { push({ value: Number(n) || 0 }); },
          // 0 shows a bar that moves without a known end.
          get total() { return state.total; }, set total(n) { push({ total: Number(n) || 0 }); },
          update(changes = {}) {
            const next = {};
            if (changes.title !== undefined) next.title = String(changes.title);
            if (changes.status !== undefined) next.status = String(changes.status ?? "");
            if (changes.value !== undefined) next.value = Number(changes.value) || 0;
            if (changes.total !== undefined) next.total = Number(changes.total) || 0;
            push(next);
          },
          // Moves the bar on by `step` (default 1), optionally with new status text.
          advance(status, step = 1) {
            push(status === undefined ? { value: state.value + step } : { value: state.value + step, status: String(status) });
          },
          // True once the Stop button was clicked; the script decides when to stop.
          get cancelled() { push({}); return stopped; },
          get isOpen() { return open; },
          close() { if (open) { open = false; native.progressClose(id); } },
        });
      },
      // Runs `work(progress)` and closes the panel afterwards, even when it throws.
      withProgress: async (options, work) => {
        const progress = lister.ui.progress(options);
        try { return await work(progress); } finally { progress.close(); }
      },
      // A searchable list; returns the chosen entry, or null when cancelled.
      choose: (entries, options = {}) => {
        if (!Array.isArray(entries)) throw new TypeError("choose takes an array of strings or { title, detail } objects");
        const rows = entries.map(entry => entry !== null && typeof entry === "object"
          ? [String(entry.title ?? entry.name ?? ""), String(entry.detail ?? entry.path ?? "")]
          : [String(entry), ""]);
        const index = native.choose(rows, String(options.title ?? "Choose"), String(options.placeholder ?? "Search…"));
        return index == null ? null : entries[index];
      },
      // Several inputs in one dialog; returns { id: value } or null when cancelled.
      form: (fields, options = {}) => {
        if (!Array.isArray(fields) || fields.length === 0) throw new TypeError("form takes an array of fields");
        const list = fields.map(field => {
          const { id, label, type, value, options: choices, placeholder } = field ?? {};
          if (typeof id !== "string" || id === "") throw new TypeError("every form field needs an id");
          const out = { id, label: String(label ?? id), type: String(type ?? "text"), placeholder: String(placeholder ?? "") };
          if (value !== undefined && value !== null) out.value = typeof value === "boolean" || typeof value === "number" ? value : String(value);
          if (Array.isArray(choices)) out.options = choices.map(String);
          return out;
        });
        return native.form(list, String(options.title ?? ""), String(options.message ?? ""));
      },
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
    toolbar: Object.freeze({
      // Handles clicks on a button defined in Settings; returns an unsubscribe function.
      on(id, run) {
        const name = String(id ?? "");
        if (!/^[A-Za-z0-9._-]+$/.test(name)) throw new TypeError("a toolbar button needs an id of letters, digits, '.', '_' or '-'");
        if (typeof run !== "function") throw new TypeError(`toolbar button ${name} needs a run function`);
        if (!native.toolbarDefined(name)) throw new Error(`toolbar button ${name} is not defined in Settings`);
        const handler = event => run(Object.freeze(Object.assign({ type: "toolbar", id: name }, event,
          typeof event.pane === "number" ? { pane: panes[event.pane] } : {})));
        if (!native.toolbarOn(name, handler)) throw new Error("only scripts in the Scripts folder can handle toolbar buttons");
        return () => { native.toolbarOff(name); };
      },
      show(id) {
        const name = String(id ?? "");
        if (!native.toolbarShow(name)) throw new Error(`toolbar button ${name} is not defined in Settings`);
      },
      hide(id) {
        const name = String(id ?? "");
        if (!native.toolbarHide(name)) throw new Error(`toolbar button ${name} is not defined in Settings`);
      },
      isVisible(id) { return !!native.toolbarVisible(String(id ?? "")); },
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
    // A small fetch: { method, headers, body, json, timeout, check }.
    http: (url, options = {}) => {
      const headers = Object.assign({}, options.headers);
      let body = options.body;
      if (options.json !== undefined) {
        body = JSON.stringify(options.json);
        if (!Object.keys(headers).some(name => name.toLowerCase() === "content-type")) headers["Content-Type"] = "application/json";
      } else if (body != null && typeof body !== "string" && !ArrayBuffer.isView(body) && !(body instanceof ArrayBuffer)) {
        body = String(body);
      }
      const opts = { method: String(options.method ?? (body != null ? "POST" : "GET")), headers,
                     timeout: Number(options.timeout) || 30000 };
      return native.http(String(url), opts, body ?? null).then(raw => {
        const ok = raw.status >= 200 && raw.status < 300;
        const response = Object.freeze({
          status: raw.status, ok, url: raw.url, headers: Object.freeze(raw.headers),
          bytes: () => raw.body,
          text: () => native.utf8(raw.body),
          json: () => JSON.parse(native.utf8(raw.body)),
        });
        if (options.check && !ok) {
          const error = new Error(`${opts.method} ${url} answered ${raw.status}`);
          error.response = response;
          throw error;
        }
        return response;
      }, message => { throw new Error(message); });
    },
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
    // What the console shows for `lister`: a summary, not every file and setting.
    toJSON() {
      return { version: 1, isDual: native.isDual(), activePane: panes[native.activeIndex()],
               otherPane: panes[1 - native.activeIndex()],
               api: ["panes", "activePane", "otherPane", "fs", "ui", "text", "path", "commands", "columns", "opus", "wait", "http", "exec", "execSync", "env", "log", "on", "off"] };
    },
  });

  // atob/btoa: JavaScriptCore's context does not provide these, and scripts
  // need them often enough (data: URLs, API payloads) to have the Web API's
  // names. They work on binary strings, one character per byte, as in browsers.
  const base64Alphabet = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/";
  const base64Values = new Int16Array(128).fill(-1);
  for (let i = 0; i < base64Alphabet.length; i++) base64Values[base64Alphabet.charCodeAt(i)] = i;
  const invalidBase64 = message => {
    const error = new Error(message);
    error.name = "InvalidCharacterError";
    return error;
  };
  function btoa(value) {
    if (arguments.length === 0) throw new TypeError("btoa needs a string");
    const text = String(value);
    let out = "";
    for (let i = 0; i < text.length; i += 3) {
      const a = text.charCodeAt(i);
      const b = i + 1 < text.length ? text.charCodeAt(i + 1) : 0;
      const c = i + 2 < text.length ? text.charCodeAt(i + 2) : 0;
      if (a > 0xff || b > 0xff || c > 0xff) {
        throw invalidBase64("btoa: the string contains a character outside Latin-1; convert it to UTF-8 bytes first");
      }
      const n = (a << 16) | (b << 8) | c;
      out += base64Alphabet[(n >> 18) & 63] + base64Alphabet[(n >> 12) & 63] +
             (i + 1 < text.length ? base64Alphabet[(n >> 6) & 63] : "=") +
             (i + 2 < text.length ? base64Alphabet[n & 63] : "=");
    }
    return out;
  }
  function atob(value) {
    if (arguments.length === 0) throw new TypeError("atob needs a string");
    let text = String(value).replace(/[\t\n\f\r ]/g, "");
    if (text.length % 4 === 1) throw invalidBase64("atob: the string is not valid Base64");
    while (text.length % 4 !== 0) text += "=";
    let out = "";
    for (let i = 0; i < text.length; i += 4) {
      const a = text.charCodeAt(i), b = text.charCodeAt(i + 1);
      const c = text.charCodeAt(i + 2), d = text.charCodeAt(i + 3);
      const av = a < 128 ? base64Values[a] : -1;
      const bv = b < 128 ? base64Values[b] : -1;
      const cv = c === 61 ? 0 : c < 128 ? base64Values[c] : -1;
      const dv = d === 61 ? 0 : d < 128 ? base64Values[d] : -1;
      if (av < 0 || bv < 0 || cv < 0 || dv < 0 || (c === 61 && d !== 61)) {
        throw invalidBase64("atob: the string is not valid Base64");
      }
      const padding = c === 61 ? 2 : d === 61 ? 1 : 0;
      if (padding && i + 4 !== text.length) throw invalidBase64("atob: padding may only end the string");
      const n = (av << 18) | (bv << 12) | (cv << 6) | dv;
      out += String.fromCharCode((n >> 16) & 0xff);
      if (padding < 2) out += String.fromCharCode((n >> 8) & 0xff);
      if (padding < 1) out += String.fromCharCode(n & 0xff);
    }
    return out;
  }
  Object.defineProperty(globalThis, "atob", { value: atob, writable: true, configurable: true });
  Object.defineProperty(globalThis, "btoa", { value: btoa, writable: true, configurable: true });

  Object.defineProperty(globalThis, "lister", { value: lister, enumerable: true });
  globalThis.console = Object.freeze({ log, info: log, warn: log, error: log });
  try { delete globalThis.__native; } catch (_) {}
})(__native);
"""#
}
