"""Compile frequency-only GTFS into dated local stop boards, without inventing exact trips."""
from collections import defaultdict
import csv, io, zipfile, math, sys
from datetime import date,timedelta,datetime
from pathlib import Path
root=Path(__file__).resolve().parents[2]
cache=root/'Build/coverage'
target=root/'Routivio/Directory/Stops'
def seconds(v):
    h,m,s=map(int,v.split(':'))
    return h*3600+m*60+s
def clock(s):
    return f'{s//3600:02}:{s//60%60:02}'
def clean(s):return ' '.join(s.split())
def compile_feed(code):
    with zipfile.ZipFile(cache/(code+'.zip')) as z:
        def table(name):
            key=next((k for k in z.namelist() if k.split('/')[-1] in (name+'.txt',name+'.csv')),None)
            if not key:return []
            with z.open(key) as f:return list(csv.DictReader(io.TextIOWrapper(f,encoding='utf-8-sig',newline='')))
        cal=table('calendar')
        end=max(r['end_date'] for r in cal)
        if end<date.today().strftime('%Y%m%d'):
            print(code,'expired',end)
            return
        assert code in ('GT','EC')
        zone=table('agency')[0]['agency_timezone']
        dates=defaultdict(set)
        for r in cal:
            day=datetime.strptime(r['start_date'],'%Y%m%d').date()
            while day.strftime('%Y%m%d')<=r['end_date']:
                if r['monday tuesday wednesday thursday friday saturday sunday'.split()[day.weekday()]]=='1':
                    dates[day.strftime('%Y%m%d')].add(r['service_id'])
                day+=timedelta(days=1)
        for r in table('calendar_dates'):
            ids=dates[r['date']]
            (ids.add if r['exception_type']=='1' else ids.discard)(r['service_id'])
        patterns=sorted(set(tuple(sorted(v)) for v in dates.values()))
        routes={r['route_id']:r['route_short_name'] for r in table('routes')}
        stops={r['stop_id']:r for r in table('stops')}
        runs={r['trip_id']:r for r in table('trips')}
        times=defaultdict(list)
        for r in table('stop_times'):times[r['trip_id']].append(r)
        boards=defaultdict(lambda:defaultdict(set))
        for f in table('frequencies'):
            assert f['exact_times']=='0' and int(f['headway_secs'])%60==0
            run=runs[f['trip_id']]
            line=routes[run['route_id']]
            seq=sorted(times[run['trip_id']],key=lambda r:int(r['stop_sequence']))
            for r in seq[:-1]:
                if r.get('pickup_type')=='1':continue
                delta=seconds(r['departure_time'])-seconds(seq[0]['departure_time'])
                a,b=seconds(f['start_time'])+delta,seconds(f['end_time'])+delta
                assert 0<=a<b<=86400 and r['stop_id'] in stops
                label=clean(f"{line} → {run['trip_headsign']} · {clock(a)}–{clock(b)} · ~{int(f['headway_secs'])//60} min")
                boards[r['stop_id']][run['service_id']].add(label)
        assert boards
        key='freq'+code
        file=target/(key+'.tsv')
        with file.open('w') as stream:
            print(zone,*(d+'='+str(patterns.index(tuple(sorted(ids)))) for d,ids in sorted(dates.items())),sep='\t',file=stream)
            for stop_id,services in boards.items():
                stop=stops[stop_id]
                columns=[' | '.join(sorted(set().union(*(services[v] for v in ids)))) for ids in patterns]
                print(stop_id,stop['stop_lat'],stop['stop_lon'],'bus',clean(stop['stop_name']),*columns,sep='\t',file=stream)
        y,x=(14.627728,-90.51482) if code=='GT' else (-2.895956,-79.014574)
        radius=max(math.hypot(float(s['stop_lat'])-y,float(s['stop_lon'])-x) for s in stops.values())*112000
        print(code,len(stops),'stops,',len(boards),'boarding points,',len(routes),'lines,',len(dates),'days')
        (cache/(key+'.index')).write_text(f'{key}\t{y}\t{x}\t{math.ceil(radius)}\n')
        if code=='GT':
            assert dates['20261225']=={'domingo'} and dates['20261224']=={'laboral'}
for code in sys.argv[1:]:compile_feed(code)
