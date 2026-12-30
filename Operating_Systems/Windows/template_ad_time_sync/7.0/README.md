# AD Time Synchronization by Zabbix agent active

## Overview

Monitor Windows Time (W32Time) on Active Directory domain controllers with Zabbix agent 2. The same template works on a DC and on the PDC emulator. It uses active checks and one fixed UserParameter. No PowerShell script or Active Directory module is required.

**Target** Zabbix 7.0

## Requirements

- Configure active checks on each DC. The agent hostname must match the host name in Zabbix.
- The agent service account needs read access to WMI, the local W32Time registry settings and the Windows Time status report.
- Run `w32tm.exe /query /status /verbose` and confirm that the field names are in English.

## Setup

1. Add the following line once to the agent configuration or an included configuration file.

   ```ini
   UserParameter=windows.time.status,w32tm.exe /query /status /verbose
   ```

2. Restart the Zabbix agent 2 service. From the agent installation directory, run the following command in Command Prompt. Adjust the configuration path if necessary.

   ```cmd
   zabbix_agent2.exe -c "C:\Program Files\Zabbix Agent 2\zabbix_agent2.conf" -t windows.time.status
   ```

3. In **Data collection → Templates**, import `template_ad_time_sync.yaml`. Check for duplicate item keys or W32Time alerts in existing templates before linking this template to each DC.
4. In **Monitoring → Latest data**, verify that **Status parsing valid** is **Valid** and compare **Current time source** with `w32tm.exe /query /source`. Allow up to 15 minutes for the first registry samples. The calculated health item needs input data before it can return a result.

## Host dashboard

In **Monitoring → Hosts**, select a domain controller and open **Dashboards → AD Time Synchronization**.

- **Phase offset** preserves the sign and selects s, ms, µs or ns. For example, `0.0000001 s` appears as `100 ns`. **Absolute clock offset** plots the magnitude.
- **Last good sync age** normally increases between Windows polls and drops after a successful synchronization. Compare it with **Poll interval**.
- **Configured NTP servers** lists local registry entries separated by a vertical bar. **Active time source** shows the source Windows currently uses. These can differ under NT5DS or Group Policy.
- **Recent time service problems** filters events by `component=ad-time-sync`. Check sample timestamps in Latest data if a tile appears stale.

## Data retention and timing

| Check | Interval |
|---|---|
| Windows Time service, verbose report and calculated health | 1 minute |
| Local domain role | 5 minutes |
| Registry type and NTP servers | 15 minutes |

The collection interval does not change Windows NTP polling. Dependent items update when their master receives a value.

The template has 29 items. The 12 numeric items retain trends for 90 days unless global housekeeping overrides this setting. Trends are disabled for the 17 character and text items. The raw report and 12 dashboard labels keep one day of history. Parsed JSON has no history. All other items keep seven days.

## Macros

Basic monitoring uses the defaults below. Review host overrides before enabling source or type validation.

| Macro | Value | Purpose |
|---|---|---|
| `{$AD.TIME.OFFSET.MAX}` | 5 | Absolute phase offset in seconds |
| `{$AD.TIME.SYNC.MIN.AGE}` | 900 | Minimum age threshold in seconds |
| `{$AD.TIME.SYNC.MAX.POLLS}` | 3 | Poll interval multiplier |
| `{$AD.TIME.CONFIG.NODATA}` | 45m | Freshness window for the 15-minute registry type check when enabled |
| `{$AD.TIME.NODATA}` | 15m | Freshness window for frequent checks |
| `{$AD.TIME.TYPE.CHECK.ENABLED}` | 0 | Set to 1 to require NTP on the PDC emulator and NT5DS on other DCs |
| `{$AD.TIME.SOURCE.CHECK.ENABLED}` | 0 | Set to 1 after configuring both source patterns |
| `{$AD.TIME.PDC.SOURCE.REGEX}` | `.+` | Approved PDC sources |
| `{$AD.TIME.DC.SOURCE.REGEX}` | `.+` | Approved sources for other DCs |

Source checks are case-insensitive. Both default patterns accept any nonempty source. Set both patterns on every eligible host so the checks follow role changes. For example, use `^ntp[.]example[.]org[.]?$` for the PDC and `^(dc01|dc02)([.]example[.]org)?[.]?$` for other DCs. Match the actual format returned by Windows. Update the list when eligible peers change.

## Monitored metrics

The table lists the 17 monitoring items. The other 12 are dependent items tagged `component=ad-time-display`. They format dashboard values without additional agent requests.

| Item | Interpretation |
|---|---|
| AD domain role | Local WMI role, 4 for DC and 5 for PDC emulator |
| Configured NTP servers | Local registry peer list, including flags |
| Current time source | Source reported by Windows Time |
| Last synchronization error | Last error code, zero on success |
| Leap indicator | 3 indicates unsynchronized time |
| Local registry synchronization type | Local Windows Time Type value |
| NTP phase offset | Signed offset in seconds |
| Absolute clock offset | Magnitude of the phase offset in seconds for the graph |
| NTP poll interval | Poll interval in seconds |
| NTP stratum | Reference hierarchy level |
| Overall synchronization health | 0 unhealthy, 1 healthy, 2 unknown. Optional policy checks are separate |
| Parsed W32Time status | Intermediate JSON. History is disabled |
| Status parsing valid | Whether the required fields could be parsed |
| Time since last good synchronization | Age in seconds |
| W32Time verbose status | Raw command output |
| Windows Time service state | 0 means running |
| Windows Time state machine | 2 means Sync |

## Triggers

| Severity | Condition |
|---|---|
| Information | Domain role changes from 4 to 5 between samples |
| Warning | Absolute offset exceeds the configured threshold for three samples |
| Warning | Unapproved source, when enabled |
| Warning | Unexpected local synchronization type, when enabled |
| Warning | Required data is missing beyond its freshness window or three consecutive reports fail parsing |
| High | Three samples with the same fault (state other than 2, leap 3, stratum below 1 or stratum above 15) |
| High | Windows reports a local or free-running clock |
| High | W32Time is not running for three samples |
| High | Sync age exceeds both the minimum age and the poll-based limit |

For a poll interval of 1,024 seconds, the stale trigger fires when the sync age exceeds 3,072 seconds. Three agent samples can describe a single NTP poll. Health uses current readings and may change before a trigger fires. A nonzero last error alone does not set health to Unhealthy.

## Known limitations

- Requires English w32tm output.
- Local registry settings may differ from effective Group Policy settings.
- Synchronization type validation should be enabled according to the Active Directory architecture.

## Screenshots

### PDC emulator

![PDC Emulator Dashboard](files/screenshots/dashboard-pdc.png)

### Domain Controller (DC)

![Domain Controller Dashboard](files/screenshots/dashboard-dc.png)

## Updates and support

For the latest template and documentation, visit [zabbix-active-directory-time-sync-template](https://github.com/soroushmhd/zabbix-active-directory-time-sync-template).

## Author

**Soroush Mehmandoust**

- [GitHub profile](https://github.com/soroushmhd)
