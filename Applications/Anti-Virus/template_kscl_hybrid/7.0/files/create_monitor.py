#!/usr/bin/env python3
"""Provision a dedicated internal account locally on KSC Linux."""
import argparse
from contextlib import closing
import getpass
import secrets
import sys
from pathlib import Path

from kscl import API
import cert_sync

USER = 'zabbix-monitor'
ROLE = 'Zabbix Monitoring'
AREAS = {'FUNC_AREA_COMMON', 'FUNC_AREA_GLOPER_SRV'}
PRODUCT = '1093'
VERSION = '1.0.0.0'


def pack(data):
    return {'type': 'params', 'value': {
        key: pack(value) if isinstance(value, dict) else value for key, value in data.items()}}


def verify_access(api):
    # Check the effective session, not just the role definition. Other grants may be inherited.
    rights = {}
    for mask in (1, 2, 4, 16, *(1 << n for n in range(9, 30))):
        result = api('HstAccessControl.GetAccessibleFuncAreas', lGroupId=-1, dwAccessMask=mask,
                     szwProduct=PRODUCT, szwVersion=VERSION, bInvert=False)
        if result['pFuncAreasArray']:
            rights[mask] = set(result['pFuncAreasArray'])
    if rights != {1: {f'{PRODUCT}|{VERSION}|{area}' for area in AREAS}}:
        raise RuntimeError('Unexpected effective rights at Administration Server scope')


def create(api):
    users = api('SecurityPolicy.GetUsers', lUserId=-1, lVsId=0)['PxgRetVal']
    if any(u['KLSPL_USER_NAME'].strip().casefold() == USER for u in users):
        raise RuntimeError('Account already exists; no changes')
    fields = ['KLHST_ACL_ROLE_DN', 'KLHST_ACL_ROLE_ID']
    query = api('HstAccessControl.FindRoles', strFilter='', pFieldsToOrder=[],
                pFieldsToReturn=fields, lMaxLifeTime=30)
    acc = query['strAccessor']
    try:
        start = 0
        while start < query['PxgRetVal']:
            page = api('ChunkAccessor.GetItemsChunk', strAccessor=acc, nStart=start, nCount=200)
            rows = page['pChunk']['KLCSP_ITERATOR_ARRAY']
            if not rows:
                raise RuntimeError('Incomplete role list; no changes')
            if any(r['KLHST_ACL_ROLE_DN'].strip().casefold() == ROLE.casefold() for r in rows):
                raise RuntimeError('Role already exists; no changes')
            start += len(rows)
    finally:
        api('ChunkAccessor.Release', strAccessor=acc)

    permissions = [{area: dict(operation_mask=1, product=PRODUCT, version=VERSION)}
                   for area in sorted(AREAS)]
    products = pack({PRODUCT: {VERSION: {'role_perm_allowed': [pack({'data': p}) for p in permissions]}}})
    created = api('HstAccessControl.AddRole', pRoleData={
        'KLHST_ACL_ROLE_DN': ROLE, 'role_products': products})['PxgRetVal']
    role = api('HstAccessControl.GetRole', nId=created['KLHST_ACL_ROLE_ID'],
               pFieldsToReturn=fields + ['KLHST_ACL_ROLE_NAME', 'role_products'])['PxgRetVal']
    guid = created['KLHST_ACL_ROLE_NAME']
    actual = role['role_products']
    grants = [p['data'] for p in actual[PRODUCT][VERSION]['role_perm_allowed']]
    if (not guid or role['KLHST_ACL_ROLE_NAME'] != guid or role['KLHST_ACL_ROLE_DN'] != ROLE
            or set(actual) != {PRODUCT} or set(actual[PRODUCT]) != {VERSION}
            or len(grants) != len(permissions) or not all(p in grants for p in permissions)):
        raise RuntimeError('Unexpected role permissions; refusing assignment')

    password = secrets.token_urlsafe(24) + '2!aX'
    protected = api('DataProtectionApi.ProtectUtf16StringGlobally', szwPlainText=password)['PxgRetVal']
    if not protected:
        raise RuntimeError('Failed to protect password')
    uid = api('SecurityPolicy.AddUser', pUser={
        'KLSPL_USER_NAME': USER, 'KLSPL_USER_FULL_NAME': USER,
        'KLSPL_USER_PWD_ENCRYPTED': {'type': 'binary', 'value': protected}})['PxgRetVal']
    if type(uid) is not int or uid <= 0:
        raise RuntimeError('Unexpected account ID')

    def acl():
        return api('HstAccessControl.GetScObjectAcl', nObjType=1, nObjId=-1)['pAclParams']

    before = acl()
    if before.get('inherited') or any(e['account'].get('kscInternalUserId') == uid for e in before['roles']):
        raise RuntimeError('Unexpected existing assignment')
    # Append only the new binding. Never replace the server ACL.
    entry = pack({'account': {'dn': USER, 'kscInternalUserId': uid}, 'roles': [guid]})
    api('HstAccessControl.ModifyScObjectAcl', nObjType=1, nObjId=-1,
        pAclParams={'roles': [entry]}, bCheckCurrentUserAce=True)
    after = acl()
    if (any(e not in after[k] for k in ('roles', 'allowed', 'denied') for e in before[k])
            or [e['roles'] for e in after['roles'] if e['account'].get('kscInternalUserId') == uid] != [[guid]]):
        raise RuntimeError('Server ACL verification failed')
    return password


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--admin', default='ksc', help='Internal KSC administrator, not a Linux login')
    parser.add_argument('--check', action='store_true', help='Check zabbix-monitor rights only, no writes')
    parser.add_argument('--port', type=int, default=13299)
    parser.add_argument('--certificate', type=Path, default=cert_sync.SOURCE, help='Local public Open API chain')
    args = parser.parse_args()
    if not sys.stdin.isatty() or not sys.stdout.isatty():
        parser.error('Use an interactive terminal without redirection')
    account = USER if args.check else args.admin
    password = getpass.getpass(f'KSC password for {account}: ')
    if not password:
        parser.error('Empty password')
    cfg = dict(host='127.0.0.1', port=args.port, certificate=cert_sync.read_chain(args.certificate.absolute()))
    if not args.check:
        admin = API(dict(cfg, user=account, password=password))
        with closing(admin.conn):
            password = create(admin)
    monitor = API(dict(cfg, user=USER, password=password))
    with closing(monitor.conn):
        verify_access(monitor)
    print(f'{USER}: server-level read only: {", ".join(sorted(AREAS))}')
    if not args.check:
        print(f'Generated password (shown once): {password}')


if __name__ == '__main__':
    try:
        main()
    except Exception as exc:
        reason = str(exc) if type(exc) is RuntimeError else type(exc).__name__
        sys.exit(f'{reason}. Check the KSC account and role before retrying. No automatic rollback.')
