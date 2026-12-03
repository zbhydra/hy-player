
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');

const sdk = process.argv[2];
assert.ok(sdk, 'Pass the SDK ets-loader path.');
const Ajv = require(path.join(sdk, 'node_modules/ajv'));
const formats = require(path.join(sdk, 'node_modules/ajv-formats'));
const { fullFormats } = require(path.join(sdk, 'node_modules/ajv-formats/dist/formats'));
const ajv = new Ajv({ allErrors: true, strict: false });
formats(ajv);
// This inventory uses ASCII references, which can be checked with URI formats.
ajv.addFormat('iri-reference', fullFormats['uri-reference']);
ajv.addFormat('idn-email', fullFormats.email);
const read = (filename) => JSON.parse(fs.readFileSync(path.join(__dirname, filename), 'utf8'));
for (const filename of ['spdx.schema.json', 'jsf-0.82.schema.json']) {
  const schema = read(filename);
  ajv.addSchema(schema, 'http://cyclonedx.org/schema/' + filename);
}
const validate = ajv.compile(read('bom-1.6.schema.json'));
const report = read('native-provenance.json');
const { signedHap } = report.inputs;
for (const abi of ['arm64-v8a', 'x86_64']) {
  const filename = 'SBOM-' + abi + '.cdx.json';
  const bom = read(filename);
  assert.ok(validate(bom), ajv.errorsText(validate.errors));
  const root = bom.metadata.component;
  assert.equal(root.hashes[0].content, signedHap.sha256);
  const nodes = [root];
  function visit(components) {
    for (const component of components) {
      nodes.push(component);
      visit(component.components || []);
    }
  }
  visit(bom.components);
  const refs = new Set(nodes.map((node) => node['bom-ref']));
  assert.equal(refs.size, nodes.length);
  const records = report.abis[abi];
  const packaged = nodes.filter((node) => node.type === 'file');
  assert.equal(packaged.length, 6);
  const graph = new Map(bom.dependencies.map((edge) => [edge.ref, edge.dependsOn]));
  assert.equal(graph.size, bom.dependencies.length);
  for (const [ref, edges] of graph) {
    assert.ok(refs.has(ref));
    assert.ok(edges.every((edge) => refs.has(edge)));
  }
  for (const file of packaged) {
    const stored = records.bundledFiles[file.name];
    assert.equal(file['bom-ref'], stored.path);
    assert.equal(file.hashes[0].content, stored.sha256);
    assert.deepEqual(graph.get(file['bom-ref']), stored.needed.map((dep) =>
      records.bundledFiles[dep]?.path || 'sdk:' + dep));
  }
  console.log(filename + ' passed CycloneDX 1.6 JSON schema and ELF dependency checks.');
}
