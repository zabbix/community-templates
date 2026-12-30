#!/usr/bin/python3
import json, os, sys, time, fcntl, tempfile
from pathlib import Path

state=Path('/run/kscl-monitor')
now=int(time.monotonic())
settings=json.loads(Path('/etc/zabbix/kscl-monitor/schedule.json').read_text())
periods=settings['intervals']
key=sys.argv[1]
if key in ('discovery.services','discovery.ports'):
    kind=key.split('.')[1]
    field='{#UNIT}' if kind=='services' else '{#PORT}'
    objects=json.loads(Path('/etc/zabbix/kscl-monitor/objects.json').read_text())
    print(json.dumps([{field:str(v)} for v in objects[kind]]))
    raise SystemExit(0)
if key not in {*periods,'readiness','pending','retries'}:raise SystemExit(2)

def load(section):
    try:return json.loads((state/section).read_text())
    except (FileNotFoundError,ValueError):return {}
def store(section,data):
    with tempfile.NamedTemporaryFile(mode='w',dir=state,delete=False) as handle:
        json.dump(data,handle)
    os.replace(handle.name,state/section)
def invocation(name):
    try:return os.readlink('/run/systemd/units/invocation:'+name+'.service')
    except FileNotFoundError:return ''
def emit(value):
    print(json.dumps(value,ensure_ascii=False,separators=(',',':')))
    raise SystemExit(0)

generation=invocation('kladminserver_srv')
web_id=invocation('KSCWebConsole')
server=load('server')
ready=bool(generation and server.get('id')==generation and server.get('ok') and now-server.get('last',0)<periods['server']+65)
if key=='readiness':emit(int(ready))
if key in ('pending','retries'):
    rows=[(section,load(section)) for section in periods]
    if key=='retries':emit(sum(r.get('retries',0) for _,r in rows))
    emit(sum(not r.get('ok') or r.get('id')!=(web_id if section=='web' else generation) for section,r in rows))

# One local API session at a time. A busy section retries on its next active pulse.
with (state/('web.lock' if key=='web' else 'server.lock')).open('a') as lock:
    try:fcntl.flock(lock,fcntl.LOCK_EX|fcntl.LOCK_NB)
    except BlockingIOError:emit({})
    previous=load(key)
    current=web_id if key=='web' else generation
    changed=previous.get('id')!=current
    if key=='server':
        if changed and current:
            store(key,dict(id=current,ok=False,last=now,start=now,next=now+settings['startup_delay'],retries=previous.get('retries',0),attempt=0))
            emit({})
    elif key!='web':
        if not ready or load('server')!=server:emit({})
        if key in ('events','archive') and now-server.get('ready_since',0)<settings.get('events_after_ready',0):emit({})
    if not changed and now<previous.get('next',0):emit({})
    # A skipped pulse has no business fields. Dependent JSONPath checks discard it.
    import kscl
    opts={'fleet':['15m','3d'],'events':['10m']}.get(key,[])
    attempt=previous.get('attempt',0) if not changed else 0
    retries=previous.get('retries',0)+int(attempt>0)
    if not current:
        result={'ok':0,'error':'Service inactive'}
    elif key=='archive':
        import archive
        try:result=archive.run()
        except Exception as exc:
            result={'ok':0,'error':str(exc) if type(exc) is RuntimeError else type(exc).__name__}
    else:
        result=kscl.run(['hybrid',key,*opts])
    ok=bool(result.get('ok')) and (key!='web' or result.get('login')==1)
    delay=10 if key=='archive' and result.get('lag',0)>0 else periods[key]
    if not ok:
        backoff=settings['retry_seconds']
        delay=backoff[min(attempt,len(backoff)-1)]
        err=result.get('error','')
        if 'HTTP 401' in err or 'HTTP 403' in err or 'certificate' in err.lower() or 'SSL' in err:
            # KSC can accept login before its statistics method is ready. Never accelerate login failures.
            warming=(key=='server' and 'start' in previous and now-previous['start']<120 and attempt<3
                     and err=='HostGroup.GetInstanceStatistics: HTTP 403')
            if not warming:
                delay=max(300,periods[key])
        if key=='web' and not current:result['login']=0
    row=dict(id=current,ok=ok,last=now,next=now+delay,retries=retries,attempt=0 if ok else attempt+1)
    if key=='server' and ok:
        row['ready_since']=previous.get('ready_since',0) if ready else time.monotonic()
    elif key=='server' and 'start' in previous:
        row['start']=previous['start']
    store(key,row)
    emit(result)
