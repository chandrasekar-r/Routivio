"""Read selected stops.txt members over HTTP ranges. Never poll the live journey API."""
import csv, io, json, math, sys, time, zipfile, datetime, subprocess, re
from pathlib import Path
from urllib.parse import quote
from collections import defaultdict

here = Path(__file__).resolve().parent
root = here.parents[1]
cache = root/'Build/coverage'
out = root/'Docs/Coverage'
base = 'https://api.transitous.org/gtfs/'
agent = 'Routivio/1.0 (https://github.com/chandrasekar-r/Routivio)'
catalog = json.loads((cache/'license.json').read_text())
feeds = defaultdict(list)
for entry in catalog:
    if entry.get('filename','').endswith('.gtfs.zip'):
        feeds[entry['country_code']].append(entry)
chosen = dict(line.split() for line in (here/'feeds.txt').read_text().splitlines() if line)
rows = list(csv.reader((root/'Routivio/Directory/places.tsv').open(),delimiter='\t'))
rows += list(csv.reader((here/"unlisted.tsv").open(),delimiter="\t"))

def chunk(url, span):
    time.sleep(.35)
    return subprocess.check_output(['curl','-fsSL','--max-time','40','--max-filesize','45000000',
        '-A',agent,'-r',span,url])

def stops(key):
    if key=='de_DELFI':
        with zipfile.ZipFile(cache/'DELFI.zip') as archive:
            return archive.read('stops.txt')
    target = cache/(key+'.txt')
    if not target.exists():
        url = base+quote(key)+'.gtfs.zip'
        tail = chunk(url,'-8192')
        # The central directory is at the end of the ZIP. zipfile rebases
        # offsets to the start of our suffix. Recover the absolute offset.
        end = tail.rindex(b'PK\x05\x06')
        offset = int.from_bytes(tail[end+16:end+20],'little')
        size = int.from_bytes(tail[end+12:end+16],'little')
        with zipfile.ZipFile(io.BytesIO(tail)) as archive:
            entry = archive.getinfo('stops.txt')
            if entry.file_size>120000000: raise ValueError('oversize')
            start = entry.header_offset + offset + size - end
            member = chunk(url,f'{start}-{start+entry.compress_size+512}')
            entry.header_offset = 0
            entry._end_offset = len(member)
            archive.fp = io.BytesIO(member)
            content = archive.read(entry)  # CRC checked
        target.write_bytes(content)
    return target.read_bytes()

def local(key,lat,lon):
    f = io.TextIOWrapper(io.BytesIO(stops(key)),encoding='utf-8-sig',newline='')
    ids = set()
    for r in csv.DictReader(f):
        if r.get('location_type') not in ('','0',None) or not r.get('stop_lat') or not r.get('stop_lon'): continue
        dy = float(r['stop_lat'])-lat
        dx = (float(r['stop_lon'])-lon)*math.cos(math.radians(lat))
        if math.hypot(dx,dy)*111.2 <= 2 and r['stop_id']: ids.add(r['stop_id'])
    return len(ids)

def audit(group):
    report = [f'# {group} · {datetime.date.today()}','',
        'Country feed counts and feeds listing realtime inputs come from the [Transitous catalogue](https://transitous.org/sources/). The last column counts platform IDs within approximately 2 km in one selected timetable. A nearby stop can be across a border. Zero or missing evidence does not establish an absence of public transport. No live GPS or national coverage claim is implied.','',
        '|Country or territory|Sample|GTFS|With realtime input|Sample feed|Stops|',
        '|---|---|---:|---:|---|---:|']
    found = total = 0
    for region,code,country,city,y,x in rows:
        if region!=group:continue
        total+=1
        key = chosen.get(code)
        count = 'Unverified'
        if key:
            try:
                count = local(key,float(y),float(x))
                found += count>0
            except (OSError,ValueError,KeyError,zipfile.BadZipFile,subprocess.CalledProcessError) as error:
                print(code,error,flush=True)
        sources=feeds[code]
        report.append(f"|{country}|{city}|{len(sources)}|{sum(bool(e.get('rt')) for e in sources)}|{key or 'No selection'}|{count}|")
        print(code,count,flush=True)
    report.insert(3,f'\n{found} of {total} samples returned nearby stops.')
    (out/(group.replace(' ','')+'.md')).write_text('\n'.join(report)+'\n')

if __name__=='__main__':
    samples = json.loads((cache/'samples.json').read_text())
    assert len(samples)==32, 'Resolve German sample gaps before continuing'
    for group in sys.argv[1:] or ['Europe']:
        if not any(r[0]==group for r in rows): raise ValueError(group)
        audit(group)
