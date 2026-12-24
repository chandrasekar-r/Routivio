"""Install secondary stop areas, airport locations and frequency boards after the OSM audit."""
from gaps import root,cache,tiles,index,check,directory
from tiles import extract_tiles
from collections import defaultdict
import csv,math,subprocess
import datetime

def run(y,x,prefix,when='2026-12-24T18:00:00Z',contains=None,expected='found'):
    args=[str(y),str(x),expected,prefix,when]
    if contains:args.append(contains)
    for cmd in [[str(root/'Build/coverage/StopCheck')],['java','-ea','-cp','Build/coverage/java','app.routivio.StopCheck']]:
        subprocess.check_output(cmd+args,cwd=root)
def distance(a,b):
    return math.hypot(float(a[0])-float(b[0]),(float(a[1])-float(b[1]))*math.cos(math.radians(float(a[0]))))*111.2
def write_assets():
    base=list(csv.reader((directory/'places.tsv').open(),delimiter='\t'))
    areas=[r for r in base if r[1] in ('MT','SM','KZ')]+list(csv.reader((root/'Tests/Coverage/unlisted.tsv').open(),delimiter='\t'))
    assert len(areas)==107
    airports=defaultdict(list)
    for a in csv.DictReader((cache.parent/'airports.csv').open()):
        if a['scheduled_service']=='yes' and a['iata_code'] and a['type'].endswith('_airport'):
            airports[a['iso_country']].append(a)
    links=[]
    stats=[]
    entries={s.split('\t')[0]:s for s in index.read_text().splitlines() if not s.startswith(('air','freq'))}
    for group,code,country,city,y,x in areas:
        if code=='PW':
            city,y,x='Koror',7.34,134.47
            stamp,rows=extract_tiles(code,y,x,5)
            assert rows
            check(code,y,x,rows,5)
            entries[code]=f'{code}\t{y}\t{x}\t5000'
        if code in ('GT','EC'):
            key='freq'+code
            entries[key]=(cache.parent/(key+'.index')).read_text().strip()
        if airports[code]:
            key='air'+code
            radius=math.ceil(max(distance((a['latitude_deg'],a['longitude_deg']),(y,x)) for a in airports[code])*1050)
            entries[key]=f'{key}\t{y}\t{x}\t{radius}'
            with (tiles/(key+'.tsv')).open('w') as stream:
                for a in airports[code]:
                    print(a['id'],a['latitude_deg'],a['longitude_deg'],'unknown',' '.join(a['name'].split()),a['iata_code'],sep='\t',file=stream)
        index.write_text(''.join(entries[k]+'\n' for k in sorted(entries)))
        source='Mapped stops'
        if code in entries:
            nearest=(tiles/(code+'.tsv')).read_text().splitlines()[0].split('\t')
            if distance((y,x),nearest[1:3])>1.95:y,x=nearest[1:3]
        else:
            assert code in ('FM','TV') and airports[code]
            a=min(airports[code],key=lambda p:distance((y,x),(p['latitude_deg'],p['longitude_deg'])))
            city,y,x=a['name'],a['latitude_deg'],a['longitude_deg']
            source='Airport only'
        if code=='GT':
            y,x=14.627728,-90.51482
            source='Bus intervals'
            run(y,x,'freqGT',contains='05:00–20:00')
            run(y,x,'freqGT','2026-12-25T18:00:00Z','06:30–19:00')
            run(y,x,'osm','2028-01-01T10:00:00Z')
        if code=='EC':
            run(-2.895956,-79.014574,'freqEC',contains='min')
            run(-2.895956,-79.014574,'','2028-01-01T10:00:00Z',expected='empty')
            links.append(['Other cities','-', 'Ecuador · Cuenca','Bus intervals',-2.895956,-79.014574])
            source='Mapped stops in Quito, bus intervals in Cuenca'
        run(y,x,'local:air' if source=='Airport only' else '')
        if code not in ('MT','SM','KZ'):links.append([group,code,country,city,y,x])
        print(code,city,source,flush=True)
        stats.append((code,country,city,source,len(airports[code])))
    with (tiles/'links.tsv').open('w') as f:
        for row in links:print(*row,sep='\t',file=f)
    with (root/'Docs/Coverage/Directory.md').open('w') as f:
        print('# Supplementary directory checks\n\nSwift and Java each read the packaged stop data for every shortcut in sequence. The test target is an entry within 2 km of that shortcut. Some shortcuts use the nearest stop from a [wider search](MappedStops.md). Airports are counted across each country, separately from ground transit. See [data terms](../../CREDITS.md).\n',file=f)
        print('|Code|Country|Shortcut|Data|Scheduled-service airports|\n|---|---|---|---|---:|',file=f)
        for row in stats:print('|'+'|'.join(map(str,row))+'|',file=f)
if __name__=='__main__':write_assets()
