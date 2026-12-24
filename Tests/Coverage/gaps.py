"""One location at a time. Requires both native readers to pass before advancing."""
import csv, json, math, subprocess, time, sys
from tiles import extract_tiles
from pathlib import Path
from collections import defaultdict

root=Path(__file__).resolve().parents[2]
cache=root/'Build/coverage/gaps'
cache.mkdir(parents=True,exist_ok=True)
directory=root/'Routivio/Directory'
tiles=directory/'Stops'
tiles.mkdir(exist_ok=True)
index=tiles/'index.tsv'
if not index.exists(): index.touch()
report=root/'Docs/Coverage/MappedStops.md'
agent='Routivio/1.0 (https://github.com/chandrasekar-r/Routivio)'
modes={'train':'regional','subway':'subway','light_rail':'tram','tram':'tram','bus':'bus','trolleybus':'bus','ferry':'ferry','funicular':'tram','share_taxi':'bus'}
def fetch(code,y,x,radius):
    path=cache/(code+('' if radius==2 else '-wide')+'.json')
    if not path.exists():
        dy=radius/110
        dx=dy/math.cos(math.radians(y))
        box=','.join(f'{v:.5f}' for v in (y-dy,x-dx,y+dy,x+dx))
        query=(f'[out:json][timeout:20][bbox:{box}];'
            '(nwr["highway"="bus_stop"];nwr["amenity"~"^(bus_station|ferry_terminal)$"];'
            'nwr["railway"~"^(station|halt|tram_stop)$"];nwr["public_transport"~"^(station|platform)$"];)->.s;.s out center;')
        if radius==2:
            query+='(rel(bn.s)["route"~"^(bus|trolleybus|ferry|tram|subway|train|light_rail|share_taxi|funicular)$"];rel(bw.s)["type"="route"];);out body;'
        time.sleep(7)
        raw=subprocess.check_output(['curl','-fsSG','--retry','3','--retry-delay','60','--max-time','38','--max-filesize','18000000',
            '-A',agent,'https://overpass-api.de/api/interpreter','--data-urlencode','data='+query])
        payload=json.loads(raw)
        if payload.get('remark'): raise ValueError(payload['remark'])
        path.write_bytes(raw)
    return json.loads(path.read_bytes())

def clean(s):
    return ' '.join(s.split())[:130]
def extract(payload,y,x,radius):
    refs=defaultdict(set)
    for r in payload['elements']:
        t=r.get('tags',{})
        if t.get('route') not in modes or not t.get('ref'):continue
        for member in r.get('members',[]):
            if member['type']=='node' or member.get('role','').startswith('platform'):
                refs[member['type'],member['ref']].add(clean(t['ref']))
    stops={}
    for s in payload['elements']:
        t=s.get('tags',{})
        pos=s.get('center',s)
        if 'lat' not in pos or 'route' in t or t.get('access')=='private': continue
        if any(t.get(flag)=='yes' for flag in ['disused','abandoned','construction']):continue
        lat,lon=pos['lat'],pos['lon']
        d=111.2*math.hypot(lat-y,(lon-x)*math.cos(math.radians(y)))
        if d>radius:continue
        name=clean(t.get('name') or t.get('name:en') or t.get('ref') or '')
        if not name:continue
        kind=next((modes[m] for m in modes if t.get(m)=='yes'),'unknown')
        if t.get('amenity')=='ferry_terminal': kind='ferry'
        elif t.get('railway')=='tram_stop':kind='tram'
        elif t.get('station')=='subway':kind='subway'
        elif t.get('highway')=='bus_stop' or t.get('amenity')=='bus_station':kind='bus'
        elif kind=='unknown' and t.get('railway') in ('station','halt'):kind='regional'
        lines=refs[s['type'],s['id']]
        lines.update(clean(v) for v in t.get('route_ref','').split(';') if v.strip())
        key=s['type'][0]+str(s['id'])
        stops[key]=(d,lat,lon,kind,name,', '.join(sorted(lines)))
    return sorted((d,key,*rest) for key,(d,*rest) in stops.items())

def check(code,y,x,rows,radius):
    path=tiles/(code+'.tsv')
    with path.open('w') as f:
        for d,*row in rows: print(*row,file=f,sep='\t')
    entries=[r for r in index.read_text().splitlines() if not r.startswith(code+'\t')]
    if rows: entries.append(f'{code}\t{y}\t{x}\t{radius*1000}')
    else:path.unlink()
    index.write_text(''.join(line+'\n' for line in sorted(entries)))
    def test(lat,lon,expected):
        args=[str(lat),str(lon),expected]
        results=[]
        for command in [[str(root/'Build/coverage/StopCheck')],['java','-ea','-cp','Build/coverage/java','app.routivio.StopCheck']]:
            results.append(int(subprocess.check_output(command+args,cwd=root)))
        return results
    close=sum(r[0]<=2 for r in rows)
    status=test(y,x,'found' if close else 'empty')
    if rows and not close:test(rows[0][2],rows[0][3],'found')
    return close,status

def main():
    menu=list(csv.reader((directory/'places.tsv').open(),delimiter='\t'))
    locations=[r for r in menu if r[1] in ('MT','SM','KZ')]+list(csv.reader(Path(__file__).with_name('unlisted.tsv').open(),delimiter='\t'))
    assert len(locations)==len(set(r[1] for r in locations))==107
    # Keep supplementary tables out of the original stop-only audit.
    index.write_text('')
    results=[]
    for group,code,country,city,ys,xs in locations:
        y,x=float(ys),float(xs)
        radius=2
        if code in "MT SM KZ AF BH BD BT BN IR IQ".split():
            data=fetch(code,y,x,radius)
            rows=extract(data,y,x,radius)
            stamp=data['osm3s']['timestamp_osm_base'][:10]
            source='Overpass'
        else:
            source='OpenFreeMap'
            stamp,rows=extract_tiles(code,y,x,radius)
        if not rows:
            radius=5
            stamp,rows=extract_tiles(code,y,x,radius)
        close,status=check(code,y,x,rows,radius)
        print(code,city,close,len(rows),status,flush=True)
        results.append((code,country,city,close,len(rows),sum(bool(r[-1]) for r in rows),*status,source,stamp))
        if len(results)==int(sys.argv[1] if len(sys.argv)>1 else 107):break
    if len(results)==107:
        with report.open('w') as f:
            print('# Mapped stop checks\n\n[© OpenStreetMap contributors](https://www.openstreetmap.org/copyright) · ODbL 1.0. Tiles via [OpenFreeMap](https://openfreemap.org/) and [© OpenMapTiles](https://openmaptiles.org/). Named or referenced boarding points, including stations and platforms. Counts are map objects, not active services. A wider 5 km search runs only if the 2 km search finds none. Lines counts objects with route references. The device readers return up to 40 stops within 2 km. When only wider data exists both readers also check the nearest mapped stop.\n',file=f)
            print('|Code|Country|Original sample|2 km|Extract|Lines|Swift|Java|Source|Snapshot|\n|---|---|---|---:|---:|---:|---:|---:|---|---|',file=f)
            for row in results:print('|'+'|'.join(map(str,row))+'|',file=f)
if __name__=='__main__':main()
