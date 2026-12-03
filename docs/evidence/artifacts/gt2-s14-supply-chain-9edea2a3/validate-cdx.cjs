const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');

const sdk = process.argv[2];
assert.ok(sdk, 'Pass the SDK ets-loader directory.');
const modules = path.join(sdk, 'node_modules');
const Ajv = require(path.join(modules, 'ajv'));
const formats = require(path.join(modules, 'ajv-formats'));
const { fullFormats } = require(path.join(modules, 'ajv-formats/dist/formats'));
const officialSchemas = path.resolve(
  __dirname, '../../docs/evidence/artifacts/x11-native-sbom-b28ab668');
const read = (filename, directory = __dirname) =>
  JSON.parse(fs.readFileSync(path.join(directory, filename), 'utf8'));

const ajv = new Ajv({ allErrors: true, strict: false });
formats(ajv);
ajv.addFormat('iri-reference', fullFormats['uri-reference']);
ajv.addFormat('idn-email', fullFormats.email);
for (const filename of ['spdx.schema.json', 'jsf-0.82.schema.json']) {
  ajv.addSchema(read(filename, officialSchemas), 'http://cyclonedx.org/schema/' + filename);
}
const validate = ajv.compile(read('bom-1.6.schema.json', officialSchemas));
const provenance = read('native-provenance.json');
const recordId = node => node['bom-ref'];
const flatten = nodes => nodes.flatMap(node => [node, ...flatten(node.components || [])]);

for (const abi of ['arm64-v8a', 'x86_64']) {
  const filename = 'SBOM-' + abi + '.cdx.json';
  const bom = read(filename);
  assert.ok(validate(bom), ajv.errorsText(validate.errors));
  const root = bom.metadata.component;
  assert.equal(root.hashes[0].content, provenance.inputs.signedHap.sha256);
  const nodes = [root, ...flatten(bom.components)];
  const refs = new Set(nodes.map(recordId));
  const files = nodes.filter(node => node.type === 'file');
  assert.equal(refs.size, nodes.length);
  assert.equal(files.length, 8);
  for (const file of files) {
    assert.equal(file.hashes[0].content, provenance.members[recordId(file)].sha256);
  }
  const graph = new Map(bom.dependencies.map(edge => [edge.ref, edge.dependsOn]));
  assert.equal(graph.size, bom.dependencies.length);
  for (const [ref, edges] of graph) {
    assert.ok(refs.has(ref) && edges.every(target => refs.has(target)));
  }
  const elfBySoname = provenance.abis[abi].elf;
  for (const entry of Object.values(elfBySoname)) {
    const dependencies = entry.needed.map(name => elfBySoname[name]?.path ?? 'sdk:' + name);
    if (entry.soname[0] === 'libsubtitleass.so') {
      dependencies.push('sdk:llvm-static');
    }
    assert.deepEqual(graph.get(entry.path), dependencies);
  }
  console.log(filename + ' passed CycloneDX 1.6 schema, member hashes and ELF closure.');
}
