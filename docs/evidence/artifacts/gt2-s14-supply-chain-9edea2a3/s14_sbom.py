"""Reproduce the signed S-14 probe inventory from its frozen local inputs."""

import argparse
import hashlib
import json
from pathlib import Path
import re
import subprocess
import tarfile
import tempfile
import zipfile


HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[1]
PROBE = ROOT / '.tmp/s14-ass-bitmap-app-v2-20261123'
BUILD = ROOT / '.tmp/s14-libass-20261123'
RELRO = ROOT / '.tmp/s14-libass-relro-20261123'
EXPORTS = ROOT / '.tmp/s14-libass-exports-20261123'
EVIDENCE = ROOT / 'docs/evidence/artifacts'
SIGNED_SHA = '9edea2a3f94b7af98dadc2b8d94cd0419c9f479318a7e92f272cab18888d36d4'
ABIS = {'arm64-v8a': ('AArch64', 'aarch64-linux-ohos'),
        'x86_64': ('Advanced Micro Devices X86-64', 'x86_64-linux-ohos')}
SOURCE_PINS = {
    'libass': ('libass', '0.17.5', 'libass.so.9', 'ISC'),
    'freetype': ('FreeType', '2.13.3', 'libfreetype.so.6', 'FTL'),
    'harfbuzz': ('HarfBuzz', '10.4.0', 'libharfbuzz.so.0', 'MIT'),
    'fribidi': ('FriBidi', '1.0.18', 'libfribidi.so.0', 'LGPL-2.1-or-later'),
    'dejavu': ('DejaVu Sans', '2.37', 'DejaVuSans.ttf', 'Bitstream-Vera'),
}
NOTICE_MEMBERS = {
    'libass': {'libass-COPYING.txt': 'COPYING'},
    'freetype': {'freetype-LICENSE.txt': 'LICENSE.TXT', 'freetype-FTL.txt': 'docs/FTL.TXT',
                 'freetype-BDF.txt': 'src/bdf/README', 'freetype-PCF.txt': 'src/pcf/README'},
    'harfbuzz': {'harfbuzz-COPYING.txt': 'COPYING', 'harfbuzz-MS-USE-COPYING.txt': 'src/ms-use/COPYING'},
    'fribidi': {'fribidi-COPYING.txt': 'COPYING', 'fribidi-UCD-ReadMe.txt': 'gen.tab/unidata/ReadMe.txt'},
    'dejavu': {'dejavu-LICENSE.txt': 'LICENSE'},
}
AUDITED_SOURCES = {
    'libass': ('libass/ass_outline.c', 'libass/ass_render.c', 'libass/ass_shaper.c'),
    'freetype': ('src/truetype/ttgxvar.c', 'src/cid/cidload.c'),
    'harfbuzz': ('src/hb-buffer.cc', 'src/hb-ft.cc', 'src/hb-ot-cmap-table.hh',
                 'src/hb-ucd-table.hh', 'src/hb-ot-shaper-use-table.hh'),
    'fribidi': ('lib/fribidi.c',),
}
FEATURE_OPTIONS = (
    'debug', 'buildtype', 'default_library', 'b_ndebug', 'freetype:brotli', 'freetype:bzip2',
    'freetype:png', 'freetype:zlib', 'freetype:harfbuzz', 'harfbuzz:wasm', 'harfbuzz:cairo',
    'harfbuzz:freetype', 'fribidi:bin', 'libass:fontconfig', 'libass:asm',
)
BUILD_SOURCES = {'hb-buffer.cc', 'hb-ft.cc', 'hb-ot-face.cc', 'hb-subset.cc', 'hb-wasm-shape.cc',
                 'hb-cairo.cc', 'hb-ot-shaper-use.cc', 'truetype.c', 'type1cid.c', 'ass_render.c'}
SYMBOLS = (
    'ass_read_memory', 'ass_render_frame', 'ass_outline_construct', 'FT_Get_Var_Design_Coordinates',
    'TT_Get_Var_Design', 'tt_var_load_item_variation_store', 'cid_face_init', 'cid_read_subrs',
    'hb_buffer_add_utf32', 'hb_buffer_set_message_func', 'hb_ft_get_glyph_h_advances',
    'hb_cairo_glyphs_from_buffer', 'hb_subset_preprocess', 'hb_wasm_shape',
    '_Unwind_Resume', '__cxa_throw',
)


def sha(data):
    return hashlib.sha256(data).hexdigest()


def json_file(path):
    return json.loads(path.read_text(encoding='utf-8'))


def encoded(data):
    return (json.dumps(data, indent=2, ensure_ascii=False) + '\n').encode('utf-8')


def local(path):
    return {'path': path.relative_to(ROOT).as_posix(), 'sha256': sha(path.read_bytes())}


def exportable(path, content, check):
    if check:
        assert path.read_bytes() == content, path
    else:
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_bytes(content)


def members(path):
    with zipfile.ZipFile(path) as archive:
        names = [item.filename for item in archive.infolist() if not item.is_dir()]
        assert len(names) == len(set(names)), path
        return {name: archive.read(name) for name in names}


def elf_info(path, sdk):
    llvm = sdk / 'llvm/bin'
    elf = subprocess.check_output([llvm / 'llvm-readelf.exe', '-h', '-l', '-d', '-n', '-W', path], encoding='utf-8')
    symbols = subprocess.check_output([llvm / 'llvm-nm.exe', '--defined-only', path], encoding='utf-8')
    dynamic = subprocess.check_output([llvm / 'llvm-nm.exe', '--dynamic', '--defined-only', '--format=posix', path],
                                      encoding='utf-8')
    names = {line.split()[2] for line in symbols.splitlines() if len(line.split()) >= 3}
    return {
        'machine': re.search(r'Machine:\s*(.+)', elf)[1].strip(),
        'soname': re.findall(r'\(SONAME\).*?\[(.*?)\]', elf),
        'needed': re.findall(r'\(NEEDED\).*?\[(.*?)\]', elf),
        'runpath': re.findall(r'\(RUNPATH\).*?\[(.*?)\]', elf),
        'loadAlignments': [line.split()[-1] for line in elf.splitlines() if re.match(r'^\s*LOAD\s', line)],
        'relro': 'GNU_RELRO' in elf,
        'bindNow': 'BIND_NOW' in elf or 'Flags: NOW' in elf,
        'nonExecutableStack': re.search(r'^\s*GNU_STACK\b.*\bRW\b\s+0x[0-9a-f]+\s*$', elf, re.M) is not None,
        'gnuBuildId': next(iter(re.findall(r'Build ID: ([a-f0-9]+)', elf)), None),
        'selectedDefinedSymbols': {name: any(value == name or (name in value and value.startswith('_Z'))
                                             for value in names) for name in SYMBOLS},
        'definedSdkCxxSymbols': sum(1 for name in names if name.startswith(('_ZNSt4__n1', '_ZNKSt4__n1'))),
        'definedDynamicSymbols': sorted(line.split()[0].split('@')[0] for line in dynamic.splitlines() if line),
    }


def source_inventory(payload):
    lock = json_file(EVIDENCE / 's14-libass-source-lock.json')
    pins = {row.get('subproject', 'dejavu'): row for row in lock if row.get('folder')}
    records = {}
    notices = {}
    for key, row in pins.items():
        archive_path = BUILD / 'downloads' / row['filename']
        assert sha(archive_path.read_bytes()) == row['sha256'], key
        assert archive_path.is_file()
        records[key] = {**row, 'archivePath': local(archive_path)['path'], 'matchedNoticeFiles': [],
                        'checkedSourceFiles': []}
        with tarfile.open(archive_path) as upstream:
            names = NOTICE_MEMBERS[key]
            for notice, member in names.items():
                path = 'resources/rawfile/' + ('notices/' if key != 'dejavu' else '') + notice
                upstream_bytes = upstream.extractfile(row['folder'] + '/' + member).read()
                assert upstream_bytes == payload[path], path
                records[key]['matchedNoticeFiles'].append({'path': path, 'upstreamMember': member,
                                                         'sha256': sha(upstream_bytes)})
                notices[notice] = upstream_bytes
            for member in AUDITED_SOURCES.get(key, ()):
                path = BUILD / 'subprojects' / key / member
                original = upstream.extractfile(row['folder'] + '/' + member).read()
                assert original == path.read_bytes(), path
                records[key]['checkedSourceFiles'].append(local(path))
            if key == 'dejavu':
                font = upstream.extractfile(row['folder'] + '/ttf/DejaVuSans.ttf').read()
                assert font == payload['resources/rawfile/DejaVuSans.ttf']
    unicode_name = 'unicode-data-LICENSE.txt'
    notices[unicode_name] = payload['resources/rawfile/notices/' + unicode_name]
    assert notices[unicode_name] == (BUILD / 'licenses' / unicode_name).read_bytes()
    records['unicode'] = {'name': 'Unicode Character Database', 'version': {'FriBidi': '18.0.0',
                           'HarfBuzz': '16.0.0'}, 'bundledLicenseSha256': sha(notices[unicode_name]),
                           'url': 'https://www.unicode.org/license.txt'}
    return records, notices


def config_info(abi, sdk):
    directory = BUILD / 'build' / abi
    options_path = directory / 'meson-info/intro-buildoptions.json'
    compile_path = directory / 'compile_commands.json'
    options = {row['name']: row['value'] for row in json_file(options_path)}
    options = {name: options[name] for name in FEATURE_OPTIONS}
    commands = json_file(compile_path)
    units = {src: [row['output'] for row in commands if Path(row['file']).name == src]
             for src in sorted(BUILD_SOURCES)}
    ft_options = directory / 'subprojects/freetype/ftoption.h'
    ft_modules = directory / 'subprojects/freetype/ftmodule.h'
    wrapper = PROBE / 'app/entry/.cxx/default/default/debug' / abi / 'build.ninja'
    target = ABIS[abi][1]
    llvm_libraries = [sdk / 'llvm/lib' / target / f'{name}.a' for name in ('libc++', 'libc++abi', 'libunwind')]
    builtins = sdk / 'llvm/lib/clang/15.0.4/lib' / target / 'libclang_rt.builtins.a'
    archive_inputs = {p.relative_to(sdk).as_posix(): sha(p.read_bytes()) for p in [*llvm_libraries, builtins]}
    return {
        'options': options, 'buildOptionsFile': local(options_path), 'compileCommandsFile': local(compile_path),
        'selectedCompileUnits': units, 'freeTypeOptionsFile': local(ft_options), 'freeTypeModulesFile': local(ft_modules),
        'freeTypeGxVariationEnabled': '\n#define TT_CONFIG_OPTION_GX_VAR_SUPPORT' in ft_options.read_text(),
        'freeTypeCidModule': 't1cid_driver_class' in ft_modules.read_text(),
        'freeTypeBdfPcfModules': all(s in ft_modules.read_text() for s in ('bdf_driver_class', 'pcf_driver_class')),
        'harfBuzzConfig': local(directory / 'subprojects/harfbuzz/config.h'),
        'friBidiConfig': local(directory / 'subprojects/fribidi/lib/fribidi-config.h'),
        'libassConfig': local(directory / 'subprojects/libass/config.h'),
        'wrapperNinjaFile': local(wrapper),
        'wrapperLinkFlags': [line.strip() for line in wrapper.read_text().splitlines()
                             if line.strip().startswith('LINK_FLAGS =')],
        'sdkStaticArchiveCandidates': archive_inputs,
    }


def component(kind, ref, name, *, version=None, digest=None, description=None, licenses=None, properties=None):
    row = {'type': kind, 'bom-ref': ref, 'name': name}
    if version:
        row['version'] = version
    if digest:
        row['hashes'] = [{'alg': 'SHA-256', 'content': digest}]
    if description:
        row['description'] = description
    if licenses:
        row['licenses'] = licenses
    if properties:
        row['properties'] = [{'name': name, 'value': str(value)} for name, value in properties.items()]
    return row


def identifier(value):
    return [{'license': {'id': value}}]


def make_bom(provenance, abi):
    packaged = provenance['abis'][abi]['elf']
    source_pins = provenance['sourceArchives']
    members_by_path = provenance['members']
    sdk_version = provenance['sdk']['nativeSdkVersion']
    app_version = provenance['identity']['versionName']
    package = component('application', 's14-hap', provenance['identity']['bundleName'], version=app_version,
                        digest=SIGNED_SHA, description='Standalone signed S-14 v2 debug probe',
                        properties={'hyplayer:abi': abi, 'hyplayer:scope': 'standalone-debug-probe'})
    nodes = []
    dependencies = {}
    unicode_data = {'harfbuzz': 'unicode:16.0.0', 'fribidi': 'unicode:18.0.0'}
    for key, (name, version, filename, license_id) in SOURCE_PINS.items():
        path = f'libs/{abi}/{filename}' if key != 'dejavu' else 'resources/rawfile/' + filename
        pin = source_pins[key]
        node = component('library' if key != 'dejavu' else 'data', key, name, version=version,
                         licenses=identifier(license_id), properties={'hyplayer:source-archive-sha256': pin['sha256']})
        if key == 'harfbuzz':
            node['licenses'] = [{'license': {'name': 'HarfBuzz Old MIT and bundled Microsoft USE terms'}}]
        if key == 'dejavu':
            node['licenses'] = [{'expression': 'Bitstream-Vera AND LicenseRef-DejaVu-Arev'}]
        if key == 'freetype':
            node['licenses'] = [{'expression': 'FTL AND LicenseRef-FreeType-BDF-PCF'}]
        node['externalReferences'] = [{'type': 'distribution', 'url': pin['url']}]
        node['components'] = [component('file', path, filename, digest=members_by_path[path]['sha256'])]
        nodes.append(node)
        dependencies[key] = [path, *([unicode_data[key]] if key in unicode_data else [])]
    for spec in sorted(set(unicode_data.values())):
        nodes.append(component('data', spec, 'Unicode Character Database tables', version=spec.split(':')[1],
                               licenses=identifier('Unicode-3.0'),
                               description='Generated tables compiled into the associated library'))
    wrapper_name = 'libsubtitleass.so'
    wrapper_path = f'libs/{abi}/{wrapper_name}'
    abc_path = 'ets/modules.abc'
    fixture_path = 'resources/rawfile/moving.ass'
    nodes.extend([
        component('file', wrapper_path, wrapper_name, digest=members_by_path[wrapper_path]['sha256']),
        component('file', abc_path, 'modules.abc', digest=members_by_path[abc_path]['sha256']),
        component('file', fixture_path, 'moving.ass', digest=members_by_path[fixture_path]['sha256']),
        component('platform', 'sdk:arkts', 'HarmonyOS system kits',
                  description='External AbilityKit, ArkTS, ImageKit and PerformanceAnalysisKit APIs'),
        component('library', 'sdk:llvm-static', 'OpenHarmony SDK LLVM C++ runtime', version='15.0.4',
                  licenses=[{'expression': 'Apache-2.0 WITH LLVM-exception'}],
                  description='libc++ and unwind symbols in the NAPI wrapper. Verify exact archive member origins before release.',
                  properties={'hyplayer:native-sdk-version': sdk_version, 'hyplayer:linkage': 'static'}),
    ])
    dependencies['s14-hap'] = [*SOURCE_PINS, wrapper_path, abc_path, fixture_path]
    dependencies[abc_path] = [wrapper_path, 'dejavu', fixture_path, 'sdk:arkts']
    for name in sorted({needed for data in packaged.values() for needed in data['needed']} - packaged.keys()):
        nodes.append(component('library', 'sdk:' + name, name,
                               description='Operating system dependency. Device binary version undetermined.',
                               properties={'hyplayer:build-sdk-version': sdk_version, 'hyplayer:distribution': 'external'}))
    for name, info in packaged.items():
        linked_paths = [packaged[needed]['path'] if needed in packaged else 'sdk:' + needed for needed in info['needed']]
        if name == wrapper_name:
            linked_paths.append('sdk:llvm-static')
        dependencies[info['path']] = linked_paths
    return {'$schema': 'http://cyclonedx.org/schema/bom-1.6.schema.json', 'bomFormat': 'CycloneDX',
            'specVersion': '1.6', 'version': 1, 'metadata': {'component': package}, 'components': nodes,
            'dependencies': [{'ref': ref, 'dependsOn': deps} for ref, deps in dependencies.items()]}


def audit(sdk, check):
    signed_file = PROBE / 's14-ass-probe-signed.hap'
    unsigned_file = PROBE / 's14-ass-probe-unsigned.hap'
    signed_receipt = json_file(PROBE / 'signed-package.json')
    unsigned_receipt = json_file(PROBE / 'unsigned-package.json')
    export_receipt = json_file(EVIDENCE / 's14-libass-exports-check.json')
    assert sha(signed_file.read_bytes()) == signed_receipt['signedSha256'] == SIGNED_SHA
    assert sha(unsigned_file.read_bytes()) == signed_receipt['unsignedSha256'] == unsigned_receipt['sha256']
    assert sha((PROBE / 'source.sha256').read_bytes()) == signed_receipt['sourceManifestSha256']
    assert signed_receipt['sdkVerifyApp'] and signed_receipt['sdkVerifyDebugProfile']
    for line in (PROBE / 'source.sha256').read_text().splitlines():
        digest, relative = line.split('  ', 1)
        assert sha((PROBE / 'app' / relative).read_bytes()) == digest, relative
    signed = members(signed_file)
    unsigned = members(unsigned_file)
    signature_additions = sorted(signed.keys() - unsigned.keys())
    assert signature_additions == ['.pages.info']
    assert {name: signed[name] for name in unsigned} == unsigned, 'Signing changed a preexisting member'
    module = json.loads(signed['module.json'])
    assert not module['module'].get('requestPermissions')
    sources, notices = source_inventory(signed)
    notices['sdk-llvm-NOTICE.txt'] = (sdk / 'llvm/NOTICE').read_bytes()
    sdk_package = json_file(sdk / 'oh-uni-package.json')
    assert sdk_package['version'] == module['app']['compileSdkVersion'] == '26.0.0.105'
    meson = next(row for row in json_file(EVIDENCE / 's14-libass-source-lock.json') if row['name'] == 'Meson build tool')
    meson_archive = local(BUILD / 'downloads' / meson['filename'])
    assert meson_archive['sha256'] == meson['sha256']
    report = {
        'date': '2026-11-23', 'scope': 'standalone signed S-14 v2 debug probe',
        'signatureReceipt': {'sdkAppVerified': signed_receipt['sdkVerifyApp'],
                             'sdkDebugProfileVerified': signed_receipt['sdkVerifyDebugProfile'],
                             'preexistingMembersByteIdentical': len(unsigned),
                             'addedMembers': signature_additions},
        'identity': {'bundleName': module['app']['bundleName'], 'versionName': module['app']['versionName'],
                     'versionCode': module['app']['versionCode'], 'compatibleApi': unsigned_receipt['compatibleApi'],
                     'targetApi': unsigned_receipt['targetApi'], 'permissions': []},
        'inputs': {name: local(path) for name, path in {
            'signedHap': signed_file, 'unsignedHap': unsigned_file, 'sourceManifest': PROBE / 'source.sha256',
            'signedReceipt': PROBE / 'signed-package.json', 'unsignedReceipt': PROBE / 'unsigned-package.json',
            'sourceLock': EVIDENCE / 's14-libass-source-lock.json', 'sdkBuildLog': PROBE / 'sdk-debug.log',
            'runtimeAndBuild': EVIDENCE / 's14-libass-runtime-check.json',
            'exportsCheck': EVIDENCE / 's14-libass-exports-check.json',
            'exportsManifest': EXPORTS / 'SHA256SUMS', 'mesonRecipe': BUILD / 'meson.build',
            'sourcePreparation': BUILD / 'build-probe.py', 'relroRebuild': RELRO / 'build-relro-probe.py',
            'relinkMap': EXPORTS / 'libass.exports.map', 'libraryRelinkRecipe': EXPORTS / 'relink.py',
            'probeCMake': PROBE / 'app/entry/src/main/cpp/CMakeLists.txt',
            'probeBuildProfile': PROBE / 'app/entry/build-profile.json5',
        }.items()},
        'sdk': {'nativeSdkVersion': sdk_package['version'], 'clangVersion': '15.0.4',
                'nativeNoticeSha256': sha((sdk / 'NOTICE.txt').read_bytes()),
                'llvmNoticeSha256': sha(notices['sdk-llvm-NOTICE.txt'])},
        'sourceArchives': sources,
        'nonDistributionBuildInputs': [{**meson, 'archivePath': meson_archive['path']}],
        'members': {path: {'length': len(data), 'sha256': sha(data)} for path, data in sorted(signed.items())},
        'abis': {},
    }
    for abi, (machine, _) in ABIS.items():
        elf = {}
        config = config_info(abi, sdk)
        with tempfile.TemporaryDirectory(dir=HERE) as temporary:
            for soname, receipt in unsigned_receipt['abi'][abi].items():
                name = f'libs/{abi}/{soname}'
                data = signed[name]
                assert sha(data) == receipt['sha256'], name
                if soname != 'libsubtitleass.so':
                    assert data == (EXPORTS / 'prefix' / abi / 'lib' / soname).read_bytes(), name
                temporary_file = Path(temporary) / soname
                temporary_file.write_bytes(data)
                details = elf_info(temporary_file, sdk)
                assert details['machine'] == machine and details['needed'] == receipt['needed'], name
                assert details['soname'] == [soname], name
                assert details['loadAlignments'] and set(details['loadAlignments']) == {'0x4000'}, name
                assert details['relro'] and details['bindNow'] and details['nonExecutableStack'], name
                if soname == 'libass.so.9':
                    assert sha(data) == export_receipt['abis'][abi]['restricted_libass_sha256']
                    assert details['definedDynamicSymbols'] == sorted(export_receipt['upstream']['public_symbols'])
                else:
                    details['definedDynamicSymbolCount'] = len(details.pop('definedDynamicSymbols'))
                elf[soname] = {'path': name, **report['members'][name], **details}
        report['abis'][abi] = {'elf': elf, 'configuration': config}
        exportable(HERE / f'SBOM-{abi}.cdx.json', encoded(make_bom(report, abi)), check)
    assert sorted(path for path in signed if path.startswith('libs/')) == sorted(
        detail['path'] for info in report['abis'].values() for detail in info['elf'].values())
    for name, data in notices.items():
        exportable(HERE / 'licenses' / name, data, check)
    exportable(HERE / 'native-provenance.json', encoded(report), check)
    print(f'Signed HAP {SIGNED_SHA}: {len(signed)} archive files, 10 ELFs, '
          f'{len(notices)} license copies, 51 frozen source inputs')


if __name__ == '__main__':
    parser = argparse.ArgumentParser()
    parser.add_argument('--sdk-native', required=True, type=Path)
    parser.add_argument('--check', action='store_true')
    args = parser.parse_args()
    audit(args.sdk_native, args.check)
