"""Publish only the locally trusted KSCL chain served on loopback."""
import base64
import grp
import os
import re
import socket
import ssl
import stat
import subprocess
import sys
import tempfile
from pathlib import Path

KSC_DIR = Path('/var/opt/kaspersky/klnagent_srv')
SOURCE = KSC_DIR / '1093/cert/klserver.cer'
TARGET = Path('/etc/zabbix/kscl-monitor/server.pem')
SCRIPT = Path('/usr/local/libexec/kscl-monitor/cert_sync.py')
UNIT = Path('/etc/systemd/system/kscl-cert-sync.service')
TIMER = UNIT.with_suffix('.timer')
SERVICE_TEXT = f'''[Unit]
Description=Verify and sync the local KSCL monitoring certificate
After=kladminserver_srv.service

[Service]
Type=oneshot
User=root
ExecStart=/usr/bin/python3 -IB {SCRIPT}
TimeoutStartSec=30
UMask=0077
NoNewPrivileges=yes
PrivateTmp=yes
ProtectHome=yes
ProtectSystem=strict
ReadWritePaths={TARGET.parent}
RestrictAddressFamilies=AF_INET
'''
TIMER_TEXT = '''[Unit]
Description=Check for local KSCL certificate rotation

[Timer]
OnBootSec=2min
OnUnitActiveSec=5min
AccuracySec=15s

[Install]
WantedBy=timers.target
'''


def check_path(path):
    if not path.is_absolute() or '..' in path.parts:
        raise ValueError('Expected an absolute path without ..')
    # Walk from / so an untrusted directory can never redirect a later lookup.
    for parent in reversed(path.parents):
        info = parent.lstat()
        if not stat.S_ISDIR(info.st_mode) or info.st_uid or info.st_mode & 0o022:
            raise ValueError(f'Unsafe directory: {parent}')
    try:
        info = path.lstat()
    except FileNotFoundError:
        return None
    if not stat.S_ISREG(info.st_mode) or info.st_uid or info.st_mode & 0o022:
        raise ValueError(f'Unsafe file: {path}')
    return info


def check_source_permissions(info, vendor):
    if info.st_uid or info.st_mode & 0o002:
        raise ValueError('Unsafe certificate source owner or world-write permission')
    if info.st_mode & 0o020 and (not vendor or info.st_gid != grp.getgrnam('kladmins').gr_gid):
        raise ValueError('Unsafe group-write permission on certificate source')


def read_chain(path):
    if not path.is_absolute() or '..' in path.parts or not path.name:
        raise ValueError('Expected an absolute certificate path without ..')
    # KSC uses setgid directories writable by kladmins. Pin each directory by
    # descriptor so a concurrent rename cannot redirect the next open.
    flags = os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK
    fd = os.open('/', flags | os.O_DIRECTORY)
    try:
        current = Path('/')
        for part in path.parts[1:]:
            current /= part
            child = os.open(part, flags | (0 if current == path else os.O_DIRECTORY), dir_fd=fd)
            os.close(fd)
            fd = child
            info = os.fstat(fd)
            check_source_permissions(info, path == SOURCE and current.is_relative_to(KSC_DIR))
        if not stat.S_ISREG(info.st_mode):
            raise ValueError('Expected a regular certificate file')
        with os.fdopen(fd, 'rb', closefd=False) as f:
            data = f.read(262145)
    finally:
        os.close(fd)
    if len(data) > 262144:
        raise ValueError('Certificate chain too large')
    return data


def verify(data):
    # Reject extra PEM objects, text and data appended inside a certificate.
    rest = data.strip()
    leaf = None
    context = ssl.SSLContext(ssl.PROTOCOL_TLS_CLIENT)
    context.check_hostname = False
    while rest:
        match = re.match(rb'-----BEGIN CERTIFICATE-----\r?\n([A-Za-z0-9+/=\r\n]+)\r?\n-----END CERTIFICATE-----', rest)
        if not match:
            raise ValueError('Expected only PEM certificates, leaf first')
        der = base64.b64decode(b''.join(match[1].split()), validate=True)
        parsed = subprocess.check_output(['/usr/bin/openssl', 'x509', '-inform', 'DER', '-outform', 'DER'],
                                         input=der, stderr=subprocess.DEVNULL, timeout=5)
        if parsed != der:
            raise ValueError('Invalid DER certificate')
        if leaf is None:
            leaf = der
        rest = rest[match.end():].lstrip()
    context.load_verify_locations(cadata=data.decode('ascii'))
    with socket.create_connection(('127.0.0.1', 13299), timeout=5) as sock:
        with context.wrap_socket(sock) as peer:
            if peer.getpeercert(binary_form=True) != leaf:
                raise ValueError('KSCL leaf certificate mismatch')


def sync(source=SOURCE, target=TARGET):
    data = read_chain(source)
    info = check_path(target)
    verify(data)
    gid = grp.getgrnam('zabbix').gr_gid
    if (info and info.st_gid == gid and stat.S_IMODE(info.st_mode) == 0o640
            and info.st_size == len(data) and target.read_bytes() == data):
        return False
    with tempfile.NamedTemporaryFile(dir=target.parent, delete=False) as f:
        try:
            f.write(data)
            f.flush()
            os.fchown(f.fileno(), 0, gid)
            os.fchmod(f.fileno(), 0o640)
            os.fsync(f.fileno())
            os.replace(f.name, target)
        finally:
            Path(f.name).unlink(missing_ok=True)
    return True


if __name__ == '__main__':
    try:
        if sync():
            print('Updated KSCL monitoring certificate')
    except Exception as exc:
        sys.exit(f'KSCL certificate not updated: {type(exc).__name__}: {exc}')
