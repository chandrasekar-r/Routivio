"""Count feed candidates separately from app support and sample results."""
import csv
from collections import Counter, defaultdict
from pathlib import Path

root = Path(__file__).resolve().parents[2]
cache = root/'Build/coverage'
candidates = defaultdict(Counter)
records = list(csv.DictReader((cache/'mobility.csv').open(encoding='utf-8-sig')))
regions = {r['mdb_source_id']:r['location.country_code'] for r in records if r['data_type']=='gtfs'}
for r in records:
    if r['status'] not in ('active',''): continue
    codes = {r['location.country_code']}
    if r['data_type']=='gtfs-rt':
        codes = {regions.get(ref) for ref in r['static_reference'].split('|')}
    for code in codes:
        if not code: continue
        counter = candidates[code]
        if r['data_type']=='gtfs':
            counter['gtfs'] += 1
        elif r['data_type']=='gtfs-rt':
            counter.update(r['entity_type'].split('|'))
        if not r['status']: counter['unspecified'] += 1

report = ['# Additional source candidates','',
    'These [Mobility Database](https://mobilitydatabase.org/) listings need operator, license, access, freshness and duplicate checks before integration. Counts include active and unspecified records. Realtime entries are joined to country codes through their static feed references. Unmatched references are omitted. One realtime endpoint may carry several types of data. They may overlap with Transitous. These are discovery counts only.','',
    '|Region|Country or territory|Schedules|Vehicle positions|Trip updates|Alerts|Unspecified status|',
    '|---|---|---:|---:|---:|---:|---:|']
codes = set()
for file in ('Routivio/Directory/places.tsv','Tests/Coverage/unlisted.tsv'):
    for region,code,name,*_ in csv.reader((root/file).open(),delimiter='\t'):
        if len(code)!=2: continue
        assert code not in codes,code
        codes.add(code)
        c=candidates[code]
        if c:
            report.append(f"|{region}|{name}|{c['gtfs']}|{c['vp']}|{c['tu']}|{c['sa']}|{c['unspecified']}|")
assert len(codes)==202
(root/'Docs/Coverage/Candidates.md').write_text('\n'.join(report)+'\n')
