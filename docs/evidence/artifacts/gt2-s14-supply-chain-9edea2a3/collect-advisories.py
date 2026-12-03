"""Snapshot public component metadata for the S-14 probe advisory review."""

from concurrent.futures import ThreadPoolExecutor
from datetime import datetime, timezone
import argparse
import hashlib
import json
from pathlib import Path
from urllib.error import HTTPError, URLError
from urllib.parse import urlencode
from urllib.request import Request, urlopen


OUTPUT = Path(__file__).resolve().parent / 'public-metadata.json'
CVE_API = 'https://cveawg.mitre.org/api/cve/'
NVD_API = 'https://services.nvd.nist.gov/rest/json/cves/2.0'
OSV_API = 'https://api.osv.dev/v1'
COMPONENTS = {
    'libass': ('0.17.5', 'libass:libass'),
    'freetype': ('2.13.3', 'freetype:freetype'),
    'harfbuzz': ('10.4.0', 'harfbuzz:harfbuzz'),
    'fribidi': ('1.0.18', 'fribidi:fribidi'),
    'dejavu-fonts': ('2.37', None),
}
IDS = [
    'CVE-2026-95127', 'CVE-2026-61626', 'CVE-2026-61627',
    'CVE-2026-23865', 'CVE-2026-50811', 'CVE-2026-95512', 'CVE-2025-27363',
    'CVE-2026-113679', 'CVE-2026-113680', 'CVE-2026-22693', 'CVE-2024-56732',
    'CVE-2023-25193', 'CVE-2022-25308', 'CVE-2022-25309', 'CVE-2022-25310', 'CVE-2019-18397',
]


def timestamp():
    return datetime.now(timezone.utc).isoformat(timespec='seconds')


def read_record(url, method='GET', body=None):
    receipt = {'checkedAtUtc': timestamp(), 'url': url, 'method': method}
    headers = {'User-Agent': 'HyPlayer-S14-SBOM-review/1.0', 'Accept': 'application/json'}
    payload = None
    if body is not None:
        receipt['request'] = body
        headers['Content-Type'] = 'application/json'
        payload = json.dumps(body).encode('utf-8')
    try:
        request = Request(url, headers=headers, data=payload, method=method)
        with urlopen(request, timeout=12) as response:
            receipt['httpStatus'] = response.status
            raw = response.read(4 * 1024 * 1024 + 1)
            if len(raw) > 4 * 1024 * 1024:
                raise ValueError('Public metadata exceeded the 4 MiB read limit')
        receipt['responseSha256'] = hashlib.sha256(raw).hexdigest()
        return receipt, json.loads(raw)
    except HTTPError as error:
        receipt['httpStatus'] = error.code
        receipt['error'] = error.reason
    except (URLError, OSError, ValueError) as error:
        receipt['error'] = str(error)
    return receipt, None


def cve_record(identifier):
    receipt, record = read_record(CVE_API + identifier)
    if record is not None:
        metadata = record['cveMetadata']
        cna = record['containers']['cna']
        receipt['record'] = {k: metadata.get(k) for k in (
            'cveId', 'state', 'assignerShortName', 'datePublished', 'dateUpdated')}
        receipt['record']['affected'] = cna.get('affected', [])
        receipt['record']['severity'] = [
            vector['baseSeverity'] for item in cna.get('metrics', [])
            for kind, vector in item.items() if kind.startswith('cvss') and 'baseSeverity' in vector
        ]
    return identifier, receipt


def nvd_record(component):
    version, cpe_product = COMPONENTS[component]
    if cpe_product:
        params = {'cpeName': f'cpe:2.3:a:{cpe_product}:{version}:*:*:*:*:*:*:*', 'isVulnerable': ''}
    else:
        params = {'keywordSearch': 'DejaVu Fonts', 'keywordExactMatch': ''}
    params['resultsPerPage'] = 100
    receipt, record = read_record(NVD_API + '?' + urlencode(params))
    if record is not None:
        receipt['totalResults'] = record['totalResults']
        receipt['records'] = [
            {key: row['cve'].get(key) for key in ('id', 'vulnStatus', 'published', 'lastModified', 'configurations')}
            for row in record['vulnerabilities']
        ]
    return component, receipt


def osv_batch():
    names = list(COMPONENTS)
    queries = [{'package': {'purl': f'pkg:generic/{name}@{COMPONENTS[name][0]}'}} for name in names]
    receipt, record = read_record(OSV_API + '/querybatch', 'POST', {'queries': queries})
    if record is not None:
        receipt['components'] = dict(zip(names, record['results'], strict=True))
    return receipt


def main(retry_failed):
    collected_at = timestamp()
    if retry_failed:
        records = json.loads(OUTPUT.read_text(encoding='utf-8'))
    else:
        records = {'collectedAtUtc': collected_at, 'cveProgram': {}, 'nvdVersionQueries': {},
                   'osvGenericPurlQueries': {}}
    cves = records['cveProgram']
    cpe = records['nvdVersionQueries']
    missing_ids = [item for item in IDS if 'record' not in cves.get(item, {})]
    missing_components = [item for item in COMPONENTS if 'records' not in cpe.get(item, {})]
    with ThreadPoolExecutor(max_workers=5) as pool:
        osv = None
        if 'components' not in records['osvGenericPurlQueries']:
            osv = pool.submit(osv_batch)
        nvd = pool.submit(lambda: dict(nvd_record(name) for name in missing_components))
        cves.update(pool.map(cve_record, missing_ids))
        cpe.update(nvd.result())
        if osv:
            records['osvGenericPurlQueries'] = osv.result()
    if retry_failed:
        records['retryAtUtc'] = collected_at
    OUTPUT.write_text(json.dumps(records, indent=2, ensure_ascii=False) + '\n', encoding='utf-8', newline='\n')
    print(f'{OUTPUT.name}: {len(cves)} CVE records and {len(COMPONENTS)} component queries')


if __name__ == '__main__':
    parser = argparse.ArgumentParser()
    parser.add_argument('--retry-failed', action='store_true')
    main(parser.parse_args().retry_failed)
