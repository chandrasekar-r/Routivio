"""Read the point-only POI layer of OpenFreeMap z14 vector tiles."""
import math, json, subprocess, time, itertools
from pathlib import Path
from datetime import datetime
cache=Path(__file__).resolve().parents[2]/'Build/coverage'
def number(b,i):
    v=0
    for bit in range(0,64,7):
        a=b[i]
        i+=1
        v|=(a&127)<<bit
        if a<128: return v,i
    raise ValueError('invalid protobuf')
def packed(b):
    pos=0
    while pos<len(b):
        v,pos=number(b,pos)
        yield v
def fields(b):
    pos=0
    while pos<len(b):
        k,pos=number(b,pos)
        wire=k&7
        if wire==0:v,pos=number(b,pos)
        else:
            if wire==2:size,pos=number(b,pos)
            elif wire==1:size=8
            elif wire==5:size=4
            else:raise ValueError('wire type')
            v=b[pos:pos+size]
            pos+=size
        yield k>>3,v
def points(b):
    for k,data in fields(b):
        if k!=3:continue
        layer=list(fields(data))
        if (1,b'poi') not in layer:continue
        extent=dict(layer).get(5,4096)
        keys=[v.decode() for t,v in layer if t==3]
        values=[dict(fields(v)).get(1,b'').decode() for t,v in layer if t==4]
        for t,v in layer:
            if t!=2:continue
            f=dict(fields(v))
            if f.get(3)!=1:continue
            a=packed(f[2])
            tags={keys[i]:values[j] for i,j in zip(a,a)}
            name=tags.get('name') or tags.get('name_en')
            if not name:continue
            geom=packed(f[4])
            if next(geom)!=9:continue
            x,y=[((z>>1)^-(z&1))/extent for z in [next(geom),next(geom)]]
            yield f.get(1),x,y,name,tags.get('class'),tags.get('subclass')
def tile(tx,ty,template):
    folder=cache/'tiles'/template.split('/')[-4]
    folder.mkdir(exist_ok=True,parents=True)
    path=folder/f'{tx}-{ty}.pbf'
    if not path.exists():
        url=template.format(z=14,x=tx,y=ty)
        assert url.startswith('https://tiles.openfreemap.org/planet/')
        raw=subprocess.check_output(['curl','-fsSL','--compressed','--retry','2','--max-time','20','--max-filesize','5000000',url])
        path.write_bytes(raw)
    return path.read_bytes()

def extract_tiles(code,y,x,radius):
    template=json.loads((cache/'planet.json').read_text())['tiles'][0]
    stamp=datetime.strptime(template.split('/')[-4][:8],'%Y%m%d').date().isoformat()
    dest=cache/'gaps'/f'{code}-{radius}-{stamp}-{y}-{x}.cache'
    if dest.exists():return stamp,json.loads(dest.read_bytes())
    def mx(lon):return (lon+180)/360*16384
    def my(lat):return (1-math.asinh(math.tan(math.radians(lat)))/math.pi)*8192
    dy=radius/110
    dx=dy/math.cos(math.radians(y))
    cols=range(int(mx(x-dx)),int(mx(x+dx))+1)
    rows=range(int(my(y+dy)),int(my(y-dy))+1)
    result={}
    for col,row in itertools.product(cols,rows):
        # Skip tiles outside the search circle.
        if math.hypot(max(abs(mx(x)-col-.5)-.5,0),max(abs(my(y)-row-.5)-.5,0))*2.44*math.cos(math.radians(y))>radius+.1:continue
        for key,u,v,name,kind,sub in points(tile(col,row,template)):
            mode={'bus_stop':'bus','bus_station':'bus','tram_stop':'tram','ferry_terminal':'ferry',
                  'subway':'subway','station':'regional','halt':'regional','light_rail':'tram'}.get(sub)
            if not mode or kind not in ('bus','railway','ferry_terminal','bus_station'):continue
            lon=(col+u)*360/16384-180
            lat=math.degrees(math.atan(math.sinh(math.pi*(1-(row+v)/8192))))
            distance=111.2*math.hypot(lat-y,(lon-x)*math.cos(math.radians(y)))
            if distance>radius:continue
            uid=f't{round((col+u)*4096)}-{round((row+v)*4096)}-{mode}'
            result[uid]=(distance,uid,round(lat,7),round(lon,7),mode,' '.join(name.split()),'')
    data=sorted(result.values())
    dest.write_text(json.dumps(data))
    return stamp,data
