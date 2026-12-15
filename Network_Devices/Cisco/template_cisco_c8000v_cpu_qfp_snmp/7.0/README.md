# Cisco Catalyst 8000V CPU and QFP by SNMP

## Release 7.0-2

This revision tolerates small polling delays, validates indexes and Counter64
rates, and uses a two-column dashboard legend with room for 20 series.

This community template monitors Cisco Catalyst 8000V running IOS XE in
Autonomous Mode. One dashboard graph compares the one-minute CPU entity,
OS core and QFP processing-load samples. Low-level discovery uses the
indexes returned by the device, with no fixed vCPU count or worker mapping.

Maintainer: DevYves89

## Overview

The template can stand alone or supplement Cisco IOS by SNMP. It uses
native SNMP walks, dependent items and embedded JavaScript preprocessing.
No external scripts, SSH sessions or local MIB files are required.

Tested on Zabbix 7.0.29 with IOS XE 17.18.05, four vCPUs and SNMPv3
authPriv. The device exposed one CPU entity, four core rows and one QFP
with four averaging periods. Other VM sizes and SNMPv2c were not tested.

## Requirements

- Zabbix server or proxy 7.0 with SNMP access to the router.
- A read-only view covering sysUpTime.0, cpmCPUTotalTable,
  cpmCoreTable, entPhysicalName and ceqfpUtilizationTable.
- Prefer SNMPv3 authPriv. Configure credentials on the host SNMP interface.

## Configuration

1. Import `template_cisco_c8000v_cpu_qfp_snmp.yaml` in Data collection → Templates.
2. Add an SNMP interface to the host and link **Cisco Catalyst 8000V CPU and QFP by SNMP**.
3. Check Latest data for the discovered rows. Open the host dashboard
   **C8000V CPU and QFP** to compare busy time and forwarding load.
4. Confirm CPU scope before enabling entity alarms. Review the existing
   five-minute CPU and availability triggers if Cisco IOS by SNMP is also linked.

| Macro | Default | Purpose |
|---|---|---|
| `{$C8000V.POLL.INTERVAL}` | 30 | Poll interval in integer seconds. Use 30, 15, 10 or 5. |
| `{$C8000V.CPU.CONFIRMED}` | 0 | Enable CPU alarms only through verified host contexts. |
| `{$C8000V.QFP.EXPECT}` | 1 | Warn if QFP load coverage is missing. |
| `{$C8000V.CORE.EXPECT}` | 0 | Set to 1 after verifying core support. |
| `{$C8000V.RATES.EXPECT}` | 0 | Set to 1 after verifying QFP traffic rates. |

For a verified control-plane CPU entity, set a host macro with the context
`totalIndex.physicalIndex`, for example `{$C8000V.CPU.CONFIRMED:"12.42"}` = 1.
This is an illustrative pair. Use the actual discovered values and leave the
fallback at zero. A route processor label alone cannot establish accounting
scope. Missing or zero physical IDs block CPU alarms. Recheck mappings after
reboots, VM resizing or resource template changes.

## Metrics and alerts

| Source | Measurements |
|---|---|
| CISCO-PROCESS-MIB | CPU entity and OS core/group busy percentages over 5s, 1m and 5m |
| ENTITY-MIB | Hourly CPU entity name lookup for positive physical indexes |
| CISCO-ENTITY-QFP-MIB | Processing load and total input/output packet and bit rates over 5s, 1m, 5m and 60m |
| SNMPv2-MIB | Management uptime heartbeat for availability checks |

QFP suffixes identify an entity and averaging period. The interval is
decoded from the suffix because the interval column is not readable.
Core suffixes identify a CPU entity and a core or group. Core index zero
is accepted as observed on IOS XE. No utilization trigger fires on OS core
busy time alone.

CPU and QFP alerts use the one-minute series. The following thresholds are
starting points. Each row has separate CPU and QFP macros. Append `.REC`
before the closing brace to configure recovery, e.g. `{$C8000V.QFP.HIGH.REC}`.

| Priority | CPU macro | QFP macro | Sustained load | Recovery |
|---|---|---|---|---|
| Warning | `{$C8000V.CPU.WARN}` | `{$C8000V.QFP.WARN}` | >70% for 5m | <65% |
| High | `{$C8000V.CPU.HIGH}` | `{$C8000V.QFP.HIGH}` | >85% for 3m | <80% |
| Disaster | `{$C8000V.CPU.CRIT}` | `{$C8000V.QFP.CRIT}` | >95% for 1m | <90% |

At 30s intervals, critical, high and warning require at least 3, 7 and 11
samples in 62, 182 and 302 seconds, all strictly above the threshold.
Counts scale with the configured interval. This allows limited timing jitter.
It assumes periodic polling. Manual checks or backfilled samples may change
the effective coverage. Higher priorities suppress lower ones. A missing heartbeat for
three minutes suppresses load and coverage alerts. Missing complete batches
on expected branches raise a warning after five minutes. EXPECT macros
control warnings only. Performance history is 30 days and trends are 365 days.

## Security and limitations

Restrict SNMP access to the poller. Review item timestamps if a branch
stops reporting. Missing and invalid samples are discarded. CPU coverage expects a physical
mapping column. An explicit zero is valid and disables role attribution.
A missing mapping can raise a coverage warning even if CPU data is present.
Duplicate or malformed indexes invalidate that discovery batch. A five-second
average sampled every 30 seconds can miss bursts.

Data-plane polling can keep OS cores busy even with little traffic.
Aggregate QFP load can hide an overloaded worker. The template does not
measure per-worker processing, credits, crypto utilization or media delay.
For troubleshooting, compare `show processes cpu platform sorted` with
`show platform hardware qfp active datapath utilization`. Run
`show platform hardware qfp active datapath infrastructure sw-cio` twice
over a known interval to inspect worker utilization where supported.

See Cisco's [CPU allocation guide](https://www.cisco.com/c/en/us/support/docs/routers/catalyst-8000v-edge-software/225805-configure-and-troubleshoot-catalyst.html)
and [C8000V performance guide](https://www.cisco.com/c/en/us/support/docs/routers/catalyst-8000v-edge-software/224027-troubleshoot-c8000v-routers-performance.html).

## License

The template and README are distributed under the repository's MIT License.
