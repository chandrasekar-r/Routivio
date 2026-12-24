"""Germany gate. Stream DELFI once and join scheduled runs to nearby platforms."""
import csv, datetime, io, json, math, sys, zipfile
from pathlib import Path
from collections import defaultdict
from zoneinfo import ZoneInfo

ROOT = Path(__file__).resolve().parents[2]
cache = ROOT / 'Build/coverage'

date = datetime.date.fromisoformat(sys.argv[1]) if len(sys.argv)>1 else datetime.datetime.now(ZoneInfo('Europe/Berlin')).date()
day = date.strftime('%Y%m%d')
states = list(csv.DictReader(Path(__file__).with_name('germany.csv').open()))
assert {s['code'] for s in states} == set("BW BY BE BB HB HH HE MV NI NW RP SL SN ST SH TH".split()) and len(states)==16

served, lines, samples = defaultdict(set),defaultdict(set),{}
for source in ('VBN','VBB','DELFI'):
    archive = zipfile.ZipFile(cache / (source+'.zip'))
    def table(name):
        with archive.open(name+'.txt') as f:
            yield from csv.DictReader(io.TextIOWrapper(f, encoding='utf-8-sig', newline=''))

    active = {r['service_id'] for r in table('calendar') if r['start_date']<=day<=r['end_date']
              and r['monday tuesday wednesday thursday friday saturday sunday'.split()[date.weekday()]]=='1'}
    for r in table('calendar_dates'):
        if r['date']==day:
            (active.add if r['exception_type']=='1' else active.discard)(r['service_id'])
    points = {}
    grid = defaultdict(list)
    for s in states:
        for city, suffix in [('capital',''),('second','2')]:
            y,x = float(s['lat'+suffix]),float(s['lon'+suffix])
            points[s[city]] = y,x
            for i in range(int(10*y)-1,int(10*y)+2):
                for j in range(int(10*x)-1,int(10*x)+2):
                    grid[i,j].append(s[city])
    near = {}
    for r in table('stops'):
        if r['location_type'] not in ('','0'): continue
        y,x = float(r['stop_lat']),float(r['stop_lon'])
        for city in grid.get((int(10*y),int(10*x)),()):
            a,b = points[city]
            if math.hypot(y-a,(x-b)*math.cos(math.radians(a)))*111.2 <= 2:
                near[r['stop_id']] = city,y,x
    routes = {r['route_id']:r['route_type'] for r in table('routes')}
    runs = {r['trip_id']:r['route_id'] for r in table('trips') if r['service_id'] in active}

    previous = None
    with archive.open('stop_times.txt') as f:
        rows = csv.reader(io.TextIOWrapper(f,encoding='utf-8-sig',newline=''))
        header = next(rows)
        assert header[:5]==['trip_id','arrival_time','departure_time','stop_id','stop_sequence']
        pick = header.index('pickup_type')
        for row in rows:
            stop = row[3]
            if stop not in near or row[0] not in runs:
                previous = None
                continue
            city,y,x = near[stop]
            route = runs[row[0]]
            if previous and previous[0]==row[0] and previous[1]==city and row[1]>previous[4] and (y,x)!=previous[2:4]:
                served[city].add((source,previous[5]))
                lines[city].add((source,route))
                if city not in samples or routes[route] in ('3','700','704'):
                    samples[city] = [*previous[2:4],y,x,routes[route]]
            previous = (row[0],city,y,x,row[2],stop) if row[pick]!='1' and row[2] else None
    print(source, len(samples),'locations so far',flush=True)
    archive.close()
    del runs
report = ['# Germany · '+str(date),'',
          'Sources [DELFI, VBN and VBB via Transitous](https://transitous.org/sources/). Counts are unique boarding stop IDs and route IDs with an active service calendar, including date exceptions, and a later adjacent stop at a different location within the same 2 km sample. These are scheduled journeys. Live updates require separate checks.','',
          '|State|Capital|Stops|Routes|Second sample|Stops|Routes|','|---|---|---:|---:|---|---:|---:|']
for s in states:
    a,b = s['capital'],s['second']
    report.append(f"|{s['state']}|{a}|{len(served[a])}|{len(lines[a])}|{b}|{len(served[b])}|{len(lines[b])}|")
(ROOT/'Docs/Coverage/Germany.md').write_text('\n'.join(report)+'\n')
(cache/'samples.json').write_text(json.dumps(samples))
print(len(samples),'of 32 scheduled samples',set(points)-samples.keys())
if set(points)!=samples.keys(): sys.exit(1)
