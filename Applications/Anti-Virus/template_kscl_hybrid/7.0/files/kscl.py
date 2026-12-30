#!/usr/bin/env python3
"""Read-only KSC Linux Open API collector for Zabbix Agent 2."""
import base64
import datetime as dt
import hashlib
import http.client
import ipaddress
import json
import re
import ssl
import subprocess
import sys
import time
from contextlib import closing
from pathlib import Path


def unwrap(obj):
    if obj.keys() == {'type', 'value'}:
        return obj['value']
    return obj


def epoch(value):
    return int(dt.datetime.fromisoformat(value.replace('Z', '+00:00')).timestamp()) if value else 0


def identity(value):
    return hashlib.sha256(value.encode()).hexdigest()[:16]


class API:
    def __init__(self, cfg, stats=None):
        self.stats = stats
        expected = None
        if 'sha256' in cfg:
            context = ssl.SSLContext(ssl.PROTOCOL_TLS_CLIENT)
            context.check_hostname = False
            expected = cfg['sha256'].strip().replace(':', '').lower()
            if not re.fullmatch('[0-9a-f]{64}', expected) or cfg.get('certificate'):
                raise RuntimeError('Configure one valid SHA-256 fingerprint or PEM chain')
            # The preconfigured leaf pin replaces CA validation, before any HTTP request.
            context.verify_mode = ssl.CERT_NONE
        elif 'certificate' in cfg:
            context = ssl.SSLContext(ssl.PROTOCOL_TLS_CLIENT)
            context.check_hostname = False
            # Use the same snapshot for trust and pinning, even during renewal.
            chain = cfg['certificate']
            if not isinstance(chain, bytes):
                chain = Path(chain).read_bytes()
            text = chain.decode('ascii')
            context.load_verify_locations(cadata=text)
            pem = text.split('-----END CERTIFICATE-----')[0]
            expected = hashlib.sha256(ssl.PEM_cert_to_DER_cert(pem + '-----END CERTIFICATE-----')).hexdigest()
        else:
            context = ssl.create_default_context()
        self.conn = http.client.HTTPSConnection(cfg['host'], cfg.get('port', 13299),
                                                context=context, timeout=8)
        self.conn.connect()
        if expected is not None and hashlib.sha256(self.conn.sock.getpeercert(True)).hexdigest() != expected:
            self.conn.close()
            raise RuntimeError('KSC certificate SHA-256 mismatch')
        user, password = (base64.b64encode(cfg[k].encode()).decode() for k in ('user', 'password'))
        self.headers = {'Content-Type': 'application/json', 'Authorization':
                        f'KSCBasic internal="1", user="{user}", pass="{password}"'}

    def __call__(self, method, **params):
        if not self.conn.sock:
            raise ConnectionError('session closed')
        if self.stats is not None:
            self.stats['requests'] += 1
        self.conn.request('POST', '/api/v1.0/' + method, json.dumps(params), self.headers)
        # KSC authenticates the connection, not individual requests on it.
        self.headers.pop('Authorization', None)
        reply = self.conn.getresponse()
        raw = reply.read()
        if self.stats is not None:
            self.stats['bytes'] += len(raw)
        if reply.status != 200:
            raise RuntimeError(f'{method}: HTTP {reply.status}')
        result = json.loads(raw or b'{}', object_hook=unwrap)
        if self.stats is not None:
            for container,field in (('pChunk','KLCSP_ITERATOR_ARRAY'),('pData','KLCSP_ITERATOR_ARRAY'),
                                    ('pParamsEvents','KLEVP_EVENT_RANGE_ARRAY')):
                self.stats['records'] += len((result.get(container) or {}).get(field) or [])
            self.stats['records'] += bool(result.get('pTaskData'))
        if 'PxgError' in result:
            raise RuntimeError(f"{method}: KSC {result['PxgError'].get('code')}")
        return result


STATS = 'ALL_CONS_CNT NAG_CONS_CNT CTLNGT_CONS_CNT PING_CNT PING_REJECTED_CNT PING_ERROR_CNT SYNC_CNT SYNC_REAL_CNT SYNC_SUC_CNT SYNC_QUEUE_SIZE EVENTBULKS_CNT EVENTBULKS_REJECTED_CNT EVENTBULKS_ERROR_CNT EVENTS_CNT EVENTS_REJECTED_CNT EVENTS_ERROR_CNT OAPI_THREADS_CNT OAPI_THREADS_MAX_CNT TOTAL_HOSTS_COUNT VIRT_SERVER_COUNT'.split()


def server(api, now, cfg):
    fields = ['KLSRV_ST_' + x for x in STATS] + ['KLTR_ST_ACCEPTS_FAILED', 'KLTR_ST_ACCEPTS_TOTAL',
              'KLFTS_ST_GET_CHUNK_REQUESTS_TOTAL', 'KLFTS_ST_GET_CHUNK_REQUESTS_REJECTED', 'KLLIC_ST_SUITABLE_LIC_CNT']
    data = api('HostGroup.GetInstanceStatistics', vecFilterFields=fields)['PxgRetVal']
    key = 'KLADMSRV_NEW_HOSTS_PROHIBITED'
    result = {k.split('_ST_')[1].lower(): data[k] for k in fields}
    result['blocked'] = int(api('HostGroup.GetRunTimeInfo', pValues=[key])['PxgRetVal'][key])
    return result


def host_count(api, condition):
    query = api('HostGroup.FindHosts', wstrFilter=condition,
                vecFieldsToReturn=['KLHST_WKS_HOSTNAME'], vecFieldsToOrder=[],
                pParams={'KLGRP_FIND_FROM_CUR_VS_ONLY': True}, lMaxLifeTime=60)
    try:
        return query['PxgRetVal']
    finally:
        api('ChunkAccessor.Release', strAccessor=query['strAccessor'])


# KLHST_WKS_PTYPE describes the host platform, not the installed Kaspersky product.
PLATFORMS = {2:'os_windows', 6:'os_linux', 10:'os_macos', 12:'os_android', 13:'os_ios',
             16:'os_kaspersky', 17:'os_aurora', -1:'os_unknown', None:'os_unknown'}


def hosts(api, include_names=True):
    fields = 'STATUS PTYPE LAST_NAGENT_CONNECTED RTP_STATE RTP_AV_BASES_TIME STATUS_ID UNCURED_COUNT'.split()
    if include_names:
        fields.extend(['HOSTNAME','DN'])
    query = api('HostGroup.FindHosts', wstrFilter='(KLHST_WKS_FROM_UNASSIGNED=false)',
                vecFieldsToReturn=['KLHST_WKS_' + f for f in fields], vecFieldsToOrder=[],
                pParams={'KLGRP_FIND_FROM_CUR_VS_ONLY': True}, lMaxLifeTime=60)
    acc = query['strAccessor']
    try:
        offset = 0
        while offset < query['PxgRetVal']:
            page = api('ChunkAccessor.GetItemsChunk', strAccessor=acc, nStart=offset, nCount=500)
            rows = page['pChunk']['KLCSP_ITERATOR_ARRAY']
            if not rows:
                raise RuntimeError('Incomplete host list')
            for row in rows:
                yield {f: row.get('KLHST_WKS_' + f) for f in fields}
            offset += len(rows)
    finally:
        api('ChunkAccessor.Release', strAccessor=acc)


def fleet(api, now, cfg):
    result = dict.fromkeys('grouped visible managed online critical warning stale unprotected unknown_rtp unknown_bases uncured'.split(), 0)
    result.update(visible_no_agent=0, visible_inactive=0, contacted_1d=0, contacted_7d=0)
    result.update(dict.fromkeys(PLATFORMS.values(), 0), os_other=0)
    nodes = {}
    selected = set(cfg.get('nodes', []))
    for h in hosts(api, include_names=bool(selected)):
        result['grouped'] += 1
        result[PLATFORMS.get(h.get('PTYPE'), 'os_other')] += 1
        visible = bool(h['STATUS'] & 1)
        installed = bool(h['STATUS'] & 4)
        result['visible'] += visible
        result['managed'] += installed
        result['critical'] += h['STATUS_ID'] == 1
        result['warning'] += h['STATUS_ID'] == 2
        result['uncured'] += int(h['UNCURED_COUNT'] or 0)
        last = epoch(h['LAST_NAGENT_CONNECTED'])
        age = now - last
        online = visible and installed and bool(h['STATUS'] & 8) and 0 <= age <= cfg.get('fresh_seconds', 900)
        result['visible_no_agent'] += visible and not installed
        result['visible_inactive'] += visible and installed and not online
        result['contacted_1d'] += last > 0 and 0 <= age <= 86400
        result['contacted_7d'] += last > 0 and 0 <= age <= 604800
        bases = epoch(h['RTP_AV_BASES_TIME'])
        rtp = h['RTP_STATE'] or 0
        if online:
            result['online'] += 1
            result['unknown_rtp'] += rtp not in range(1, 12)
            result['unprotected'] += rtp in (1, 2, 9, 10, 11)
            result['unknown_bases'] += not bases
            result['stale'] += bool(bases and now - bases > cfg.get('bases_seconds', 259200))
        if selected and h['DN'] in selected:
            nodes[identity(h['HOSTNAME'])] = dict(name=h['DN'], online=int(online), rtp=rtp,
                                                   bases=bases, last=last, uncured=h['UNCURED_COUNT'] or 0)
    for key in ('stale', 'unprotected'):
        result[key + '_pct'] = round(100 * result[key] / max(1, result['online']), 3)
    # Selecting PRODUCT_NAME in the main query multiplies rows by installed products.
    result['kesl'] = host_count(api, '(&(KLHST_WKS_FROM_UNASSIGNED=false)(KLHST_WKS_PRODUCT_NAME="kesl"))')
    result['unassigned'] = host_count(api, '(KLHST_WKS_FROM_UNASSIGNED=true)')
    result['nodes'] = nodes
    return result


def license_info(row):
    serial = row['KLLIC_SERIAL']
    kind = row['KLLIC_KEY_TYPE']
    used = row.get('KLLIC_NHOSTS_ASCURRENT', 0)
    primary = row.get('KLLIC_USED_BY_ADM_SRV') == 0
    expiry = 0
    if kind == 6 or row.get('KLLIC_LICTYPE_IS_SUBSCRIPTION'):
        if row.get('KLLIC_SUBSCRINFO_ENDDATETYPE') == 2:
            expiry = epoch(row.get('KLLIC_SUBSCRINFO_ENDDATE'))
    elif used:
        expiry = epoch(row.get('KLLIC_NEAREST_EXPIRATION_DATE'))
    elif primary:
        expiry = epoch(row.get('KLLIC_LIMIT_DATE'))
    suffix = serial[-6:] if len(serial) > 6 else identity(serial)[:6]
    return identity(serial), dict(name=row['KLLIC_PROD_NAME'][:110] + ' ...' + suffix,
                                  kind=kind, used=used, primary=int(primary), expiry=expiry,
                                  eligible=int(kind in (1, 5, 6) and (used > 0 or primary)))


def licenses(api, now, cfg):
    fields = 'SERIAL PROD_NAME KEY_TYPE NHOSTS_ASCURRENT USED_BY_ADM_SRV NEAREST_EXPIRATION_DATE LIMIT_DATE LICTYPE_IS_SUBSCRIPTION SUBSCRINFO_ENDDATE SUBSCRINFO_ENDDATETYPE'.split()
    response = api('LicenseKeys.EnumKeys', pFields=['KLLIC_' + f for f in fields],
                   pFieldsToOrder=[], pOptions={}, lTimeoutSec=60)
    result = {}
    it = response.get('wstrIterator')
    if it:
        try:
            while response['lKeyCount'] > len(result):
                page = api('GroupSyncIterator.GetNextItems', szwIterator=it, nCount=100)
                before = len(result)
                result.update(license_info(r) for r in page['pData']['KLCSP_ITERATOR_ARRAY'])
                if page['bEOF'] or len(result) == before:
                    break
        finally:
            api('GroupSyncIterator.ReleaseIterator', szwIterator=it)
    if len(result) != response['lKeyCount']:
        raise RuntimeError('Incomplete license list')
    return {'keys': result, 'total': len(result)}


def records(api, query, limit, page_size=500, *, newest_only=False):
    it = query['strIteratorId']
    try:
        count = api('EventProcessing.GetRecordCount', strIteratorId=it)['PxgRetVal']
        # Complete counts cannot use partial data. Task history can stop at the last success.
        if count > limit and not newest_only:
            raise RuntimeError('Event limit exceeded')
        for start in range(0, count, page_size):
            end = min(count, start + page_size)
            if end > limit:
                raise RuntimeError('Event limit exceeded')
            # KSC 15.1 uses inclusive end indexes.
            data = api('EventProcessing.GetRecordRange', strIteratorId=it, nStart=start, nEnd=end - 1)
            rows = data['pParamsEvents']['KLEVP_EVENT_RANGE_ARRAY']
            if len(rows) != end - start:
                raise RuntimeError('Incomplete event list')
            yield from rows
    finally:
        api('EventProcessing.ReleaseIterator', strIteratorId=it)


DETECTIONS = dict(zip(map(str, range(60, 72)),
                      'virus trojan malware backdoor worm riskware adware pornware packed behavioral phishing mallink'.split()))
DETECTIONS['-1'] = 'notvirus'
DETECTION_FILTER = '(|(event_type="GNRL_EV_VIRUS_FOUND")(event_type="GNRL_EV_VIRUS_FOUND_BY_KSN"))'
ATTACK_FILTER = '(|(event_type="GNRL_EV_ATTACK_DETECTED")(event_type="GNRL_EV_PLC_ATTACK_DETECTED"))'
EVENT_FILTER = ('(|(GNRL_EA_SEVERITY=3)(GNRL_EA_SEVERITY=4)' + DETECTION_FILTER + ATTACK_FILTER +
                '(event_type="GNRL_EV_OBJECT_CURED")(event_type="GNRL_EV_OBJECT_DELETED")'
                '(event_type="GNRL_EV_OBJECT_NOTCURED")(event_type="GNRL_EV_OBJECT_QUARANTINED")'
                '(event_type="GNRL_EV_SUSPICIOUS_OBJECT_FOUND"))')


def events(api, now, cfg):
    start = now - cfg.get('event_seconds', 600)
    since = dt.datetime.fromtimestamp(start, dt.timezone.utc).strftime('%Y-%m-%dT%H:%M:%SZ')
    query = api('EventProcessingFactory.CreateEventProcessing2', lifetimeSec=60,
                pFilter={'KLEVP_EVENT_RISE_TIME_LEAST': {'type': 'datetime', 'value': since},
                         'KLEVP_RFC2254_FILTER': EVENT_FILTER},
                vecFieldsToReturn=['rise_time', 'event_type', 'host_id', 'hostname', 'GNRL_EA_SEVERITY', 'GNRL_EA_PARAM_8'],
                vecFieldsToOrder=[])
    result = dict.fromkeys('critical errors found cured deleted quarantined notcured suspicious attack other'.split(), 0)
    result.update(dict.fromkeys(DETECTIONS.values(), 0))
    affected = set()
    attacked = set()
    for row in records(api, query, cfg.get('event_limit', 25000)):
        if not start <= epoch(row['rise_time']) <= now:
            continue
        result['critical'] += row['GNRL_EA_SEVERITY'] == 4
        result['errors'] += row['GNRL_EA_SEVERITY'] == 3
        kind = row['event_type']
        device = row.get('hostname') or row.get('host_id')
        if kind in ('GNRL_EV_VIRUS_FOUND', 'GNRL_EV_VIRUS_FOUND_BY_KSN'):
            result['found'] += 1
            result[DETECTIONS.get(str(row.get('GNRL_EA_PARAM_8')), 'other')] += 1
            if device:
                affected.add(device)
        elif kind in ('GNRL_EV_OBJECT_CURED', 'GNRL_EV_OBJECT_DELETED', 'GNRL_EV_OBJECT_NOTCURED', 'GNRL_EV_OBJECT_QUARANTINED'):
            result[kind.rsplit('_', 1)[1].lower()] += 1
        elif kind == 'GNRL_EV_SUSPICIOUS_OBJECT_FOUND':
            result['suspicious'] += 1
        elif kind in ('GNRL_EV_ATTACK_DETECTED', 'GNRL_EV_PLC_ATTACK_DETECTED'):
            result['attack'] += 1
            if device:
                attacked.add(device)
    result['affected'] = len(affected)
    result['attacked'] = len(attacked)
    return result


def device_ip(api, uid, cache):
    if not uid:
        return ''
    if uid not in cache:
        try:
            names = ['KLHST_WKS_CONNECT_IP_LONG','KLHST_WKS_IP_LONG']
            info = api('HostGroup.GetHostInfo',strHostName=uid,pFields2Return=names)['PxgRetVal']
            ip = next((int(info.get(k) or 0) for k in names if int(info.get(k) or 0)), 0)
            cache[uid] = str(ipaddress.IPv4Address(ip & 0xffffffff)) if ip else ''
        except RuntimeError:
            cache[uid] = ''  # Inventory can lose a device before event retention ends.
    return cache[uid]


def event_query(api, now, condition, fields, days=1):
    since = dt.datetime.fromtimestamp(now - days * 86400, dt.timezone.utc).strftime('%Y-%m-%dT%H:%M:%SZ')
    return api('EventProcessingFactory.CreateEventProcessing2', lifetimeSec=60,
                pFilter={'KLEVP_EVENT_RISE_TIME_LEAST': {'type':'datetime','value':since},
                         'KLEVP_EVENT_RISE_TIME_GREATEST': {'type':'datetime','value':dt.datetime.fromtimestamp(now,dt.timezone.utc).strftime('%Y-%m-%dT%H:%M:%SZ')},
                         'KLEVP_RFC2254_FILTER': condition},
                vecFieldsToReturn=(['event_db_id','rise_time']+fields if fields==['GNRL_EA_PARAM_3'] else
                                  ['event_db_id','rise_time','hostname','hostdn','event_type'] + fields if fields else ['hostname','host_id']),
                vecFieldsToOrder=[{'type':'params','value':{'Name':'rise_time','Asc':False}}] if fields else [])


def attack_source(value):
    if not value:
        return ''
    try:
        text = str(value).strip()
        if len(text) == 32:
            return str(ipaddress.IPv6Address(int(text,16)))
        return str(ipaddress.ip_address(int(text) if text.isdecimal() else text))
    except ValueError:
        return ''


def logins(api, now, cfg):
    extra = cfg.get('monitoring_users', [])
    if not isinstance(extra,list) or any(not isinstance(u,str) or not u.strip() for u in extra):
        raise RuntimeError('Invalid monitoring_users list')
    ignored = {name.strip().casefold() for name in [cfg['user'], *extra]}
    # Never interpolate arbitrary account names into the KSC filter language.
    exclude = ''.join(f'(!(GNRL_EA_PARAM_3="{u}"))' for u in sorted(ignored)
                      if re.fullmatch(r'[a-z0-9_@.-]+',u))
    condition = '(event_type="KLAUD_EV_SERVERCONNECT")'
    if exclude:
        condition = '(&'+condition+exclude+')'
    query = event_query(api,now,condition,['GNRL_EA_PARAM_3'])
    rows = []
    count = size = 0
    for r in records(api,query,cfg.get('event_limit',25000)):
        user = (r.get('GNRL_EA_PARAM_3') or '').strip()
        if not user or user.casefold() in ignored:
            continue
        count += 1
        entry = dict(id=str(r['event_db_id']),ts=epoch(r['rise_time']),user=user[:255])
        size += len(json.dumps(entry,ensure_ascii=False).encode())+2
        if size <= 55000 and len(rows)<200:
            rows.append(entry)
    return dict(rows=rows,count=count,omitted=count-len(rows))


def week(api, now, cfg):
    # A device seen on multiple days must be counted just once across the full week.
    query = event_query(api, now, ATTACK_FILTER, [], days=7)
    devices = set()
    count = 0
    for row in records(api,query,cfg.get('weekly_event_limit',100000)):
        count += 1
        uid = row.get('hostname') or row.get('host_id')
        if uid:
            devices.add(uid)
    return dict(count=count,devices=len(devices))


def attacks(api, now, cfg):
    query = event_query(api, now, ATTACK_FILTER, ['host_id'] + ['GNRL_EA_PARAM_'+str(i) for i in range(1,6)])
    devices, addresses, rows = set(), {}, []
    count = 0
    for r in records(api,query,cfg.get('event_limit',25000)):
        uid = r.get('hostname')
        if uid or r.get('host_id'):
            devices.add(uid or r['host_id'])
        count += 1
        if not cfg.get('detection_details',True) or len(rows)>=40:
            continue
        plc = r['event_type']=='GNRL_EV_PLC_ATTACK_DETECTED'
        source = attack_source(r.get('GNRL_EA_PARAM_3'))
        if not plc and source in ('','0.0.0.0'):
            source = attack_source(r.get('GNRL_EA_PARAM_5'))
        verdict = ('PLC: '+str(r.get('GNRL_EA_PARAM_2',''))) if plc else r.get('GNRL_EA_PARAM_1')
        rows.append(dict(id=str(r['event_db_id']),ts=epoch(r['rise_time']),host=(r.get('hostdn') or '')[:128],
                         ip=device_ip(api,uid,addresses),source=source,verdict=(verdict or r['event_type'])[:128],
                         protocol='' if plc else str(r.get('GNRL_EA_PARAM_2') or '')[:16],
                         port='' if plc else str(r.get('GNRL_EA_PARAM_4') or '')[:8]))
    return dict(rows=rows,devices=len(devices),count=count)


OUTCOMES = {'GNRL_EV_OBJECT_DELETED':'Удалён', 'GNRL_EV_OBJECT_CURED':'Вылечен',
            'GNRL_EV_OBJECT_QUARANTINED':'В карантине', 'GNRL_EV_OBJECT_NOTCURED':'Не вылечен',
            'GNRL_EV_OBJECT_BLOCKED':'Заблокирован', 'GNRL_EV_OBJECT_PASSED':'Пропущен'}


def object_uid(row):
    if row.get('GNRL_EA_PARAM_6'):
        return row['GNRL_EA_PARAM_6']
    m = re.search(r'(?:Уникальный идентификатор|Unique identifier|Unique ID):\s*([^;\n]+)',
                  row.get('GNRL_EA_DESCRIPTION') or '',re.I)
    return m[1].strip() if m else None


def outcomes(api, now, cfg, detections):
    # Never infer a result from path or display name alone. IDs stay in memory.
    targets = {}
    for row in detections:
        key = (row.get('hostname'),object_uid(row))
        if all(key):
            targets.setdefault(key,[]).append(row)
    if not targets:
        return {}
    query = event_query(api,now,'(|'+''.join(f'(event_type="{k}")' for k in OUTCOMES)+')',
                      ['GNRL_EA_PARAM_6','GNRL_EA_DESCRIPTION'])
    latest = {}
    for action in records(api,query,cfg.get('event_limit',25000)):
        candidates = targets.get((action.get('hostname'),object_uid(action)),[])
        order = (epoch(action['rise_time']),int(action['event_db_id']))
        valid = [d for d in candidates if (epoch(d['rise_time']),int(d['event_db_id'])) <= order]
        if valid:
            event = max(valid,key=lambda d:(epoch(d['rise_time']),int(d['event_db_id'])))
            key = event['event_db_id']
            latest[key] = max(latest.get(key,((0,0),'')),(order,OUTCOMES[action['event_type']]))
    return {key:v[1] for key,v in latest.items()}


def details(api, now, cfg):
    query = event_query(api,now,DETECTION_FILTER,['GNRL_EA_PARAM_2','GNRL_EA_PARAM_5','GNRL_EA_PARAM_6',
                                              'GNRL_EA_PARAM_8','GNRL_EA_DESCRIPTION'])
    it = query['strIteratorId']
    try:
        count = api('EventProcessing.GetRecordCount',strIteratorId=it)['PxgRetVal']
        rows = []
        if count:
            page = api('EventProcessing.GetRecordRange',strIteratorId=it,nStart=0,nEnd=min(count,40)-1)
            rows = page['pParamsEvents']['KLEVP_EVENT_RANGE_ARRAY']
            if not rows:
                raise RuntimeError('Empty detection page')
    finally:
        api('EventProcessing.ReleaseIterator',strIteratorId=it)
    addresses, result = {}, []
    results = outcomes(api,now,cfg,rows)
    size = 0
    for row in rows:
        uid = row.get('hostname')
        # Keep only the type label from the description, never the whole event or user fields.
        match = re.search(r'(?:^|;\s*)(?:Тип обнаруженного объекта|Detected object type):\s*([^;\n]{1,80})',
                          row.get('GNRL_EA_DESCRIPTION') or '', re.I)
        kind = match[1].strip() if match else DETECTIONS.get(str(row.get('GNRL_EA_PARAM_8')), '')
        entry = dict(id=str(row['event_db_id']),ts=epoch(row['rise_time']),host=(row.get('hostdn') or '')[:255],
                     ip=device_ip(api,uid,addresses),path=(row.get('GNRL_EA_PARAM_2') or '')[:1024],
                     outcome=results.get(row['event_db_id'],'Нет подтверждения'),
                     detection=(row.get('GNRL_EA_PARAM_5') or '')[:256],kind=kind)
        size += len(json.dumps(entry,ensure_ascii=False).encode()) + 2
        if size > 56000:
            break
        result.append(entry)
    return {'rows':result, 'omitted':count-len(result)}


def jobs(api, now, cfg):
    it = api('Tasks.ResetTasksIterator', nGroupId=0, bGroupIdSignificant=False, bIncludeSupergroups=True,
             strProductName='1093', strVersion='', strComponentName='', strInstanceId='', strTaskName='')['strTaskIteratorId']
    result = {}
    try:
        while True:
            task = api('Tasks.GetNextTask', strTaskIteratorId=it).get('pTaskData')
            if not task:
                break
            kind = {'KLSRV_TSK_BACKUP': 'backup', 'DoUpdate': 'update'}.get(task['TASK_NAME'])
            if not kind:
                continue
            key = task['TASK_UNIQUE_ID']
            q = api('Tasks.GetTaskHistory', strTask=key, pFields2Return=['event_type','task_new_state','rise_time'],
                    pSortFields=[{'type':'params', 'value':{'Name':'rise_time', 'Asc':False}}],
                    strHostName='', pFilter={'KLEVP_EVENT_TYPE': 'KLPRCI_TaskState'})
            # The newest terminal state and last success suffice even for long histories.
            state = success = latest = 0
            with closing(records(api, q, 50000, page_size=100, newest_only=True)) as history:
                for row in history:
                    if row['event_type'] != 'KLPRCI_TaskState' or row.get('task_new_state') not in (3, 4):
                        continue
                    timestamp = epoch(row['rise_time'])
                    if success and timestamp < success:
                        break
                    if not state or (timestamp == latest and row['task_new_state'] == 3):
                        latest, state = timestamp, row['task_new_state']
                    if state == 3 and row['task_new_state'] == 4 and timestamp < latest:
                        success = timestamp
                        break
                    if row['task_new_state'] == 4:
                        success = timestamp
            result[key] = dict(name=task['TASK_INFO_PARAMS']['DisplayName'], kind=kind, state=state, success=success)
    finally:
        api('Tasks.ReleaseTasksIterator', strTaskIteratorId=it)
    return {'jobs': result, 'backups': sum(j['kind'] == 'backup' for j in result.values())}


def totals(api, now, cfg):
    def stamp(ts):
        return {'type':'datetime', 'value':dt.datetime.fromtimestamp(ts, dt.timezone.utc).strftime('%Y-%m-%dT%H:%M:%SZ')}
    result = {}
    for days in (1, 7, 30):
        # One filtered server-side count per period, not a sum of overlapping snapshots.
        filters = {'KLEVP_EVENT_RISE_TIME_LEAST':stamp(now - days * 86400),
                   'KLEVP_EVENT_RISE_TIME_GREATEST':stamp(now),
                   'KLEVP_RFC2254_FILTER':DETECTION_FILTER}
        query = api('EventProcessingFactory.CreateEventProcessing2', lifetimeSec=60, pFilter=filters,
                    vecFieldsToReturn=['event_db_id'], vecFieldsToOrder=[])
        it = query['strIteratorId']
        try:
            result[f'found_{days}d'] = api('EventProcessing.GetRecordCount',strIteratorId=it)['PxgRetVal']
        finally:
            api('EventProcessing.ReleaseIterator',strIteratorId=it)
    return result


def expiry(der):
    line = subprocess.check_output(['openssl','x509','-inform','DER','-noout','-enddate'],
                                   input=der, timeout=3, stderr=subprocess.DEVNULL)
    return int(ssl.cert_time_to_seconds(line.decode().strip().split('=',1)[1]))


def web(cfg, stats):
    # Public, anonymous probes must never carry KSC credentials or follow redirects.
    context = ssl.SSLContext(ssl.PROTOCOL_TLS_CLIENT)
    context.check_hostname = False
    context.verify_mode = ssl.CERT_NONE
    result = {'enabled':int(bool(cfg.get('web_port',8080)))}
    for key, host, port in [('api', cfg['host'], cfg.get('port',13299)),
                            ('web', cfg.get('web_host',cfg['host']), cfg.get('web_port',8080))]:
        if not port:
            continue
        with closing(http.client.HTTPSConnection(host,port,context=context,timeout=5)) as conn:
            try:
                conn.connect()
                result[key+'_expiry'] = expiry(conn.sock.getpeercert(True))
                if key == 'web':
                    stats['requests'] += 1
                    conn.request('GET','/login')
                    response = conn.getresponse()
                    body = response.read(524288)
                    stats['bytes'] += len(body)
                    result['login'] = int(response.status == 200 and b'login-form' in body)
            except (OSError, http.client.HTTPException) as exc:
                if isinstance(exc, FileNotFoundError):
                    raise
                if key == 'web':
                    result['login'] = 0
                else:
                    result['api_expiry'] = 0
    return dict(result,ok=1,error='')


CHECKS = {fn.__name__: fn for fn in (server, fleet, licenses, events, jobs, totals, details, attacks, week, logins)}


def collect(cfg, section, stats=None):
    if stats is None:
        stats = counters()
    if section == 'details' and cfg.get('detection_details', True) is not True:
        return dict(rows=[],omitted=0,ok=1,error='')
    if section == 'web':
        return web(cfg,stats)
    if not cfg.get('user') or not cfg.get('password'):
        raise RuntimeError('Missing monitoring credentials')
    api = API(cfg,stats)
    try:
        return dict(CHECKS[section](api, int(time.time()), cfg), ok=1, error='')
    finally:
        api.conn.close()


def duration(value):
    match = re.fullmatch(r'([1-9][0-9]{0,7})([smhd]?)', value)
    if not match:
        raise RuntimeError('Expected a positive duration: seconds or s/m/h/d')
    return int(match[1]) * {'':1, 's':1, 'm':60, 'h':3600, 'd':86400}[match[2]]


def counters():
    return dict(requests=0,bytes=0,records=0)


def run(argv):
    start = time.monotonic()
    stats = counters()
    try:
        profile, section, *args = argv
        if not re.fullmatch('[A-Za-z0-9_-]{1,64}', profile) or (section not in CHECKS and section != 'web'):
            raise ValueError()
        config = json.loads(Path('/etc/zabbix/kscl', profile + '.json').read_text())
        if args:
            names = {'fleet': ('fresh_seconds', 'bases_seconds'), 'events': ('event_seconds',)}.get(section, ())
            if len(args) != len(names):
                raise RuntimeError('Unexpected check parameters')
            config.update(zip(names, map(duration, args)))
        result = collect(config, section, stats)
        stats['partial'] = int(bool(result.get('omitted')) or (section=='attacks' and config.get('detection_details',True)
                               and result['count']>len(result['rows'])))
        if len(json.dumps(result,ensure_ascii=False).encode()) > 59600:
            raise RuntimeError('Output exceeds 60 KB; reduce detail selection')
        stats['last_success'] = int(time.time())
    except Exception as exc:
        result = {'ok':0, 'error':str(exc) if type(exc) is RuntimeError else type(exc).__name__}
        stats['partial'] = 1
    stats['ms'] = round((time.monotonic()-start)*1000)
    result['collector'] = stats
    return result


if __name__ == '__main__':
    print(json.dumps(run(sys.argv[1:]),ensure_ascii=False))
