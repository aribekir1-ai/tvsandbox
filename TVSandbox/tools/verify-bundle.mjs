// Mirrors BundleInstaller.validate in TVSandbox/Services/BundleInstaller.swift.
import { createHash } from "node:crypto";
import { readFileSync, readdirSync } from "node:fs";
import { join, dirname } from "node:path";
import { fileURLToPath } from "node:url";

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

const MAX_BUNDLE_BYTES = 32 * 1024 * 1024;
const MAX_FILES = 512;
const MAX_FILE_BYTES = 8 * 1024 * 1024;

function sha256Hex(buffer) {
  return createHash("sha256").update(buffer).digest("hex");
}

function isSafeRelativePath(value) {
  if (typeof value !== "string" || value.length === 0 || value.length > 200) return false;
  if (value.startsWith("/") || value.startsWith("~")) return false;
  if (value.includes("\\") || value.includes("\0") || value.includes(":")) return false;
  return value.split("/").every((segment) => segment.length > 0 && segment !== "." && segment !== "..");
}

function validate(buffer, expectedSha) {
  if (buffer.length > MAX_BUNDLE_BYTES) return { ok: false, error: "tooLarge" };
  if (expectedSha) {
    const actual = sha256Hex(buffer);
    if (actual !== expectedSha.toLowerCase()) return { ok: false, error: "checksumMismatch" };
  }

  let bundle;
  try {
    bundle = JSON.parse(buffer.toString("utf8"));
  } catch {
    return { ok: false, error: "malformed" };
  }

  if (!bundle.manifest || !Array.isArray(bundle.files)) return { ok: false, error: "malformed" };
  if (bundle.files.length > MAX_FILES) return { ok: false, error: "tooManyFiles" };

  const paths = new Set();
  for (const file of bundle.files) {
    if (!isSafeRelativePath(file.path)) return { ok: false, error: "unsafePath", path: file.path };
    if (paths.has(file.path)) return { ok: false, error: "unsafePath", path: file.path };
    paths.add(file.path);
    if (file.encoding !== "utf8" && file.encoding !== "base64") return { ok: false, error: "malformed" };
    if (file.encoding === "base64") {
      const decoded = Buffer.from(file.data, "base64");
      if (decoded.length > MAX_FILE_BYTES) return { ok: false, error: "fileTooLarge", path: file.path };
    }
  }

  if (!paths.has(bundle.manifest.entry)) return { ok: false, error: "missingEntry" };
  return { ok: true, bundle };
}

console.log("bundle validation");

const seeds = readdirSync(seedDir).filter((name) => name.endsWith(".sbx.json"));
check("seed bundles present", seeds.length >= 2, `found ${seeds.length}`);

for (const name of seeds) {
  const buffer = readFileSync(join(seedDir, name));
  const result = validate(buffer, sha256Hex(buffer));
  check(`${name} validates`, result.ok, result.error);
  if (result.ok) {
    check(`${name} entry exists in files`, result.bundle.files.some((f) => f.path === result.bundle.manifest.entry));
    check(`${name} id matches file name`, name.startsWith(result.bundle.manifest.id), `${result.bundle.manifest.id} vs ${name}`);
  }
}

const good = JSON.parse(readFileSync(join(seedDir, seeds[0]), "utf8"));
const goodBuffer = Buffer.from(JSON.stringify(good));

check("checksum mismatch detected", validate(goodBuffer, "0".repeat(64)).error === "checksumMismatch");
check("checksum match accepted", validate(goodBuffer, sha256Hex(goodBuffer)).ok);
check("missing checksum accepted", validate(goodBuffer, null).ok);
check("non json rejected", validate(Buffer.from("not json"), null).error === "malformed");

const traversal = structuredClone(good);
traversal.files.push({ path: "../escape.html", encoding: "utf8", data: "x" });
check("traversal file rejected", validate(Buffer.from(JSON.stringify(traversal)), null).error === "unsafePath");

const duplicate = structuredClone(good);
duplicate.files.push({ path: duplicate.manifest.entry, encoding: "utf8", data: "dup" });
check("duplicate path rejected", validate(Buffer.from(JSON.stringify(duplicate)), null).error === "unsafePath");

const missingEntry = structuredClone(good);
missingEntry.files = missingEntry.files.filter((f) => f.path !== missingEntry.manifest.entry);
check("missing entry rejected", validate(Buffer.from(JSON.stringify(missingEntry)), null).error === "missingEntry");

const badEncoding = structuredClone(good);
badEncoding.files[0].encoding = "utf16";
check("unknown encoding rejected", validate(Buffer.from(JSON.stringify(badEncoding)), null).error === "malformed");

console.log(`\n${pass} passed, ${fail} failed`);
process.exit(fail === 0 ? 0 : 1);
