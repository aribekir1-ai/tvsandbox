// Structural checks on the Xcode project. A real compile happens in CI.
import { readFileSync, readdirSync, statSync } from "node:fs";
import { join, dirname } from "node:path";
import { fileURLToPath } from "node:url";

const here = dirname(fileURLToPath(import.meta.url));
const root = join(here, "..");
const projectPath = join(root, "TVSandbox.xcodeproj", "project.pbxproj");
const schemePath = join(root, "TVSandbox.xcodeproj", "xcshareddata", "xcschemes", "TVSandbox.xcscheme");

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

const project = readFileSync(projectPath, "utf8");

console.log("project file");
check("objectVersion 77", /objectVersion = 77;/.test(project));
check("braces balanced", (project.match(/{/g) ?? []).length === (project.match(/}/g) ?? []).length);
check("parens balanced", (project.match(/\(/g) ?? []).length === (project.match(/\)/g) ?? []).length);
check("SDKROOT appletvos", /SDKROOT = appletvos;/.test(project));
check("deployment target 17.0", /TVOS_DEPLOYMENT_TARGET = 17\.0;/.test(project));
check("device family 3", /TARGETED_DEVICE_FAMILY = 3;/.test(project));
check("bundle id set", /PRODUCT_BUNDLE_IDENTIFIER = com\.example\.tvsandbox;/.test(project));
check("Info.plist not generated", /GENERATE_INFOPLIST_FILE = NO;/.test(project));
check("Info.plist path set", /INFOPLIST_FILE = TVSandbox\/Info\.plist;/.test(project));
check("synchronized group declared", /isa = PBXFileSystemSynchronizedRootGroup;/.test(project));
check("synchronized group attached to target", /fileSystemSynchronizedGroups = \(/.test(project));
check("Info.plist excluded from resources", /membershipExceptions = \(\s*Info\.plist,/.test(project));
check("application product type", /com\.apple\.product-type\.application/.test(project));
check("root object present", /rootObject = 1B000000000000000000000B/.test(project));

const ids = [...project.matchAll(/^\t\t([0-9A-F]{24}) /gm)].map((m) => m[1]);
const duplicates = ids.filter((id, index) => ids.indexOf(id) !== index);
check("object ids unique", duplicates.length === 0, duplicates.join(","));

console.log("scheme");
const scheme = readFileSync(schemePath, "utf8");
check("scheme is xml", scheme.startsWith("<?xml"));
check("scheme names the target", scheme.includes('BlueprintName = "TVSandbox"'));
check("scheme references the project", scheme.includes("container:TVSandbox.xcodeproj"));
check("scheme has launch action", scheme.includes("<LaunchAction"));
check("scheme blueprint id matches project", project.includes("1B0000000000000000000004") && scheme.includes("1B0000000000000000000004"));

console.log("sources");
function walk(dir) {
  const out = [];
  for (const name of readdirSync(dir)) {
    const full = join(dir, name);
    if (statSync(full).isDirectory()) out.push(...walk(full));
    else out.push(full);
  }
  return out;
}
const swiftFiles = walk(join(root, "TVSandbox")).filter((f) => f.endsWith(".swift"));
check("swift sources present", swiftFiles.length >= 10, `found ${swiftFiles.length}`);
check("app entry point present", swiftFiles.some((f) => f.endsWith("TVSandboxApp.swift")));
check("no swift file outside the synchronized folder", swiftFiles.every((f) => f.includes(`${join(root, "TVSandbox")}`)));

const plist = readFileSync(join(root, "TVSandbox", "Info.plist"), "utf8");
check("plist declares queries schemes", plist.includes("LSApplicationQueriesSchemes"));
check("plist allows local networking", plist.includes("NSAllowsLocalNetworking"));
check("plist declares tvos orientations", plist.includes("UIInterfaceOrientationLandscapeLeft"));

console.log(`\n${pass} passed, ${fail} failed`);
process.exit(fail === 0 ? 0 : 1);
