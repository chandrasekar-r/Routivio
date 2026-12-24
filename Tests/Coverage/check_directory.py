"""No network access. Read the actual menu and require both readers at every new shortcut."""
import csv
from supplements import root, directory,run
codes={r[1] for r in csv.reader((root/'Tests/Coverage/unlisted.tsv').open(),delimiter='\t')}
codes.update(('MT','SM','KZ'))
destinations={}
for file in ('places.tsv','Stops/links.tsv'):
    for group,code,country,city,y,x in csv.reader((directory/file).open(),delimiter='\t'):
        if code=='-':continue
        assert code not in destinations
        destinations[code]=(city,y,x)
assert len(codes)==107 and len(destinations)==218
for code in ['MT','SM','KZ']+sorted(codes-{'MT','SM','KZ'}):
    city,y,x=destinations[code]
    run(y,x,'local:air' if code in ('FM','TV') else '')
    if code=='GT':
        run(y,x,'freqGT',contains='05:00–20:00')
        run(y,x,'freqGT','2026-12-25T18:00:00Z','06:30–19:00')
        run(y,x,'osm','2028-01-01T10:00:00Z')
    if code=='EC':
        run(-2.895956,-79.014574,'freqEC',contains='min')
        run(-2.895956,-79.014574,'','2028-01-01T10:00:00Z',expected='empty')
print("PASS 107 shortcuts on both platforms, Guatemala holiday override and both expiry checks")
