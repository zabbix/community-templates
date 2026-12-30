# Kaspersky Security Center Linux by Zabbix Agent 2

The active agent queries the local Administration Server Open API and checks systemd services and TCP listeners. Zabbix Server or Proxy independently probes the same host over the network. This distinguishes a stopped service from a network failure or an unavailable API. No scripts on the Zabbix server, direct access to the Kaspersky database, or software on managed endpoints are required.

Author: [mykaroka](https://github.com/mykaroka/zabbix-ksc-linux). This directory contains all required agent sources. The [upstream release](https://github.com/mykaroka/zabbix-ksc-linux/releases/tag/v2.1.1) also provides a prebuilt installer, Russian localization and optional Grafana dashboards.

## Requirements

- Tested with Kaspersky Security Center Linux 15.1.0.12199 and 16.0.0.254 on Astra Linux, Web Console 16.0.378, Zabbix Server and Agent 2 7.0.10.
- On the Administration Server: systemd with `/run/systemd/units/invocation:kladminserver_srv.service`, Python 3.9+ with SQLite, OpenSSL, `runuser` and Zabbix Agent 2 7.x. The installer can install a missing `zabbix-agent2` package from your configured repositories using apt-get, dnf or yum.
- Allow outbound TCP 10051 to Zabbix Server or Proxy. The poller needs `fping`, DNS resolution of the technical host name, ICMP and access to the monitored ports. External checks use `{HOST.HOST}`. Local API and Web Console checks use `127.0.0.1:13299` and `127.0.0.1:8080` respectively.
- Use an internal KSC account `zabbix-monitor` with read access only to Basic (`FUNC_AREA_COMMON`) and Global operations on the server (`FUNC_AREA_GLOPER_SRV`) at Administration Server scope. Verify its effective access to inventory, update and backup tasks. Never use an administrator for polling.

## Setup

1. Import `template_kscl_hybrid.yaml` under **Data collection → Templates**. The template has no parent dependencies and requires no per-host macros.
2. Create the host group `KSCL`. Under **Administration → General → Autoregistration**, configure PSK only with identity `kscl-enrollment`. Generate a shared key once using `openssl rand -hex 32` in a private terminal. This setting is global. Coordinate with existing registrations before changing it.
3. Under **Alerts → Actions → Autoregistration actions** match host metadata containing `KSCL-LINUX`. Add three operations: add host, add to group `KSCL`, link `KSCL Linux by Agent 2 hybrid`.
4. Review the sources, then run the following from this `7.0` directory. The two `.json.in` files are agent settings, not importable templates. The command packages only the listed files and removes the `.in` suffix inside the Python zipapp.

```sh
python3 - <<'PY'
from zipfile import ZipFile, ZIP_DEFLATED
with ZipFile('install-kscl.pyz', 'w', ZIP_DEFLATED) as app:
    for name in ('__main__.py', 'kscl.py', 'create_monitor.py', 'cert_sync.py', 'poll.py', 'archive.py', 'checks.json.in', 'schedule.json.in'):
        app.write('files/' + name, name.removesuffix('.in'))
PY
```

5. Copy only `install-kscl.pyz` to the Administration Server. Verify the public certificate chain at `/var/opt/kaspersky/klnagent_srv/1093/cert/klserver.cer` against a trusted fingerprint. Do not add `zabbix` to `kladmins`. Replace both DNS names below with your own, using a unique resolvable FQDN for each KSC host.

```sh
sudo python3 -I install-kscl.pyz --server zabbix.example.org --host kscl01.example.org
```

6. Enter the shared PSK and the `zabbix-monitor` password at the prompts. Only if the account does not exist, append `--create-user ADMIN` to provision it using an internal KSC administrator. This option creates a user, role and binding in KSC; it does not overwrite existing accounts. Keep the generated password confidential.
7. Check **Monitoring → Latest data** for `agent.ping=1`, `kscl.get.readiness=1` and `kscl.get.pending=0` after startup. Verify `kscl.server.ok` and `kscl.web.login`. The ten dashboard pages are available on the host.

## Changes to the monitored system

The installer configures and restarts the system Agent 2, not Kaspersky. Review existing settings before installing. On a factory configuration it sets up active-only PSK transport, an explicit key allowlist, a two-hour persistent buffer and a 25-second timeout. Other templates may require additional keys. An already configured agent must have compatible `Hostname`, `ServerActive` and PSK settings in its main configuration. Keep one metadata string, for example `HostMetadata=LINUX,KSCL-LINUX`.

The installer includes `/etc/zabbix/kscl-monitor/agent.conf`, installs Python files under `/usr/local/libexec/kscl-monitor/`, a systemd drop-in for state directories, and a certificate synchronization timer. It stores the local profile in `/etc/zabbix/kscl/hybrid.json`. Protect the `zabbix` account and restrict history access: readings can include usernames, hostnames and file paths. The local event cache is bounded to 32 MiB, 50,000 rows and seven days, separate from the agent buffer.

The shared PSK remains in use after registration. If compromised, rotate it in global autoregistration, existing host encryption settings and all managed agents (`--change-psk`). Metadata is not an authentication mechanism.

## Monitoring and alerts

| Keys | Coverage |
|---|---|
| `agent.ping`, `system.uptime`, ICMP, TCP | Host outages, missing agent data and external reachability. |
| `systemd.unit.info`, `net.tcp.port` | Local services and listeners. Trigger dependencies distinguish a stopped service from a closed port. |
| `kscl.server.*`, `kscl.web.*`, `kscl.remote.login` | API statistics, synchronization, login form availability and certificate expiry dates. The anonymous form check is not an authenticated login. |
| `kscl.fleet.*`, `kscl.nodes.*` | Device counts, OS distribution, agent connectivity, protection and database freshness. |
| `kscl.jobs.*`, `kscl.keys.*`, `kscl.licenses.*` | Update and backup task results, last success, license usage and expiry. |
| `kscl.events.*`, `kscl.details.*`, `kscl.attacks.*`, `kscl.logins.*`, `kscl.week.*`, `kscl.totals.*` | Rolling counts and bounded detail snapshots. Do not sum overlapping windows. |
| `kscl.get.readiness`, `kscl.get.pending`, `kscl.get.retries`, `kscl.archive.*` | Startup, API readiness, retries and stalled archive processing. |

## Configuration

| Macro | Default | Purpose |
|---|---|---|
| `{$KSCL.INTERVAL}`, `{$KSCL.PULSE}` | `10s` | Availability checks and scheduler pulses. API intervals are set in `schedule.json`. |
| `{$KSCL.NODATA}` | `2m` | Missing agent data threshold. |
| `{$KSCL.BOOT.GRACE}` | `90` | Boot grace in seconds for core local port alarms. |
| `{$KSCL.WEB.PORT}` | `8080` | External HTTPS login page port. Use `443` for a reverse proxy. |
| `{$KSCL.MOBILE}` | `0` | Set to `1` for mobile port 13292 alarms. |
| `{$KSCL.SERVICE}`, `{$KSCL.PORT}`, `{$KSCL.EXTERNAL}` | `1` | Contextual alarm switches, e.g. `{$KSCL.EXTERNAL:"8080"}=0`. The optional `kaspersky_web_redirect` service alarm defaults to off. |

Alarm switches do not stop probes. Five discovery rules cover additional services, ports, tasks, license keys and selected devices. To add local checks, edit `/etc/zabbix/kscl-monitor/objects.json` (for example `{"services":["postgresql@15-main"],"ports":[5432]}`) and rerun the installer to update the allowlist. Do not duplicate built-in keys.

For troubleshooting, check the agent log, `systemctl status kscl-cert-sync.timer` and `journalctl -u kscl-cert-sync.service`. The timer checks the root-owned vendor certificate against the live TLS endpoint every five minutes. Custom certificate paths require manual renewal.
