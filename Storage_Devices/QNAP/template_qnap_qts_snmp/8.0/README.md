# QNAP QTS by SNMP

Agentless monitoring for QNAP NAS running QTS, using Zabbix 8.0 SNMP walk master items, dependent items, calculated metrics and low-level discovery.

**Author:** [zolnode (Zolpho)](https://github.com/Zolpho)  
**Independent ARM/SNMPv3 testing and compatibility feedback:** [lesiulodz](https://github.com/lesiulodz)  
**License:** MIT  
**Development and feedback:** [zabbix-qnap-snmp](https://github.com/Zolpho/zabbix-qnap-snmp)

## Requirements

- Zabbix 8.0 (tested with 8.0.0).
- QNAP QTS with SNMP enabled and reachable from the Zabbix server or proxy.
- A correctly configured SNMP interface on the host. SNMPv2c was tested on both x86-64 models; SNMPv3 authPriv was independently validated on the ARM-based TS-231P2. Use authentication and privacy where supported.
- No agent, custom NAS software, external checks or linked templates are required.

## Tested devices

| Model | Architecture | Firmware | SNMP | Discovery support | Validation |
|---|---|---|---|---|---|
| TS-h886 | x86-64 | QTS 5.2.11.3661 | v2c | 13/13 (RC1) | 1,210 discovered items, 0 unsupported; RC2 lab and live OID checks |
| TS-253D | x86-64 | QTS 5.2.10.3577 | v2c | 13/13 (RC1) | 373 discovered items, 0 unsupported; RC2 lab and live OID checks |
| TS-231P2 | ARM | QTS 5.2.10.3577 | v3 authPriv | 13/13 (RC2) | Five volumes, 30 newly supported volume items; expected unavailable temperature sensors only |

The x86-64 results were verified on 7 December 2026 with RC1. Full sensor-by-sensor accuracy on TS-253D remains to be verified. The independent [RC2 ARM retest](https://github.com/zabbix/community-templates/pull/913#issuecomment-7625348788) on 11 December 2026 confirmed all 13 discovery rules, with no unexpected new unsupported items. QuTS hero and other devices or firmware versions remain unvalidated.

Development started with a live SNMP bulk walk of 16,248 unique accessible OIDs on TS-h886, supplemental scalar GETs and comparison with QNAP's MIB and device readings. The template uses standard numeric OIDs and vendor enterprise branches 24681 and 55062.

## Setup

1. Enable SNMP on the NAS. Configure the correct SNMP version and credentials on the Zabbix host's SNMP interface.
2. Download [template_qnap_qts_snmp.yaml](template_qnap_qts_snmp.yaml) and import it under **Data collection → Templates → Import**.
3. Link **QNAP QTS by SNMP** to the NAS host. Existing templates can remain linked during evaluation; do not unlink and clear historical items.
4. Allow polling and discovery to complete. Check **Monitoring → Latest data** and the host dashboard. Verify capacity units and vendor sensor values against the NAS UI.
5. Review the macros below. All 17 trigger definitions are intentionally disabled by default; enable the appropriate alerts only after verifying the measurements and thresholds.

For an existing installation, back up the template, enable Create missing and Update existing, and keep Delete missing disabled. Review the import preview and retain the existing host links. Previously collected history is preserved; newly rejected sensor values do not erase old history.

No template macro is mandatory for authentication: SNMP credentials are configured through the host interface. The volume unit multiplier and discovery filters may need adjustment for different firmware or models.

## Dashboard

The template includes a portable seven-page dashboard with 43 widgets. It covers overview, storage, disk health and cooling, CPU and memory, network, SMART exploration and inventory.

For an optional standalone dashboard under **Monitoring → Dashboards → All dashboards**, download [create_dashboard.py](files/create_dashboard.py). It embeds the dashboard blueprint and requires only Python 3.

After importing and linking the template:

1. Create a short-lived Zabbix API token for a user with permission to read the host, items, graph prototypes and dashboards, and create private dashboards.
2. Run `python3 create_dashboard.py` (macOS/Linux) or `py create_dashboard.py` (Windows) in the download folder.
3. Enter the Zabbix web address and token at the prompts, select the NAS and confirm creation.
4. Open the displayed dashboard link and revoke the temporary token.

Advanced command-line mode (read-only dry run unless `--apply` is supplied):

```sh
python3 create_dashboard.py --url https://zabbix.example.org/api_jsonrpc.php --host YOUR_NAS_HOST
python3 create_dashboard.py --url https://zabbix.example.org/api_jsonrpc.php --host YOUR_NAS_HOST --apply
```

Use HTTPS, except for a local loopback HTTP endpoint. The installer does not store the token or overwrite a same-named dashboard. It creates no hosts, items or triggers.

Screenshots below are from the extended live validation dashboard, not a claim that every pictured widget is part of the portable dashboard.

![Disk SMART status and temperature honeycombs](files/screenshots/disk-health.png)

![Enlarged SMART cell on mouse hover](files/screenshots/honeycomb-hover.png)

Additional screenshots and feedback are available in the [development repository](https://github.com/Zolpho/zabbix-qnap-snmp#screenshots).

## Macros

| Macro | Default | Purpose |
|---|---|---|
| `{$QNAP.CPU.WARN}` | `90` | Sustained CPU utilization percentage |
| `{$QNAP.MEM.WARN}` | `90` | Sustained memory utilization percentage |
| `{$QNAP.TEMP.DISK.WARN}` | `55` | Disk temperature Celsius; tune for drive type |
| `{$QNAP.TEMP.SYSTEM.WARN}` | `60` | System temperature Celsius |
| `{$QNAP.TEMP.CPU.WARN}` | `75` | CPU temperature Celsius |
| `{$QNAP.POOL.FREE.WARN}` | `15` | Pool free percentage warning |
| `{$QNAP.POOL.FREE.CRIT}` | `5` | Pool free percentage critical |
| `{$QNAP.VOL.FREE.WARN}` | `15` | Volume free percentage warning |
| `{$QNAP.VOL.FREE.CRIT}` | `5` | Volume free percentage critical |
| `{$QNAP.VOL.UNIT}` | `1024` | QTS volume values in KiB on validated firmware; set 1 only if verified bytes |
| `{$QNAP.VOL.TIMEOUT}` | `15s` | Complete logical-volume SNMP walk timeout; adjust per host if needed |
| `{$QNAP.VOL.INTERVAL}` | `15m` | Logical-volume master polling interval; increase for slow devices if needed |
| `{$QNAP.IF.MATCHES}` | `^(eth[0-9]+\|bond[0-9]+\|qvs[0-9]+)$` | Interface name discovery filter; customize to model |
| `{$QNAP.SMART.MATCHES}` | See exported regex in template | Selected known SMART attributes; raw values are vendor-specific and not converted without evidence. |

## Metrics

### Base items

The 23 base items include 13 SNMP walk masters. Walk masters feed dependent discovery and item prototypes instead of performing a separate SNMP poll per discovered metric.

| Metric | Key | Units |
|---|---|---|
| System description | `qnap.qts.system.descr` | — |
| SNMP uptime | `qnap.qts.uptime` | uptime |
| Firmware version | `qnap.qts.firmware` | — |
| Firmware update available | `qnap.qts.firmware.update` | — |
| CPU temperature | `qnap.qts.cpu.temp` | °C |
| System temperature | `qnap.qts.system.temp` | °C |
| Disk IOPS (vendor aggregate) | `qnap.qts.disk.iops` | iops |
| Disk latency (raw vendor metric) | `qnap.qts.disk.latency.raw` | — |
| CPU cores: SNMP walk | `qnap.qts.cpu.walk` | — |
| CPU utilization (mean of cores) | `qnap.qts.cpu.avg` | % |
| Memory: SNMP walk | `qnap.qts.memory.walk` | — |
| Memory utilization (total minus available) | `qnap.qts.memory.pct` | % |
| Disk inventory and health: SNMP walk | `qnap.qts.disk.walk` | — |
| Disk SMART summary: SNMP walk | `qnap.qts.smartsummary.walk` | — |
| Selected SMART attributes: SNMP walk | `qnap.qts.smartattr.walk` | — |
| Storage pools: SNMP walk | `qnap.qts.pool.walk` | — |
| RAID groups: SNMP walk | `qnap.qts.raid.walk` | — |
| Logical volumes: SNMP walk | `qnap.qts.volume.walk` | — |
| System fans: SNMP walk | `qnap.qts.fan.walk` | — |
| Fan alarm state: SNMP walk | `qnap.qts.fanstate.walk` | — |
| Enclosures: SNMP walk | `qnap.qts.enclosure.walk` | — |
| Network interfaces: SNMP walk | `qnap.qts.net.walk` | — |
| Installed applications: SNMP walk | `qnap.qts.app.walk` | — |

### Low-level discovery

| Discovery | Rule key | Item prototypes |
|---|---|---|
| CPU cores discovery | `qnap.qts.cpu.discovery` | 1 |
| Memory discovery | `qnap.qts.memory.discovery` | 5 |
| Disk inventory and health discovery | `qnap.qts.disk.discovery` | 5 |
| Disk SMART summary discovery | `qnap.qts.smartsummary.discovery` | 1 |
| Selected SMART attributes discovery | `qnap.qts.smartattr.discovery` | 5 |
| Storage pools discovery | `qnap.qts.pool.discovery` | 4 |
| RAID groups discovery | `qnap.qts.raid.discovery` | 3 |
| Logical volumes discovery | `qnap.qts.volume.discovery` | 6 |
| System fans discovery | `qnap.qts.fan.discovery` | 1 |
| Fan alarm state discovery | `qnap.qts.fanstate.discovery` | 1 |
| Enclosures discovery | `qnap.qts.enclosure.discovery` | 2 |
| Network interfaces discovery | `qnap.qts.net.discovery` | 9 |
| Installed applications discovery | `qnap.qts.app.discovery` | 2 |

### Discovered metrics

#### CPU cores discovery

| Metric | Key | Units |
|---|---|---|
| Processor {#SNMPINDEX}: load | `qnap.qts.cpu.load[{#SNMPINDEX}]` | % |

#### Memory discovery

| Metric | Key | Units |
|---|---|---|
| Memory {#MEMNAME}: allocation unit | `qnap.qts.memory.unit["{#MEMNAME}"]` | B |
| Memory {#MEMNAME}: size units | `qnap.qts.memory.size["{#MEMNAME}"]` | — |
| Memory {#MEMNAME}: used units | `qnap.qts.memory.used.units["{#MEMNAME}"]` | — |
| Memory {#MEMNAME}: size | `qnap.qts.memory.bytes["{#MEMNAME}"]` | B |
| Memory {#MEMNAME}: used | `qnap.qts.memory.used.bytes["{#MEMNAME}"]` | B |

#### Disk inventory and health discovery

| Metric | Key | Units |
|---|---|---|
| Disk {#SNMPINDEX}: model | `qnap.qts.disk.model[{#SNMPINDEX}]` | — |
| Disk {#SNMPINDEX}: reported type | `qnap.qts.disk.type[{#SNMPINDEX}]` | — |
| Disk {#SNMPINDEX}: vendor status | `qnap.qts.disk.status[{#SNMPINDEX}]` | — |
| Disk {#SNMPINDEX}: capacity | `qnap.qts.disk.capacity[{#SNMPINDEX}]` | B |
| Disk {#SNMPINDEX}: temperature | `qnap.qts.disk.temp[{#SNMPINDEX}]` | °C |

#### Disk SMART summary discovery

| Metric | Key | Units |
|---|---|---|
| Disk {#SNMPINDEX}: SMART summary | `qnap.qts.disk.smart[{#SNMPINDEX}]` | — |

#### Selected SMART attributes discovery

| Metric | Key | Units |
|---|---|---|
| {#DEVICE}: {#ATTRIBUTE} raw | `qnap.qts.smart.raw[{#SNMPINDEX}]` | — |
| {#DEVICE}: {#ATTRIBUTE} current | `qnap.qts.smart.current[{#SNMPINDEX}]` | — |
| {#DEVICE}: {#ATTRIBUTE} worst | `qnap.qts.smart.worst[{#SNMPINDEX}]` | — |
| {#DEVICE}: {#ATTRIBUTE} threshold | `qnap.qts.smart.threshold[{#SNMPINDEX}]` | — |
| {#DEVICE}: {#ATTRIBUTE} status | `qnap.qts.smart.status[{#SNMPINDEX}]` | — |

#### Storage pools discovery

| Metric | Key | Units |
|---|---|---|
| Pool {#POOLID}: capacity | `qnap.qts.pool.capacity[{#SNMPINDEX}]` | B |
| Pool {#POOLID}: free space | `qnap.qts.pool.free[{#SNMPINDEX}]` | B |
| Pool {#POOLID}: status | `qnap.qts.pool.status[{#SNMPINDEX}]` | — |
| Pool {#POOLID}: free percentage | `qnap.qts.pool.free.pct[{#SNMPINDEX}]` | % |

#### RAID groups discovery

| Metric | Key | Units |
|---|---|---|
| RAID {#RAIDNAME}: state | `qnap.qts.raid.status[{#SNMPINDEX}]` | — |
| RAID {#RAIDNAME}: capacity | `qnap.qts.raid.capacity[{#SNMPINDEX}]` | B |
| RAID {#RAIDNAME}: level | `qnap.qts.raid.level[{#SNMPINDEX}]` | — |

#### Logical volumes discovery

| Metric | Key | Units |
|---|---|---|
| Volume {#VOLNAME}: capacity | `qnap.qts.volume.capacity[{#SNMPINDEX}]` | B |
| Volume {#VOLNAME}: free space | `qnap.qts.volume.free[{#SNMPINDEX}]` | B |
| Volume {#VOLNAME}: status | `qnap.qts.volume.status[{#SNMPINDEX}]` | — |
| Volume {#VOLNAME}: SSD cache flag | `qnap.qts.volume.cache[{#SNMPINDEX}]` | — |
| Volume {#VOLNAME}: thin flag | `qnap.qts.volume.thin[{#SNMPINDEX}]` | — |
| Volume {#VOLNAME}: free percentage | `qnap.qts.volume.free.pct[{#SNMPINDEX}]` | % |

#### System fans discovery

| Metric | Key | Units |
|---|---|---|
| Fan {#FANNAME}: speed | `qnap.qts.fan.rpm[{#SNMPINDEX}]` | rpm |

#### Fan alarm state discovery

| Metric | Key | Units |
|---|---|---|
| Fan {#SNMPINDEX}: alarm | `qnap.qts.fan.status[{#SNMPINDEX}]` | — |

#### Enclosures discovery

| Metric | Key | Units |
|---|---|---|
| Enclosure {#ENCLOSURE}: slots | `qnap.qts.enclosure.slots[{#SNMPINDEX}]` | — |
| Enclosure {#ENCLOSURE}: reported temperature | `qnap.qts.enclosure.temp[{#SNMPINDEX}]` | °C |

#### Network interfaces discovery

| Metric | Key | Units |
|---|---|---|
| Interface {#IFNAME}: inbound | `qnap.qts.net.in[{#SNMPINDEX}]` | bps |
| Interface {#IFNAME}: outbound | `qnap.qts.net.out[{#SNMPINDEX}]` | bps |
| Interface {#IFNAME}: speed | `qnap.qts.net.speed[{#SNMPINDEX}]` | bps |
| Interface {#IFNAME}: admin status | `qnap.qts.net.admin[{#SNMPINDEX}]` | — |
| Interface {#IFNAME}: operational status | `qnap.qts.net.oper[{#SNMPINDEX}]` | — |
| Interface {#IFNAME}: inbound errors per second | `qnap.qts.net.in.errors[{#SNMPINDEX}]` | — |
| Interface {#IFNAME}: outbound errors per second | `qnap.qts.net.out.errors[{#SNMPINDEX}]` | — |
| Interface {#IFNAME}: inbound discards per second | `qnap.qts.net.in.discards[{#SNMPINDEX}]` | — |
| Interface {#IFNAME}: outbound discards per second | `qnap.qts.net.out.discards[{#SNMPINDEX}]` | — |

#### Installed applications discovery

| Metric | Key | Units |
|---|---|---|
| Application {#APPNAME}: installed version | `qnap.qts.app.version[{#SNMPINDEX}]` | — |
| Application {#APPNAME}: available version | `qnap.qts.app.latest[{#SNMPINDEX}]` | — |

## Triggers

All trigger definitions are initially disabled. Their expressions and configured severity are listed below; review the values and macros before enabling them.

| Trigger | Severity | Expression |
|---|---|---|
| CPU temperature is high | WARNING | `min(/QNAP QTS by SNMP/qnap.qts.cpu.temp,15m)>{$QNAP.TEMP.CPU.WARN}` |
| System temperature is high | WARNING | `min(/QNAP QTS by SNMP/qnap.qts.system.temp,15m)>{$QNAP.TEMP.SYSTEM.WARN}` |
| CPU utilization is high | WARNING | `min(/QNAP QTS by SNMP/qnap.qts.cpu.avg,10m)>{$QNAP.CPU.WARN}` |
| Memory utilization is high | WARNING | `min(/QNAP QTS by SNMP/qnap.qts.memory.pct,10m)>{$QNAP.MEM.WARN}` |
| Disk {#SNMPINDEX}: temperature high | WARNING | `min(/QNAP QTS by SNMP/qnap.qts.disk.temp[{#SNMPINDEX}],15m)>{$QNAP.TEMP.DISK.WARN}` |
| Disk {#SNMPINDEX}: temperature unavailable | INFO | `last(/QNAP QTS by SNMP/qnap.qts.disk.temp[{#SNMPINDEX}])<0` |
| Disk {#SNMPINDEX}: SMART warning or abnormal | HIGH | `last(/QNAP QTS by SNMP/qnap.qts.disk.smart[{#SNMPINDEX}])=1 or last(/QNAP QTS by SNMP/qnap.qts.disk.smart[{#SNMPINDEX}])=2` |
| Disk {#SNMPINDEX}: SMART unavailable | INFO | `last(/QNAP QTS by SNMP/qnap.qts.disk.smart[{#SNMPINDEX}])<0` |
| Pool {#POOLID}: not ready or error | HIGH | `last(/QNAP QTS by SNMP/qnap.qts.pool.status[{#SNMPINDEX}])<=-2` |
| Pool {#POOLID}: warning | WARNING | `last(/QNAP QTS by SNMP/qnap.qts.pool.status[{#SNMPINDEX}])=-1` |
| Pool {#POOLID}: free space critical | HIGH | `max(/QNAP QTS by SNMP/qnap.qts.pool.free.pct[{#SNMPINDEX}],15m)<{$QNAP.POOL.FREE.CRIT}` |
| Pool {#POOLID}: free space low | WARNING | `max(/QNAP QTS by SNMP/qnap.qts.pool.free.pct[{#SNMPINDEX}],15m)<{$QNAP.POOL.FREE.WARN} and min(/QNAP QTS by SNMP/qnap.qts.pool.free.pct[{#SNMPINDEX}],15m)>={$QNAP.POOL.FREE.CRIT}` |
| RAID {#RAIDNAME}: state not ready | HIGH | `find(/QNAP QTS by SNMP/qnap.qts.raid.status[{#SNMPINDEX}],,"iregexp","^(Ready\|Synchronizing)$")=0` |
| Volume {#VOLNAME}: status not ready | HIGH | `find(/QNAP QTS by SNMP/qnap.qts.volume.status[{#SNMPINDEX}],,"iregexp","^Ready$")=0` |
| Volume {#VOLNAME}: free space critical | HIGH | `max(/QNAP QTS by SNMP/qnap.qts.volume.free.pct[{#SNMPINDEX}],15m)<{$QNAP.VOL.FREE.CRIT}` |
| Volume {#VOLNAME}: free space low | WARNING | `max(/QNAP QTS by SNMP/qnap.qts.volume.free.pct[{#SNMPINDEX}],15m)<{$QNAP.VOL.FREE.WARN} and min(/QNAP QTS by SNMP/qnap.qts.volume.free.pct[{#SNMPINDEX}],15m)>={$QNAP.VOL.FREE.CRIT}` |
| Fan {#SNMPINDEX}: alarm | HIGH | `last(/QNAP QTS by SNMP/qnap.qts.fan.status[{#SNMPINDEX}])=1` |

## Validation

On 7 December 2026, the exact YAML export was imported successfully through the Zabbix configuration.import API into a fresh Docker-based Zabbix 8.0.0 installation with PostgreSQL 17. The database had no public tables before initialization and the QNAP template was absent before import. Post-import checks confirmed 23 base items, 13 discovery rules, 45 item prototypes, three graphs, nine graph prototypes, 17 disabled trigger definitions and seven dashboard pages with 43 widgets.

The original standalone installer successfully created a 43-widget dashboard on TS-253D. The revised self-contained interactive installer passed 12 offline tests; its clean-environment live interactive test remains pending.

### RC2 compatibility validation (10–11 December 2026)

- Native strict schema validation, fresh Zabbix 8.0.0 / PostgreSQL 17 import, and in-place upgrade in an isolated Docker lab passed. All original item, discovery, prototype, graph and trigger IDs were preserved. The dashboard remains seven pages and 43 widgets; all 17 trigger definitions remain disabled by default.
- Ten native temperature preprocessing fixtures passed: four valid measurements stored and six invalid readings rejected without storing invalid history.
- Read-only sequential live SNMP checks of the six volume columns succeeded on TS-h886 (1.830 s cumulative, two volumes) and TS-253D (3.276 s cumulative, one volume). These are diagnostic column timings, not native combined-walk durations. RC2 was not deployed to these production hosts during these checks.
- Independent TS-231P2 retest (development commit `5dca385`): in-place update with createMissing/updateExisting enabled and deleteMissing disabled preserved regular/discovered item and LLD IDs. The default 15s/15m volume settings passed one manual poll and eight consecutive scheduled cycles; all five volumes were Ready and 30 new volume items supported. Capacity matched QTS within 0.01 GiB using the default KiB multiplier. The main enclosure stayed valid; absent CPU and BOOT/USB sensors became unsupported as intended. No other new unsupported items or degradation in parallel SNMP monitoring was observed in the approximately two-hour test.

See the [original report](https://github.com/zabbix/community-templates/pull/913#issuecomment-7522456981) and [independent RC2 retest](https://github.com/zabbix/community-templates/pull/913#issuecomment-7625348788). Thanks to lesiulodz for the detailed testing and to Abrosimovs for merging the original contribution.

RC2 YAML SHA-256: `c6afb58f59f4ff4958b55103026d5476c33ddc15e2b68cccfdb416787652aad2`

## Known limitations

- The tested QTS firmware reports logical volume capacity in KiB despite the MIB describing bytes. Verify the NAS values before changing the multiplier. Physical pool free space and logical volume free space are separate metrics.
- Detailed SMART counters and normalized values depend on the drive vendor. Negative sentinel values indicate unavailable/error readings; they are not proof of a drive failure. Discovery index stability after hardware changes needs further validation.
- Optional tables and interfaces may differ by model; adjust discovery filters as appropriate.
- Optional CPU and enclosure temperature samples outside 1–150 °C, including sentinel values and nonnumeric samples, become unsupported with an explanatory error. This is expected for absent sensors. Old last values remain in history; dashboards can show stale samples. Discovered enclosure changes may propagate on the next 1h LLD heartbeat.
- Avoid manually executing all 13 walk masters simultaneously on lower-powered NAS devices. Use scheduled polling or one master at a time. If volume polling still times out, report model and timings; split-master and HOST-RESOURCES-MIB alternatives require further validation.
- Some firmware exposes 32-bit-wrapping counters through IF-MIB high-capacity OIDs. Change per second discards decreases, but undetected wraps can undercount traffic. Prefer verified 64-bit interfaces and avoid summing overlapping physical and virtual interfaces. No speculative counter correction has been added.
- The longer volume walk interval means calculated free percentages may use the previous sample. Review data freshness and trigger behavior before arming alerts.
- The template requires Zabbix 8.0 and does not import into Zabbix 6.4, 7.0 or 7.4.
- Older monitoring history is not backfilled into the new item keys.

Please report the NAS model, QTS version, Zabbix version and affected item key when reporting compatibility issues. Do not include credentials, serial numbers, private addresses or raw full SNMP walks.
