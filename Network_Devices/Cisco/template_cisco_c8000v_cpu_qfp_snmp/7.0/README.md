# Cisco Catalyst 8000V CPU and QFP by SNMP

**Release 7.0-9** for Zabbix 7.0 · Maintainer DevYves89

Monitor Cisco Catalyst 8000V running IOS XE in Autonomous Mode. The template
discovers CPU entities, OS cores or groups and QFP averaging intervals using
the indexes reported by the router. It can run alongside Cisco IOS by SNMP.

## Dashboard

Open **C8000V CPU and QFP → Overview**. Both charts use the dashboard time range.

| Chart | What to look for |
|---|---|
| System utilization | Compare one-minute CPU, core and QFP averages with the current RAM sample on a shared 0–100% axis. |
| Optional MTP | Compare occupied and configured software Media Termination Point sessions on the left with CPU and QFP percentages on the right. |

The second chart stays visible on routers without software MTP profiles.
Only the CPU and QFP series appear there. On MTP routers the configured
capacity line keeps the session scale useful during idle periods. The scale
adjusts to the displayed profiles. Zabbix chooses tick spacing automatically.

## Requirements

- Zabbix server or proxy 7.0 with a read-only SNMP interface. Prefer SNMPv3 authPriv.
- Allow access to `sysUpTime.0`, `cpmCPUTotalTable`, `cpmCoreTable`,
  `entPhysicalName` and `ceqfpUtilizationTable`. Include the high-capacity
  memory columns for RAM and `cdspMtpProfileTable` for software MTP.
- All monitoring uses native Zabbix SNMP items and preprocessing. No external
  scripts, SSH sessions or local MIB files are required.

## Configuration

1. Import `template_cisco_c8000v_cpu_qfp_snmp.yaml` in Data collection → Templates.
2. Add an SNMP interface to the host and link **Cisco Catalyst 8000V CPU and QFP by SNMP**.
3. Check Latest data for the discovered rows. Open the host dashboard
   **C8000V CPU and QFP** to compare system and forwarding load.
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

When upgrading, enable creation of new items and discovery rules and updates
to existing templates, items, discovery rules and template dashboards. Keep
the existing template linked. RAM uses CPU discovery, so an unchanged CPU
inventory can delay new RAM items until the next hourly discovery heartbeat.

## System metrics and alerts

| Source | Measurements |
|---|---|
| CISCO-PROCESS-MIB | CPU entity and OS core/group busy percentages over 5s, 1m and 5m |
| CISCO-PROCESS-MIB | Current system RAM utilization per CPU entity |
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
three minutes suppresses CPU and QFP load and coverage alerts. Missing complete batches
on expected branches raise a warning after five minutes. EXPECT macros
control warnings only. RAM and MTP items retain 14 days of history.

## System RAM

One additional walk collects `cpmCPUMemoryHCUsed` and `cpmCPUMemoryHCFree`
at the configured polling interval. The template matches both columns by CPU
entity and calculates `100 × used / (used + free)`. These are current IOS XE
memory readings. The calculation discards missing, duplicate or invalid pairs
and zero totals. RAM has no dedicated alarm.

## Optional software MTP

Every five minutes discovery selects DSPFarm profiles with a positive
software session limit. Each profile adds a sessions graph and four items
sampled every 15 seconds, independently of `{$C8000V.POLL.INTERVAL}`.

| Item | Source or formula |
|---|---|
| Configured | `cdspMtpProfileMaxConfSoftSess` (column 2) |
| Free | `cdspMtpProfileMaxAvailSoftSess` (column 13) |
| Used | Configured minus free |
| Utilization | 100 × used / configured |

Use **exact SNMP GET** for both columns under
`1.3.6.1.4.1.9.9.86.1.6.4.1`, appending the column and profile ID.
During one test call on IOS XE 17.18.05, GET reported 9 free sessions out
of 10 while GETNEXT and GETBULK reported 10 for the same instance.
After hangup, GET returned 10 again. Verify this behavior on your release.

Used capacity may include out-of-service resources. One test session
produced two SCCP call legs. Session counts alone cannot establish call
count, registration state or media quality. Short calls can fall between polls.

| Priority | Condition | Default duration | Macro |
|---|---|---|---|
| Warning | Utilization ≥ 80% | 3 min | `{$C8000V.MTP.WARN}` |
| High | Utilization ≥ 90% | 1 min | `{$C8000V.MTP.HIGH}` |
| Disaster | No free sessions | 30 s | Fixed at 100% |
| Warning | No valid utilization data for a discovered profile | 3 min | Fixed |

Keep `0 < WARN < HIGH < 100`. Lower utilization alerts depend on higher
ones. Recovery requires at least two readings in the last 32 seconds,
all below the corresponding threshold. Calculations reject out-of-range
results and discard samples when either input has no data for 45 seconds.

## Validation

Tested with Zabbix 7.0.29, IOS XE 17.18.05, four vCPUs and SNMPv3 authPriv.
The single-call check used direct SNMP queries. Zabbix recorded idle MTP
values and live RAM readings after import. Synthetic discovery tests covered
2, 4, 8 and 16 reported cores. Concurrent calls, live capacity alarms and
other VM sizes remain unverified.

## Import and retention in 7.0-9

Dependent items and discovery rules follow the master item schedule.
The YAML omits their ignored delay fields, trend settings on text items
and formula IDs for simple discovery filters. Zabbix can regenerate these
fields during export. The configured polling intervals and filters are unchanged.

History and trend periods are template defaults. Server-wide housekeeping
overrides can replace nonzero retention periods. Check Administration →
Housekeeping for the effective policy before estimating storage.

## JavaScript preprocessing in 7.0-8

Zabbix 7.0 ignores the YAML custom failure handler for JavaScript steps.
The scripts now explicitly [return null](https://www.zabbix.com/documentation/7.0/en/manual/config/items/preprocessing/javascript)
for invalid samples. This discards the input, preserves valid zero values
and prevents an empty or malformed discovery batch from replacing the last
valid inventory. Coverage checks can still report prolonged data gaps.
Update existing items and discovery rules when importing this release.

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
