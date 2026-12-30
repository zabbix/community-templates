"""Configure KSCL 15.1/16.0 monitoring with Zabbix Agent 2 autoregistration."""
import argparse
import getpass
import glob
import grp
import json
import os
import re
import shutil
import socket
import stat
import subprocess
import sys
import tempfile
import time
from contextlib import closing
from pathlib import Path
from zipfile import ZipFile

CONF = Path('/etc/zabbix/kscl-monitor')
LIB = Path('/usr/local/libexec/kscl-monitor')
PROFILE = Path('/etc/zabbix/kscl/hybrid.json')
MAIN = Path('/etc/zabbix/zabbix_agent2.conf')
UNIT = 'zabbix-agent2.service'
DROPIN = Path('/etc/systemd/system/zabbix-agent2.service.d/kscl-monitor.conf')
AGENT = '/usr/sbin/zabbix_agent2'
PSK_IDENTITY = 'kscl-enrollment'
PSK_NOTE = f'''Важно: PSK общий для всех KSCL (идентификатор: {PSK_IDENTITY}).
Для замены выполните один раз в закрытом терминале: openssl rand -hex 32
Укажите результат в Zabbix: Администрирование → Общие → Авторегистрация → PSK.
Обновите также PSK в разделе «Шифрование» существующих узлов и на всех агентах.
Для ключа, которым управляет установщик, повторите команду установки с --change-psk.'''
SERVICE = '''[Service]
StateDirectory=kscl-monitor
StateDirectoryMode=0700
RuntimeDirectory=kscl-monitor
RuntimeDirectoryMode=0700
'''


def agent_config(template, objects, host, server):
    for name in (host, server):
        if not all(re.fullmatch(r'[A-Za-z0-9](?:[A-Za-z0-9-]{0,61}[A-Za-z0-9])?', label)
                   for label in name.split('.')):
            raise ValueError('Expected a DNS name without protocol, port or path')
    if '.' not in host or len(host) > 128 or host.split('.')[-1].isdigit():
        raise ValueError('Specify the KSCL FQDN with --host, e.g. kscl.example.org')
    keys = [i['key'] for i in template['items'] + template['discovery_rules'] if i['type'] == 'ZABBIX_ACTIVE']
    params = []
    for key in keys:
        if key.startswith('kscl.get.'):
            section = key[len('kscl.get.'):]
            if not re.fullmatch('[a-z.]+', section):
                raise ValueError('Invalid UserParameter')
            params.append(f'UserParameter={key},/usr/bin/python3 -B {LIB}/poll.py {section}')
    if set(objects) != {'services', 'ports'} or not all(isinstance(v, list) for v in objects.values()):
        raise ValueError('Expected services and ports arrays')
    for name in objects['services']:
        if not isinstance(name, str) or not re.fullmatch(r'[a-zA-Z0-9_@.-]{1,128}', name):
            raise ValueError('Invalid unit')
        keys.append(f'systemd.unit.info[{name}.service,ActiveState]')
    for port in objects['ports']:
        if type(port) is not int or not 1 <= port <= 65535:
            raise ValueError('Invalid port')
        keys.append(f'net.tcp.port[127.0.0.1,{port}]')
    if len(set(keys)) != len(keys):
        raise ValueError('Duplicate check in objects.json or template')
    config = f'''Hostname={host}
ServerActive={server}:10051
TLSConnect=psk
TLSPSKIdentity={PSK_IDENTITY}
TLSPSKFile={CONF}/active.psk
Timeout=25
RefreshActiveChecks=30
ForceActiveChecksOnStart=1
EnablePersistentBuffer=1
PersistentBufferPeriod=2h
PersistentBufferFile=/var/lib/kscl-monitor/buffer.db
'''
    config += ''.join('AllowKey=' + key + '\n' for key in keys) + 'DenyKey=*\n'
    return config, '\n'.join(params)+'\n'


def run(*cmd):
    subprocess.run(cmd, check=True, cwd='/')


def ensure_agent():
    hint = ('Установка остановлена. Нужны пакеты zabbix-agent2 версии 7.x (рекомендуется 7.0 LTS) '
            'и openssl. Проверьте репозитории ОС или установите пакеты вручную и повторите запуск.')
    try:
        if not Path(AGENT).is_file():
            manager = next((p for p in ('apt-get', 'dnf', 'yum') if shutil.which(p)), None)
            if not manager:
                raise RuntimeError(hint)
            run(manager, 'install', '-y', 'zabbix-agent2', 'openssl')
        if not shutil.which('openssl') or not re.search(rb'\b7\.\d+\.', subprocess.check_output([AGENT, '-V'])):
            raise RuntimeError(hint)
    except (OSError, subprocess.CalledProcessError) as exc:
        raise RuntimeError(f'{exc}\n{hint}') from exc


def configure_main(text, host, server):
    """Only replace factory defaults. An existing PSK agent keeps its own transport and key policy."""
    include = f'Include={CONF}/agent.conf'
    managed = include in text.splitlines()
    if managed and not (CONF / 'agent.conf').is_file():
        raise RuntimeError('Missing KSCL agent include, restore it before updating')
    settings = {}
    for line in text.splitlines():
        key, _, value = line.strip().partition('=')
        if key and not key.startswith('#'):
            settings[key.strip()] = value.strip()
    shared = settings.get('TLSConnect') == 'psk'
    if shared:
        if (settings.get('Hostname') != host or settings.get('ServerActive') not in (server, server+':10051')
                or settings.get('TLSPSKIdentity') != PSK_IDENTITY or not settings.get('TLSPSKFile')):
            raise RuntimeError('Existing PSK agent: check Hostname, ServerActive and PSK settings; no changes made')
    else:
        defaults = {'Server': '127.0.0.1', 'ServerActive': '127.0.0.1', 'Hostname': 'Zabbix server'}
        if (any(settings.get(k, v) != v for k, v in defaults.items()) or
                any(k.startswith(('TLS', 'AllowKey', 'DenyKey', 'UserParameter', 'HostnameItem')) for k in settings)):
            raise RuntimeError('Existing agent is not a factory configuration. Configure active TLS PSK in the main file first.')
        text = ''.join(
            line for line in text.splitlines(keepends=True) if line.partition('=')[0].strip() not in defaults)
    if managed:
        if shared != ('ServerActive=' not in (CONF / 'agent.conf').read_text()):
            raise RuntimeError('Agent transport configuration changed; check the KSCL include')
        return text, shared
    return text.rstrip() + '\n' + include + '\n', shared


def metadata_line(main_text):
    # Agent 2 uses one value across the entire Include tree. Never shadow an
    # existing registration rule, including a dynamically generated value.
    found = []
    visited = set()
    def scan(path, text):
        if path in visited:
            return
        visited.add(path)
        for line in text.splitlines():
            key, _, value = line.partition('=')
            key, value = key.strip(), value.strip()
            if key in ('HostMetadata', 'HostMetadataItem'):
                found.append((path, key, value))
            elif key == 'Include':
                pattern = os.path.normpath(path.parent / value)
                for name in sorted(glob.glob(pattern)):
                    child = Path(name)
                    if child == CONF / 'agent.conf' or not child.is_file():
                        continue
                    scan(child, child.read_text())
    scan(MAIN, main_text)
    if not found:
        return 'HostMetadata=KSCL-LINUX\n'
    if len(found) > 1:
        raise RuntimeError('Оставьте только один HostMetadata или HostMetadataItem: ' +
                           ', '.join(str(p) for p, _, _ in found))
    path, key, value = found[0]
    if key == 'HostMetadataItem':
        print(f'Проверьте, что HostMetadataItem в {path} возвращает KSCL-LINUX.')
    elif 'KSCL-LINUX' not in value:
        raise RuntimeError(f'Добавьте KSCL-LINUX к существующему HostMetadata в {path}, '
                           'например HostMetadata=LINUX,KSCL-LINUX. Проверьте правила точного совпадения.')
    return ''


def shared_psk(source, change):
    path = CONF / 'active.psk'
    if source is not None:
        info = source.lstat()
        if not stat.S_ISREG(info.st_mode) or info.st_uid or info.st_mode & 0o077:
            raise ValueError('Use a regular root-owned PSK file with mode 0600')
        value = source.read_bytes().strip()
    elif not change and path.exists():
        if f'TLSPSKIdentity={PSK_IDENTITY}' not in (CONF / 'agent.conf').read_text().splitlines():
            raise RuntimeError('Прежний идентификатор PSK. Согласуйте замену в Zabbix и запустите с --change-psk.')
        value = path.read_bytes().strip()
    else:
        if not sys.stdin.isatty():
            raise RuntimeError('Для ввода общего PSK нужен терминал или --psk-file')
        value = getpass.getpass(f'Общий PSK авторегистрации Zabbix ({PSK_IDENTITY}): ').strip().encode()
    if not re.fullmatch(rb'[0-9a-fA-F]{64}', value):
        raise ValueError('Общий PSK должен содержать 64 шестнадцатеричных символа')
    return value + b'\n'


def write(path, data, mode=0o640):
    with tempfile.NamedTemporaryFile(dir=path.parent, delete=False) as f:
        try:
            f.write(data if isinstance(data, bytes) else data.encode())
            f.flush()
            if path == MAIN:
                info = MAIN.stat()
                os.fchown(f.fileno(), info.st_uid, info.st_gid)
                mode = info.st_mode & 0o777
            else:
                os.fchown(f.fileno(), 0, grp.getgrnam('zabbix').gr_gid)
            os.fchmod(f.fileno(), mode)
            os.replace(f.name, path)
        finally:
            Path(f.name).unlink(missing_ok=True)


def main():
    import cert_sync
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--server', required=True, help='Zabbix server or proxy (DNS or IPv4)')
    parser.add_argument('--host', default=socket.getfqdn(), help='KSCL FQDN (default: local FQDN)')
    parser.add_argument('--psk-file', type=Path, help='Read the shared Zabbix PSK from a root-only file')
    parser.add_argument('--change-psk', action='store_true', help='Prompt for the replacement shared PSK')
    parser.add_argument('--certificate', type=Path, default=cert_sync.SOURCE,
                        help=f'Trusted local PEM chain (automatic sync only for {cert_sync.SOURCE})')
    auth = parser.add_mutually_exclusive_group()
    auth.add_argument('--create-user', metavar='ADMIN', help='Explicitly provision zabbix-monitor via an internal KSC administrator')
    auth.add_argument('--password-stdin', action='store_true', help='Read existing monitor password from stdin')
    auth.add_argument('--change-password', action='store_true', help='Prompt for updated monitor password')
    args = parser.parse_args()
    if os.geteuid() or not Path('/run/systemd/system').is_dir():
        parser.error('Run as root on the KSCL systemd host')
    os.umask(0o077)
    if not sys.argv[0].endswith('.pyz'):
        parser.error('Run python3 tools/build.py first, then use install-kscl.pyz')
    import kscl
    import create_monitor
    with ZipFile(sys.argv[0]) as bundle:
        template = json.loads(bundle.read('checks.json'))
        files = {LIB / name: bundle.read(name) for name in ('poll.py', 'archive.py', 'kscl.py')}
        schedule = bundle.read('schedule.json')
        autosync = args.certificate == cert_sync.SOURCE
        if autosync:
            files.update({cert_sync.SCRIPT: bundle.read('cert_sync.py'),
                          cert_sync.UNIT: cert_sync.SERVICE_TEXT, cert_sync.TIMER: cert_sync.TIMER_TEXT})
        elif any(os.path.lexists(p) for p in (cert_sync.UNIT, cert_sync.TIMER, cert_sync.SCRIPT)):
            parser.error('Remove the existing KSCL certificate sync before selecting a custom certificate')
    objects_file = CONF / 'objects.json'
    objects = json.loads(objects_file.read_bytes()) if objects_file.exists() else {'services': [], 'ports': []}
    config, params = agent_config(template, objects, args.host, args.server)
    if not Path('/run/systemd/units/invocation:kladminserver_srv.service').is_symlink():
        raise RuntimeError('Start kladminserver_srv.service first; systemd invocation IDs are required')
    if Path('/etc/systemd/system/kscl-monitor.service').exists():
        raise RuntimeError('Existing standalone kscl-monitor.service detected; do not run both agents')
    if DROPIN.exists() and DROPIN.read_text() != SERVICE:
        raise RuntimeError(f'Refusing to replace unrelated settings {DROPIN}')
    args.certificate = args.certificate.absolute()
    certificate = cert_sync.read_chain(args.certificate)
    cert_sync.verify(certificate)
    if not args.password_stdin and not PROFILE.exists() and not sys.stdin.isatty():
        parser.error('Use a terminal or --password-stdin')
    ensure_agent()
    if MAIN.is_symlink() or not MAIN.is_file():
        raise RuntimeError(f'Expected a regular file: {MAIN}')
    original = MAIN.read_text()
    main_config, external_tls = configure_main(original, args.host, args.server)
    metadata = metadata_line(main_config)
    legacy = CONF / 'userparameters.d'
    if legacy.exists():
        cert_sync.check_path(legacy / 'kscl.conf')
        if any(p.name != 'kscl.conf' or p.read_text() != params for p in legacy.glob('*.conf')):
            raise RuntimeError(f'Move custom UserParameters from {legacy} to a standard agent include first')
    if PROFILE.exists() and not (CONF / 'agent.conf').exists():
        raise RuntimeError(f'Refusing to replace unrelated profile {PROFILE}')
    if external_tls:
        if args.psk_file or args.change_psk:
            raise RuntimeError('TLSPSKFile задан в основном конфиге Agent 2. Обновите его отдельно.')
        config = ''
    else:
        files[CONF / 'active.psk'] = shared_psk(args.psk_file, args.change_psk)
    config += metadata + params
    cfg = dict(host='127.0.0.1', port=13299, certificate=certificate, user='zabbix-monitor')
    if args.password_stdin:
        password = sys.stdin.readline().rstrip('\r\n')
    elif PROFILE.exists() and not args.change_password:
        password = json.loads(PROFILE.read_bytes())['password']
    elif args.create_user:
        if not sys.stdout.isatty():
            parser.error('Account creation requires an interactive terminal')
        admin = kscl.API(dict(cfg, user=args.create_user, password=getpass.getpass('KSC administrator password: ')))
        with closing(admin.conn):
            password = create_monitor.create(admin)
        print('Store the generated zabbix-monitor password securely:', password)
    else:
        password = getpass.getpass('KSC zabbix-monitor password: ')
    if not password:
        parser.error('Empty password')
    cfg['password'] = password
    monitor = kscl.API(cfg)
    with closing(monitor.conn):
        create_monitor.verify_access(monitor)
    for directory in (CONF, LIB, PROFILE.parent):
        if not directory.exists():
            run('install', '-d', '-m', '0750', '-o', 'root', '-g', 'zabbix', str(directory))
        if directory.is_symlink() or directory.stat().st_uid or directory.stat().st_mode & 0o022:
            raise RuntimeError(f'Unsafe directory {directory}')
    cfg['certificate'] = str(CONF / 'server.pem')
    if not DROPIN.parent.exists():
        run('install', '-d', '-m', '0755', str(DROPIN.parent))
    cert_sync.check_path(cert_sync.TARGET)
    if autosync:
        for path in (cert_sync.SCRIPT, cert_sync.UNIT, cert_sync.TIMER):
            cert_sync.check_path(path)
    files.update({cert_sync.TARGET: certificate, PROFILE: json.dumps(cfg),
                  CONF / 'agent.conf': config, DROPIN: SERVICE})
    if main_config != original:
        backup = CONF / 'agent.before-kscl'
        if not backup.exists():
            write(backup, original, 0o600)
        files[MAIN] = main_config
    if not objects_file.exists():
        files[objects_file] = json.dumps(objects, indent=2)+'\n'
    if not (CONF / 'schedule.json').exists():
        files[CONF / 'schedule.json'] = schedule
    previous = {p: p.read_bytes() if p.exists() else None for p in files}
    active = subprocess.call(['systemctl', 'is-active', '--quiet', UNIT]) == 0
    restarting = False
    public = (DROPIN, cert_sync.UNIT, cert_sync.TIMER)
    enabling = False
    try:
        for path, content in files.items():
            if path == cert_sync.TARGET:
                cert_sync.verify(content)
            write(path, content, 0o644 if path in public else 0o640)
        run('runuser', '-u', 'zabbix', '--', AGENT, '-c', str(MAIN), '-T')
        run('runuser', '-u', 'zabbix', '--', '/usr/bin/python3', '-B', str(LIB / 'poll.py'), 'discovery.ports')
        run('systemctl', 'daemon-reload')
        restarting = True
        run('systemctl', 'restart', UNIT)
        time.sleep(2)
        run('systemctl', 'is-active', '--quiet', UNIT)
        run('systemctl', 'enable', UNIT)
        if autosync:
            enabling = previous[cert_sync.TIMER] is None
            run('systemctl', 'enable', '--now', cert_sync.TIMER.name)
    except BaseException:
        if enabling:
            subprocess.run(['systemctl', 'disable', '--now', cert_sync.TIMER.name])
        if restarting and not active:
            subprocess.run(['systemctl', 'stop', UNIT])
        for path, content in previous.items():
            if content is None:
                path.unlink(missing_ok=True)
            else:
                write(path, content, 0o644 if path in public else 0o640)
        run('systemctl', 'daemon-reload')
        if restarting and active:
            run('systemctl', 'restart', UNIT)
        raise
    old_params = legacy / 'kscl.conf'
    if old_params.is_file() and old_params.read_text() == params:
        old_params.unlink()
        if not any(legacy.iterdir()):
            legacy.rmdir()
    print(f'Шаблон: {template["template"]}\nИмя узла сети: {args.host}')
    print('Агент запущен. Проверьте появление узла и agent.ping в Zabbix.')
    print(PSK_NOTE)


if __name__ == '__main__':
    try:
        main()
    except Exception as exc:
        sys.exit(str(exc) if isinstance(exc, (RuntimeError, OSError, subprocess.CalledProcessError, ValueError)) else type(exc).__name__)
