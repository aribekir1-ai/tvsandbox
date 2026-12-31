// Mirrors ManifestValidator in TVSandbox/Models/AppManifest.swift.
// Verifies the rules, not the Swift execution.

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

function isValidIdentifier(value) {
  if (typeof value !== "string" || value.length < 3 || value.length > 48) return false;
  if (!/^[a-z0-9]/.test(value)) return false;
  return /^[a-z0-9-]+$/.test(value);
}

function isValidVersion(value) {
  if (typeof value !== "string") return false;
  const parts = value.split(".");
  if (parts.length !== 3) return false;
  return parts.every((part) => part.length > 0 && /^[0-9]+$/.test(part));
}

function isSafeRelativePath(value) {
  if (typeof value !== "string" || value.length === 0 || value.length > 200) return false;
  if (value.startsWith("/") || value.startsWith("~")) return false;
  if (value.includes("\\") || value.includes("\0") || value.includes(":")) return false;
  const segments = value.split("/");
  if (segments.length === 0) return false;
  return segments.every((segment) => segment.length > 0 && segment !== "." && segment !== "..");
}

const API_VERSION = 1;

function validate(manifest) {
  const errors = [];
  if (!isValidIdentifier(manifest.id)) errors.push("badIdentifier");
  const name = (manifest.name ?? "").trim();
  if (name.length === 0 || name.length > 64) errors.push("badName");
  if (!isValidVersion(manifest.version)) errors.push("badVersion");
  if (!isSafeRelativePath(manifest.entry) || !manifest.entry.toLowerCase().endsWith(".html")) errors.push("badEntry");
  const seen = new Set();
  for (const permission of manifest.permissions ?? []) {
    if (seen.has(permission)) errors.push("duplicatePermission");
    seen.add(permission);
  }
  if (manifest.minRuntime < 1 || manifest.minRuntime > API_VERSION) errors.push("runtimeTooNew");
  return errors;
}

const good = {
  id: "hello-sandbox",
  name: "Hello Sandbox",
  version: "1.0.0",
  entry: "index.html",
  permissions: ["storage"],
  minRuntime: 1,
  summary: "ok"
};

console.log("manifest validation");
check("valid manifest has no errors", validate(good).length === 0, JSON.stringify(validate(good)));
check("uppercase id rejected", validate({ ...good, id: "Hello" }).includes("badIdentifier"));
check("id with underscore rejected", validate({ ...good, id: "hello_sandbox" }).includes("badIdentifier"));
check("id starting with hyphen rejected", validate({ ...good, id: "-hello" }).includes("badIdentifier"));
check("two character id rejected", validate({ ...good, id: "ab" }).includes("badIdentifier"));
check("49 character id rejected", validate({ ...good, id: "a".repeat(49) }).includes("badIdentifier"));
check("empty name rejected", validate({ ...good, name: "   " }).includes("badName"));
check("65 character name rejected", validate({ ...good, name: "n".repeat(65) }).includes("badName"));
check("two part version rejected", validate({ ...good, version: "1.0" }).includes("badVersion"));
check("non numeric version rejected", validate({ ...good, version: "1.0.x" }).includes("badVersion"));
check("absolute entry rejected", validate({ ...good, entry: "/index.html" }).includes("badEntry"));
check("traversal entry rejected", validate({ ...good, entry: "../index.html" }).includes("badEntry"));
check("non html entry rejected", validate({ ...good, entry: "index.js" }).includes("badEntry"));
check("duplicate permission rejected", validate({ ...good, permissions: ["storage", "storage"] }).includes("duplicatePermission"));
check("future runtime rejected", validate({ ...good, minRuntime: 2 }).includes("runtimeTooNew"));
check("zero runtime rejected", validate({ ...good, minRuntime: 0 }).includes("runtimeTooNew"));
check("no permissions accepted", validate({ ...good, permissions: [] }).length === 0);

console.log("path safety");
check("plain file safe", isSafeRelativePath("index.html"));
check("nested file safe", isSafeRelativePath("assets/css/app.css"));
check("dot dot rejected", !isSafeRelativePath("a/../b"));
check("leading dot dot rejected", !isSafeRelativePath("../etc/passwd"));
check("absolute rejected", !isSafeRelativePath("/etc/passwd"));
check("backslash rejected", !isSafeRelativePath("a\\b"));
check("empty segment rejected", !isSafeRelativePath("a//b"));
check("trailing slash rejected", !isSafeRelativePath("a/"));
check("single dot rejected", !isSafeRelativePath("./a"));
check("drive letter rejected", !isSafeRelativePath("C:/windows"));
check("tilde rejected", !isSafeRelativePath("~/secret"));
check("empty rejected", !isSafeRelativePath(""));

console.log(`\n${pass} passed, ${fail} failed`);
process.exit(fail === 0 ? 0 : 1);
