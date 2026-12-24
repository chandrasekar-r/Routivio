"""Generate local MOTIS-shaped test data, never real-time claims."""
import csv, json, datetime
from pathlib import Path
root = Path(__file__).resolve().parents[2]
cache = root/'Build/coverage'
samples = json.loads((cache/'samples.json').read_text())
states = list(csv.DictReader(Path(__file__).with_name('germany.csv').open()))
assert set(samples)=={s[name] for s in states for name in ('capital','second')}
directory = list(csv.reader((root/'Routivio/Directory/places.tsv').open(),delimiter='\t'))
assert {r[1]:r[3] for r in directory if r[0]=='German state capitals'}=={'DE-'+s['code']:s['capital'] for s in states}
assert len({r[1] for r in directory if r[0]=='Europe'})==52
segments=[]
for city,(lat,lon,y,x,kind) in samples.items():
    assert kind in ('3','700','704'),(city,kind)
    segments.append(dict(mode='BUS',trips=[dict(tripId=city,displayName=city)],
        departure='2026-01-01T10:00:00Z',arrival='2026-01-01T10:02:00Z', realTime=False,
        **{'from':dict(name='Start',lat=lat,lon=lon),'to':dict(name='End',lat=y,lon=x)}))
(cache/'replay.json').write_text(json.dumps(segments))
