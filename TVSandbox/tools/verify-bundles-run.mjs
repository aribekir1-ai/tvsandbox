// Executes each seed bundle's entry script in a VM context with a sandbox stub and
// checks that render() returns a tree the native renderer can draw.
import { readFileSync, readdirSync } from "node:fs";
import { join, dirname } from "node:path";
import { fileURLToPath } from "node:url";
import { createContext, runInContext } from "node:vm";

const here = dirname(fileURLToPath(import.meta.url));
const seedDir = join(here, "..", "..", "SandboxServer", "seed");

let pass = 0;
let fail = 0;

function check(name, condition, detail) {
  if (condition) {
    pass += 1;
    console.log(`  ok   ${name}`);
  } else {
    fail += 1;
    console.log(`  FAIL ${name}${detail ? ` — ${detail}` : ""}`);
  }
}

const NODE_TYPES = new Set(["vstack", "hstack", "text", "button", "spacer", "image", "scroll", "box", "grid", "progress"]);

function makeSandbox(grants) {
  const store = new Map();
  return {
    hasPermission: (name) => grants.includes(name),
    storageGet: (key) => (grants.includes("storage") ? store.get(key) ?? "" : ""),
    storageSet: (key, value) => {
      if (!grants.includes("storage")) return false;
      store.set(key, String(value));
      return true;
    },
    storageRemove: (key) => store.delete(key),
    storageKeys: () => [...store.keys()].join(","),
    netFetch: (_url, callback) => callback(null, "network permission not granted or url rejected"),
    log: () => {},
    exit: () => {}
  };
}

function walk(node, problems, depth = 0) {
  if (depth > 12) {
    problems.push("tree deeper than 12 levels");
    return;
  }
  if (!node || typeof node !== "object") {
    problems.push("node is not an object");
    return;
  }
  if (!NODE_TYPES.has(node.type)) problems.push(`unknown node type ${node.type}`);
  if (node.type === "button" && typeof node.id !== "string") problems.push("button without an id");
  if (node.type === "text" && typeof node.text !== "string") problems.push("text node without text");
  if (node.type === "progress" && (typeof node.value !== "number" || node.value < 0 || node.value > 1)) problems.push(`progress value out of range: ${node.value}`);
  if (node.type === "grid" && (!Number.isInteger(node.columns) || node.columns < 1 || node.columns > 8)) problems.push(`grid columns out of range: ${node.columns}`);
  if (node.color !== undefined && !/^#[0-9a-fA-F]{6}$/.test(node.color)) problems.push(`bad color ${node.color}`);
  for (const child of node.children ?? []) walk(child, problems, depth + 1);
}

console.log("bundle execution");

const seeds = readdirSync(seedDir).filter((name) => name.endsWith(".sbx.json"));
check("seed bundles present", seeds.length >= 2, `found ${seeds.length}`);

for (const name of seeds) {
  const bundle = JSON.parse(readFileSync(join(seedDir, name), "utf8"));
  const entry = bundle.files.find((file) => file.path === bundle.manifest.entry);
  check(`${name} entry file present`, Boolean(entry), bundle.manifest.entry);

  if (!entry) continue;

  const context = createContext({ sandbox: makeSandbox(bundle.manifest.permissions), console });

  // Mirrors the loadWasm() prelude JSRuntime injects, so a bundle that needs a
  // compiled module can run here too.
  const wasmFiles = bundle.files.filter((file) => file.path.toLowerCase().endsWith(".wasm"));
  const wasmBytes = {};
  for (const file of wasmFiles) {
    wasmBytes[file.path] = [...Buffer.from(file.data, "base64")];
  }
  context.__wasmBytes = wasmBytes;
  runInContext(
    `function loadWasm(name) {
       var bytes = __wasmBytes[name];
       if (!bytes) { throw new Error("wasm module not found: " + name); }
       var module = new WebAssembly.Module(new Uint8Array(bytes));
       return new WebAssembly.Instance(module, {}).exports;
     }`,
    context
  );

  for (const file of wasmFiles) {
    const bytes = Buffer.from(file.data, "base64");
    check(`${name} ${file.path} is valid wasm`, WebAssembly.validate(bytes), `${bytes.length} bytes`);
  }
  let threw = null;
  try {
    runInContext(entry.data, context, { filename: bundle.manifest.entry, timeout: 2000 });
  } catch (error) {
    threw = error;
  }
  check(`${name} entry evaluates`, threw === null, threw?.message);

  if (threw) continue;

  check(`${name} defines render`, typeof context.render === "function");
  check(`${name} defines handle`, typeof context.handle === "function");

  let tree = null;
  try {
    tree = context.render();
  } catch (error) {
    check(`${name} render runs`, false, error.message);
    continue;
  }
  check(`${name} render returns an object`, tree !== null && typeof tree === "object");

  const problems = [];
  walk(tree, problems);
  check(`${name} tree is renderable`, problems.length === 0, problems.join("; "));

  const json = JSON.stringify(tree);
  check(`${name} tree survives JSON round trip`, JSON.parse(json).type === tree.type);

  const buttons = [];
  (function collect(node) {
    if (node.type === "button") buttons.push(node.id);
    for (const child of node.children ?? []) collect(child);
  })(tree);

  for (const id of buttons) {
    let handled = null;
    try {
      context.handle(id);
      handled = true;
    } catch (error) {
      handled = error.message;
    }
    check(`${name} handle("${id}") runs`, handled === true, handled);
  }
}

console.log(`\n${pass} passed, ${fail} failed`);
process.exit(fail === 0 ? 0 : 1);
