const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');

const sdkEtsLoader = process.argv[2];
assert.ok(sdkEtsLoader, 'Pass the SDK ets-loader directory.');
const modules = path.join(sdkEtsLoader, 'node_modules');
const Ajv = require(path.join(modules, 'ajv'));
const addFormats = require(path.join(modules, 'ajv-formats'));
const { fullFormats } = require(path.join(modules, 'ajv-formats/dist/formats'));
const ajv = new Ajv({ allErrors: true, strict: false });
addFormats(ajv);
ajv.addFormat('iri-reference', fullFormats['uri-reference']);
ajv.addFormat('idn-email', fullFormats.email);

const read = (filename) => JSON.parse(fs.readFileSync(path.join(__dirname, filename), 'utf8'));
const schema = (filename) => read('../x11-native-sbom-b28ab668/' + filename);
for (const filename of ['spdx.schema.json', 'jsf-0.82.schema.json']) {
  ajv.addSchema(schema(filename), 'http://cyclonedx.org/schema/' + filename);
}
const validate = ajv.compile(schema('bom-1.6.schema.json'));
const report = read('native-provenance.json');
assert.equal(report.app.debug, false);

for (const [abi, inventory] of Object.entries(report.abis)) {
  const filename = 'SBOM-' + abi + '.cdx.json';
  const bom = read(filename);
  assert.ok(validate(bom), ajv.errorsText(validate.errors));
  const root = bom.metadata.component;
  assert.equal(root.hashes[0].content, report.inputs.releaseHap.sha256);
  const collect = (components) => components.flatMap((item) => [item, ...collect(item.components || [])]);
  const nodes = [root, ...collect(bom.components)];
  const refs = new Set(nodes.map((item) => item['bom-ref']));
  assert.equal(refs.size, nodes.length);
  const edges = new Map(bom.dependencies.map((item) => [item.ref, item.dependsOn]));
  assert.equal(edges.size, bom.dependencies.length);
  for (const [ref, targets] of edges) {
    assert.ok(refs.has(ref) && targets.every((target) => refs.has(target)));
  }
  const files = nodes.filter((item) => item.type === 'file' && item['bom-ref'].startsWith('libs/'));
  assert.equal(files.length, 6);
  assert.deepEqual(files.map((item) => item.name).sort(), Object.keys(inventory.bundledFiles).sort());
  for (const file of files) {
    const record = inventory.bundledFiles[file.name];
    assert.equal(file['bom-ref'], record.path);
    assert.equal(file.hashes[0].content, record.sha256);
    const dynamicRefs = record.needed.map((name) => inventory.bundledFiles[name]?.path || 'sdk:' + name);
    const staticRefs = Object.keys(record.staticArchiveMembers || {}).sort().map((name) => 'static:' + name);
    const startupRefs = Object.keys(record.linkedSdkStartupSections || {}).sort().map((name) => 'startup:' + name);
    assert.deepEqual(edges.get(record.path), [...dynamicRefs, ...staticRefs, ...startupRefs]);
  }
  for (const [name, record] of Object.entries(inventory.staticSdkArchives)) {
    const node = nodes.find((item) => item['bom-ref'] === 'static:' + name);
    assert.equal(node?.hashes[0].content, record.sha256);
  }
  for (const [name, record] of Object.entries(inventory.linkedSdkStartupObjects)) {
    const node = nodes.find((item) => item['bom-ref'] === 'startup:' + name);
    assert.equal(node?.hashes[0].content, record.sha256);
  }
  console.log(filename + ' passed the CycloneDX 1.6 schema and native dependency checks.');
}
