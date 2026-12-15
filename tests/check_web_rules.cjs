const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const vm = require("node:vm");

const root = path.resolve(__dirname, "..");
const read = (relativePath) => fs.readFileSync(path.join(root, relativePath), "utf8");
const catalog = JSON.parse(read("secret-guard/rules.json"));
const manifest = JSON.parse(read("slack-extension/manifest.json"));
const scripts = manifest.content_scripts[0].js;
const scannerIndex = scripts.indexOf("scan.js");
assert.ok(scannerIndex > 0 && scripts.slice(0, scannerIndex).includes("rules.generated.js"));
const source = scripts.slice(0, scannerIndex + 1)
  .map((file) => read(path.join("slack-extension", file))).join("\n");
const findIDs = vm.runInNewContext(source + "\n(text) => matchingSensitiveRules([text]).map(({id}) => id)");
let cases = 0;

for (const rule of catalog.rules) {
  for (const [expectation, samples] of Object.entries(rule.examples)) {
    samples.forEach((text, index) => {
      assert.equal(findIDs(text).includes(rule.id), expectation === "match",
        `${rule.id}: ${expectation} example ${index + 1}`);
      cases++;
    });
  }
}
catalog.regression.forEach(({text, ids}, index) => {
  assert.deepEqual(Array.from(findIDs(text)), ids, `Regression ${index + 1}`);
  cases++;
});
console.log(`Slack Web: ${catalog.rules.length} rules, ${cases} checks passed`);
