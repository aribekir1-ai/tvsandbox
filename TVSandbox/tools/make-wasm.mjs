// Emits a real WebAssembly module by hand (no toolchain on this machine) and packs
// it into a sandbox bundle. The module exports add(i32,i32)->i32 and fib(i32)->i32.
import { writeFileSync, mkdirSync } from "node:fs";
import { join, dirname } from "node:path";
import { fileURLToPath } from "node:url";

const here = dirname(fileURLToPath(import.meta.url));
const seedDir = join(here, "..", "..", "SandboxServer", "seed");

function leb(n) {
  const out = [];
  do {
    let byte = n & 0x7f;
    n >>>= 7;
    if (n !== 0) byte |= 0x80;
    out.push(byte);
  } while (n !== 0);
  return out;
}

function vec(items) {
  return [...leb(items.length), ...items.flat()];
}

function section(id, payload) {
  return [id, ...leb(payload.length), ...payload];
}

const I32 = 0x7f;
const FUNC = 0x60;

// type 0: (i32,i32)->i32   type 1: (i32)->i32
const types = vec([
  [FUNC, ...vec([[I32], [I32]]), ...vec([[I32]])],
  [FUNC, ...vec([[I32]]), ...vec([[I32]])]
]);

const functions = vec([[0], [1]]);

const name = (text) => [...leb(text.length), ...[...text].map((c) => c.charCodeAt(0))];
const exports = vec([
  [...name("add"), 0x00, ...leb(0)],
  [...name("fib"), 0x00, ...leb(1)]
]);

const addBody = [
  0x00, // no locals
  0x20, 0x00, // local.get 0
  0x20, 0x01, // local.get 1
  0x6a, // i32.add
  0x0b // end
];

const fibBody = [
  0x01, 0x03, I32, // one local group: three i32 (a, b, t)
  0x41, 0x00, // i32.const 0
  0x21, 0x01, // local.set 1  (a = 0)
  0x41, 0x01, // i32.const 1
  0x21, 0x02, // local.set 2  (b = 1)
  0x02, 0x40, // block (void)
  0x03, 0x40, // loop (void)
  0x20, 0x00, // local.get 0
  0x45, // i32.eqz
  0x0d, 0x01, // br_if 1
  0x20, 0x01, // local.get 1
  0x20, 0x02, // local.get 2
  0x6a, // i32.add
  0x21, 0x03, // local.set 3
  0x20, 0x02, // local.get 2
  0x21, 0x01, // local.set 1
  0x20, 0x03, // local.get 3
  0x21, 0x02, // local.set 2
  0x20, 0x00, // local.get 0
  0x41, 0x01, // i32.const 1
  0x6b, // i32.sub
  0x21, 0x00, // local.set 0
  0x0c, 0x00, // br 0
  0x0b, // end loop
  0x0b, // end block
  0x20, 0x01, // local.get 1
  0x0b // end
];

const bodies = vec([
  [...leb(addBody.length), ...addBody],
  [...leb(fibBody.length), ...fibBody]
]);

const module = Uint8Array.from([
  0x00, 0x61, 0x73, 0x6d, // \0asm
  0x01, 0x00, 0x00, 0x00, // version 1
  ...section(1, types),
  ...section(3, functions),
  ...section(7, exports),
  ...section(10, bodies)
]);

if (!WebAssembly.validate(module)) {
  console.error("generated module does not validate");
  process.exit(1);
}

const instance = new WebAssembly.Instance(new WebAssembly.Module(module), {});
const { add, fib } = instance.exports;
const checks = [
  ["add(2,3)", add(2, 3), 5],
  ["add(-1,1)", add(-1, 1), 0],
  ["fib(0)", fib(0), 0],
  ["fib(1)", fib(1), 1],
  ["fib(10)", fib(10), 55],
  ["fib(20)", fib(20), 6765]
];
let failed = 0;
for (const [label, got, want] of checks) {
  const ok = got === want;
  if (!ok) failed += 1;
  console.log(`  ${ok ? "ok  " : "FAIL"} ${label} = ${got}${ok ? "" : ` (want ${want})`}`);
}
if (failed > 0) process.exit(1);

mkdirSync(join(seedDir, "assets"), { recursive: true });
writeFileSync(join(seedDir, "assets", "calc.wasm"), module);

const bundle = {
  manifest: {
    id: "wasm-calc",
    name: "WASM Calc",
    version: "1.0.0",
    entry: "main.js",
    permissions: ["storage"],
    minRuntime: 1,
    summary: "Runs a compiled WebAssembly module inside the sandbox."
  },
  files: [
    {
      path: "main.js",
      encoding: "utf8",
      data: [
        "var calc = loadWasm('assets/calc.wasm');",
        "var state = { line: 'module loaded, exports: ' + Object.keys(calc).join(', ') };",
        "",
        "function render() {",
        "  return {",
        "    type: 'vstack',",
        "    spacing: 24,",
        "    children: [",
        "      { type: 'text', text: 'WASM Calc', size: 56, weight: 'bold' },",
        "      { type: 'text', text: 'compiled module, unsigned, interpreted in the sandbox', size: 22, color: '#8e8e93' },",
        "      { type: 'text', text: 'add(2, 3) = ' + calc.add(2, 3), size: 32 },",
        "      { type: 'text', text: 'fib(20) = ' + calc.fib(20), size: 32 },",
        "      { type: 'button', id: 'run', text: 'Run fib(25)' },",
        "      { type: 'text', text: state.line, size: 22, color: '#7ee787' }",
        "    ]",
        "  };",
        "}",
        "",
        "function handle(id) {",
        "  if (id === 'run') {",
        "    state.line = 'fib(25) = ' + calc.fib(25);",
        "    sandbox.storageSet('last', state.line);",
        "  }",
        "}",
        ""
      ].join("\n")
    },
    {
      path: "assets/calc.wasm",
      encoding: "base64",
      data: Buffer.from(module).toString("base64")
    }
  ]
};

writeFileSync(join(seedDir, "wasm-calc.sbx.json"), JSON.stringify(bundle, null, 2));
console.log(`\nmodule ${module.length} bytes, bundle written`);
