// Mirrors CatalogClient.compareVersions and newestPerIdentifier.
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

function compareVersions(lhs, rhs) {
  const left = lhs.split(".").map((part) => Number.parseInt(part, 10) || 0);
  const right = rhs.split(".").map((part) => Number.parseInt(part, 10) || 0);
  const length = Math.max(left.length, right.length);
  for (let index = 0; index < length; index += 1) {
    const a = index < left.length ? left[index] : 0;
    const b = index < right.length ? right[index] : 0;
    if (a !== b) return a < b ? -1 : 1;
  }
  return 0;
}

function newestPerIdentifier(entries) {
  const best = new Map();
  for (const entry of entries) {
    const current = best.get(entry.id);
    if (!current || compareVersions(entry.version, current.version) > 0) {
      best.set(entry.id, entry);
    }
  }
  return [...best.values()].sort((a, b) => a.name.localeCompare(b.name));
}

console.log("version comparison");
check("1.0.0 < 1.0.1", compareVersions("1.0.0", "1.0.1") === -1);
check("1.10.0 > 1.9.0", compareVersions("1.10.0", "1.9.0") === 1);
check("2.0.0 > 1.99.99", compareVersions("2.0.0", "1.99.99") === 1);
check("equal versions compare 0", compareVersions("1.2.3", "1.2.3") === 0);
check("missing segment treated as zero", compareVersions("1.2", "1.2.0") === 0);
check("non numeric segment treated as zero", compareVersions("1.x.0", "1.0.0") === 0);

console.log("catalog merge");
const entries = [
  { id: "clock-face", name: "Clock Face", version: "1.0.0" },
  { id: "clock-face", name: "Clock Face", version: "1.2.0" },
  { id: "hello-sandbox", name: "Hello Sandbox", version: "1.0.0" },
  { id: "clock-face", name: "Clock Face", version: "1.1.9" }
];
const merged = newestPerIdentifier(entries);
check("one entry per id", merged.length === 2, `got ${merged.length}`);
check("newest clock kept", merged.find((e) => e.id === "clock-face").version === "1.2.0");
check("sorted by name", merged[0].id === "clock-face" && merged[1].id === "hello-sandbox");
check("empty catalog handled", newestPerIdentifier([]).length === 0);

console.log(`\n${pass} passed, ${fail} failed`);
process.exit(fail === 0 ? 0 : 1);
