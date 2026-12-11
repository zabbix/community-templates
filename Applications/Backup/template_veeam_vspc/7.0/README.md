# Zabbix Template for Veeam Service Provider Console (VSPC) and Veeam Cloud Connect (VCC)

This integration monitors VSPC companies and Cloud Connect tenants through the VSPC REST API. A Python collector sends discovery data and metrics to Zabbix. The collector uses a read-only API key and requires no agent on the managed VBR servers or backup clients.

| Attribute | Value |
|---|---|
| Template release | 1.1.1 |
| Minimum Zabbix release | 7.0 LTS |
| VSPC compatibility | VSPC 9.2, REST API 3.6.2 |
| Collector | Python 3.10 or later on Linux, with `zabbix_sender` |
| Templates in the export | **Veeam VSPC Collector**, **Veeam VSPC Tenant** |
| Discovered host group | **VSPC tenants** |
| License | MIT |

## Repository

- [Zabbix 7.0 YAML export](template_veeam_vspc.yaml)
- [Python collector](files/collect.py)

## How the integration works

1. The collector queries paginated VSPC collections over HTTPS. It associates backup objects with the company that owns them or with an unassigned Cloud Connect tenant.
2. The **Veeam VSPC Collector** template receives the company discovery list on the central host. Zabbix creates a logical host named `VSPC tenant <UID>` for each discovered organization and automatically links **Veeam VSPC Tenant**.
3. The collector sends a JSON snapshot to each discovered host. Dependent items extract individual metrics. Low-level discovery creates items, triggers, and graphs for jobs, quotas, workloads, software, licenses, alarms, and Cloud Connect tenants.
4. The collector compares enabled job membership with the previous successful inventory. It saves the latest baseline, first failed job timestamps, and unsent coverage notifications in a local state file.

The discovery host and its tenants use the same Zabbix monitoring location. When the central host is assigned to a proxy, send the data to that proxy. When the central host is monitored directly by the server, send it to the server.

## Requirements

- A Zabbix 7.0 LTS server and frontend, with a working proxy if the hosts will be monitored through a proxy.
- Linux on the collector machine. Install Python 3.10 or later and `zabbix_sender`. The collector uses the Python standard library and a Unix file lock.
- A provider-scoped VSPC read-only API key with access to the organizations and collections you want to monitor.
- HTTPS access to the VSPC endpoint from the collector. The collector verifies the server certificate and does not follow redirects.
- Access to the receiver's Zabbix trapper, normally TCP 10051. The receiver must see the sender address allowed by both templates.
- Synchronized clocks on the collector, the Zabbix components and VSPC. The job and restore point checks use source timestamps.

| Connection | Typical endpoint | Purpose |
|---|---|---|
| Collector → VSPC | HTTPS on TCP 443 or the deployment's HTTPS port | REST API access |
| Collector → Zabbix server or proxy | TCP 10051 by default | `zabbix_sender` discovery and metric uploads |
| Active Proxy → Zabbix Server | TCP 10051 by default | Configuration synchronization and data forwarding |

## Installation

### 1. Import the templates and create the central host

1. Open **Data collection → Templates → Import** and select [the YAML export](template_veeam_vspc.yaml). Enable **Create new** for the two templates, the host and template groups, items, discovery rules, triggers, graphs, and template dashboards as applicable.
2. Create one enabled host under **Data collection → Hosts**. In this guide the technical **Host name** is `VSPC production`. Use the same value in the collector configuration.
3. Assign the host to the server or proxy that will receive the sender connections. Link only **Veeam VSPC Collector** to this host. **Veeam VSPC Tenant** is linked automatically by the host prototype.
4. If the collector sends from an address other than `127.0.0.1`, set `{$VSPC.SENDER.HOSTS}` on **both templates** to the address or subnet seen by the receiver. This is particularly relevant when the collector and trapper are in different containers or network namespaces.

### 2. Install the collector and prepare its files

On the selected server or proxy, set up the collector as a service account. The examples use the existing `zabbix` user and group. Adjust the paths and ownership for your deployment.

| Location | Owner and mode | Purpose |
|---|---|---|
| `/opt/zabbix/vspc/` | `root:root`, `0755` | Collector program directory |
| `/opt/zabbix/vspc/collect.py` | `root:root`, `0644` | Python collector, invoked via `python3` |
| `/etc/zabbix/vspc.json` | `root:zabbix`, `0640` | Environment configuration |
| `/etc/zabbix/vspc.token` | `root:zabbix`, `0640` | Read-only API key, on one line |
| `/var/lib/zabbix/vspc/` | `zabbix:zabbix`, `0700` | Writable state directory |
| `/var/lib/zabbix/vspc/production.json` | Created by the collector | Baseline, failure clocks and pending coverage events |
| `/var/lib/zabbix/vspc/production.lock` | Created by the collector | Advisory lock to prevent concurrent runs against the same state |

From a checkout of this template, copy the script to the target machine and run the following from the directory containing `collect.py`. On Debian, the corresponding packages are typically `python3` and `zabbix-sender` from the configured package repositories.

```bash
python3 --version
zabbix_sender --version
sudo install -d -m 0755 /opt/zabbix/vspc
sudo install -m 0644 collect.py /opt/zabbix/vspc/collect.py
sudo install -d -o zabbix -g zabbix -m 0700 /var/lib/zabbix/vspc
sudoedit /etc/zabbix/vspc.token /etc/zabbix/vspc.json
sudo chown root:zabbix /etc/zabbix/vspc.token /etc/zabbix/vspc.json
sudo chmod 0640 /etc/zabbix/vspc.token /etc/zabbix/vspc.json
```

Store only the API key in `vspc.token`. In the JSON file, set the VSPC HTTPS endpoint and the exact technical name of your central host.

```json
{
  "vspc_url": "https://vspc.example.com",
  "api_version": "3.6.2",
  "token_file": "/etc/zabbix/vspc.token",
  "state_file": "/var/lib/zabbix/vspc/production.json",
  "zabbix_host": "VSPC production",
  "zabbix_address": "127.0.0.1",
  "zabbix_port": 10051,
  "required_machines": {}
}
```

### 3. Verify access and run discovery

Run the checks as the same user that will run the scheduled collection.

```bash
sudo -u zabbix /usr/bin/python3 /opt/zabbix/vspc/collect.py /etc/zabbix/vspc.json --check
sudo -u zabbix /usr/bin/python3 /opt/zabbix/vspc/collect.py /etc/zabbix/vspc.json
```

- With `--check`, the collector validates the API response and prints counts for API collections, clients, jobs, and coverage links. This mode does not send data to Zabbix or create a baseline.
- A normal run sends company discovery, attempts to deliver per-tenant snapshots, and updates the local state. On the first run, tenant snapshots may be rejected while the server creates the hosts and the receiver updates its configuration cache.
- Wait for the **VSPC tenants** group to populate, then run the normal command again or allow the next scheduled execution. Confirm that **Last successful tenant snapshot** starts receiving data. Job, workload, and quota items and graphs appear as their discovery rules process snapshots.

### 4. Schedule the collector

The templates include five minutes as a starting interval. Adjust the schedule to the freshness requirements and the VSPC request load. For a two-minute cadence, use `OnCalendar=*-*-* *:0/2:00` instead of the five-minute example below. Choose one scheduler per state file.

Create `/etc/systemd/system/vspc-collector.service`:

```ini
[Unit]
Description=Veeam VSPC metrics collector for Zabbix
Wants=network-online.target
After=network-online.target

[Service]
Type=oneshot
User=zabbix
Group=zabbix
UMask=0077
WorkingDirectory=/opt/zabbix/vspc
ExecStart=/usr/bin/python3 /opt/zabbix/vspc/collect.py /etc/zabbix/vspc.json
TimeoutStartSec=5min
```

Create `/etc/systemd/system/vspc-collector.timer`:

```ini
[Unit]
Description=Run the Veeam VSPC collector every five minutes

[Timer]
OnCalendar=*-*-* *:0/5:00
AccuracySec=1s
Unit=vspc-collector.service

[Install]
WantedBy=timers.target
```

Validate and enable the timer. The oneshot service is normally inactive between runs. A second timer activation does not start another instance while the service is running.

```bash
sudo systemd-analyze verify /etc/systemd/system/vspc-collector.service /etc/systemd/system/vspc-collector.timer
sudo systemctl daemon-reload
sudo systemctl enable --now vspc-collector.timer
systemctl list-timers vspc-collector.timer
systemctl show vspc-collector.service -p Result -p ExecMainStatus -p ExecMainExitTimestamp
sudo journalctl -u vspc-collector.service -n 30 --no-pager
```

### 5. Verify the complete data path

| Where | Expected result |
|---|---|
| Collector journal | Completed service executions and no repeated snapshot rejections |
| Central host → **Latest data** | **Collector last success** advances and **Rejected tenant snapshots** settles at zero after the first discovery cycles |
| **Data collection → Hosts** | Logical hosts appear in **VSPC tenants**, with template **Veeam VSPC Tenant** |
| Discovered host → **Latest data** | **Last successful tenant snapshot** advances and supported inventory metrics have values |
| Discovered host → **Graphs** or **Dashboards** | Host graphs and template dashboards render as data arrives |

Configure Zabbix notification actions for the intended recipients. Use `scope=coverage-change` for informational coverage notifications and operational scopes for issues such as `backup-job`, `rpo`, or `quota`. Event delivery channels and actions are configured at the Zabbix instance level.

## Collector configuration reference

| JSON key | Required or default | Purpose |
|---|---|---|
| `vspc_url` | Required | HTTPS base URL with hostname and optional port. The collector adds `/api/v3/`. Keep the registered hostname for TLS and virtual hosting. |
| `api_version` | `3.6.2` | Value of the VSPC `x-client-version` request header. |
| `token_file` | Required | Path to a file containing only the VSPC API key. |
| `state_file` | Required | Path to the writable state JSON. The collector uses the same base name with a `.lock` suffix for its lock. |
| `zabbix_host` | Required for sending | Exact technical host name of the central Zabbix host. |
| `zabbix_address` | Required for sending | Zabbix server or proxy receiving the data. |
| `zabbix_port` | `10051` | Receiver trapper port. |
| `required_machines` | Empty object | Approved machine list, keyed by VSPC company UID. |
| `ca_file` | System trust store | Path to a CA bundle for VSPC HTTPS when private trust is required. |
| `sender` | `zabbix_sender` | Binary name or absolute path. |
| `sender_options` | Empty list | Additional sender arguments, such as TLS options. Specify each argument as a separate JSON array element. |
| `rate_limit_retries` | `2` | Additional attempts on HTTP 429 per API page. The collector observes `Retry-After` up to 120 seconds per retry. Use `0` to skip retries. |

Use absolute paths in scheduled configuration. Keep one persistent state file per integration instance. Company-derived technical host names use a fixed prefix plus the VSPC UID. Avoid overlapping company UIDs when feeding multiple consoles into the same Zabbix instance.

### Required machine inventory

Add entries under `required_machines` in the **existing collector JSON**:

```json
{
  "required_machines": {
    "f33fc43c-51c7-49ac-b717-2b5067627598": [
      {"type": "vm", "name": "VM01"},
      {"type": "computer", "name": "FILE01.example.com"}
    ]
  }
}
```

Use the organization UID from the `company_uid` tag of the discovered host. Use `vm` for VBR virtual machines and `computer` for machines protected through agent jobs. Type and name must correspond to what the VSPC job objects expose. Matching ignores case and leading or trailing whitespace. A computer short name can resolve to its fully qualified counterpart when the organization has one unambiguous candidate. Use distinct names within the same company and workload type.

An empty inventory still allows collection, discovery, RPO monitoring of configured workloads, and coverage change notifications. The missing-required-workload trigger applies only to entries in your approved list.

## Important macros

The YAML defines defaults at template level. Host values on a discovered tenant take precedence over the template defaults. Template values take precedence over global macros of the same name. To implement central overrides through global macros, remove the matching template defaults first. Set override values in both templates for a single sender used by the collector and tenant trapper items.

| Macro | Template | Default | What it controls |
|---|---|---|---|
| `{$VSPC.SENDER.HOSTS}` | Collector and Tenant | `127.0.0.1` | Allowlist on the discovery, heartbeat, coverage event, rejected-count, and tenant snapshot trapper inputs. Use the sender IP or CIDR as seen by the receiver. |
| `{$VSPC.STALE}` | Collector and Tenant | `20m` | Freshness window for the collector heartbeat and tenant observations. Operational checks are gated by fresh data. Keep it longer than the normal collection cycle, including normal network delay. |
| `{$VSPC.RETRY.GRACE}` | Collector and Tenant | `30m` | Used by the Tenant persistent-job-failure trigger. The timer begins from the first failed completion visible to the collector or its first observed failure if there is no completion timestamp. Use `0` for immediate alerting on an observed failure. |
| `{$VSPC.RPO.MAX}` | Tenant | `48h` | Maximum age of the latest observed restore point for a workload in an enabled job. No observed point also breaches the policy when the check is enabled. Use `0` to disable. |
| `{$VSPC.RETENTION.MIN.POINTS}` | Tenant | `7` | Minimum reported restore points per monitored VM repository or agent job. Use `0` to disable. Unknown counts are skipped. |
| `{$VSPC.QUOTA.WARN}` | Tenant | `80` | Percentage at which a known, positive storage quota opens a warning, up to the high threshold. |
| `{$VSPC.QUOTA.HIGH}` | Tenant | `90` | Percentage at which the storage quota problem becomes High. Keep it greater than the warning threshold. The count-based VM, server, and workstation checks use limits from VSPC. |
| `{$VSPC.LICENSE.MAX.POINTS}` | Tenant | `0` | A positive tenant-specific threshold enables the rented-point usage comparison. A problem opens when reported usage is above the limit. Use `0` to disable. |
| `{$VSPC.LICENSE.EXPIRY.WARN}` | Tenant | `30d` | Advance warning window for a visible VBR license or an enabled Cloud Connect tenant lease. Expired dates also meet the condition. |

## Monitored components

| Component | Data and interpretation |
|---|---|
| Collector | Last successful collection timestamp, rejected tenant snapshots in the most recent cycle, and text events for changes in configured coverage. A cycle can update the collector heartbeat while recording individual tenant snapshot rejections. |
| Backup jobs | Job status, enablement, start and completion times, duration, data transferred, persistent failure timing, and the VSPC failure message. VBR jobs use the mapped organization when the mapping is present. |
| Coverage | Membership is based on job objects available for enabled VBR VM backup jobs, VBR-managed agents, and VSPC-managed agent jobs. The first complete observation establishes a baseline. Adding, removing, enabling, or disabling job coverage can produce change events. Moving a machine between jobs produces a removal and an addition. |
| Workload recovery | Matches workloads from configured jobs and the required list, using VSPC source identifiers when available. The RPO is based on the newest observed restore point across matching visible backups. A separate chart shows the age in seconds at preprocessing time when a timestamp is available. |
| Retention | For VMs, sums available chain counts per repository when the chain points to a job known for the same organization. For agents, uses the count reported by the enabled job or job object. These rows are specific to a destination or job. The overall workload row is used for RPO and has no authoritative point count. |
| Cloud Connect quota | Storage allocation, reported usage, remaining bytes within the allocation, usage percentage, and backup counts and finite limits for VMs, servers and workstations. The storage checks require known usage and positive allocation. The trend for allocated or remaining space reflects the tenant quota, while physical repository free space depends on separate infrastructure metrics. |
| Cloud Connect tenant | Enabled flag, last activity, and lease expiration when the tenant has a lease enabled. Tenants without an assigned company can be discovered as separate logical hosts. |
| Licensing | Counts reported rental units of type `Points` per organization. Also records visible VBR license expiration, status, and edition. Inventory totals of VMs, computers and agents are tracked separately from license consumption. |
| VBR and agent versions | Installed build, version status, and application or installation status as available. The collector also receives active VSPC alarms and identifies version alarms by the alarm name. Some patch or upgrade states displayed in the VSPC UI have no corresponding field in API 3.6.2. |

Job result codes are `0` unknown or no result, `1` success, `2` warning, `3` failure, and `4` running.

## Trigger behavior

Tenant triggers require a recent tenant snapshot. Each discovered trigger also checks freshness of an item for its object. This avoids new operational alerts based on stale observations. A resolved alert can indicate that its freshness condition no longer holds. Confirm the collector heartbeat and the last tenant snapshot when interpreting recoveries during an outage.

| Trigger | Severity | Opens when | Recovery or required action |
|---|---|---|---|
| VSPC collector has stopped reporting | High | No successful collector heartbeat within `{$VSPC.STALE}`. | Automatic after a new heartbeat. |
| VSPC backup coverage changed | Information | The collector sends a change in job membership after establishing the baseline. | **Manual close only.** Multiple independent events can be open. Operational data captures `{ITEM.VALUE1}` when the event is created. |
| VSPC tenant snapshot delivery failures persist | Warning | At least three samples exist in 15 minutes and each of the last three recorded counts is greater than zero. | A sample with zero rejections clears the condition. Check discovery, receiver routing and the sender allowlist. |
| Backup job failure persists | High | An enabled job has result `3`, and time since its first recorded failure reaches the grace interval. | A running retry preserves the failure timestamp. An existing problem closes when that timestamp clears, the job is disabled, or its status becomes stale and the recovery expression is met. |
| Backup job completed with warnings | Warning | A fresh result for an enabled job is `2`. | Automatic when the result or enablement changes, or its freshness gate expires. |
| Cloud storage quota nearing limit | Warning | Known positive allocation is at or above `{$VSPC.QUOTA.WARN}` and below the high threshold. | Automatic outside the warning band. |
| Cloud storage quota critical | High | Known positive allocation is at or above `{$VSPC.QUOTA.HIGH}`. | Automatic when utilization drops below the high threshold or the condition no longer applies. |
| VM, server, or workstation backup quota reached | Warning | The corresponding count reaches or exceeds a positive, finite VSPC limit. Each workload type has its own trigger. | Automatic below the limit or once the limit no longer applies. |
| Backup RPO exceeded | High | A configured workload in RPO scope has no observed point, or its newest point is older than `{$VSPC.RPO.MAX}`. | Automatic with an in-policy point or when the check stops applying. |
| Required workload missing from enabled jobs | High | A workload in `required_machines` has no matching enabled job membership. | Automatic when an enabled job is observed or the requirement is withdrawn. |
| Restore point count below minimum | Warning | A known point count is below a positive `{$VSPC.RETENTION.MIN.POINTS}`. | Automatic when the count reaches the minimum or the check stops applying. |
| Software update requires attention | Warning | The API reports a recognized out-of-date or available-update state that the collector marks for attention. | Automatic after the API no longer reports that state. |
| Software is disconnected or inaccessible | High | The status equals `disconnected`, `inaccessible`, or `offline`, ignoring case. | Automatic after the reported state changes. |
| License expiration approaching | Warning | A visible VBR license has a positive expiry date within `{$VSPC.LICENSE.EXPIRY.WARN}` or has already expired. | Automatic after renewal or once the threshold no longer applies. |
| VBR license status requires attention | Warning | The reported status equals `error`, `warning`, or `expired`, ignoring case. | Automatic after the reported status changes. |
| Active VSPC version alarm | Warning | An active VSPC alarm has a name with both `version` and `out-of-date`. | Automatic when the alarm condition or freshness gate clears. |
| Cloud Connect lease expiration approaching | Warning | An enabled tenant has a positive lease expiration date inside the license expiry warning window or already expired. | Automatic when the lease is extended or the tenant ceases to meet the condition. |
| Contracted Veeam rental points exceeded | Warning | An organization reports licensing data and its points are strictly above a positive `{$VSPC.LICENSE.MAX.POINTS}`. | Automatic at or below the threshold, or when the comparison is disabled or unavailable. |

### Job retries

For a 30-minute grace period, a failed completion at 10:00 can open an incident from 10:30 if the job is still reported as failed. A retry reported as just running will not open a new failure incident. A retry reported as successful before the grace expires clears the failure clock and the failed sample remains in history if it was collected. RPO is evaluated independently if a restore point becomes overdue during a retry.

### Manual review of coverage changes

Events are emitted from the central collector host. The event text identifies the organization, workload and job, and the timestamp reflects when the change was detected. In **Monitoring → Problems**, filter on `scope=coverage-change`. Review the event and select **Close problem** when the review is complete. Acknowledgment can be recorded separately. A single API poll can miss a short add/remove sequence or a failure and successful retry that both occur between polls.

The baseline is preserved if API collection fails before it can build a complete snapshot. When Zabbix rejects a coverage message, the local state retains pending messages for the next run. Preserve the state file across collector restarts to keep coverage comparisons and failure timing continuous.

## Tags, graphs and dashboards

| Tag | Where to use it | Examples |
|---|---|---|
| `integration` | Host, item and problem filters | `veeam-vspc` |
| `role` | Host filters | `collector`, `tenant` |
| `company`, `company_uid` | Discovered tenant hosts and their events | VSPC company name or UID |
| `component` | Item and problem filters | `backup-job`, `quota`, `workload`, `licensing`, `version`, `veeam-alarm`, `cloud-connect`, `inventory`, `collector`, `coverage-change` |
| `entity`, `entity_id` | Discovered items and trigger events | Display name or stable discovery ID |
| `scope` | Problem filters and Zabbix action conditions | `coverage-change`, `collector`, `rpo`, `retention`, `quota`, `backup-job` |

### Collector dashboard

**VSPC collector → Collection and coverage** displays the last successful collection, current and historical snapshot rejections, open coverage changes, and collector problems. Use it on the central host.

### Tenant dashboard

**VSPC tenant monitoring** has three pages:

| Page | Widgets |
|---|---|
| Overview | Last collection, current protected VM and computer inventory counts, agent inventory, inventory and license usage trends, and tenant problems. |
| Jobs and recovery | Discovered job result and duration graphs, restore point age, and available point counts. |
| Capacity and transfer | Cloud quota and usage in bytes, quota utilization in percent, and transferred bytes per discovered job. |

The item and graph prototype widgets populate after discovery. A graph can be empty when the source value is unknown or a dimension is inapplicable. For example, age is recorded only when the point timestamp is positive.

## History, buffering and discovery lifecycle

- The template stores **90 days of history** for reported metrics and messages. Numeric items are configured for **730 days of trends**. Global housekeeping overrides can apply on the Zabbix Server.
- The raw per-tenant JSON snapshot is retained for preprocessing only. The derived snapshot timestamp is stored for freshness checks.
- The collector keeps one current local state file and the pending coverage event queue. The state file is replaced atomically after a successful write. Zabbix Proxy buffering is governed by the proxy configuration, and the long-term history is stored by Zabbix Server.
- Shorter intervals increase the number of submitted values and API polls. Size the central history store for the total number of monitored tenants and items.
- Company discovery keeps previously discovered hosts. Tenant discovery rules preserve discovered items and their history and disable missing resources after one day.

## Upgrade an existing installation

1. Export your installed templates and record custom macros, thresholds, and any local items or triggers.
2. Compare local values with the incoming YAML. Updating a template can replace its macro list. This version includes `30m` retry grace, a `127.0.0.1` sender allowlist, and `48h` tenant RPO by default. Preserve any deployment-specific values in the import or restore them after it.
3. Import with **Create new** and **Update existing** selected and **Delete missing** cleared for every category. Review the preview before confirming. If an existing item or trigger unexpectedly appears under **Removed**, stop and compare its key, UUID, or expression with the incoming export.
4. Allow discovery and the receiver's configuration cache to refresh. Inspect the collector and a tenant in **Latest data**, **Graphs**, and **Dashboards** after the next collection.

The 1.1.0 update keeps the existing item keys and identifiers. Graphs linked to existing items can use their history. The new restore point age series begins after import. The collector script, JSON format, and state file are compatible with this update.

## Security and API coverage

- Use a provider-scoped **read-only** key. Keep it in its own restricted file and out of version control and run output. Restrict access to the config, state directory and scheduler logs, which can contain operational names and failure details.
- Use the HTTPS hostname that matches the certificate. When an internal VIP cannot loop traffic back to the proxy, use internal DNS to resolve that hostname to the authorized reverse proxy. Keep the hostname in `vspc_url`. For a private CA, configure `ca_file`.
- Keep sender ingress limited to the collector source addresses. Set the same allowlist on both shipped templates. Configure Zabbix TLS if required by your deployment. HTTPS protects the VSPC leg, while Zabbix sender TLS is configured separately.
- The integration consumes the object inventory exposed by the VSPC API. It does not expand host, folder or protection-group selectors. Job state and coverage are sampled, and short-lived changes can go unobserved.
- The collector paginates each collection and validates the expected count and offset. On HTTP 429 it retries as configured. An inaccessible or incomplete required API collection fails that cycle rather than replacing the last successful coverage baseline.

## Troubleshooting

| Symptom | Checks and next action |
|---|---|
| No companies appear after linking the template | Confirm the first normal run occurred. Check the central host name, monitored-by assignment, sender endpoint, and `vspc.companies.discovery`. Template linkage alone does not execute the collector. |
| First-run snapshot rejections | Wait for the discovered tenant hosts and their `vspc.snapshot` items to appear at the receiver. Run another collection after the configuration cache refresh. |
| Rejections continue after discovery | Check the parent and tenant sender allowlists, exact technical host names, receiver routing, and any TLS requirements. Use **Rejected tenant snapshots** and the systemd journal to narrow down the failure. |
| Connection times out before API login | Resolve the VSPC hostname from the collector and verify HTTPS connectivity to the resulting address. Check routing, firewall and reverse proxy configuration. |
| HTTP 401 or 403 | Check the token file contents and VSPC key scope. The Zabbix sender address and the VSPC API key serve different parts of the connection. |
| HTTP 429 in repeated cycles | Inspect the reported retry time. Increase the polling interval if the VSPC cannot sustain the request rate. Keep the freshness window above the expected interval, including retries. |
| Permission denied or lock error | Check the token and JSON readability as the collector service user and its write access to the state directory. Ensure a second scheduled run is not using the same state file. |
| No RPO, retention or licensing alerts | Check the effective macro on that tenant. Verify that the workload is in scope, the count is known, or the license usage is reported. A zero policy threshold disables the corresponding check. |
| Dashboard blank, but the host exists | Check freshness and the last snapshot first. Allow another discovery cycle for dependent items and graph prototypes. Time-series charts need collected data. |
| Collector service shows inactive | A systemd oneshot service is inactive between runs. Check the active timer, last result, exit status and last collector heartbeat. |
| Existing trigger appears in Removed during import | Disable **Delete missing** and verify the incoming export and applicable import rules before proceeding. Export the current templates for comparison. |

## Validation

- The read-only collector was exercised against VSPC REST API 3.6.2 with company, tenant, job, and coverage data.
- An isolated Zabbix 7.0.32 instance was used to verify template import, automatic host discovery, grace handling, operational recovery, and manual closing of two distinct informational events.
- Release 1.1.0 was exercised with synthetic tenant snapshots on Zabbix 7.0.32. The checks covered both template dashboards, discovered graphs, item tags, restore point age preprocessing, and preservation of the existing item ID and last value across template updates.
- The repository validation checks YAML structure, UUIDs and dashboard references. Run it from the repository root:

```bash
ruby scripts/validate_templates.rb
```

## Release history

### 1.1.1

- Preserved the coverage event message in operational data with `{ITEM.VALUE1}`. Earlier versions displayed the latest shared TRAP value, so a newer company event could change operational data on older open problems.

### 1.1.0

- Added component, entity, role, and integration tags.
- Added a collector dashboard and a three-page tenant dashboard.
- Added fixed graphs and graph prototypes for jobs, recovery, inventory, licensing, and quota.
- Added restore point age preprocessing, a default tenant RPO of `48h`, a default retry grace of `30m`, and a default sender allowlist of `127.0.0.1`.

### 1.0.0

- Initial VSPC REST API 3.6.2 collector and Zabbix 7.0 LTS template pair.
- Added automatic tenant and object discovery, backup monitoring, quota and licensing metrics, and manually closed coverage events.

## Author and license

Maintained by the Zabbix Templates contributors. Distributed under the [MIT License](https://opensource.org/license/mit).

## Complete monitoring inventory

The inventory below follows the 1.1.0 YAML export. Item names containing `{#NAME}` and keys containing `{#ID}` are instantiated by low-level discovery.

### Inventory summary

| Object | Count |
|---|---:|
| Templates | 2 |
| Fixed items | 11 |
| Fixed triggers | 4 |
| Discovery rules | 8 |
| Host prototypes | 1 |
| Item prototypes | 42 |
| Trigger prototypes | 16 |
| Fixed graphs | 3 |
| Graph prototypes | 7 |
| Template dashboards | 2 |

### Fixed items

#### Veeam VSPC Collector

| Item | Key | Value type | Units |
|---|---|---|---|
| Collector last success | `vspc.collector.heartbeat` | UNSIGNED | unixtime |
| Backup coverage change | `vspc.coverage.event` | TEXT | — |
| Rejected tenant snapshots | `vspc.collector.rejected` | UNSIGNED | — |

#### Veeam VSPC Tenant

| Item | Key | Value type | Units |
|---|---|---|---|
| Tenant monitoring snapshot | `vspc.snapshot` | TEXT | — |
| Last successful tenant snapshot | `vspc.snapshot.timestamp` | UNSIGNED | unixtime |
| VMs with backup records | `vspc.summary.vms` | UNSIGNED | — |
| Computers with backup records | `vspc.summary.computers` | UNSIGNED | — |
| Agents in inventory | `vspc.summary.agents` | UNSIGNED | — |
| Cloud Connect tenants | `vspc.summary.tenants` | UNSIGNED | — |
| License usage available | `vspc.summary.license_reported` | UNSIGNED | — |
| Reported rental points | `vspc.summary.license_points` | FLOAT | — |

### Fixed graphs

| Graph | Template |
|---|---|
| Rejected tenant snapshots | Veeam VSPC Collector |
| Backup inventory | Veeam VSPC Tenant |
| Veeam rental point usage | Veeam VSPC Tenant |

### Low-level discovery

#### VSPC company discovery

Discovery key `vspc.companies.discovery`.

Creates tenant hosts and links **Veeam VSPC Tenant**.

#### Backup job discovery

Discovery key `vspc.jobs.discovery`.

| Item | Key | Value type | Units |
|---|---|---|---|
| {#NAME}: result | `vspc.jobs.status[{#ID}]` | UNSIGNED | — |
| {#NAME}: enabled | `vspc.jobs.enabled[{#ID}]` | UNSIGNED | — |
| {#NAME}: last run | `vspc.jobs.last_run[{#ID}]` | UNSIGNED | unixtime |
| {#NAME}: last completion | `vspc.jobs.last_end[{#ID}]` | UNSIGNED | unixtime |
| {#NAME}: duration | `vspc.jobs.duration[{#ID}]` | UNSIGNED | s |
| {#NAME}: first observed failure | `vspc.jobs.failed_since[{#ID}]` | UNSIGNED | unixtime |
| {#NAME}: transferred | `vspc.jobs.transferred[{#ID}]` | UNSIGNED | B |
| {#NAME}: failure details | `vspc.jobs.message[{#ID}]` | TEXT | — |

Graph prototypes
- {#NAME}: Job result
- {#NAME}: Job duration
- {#NAME}: Transferred data

#### Cloud Connect quota discovery

Discovery key `vspc.quotas.discovery`.

| Item | Key | Value type | Units |
|---|---|---|---|
| {#NAME}: storage quota | `vspc.quotas.capacity[{#ID}]` | UNSIGNED | B |
| {#NAME}: storage used | `vspc.quotas.used[{#ID}]` | UNSIGNED | B |
| {#NAME}: storage headroom | `vspc.quotas.free[{#ID}]` | UNSIGNED | B |
| {#NAME}: usage counters available | `vspc.quotas.usage_known[{#ID}]` | UNSIGNED | — |
| {#NAME}: storage quota used | `vspc.quotas.percent[{#ID}]` | FLOAT | % |
| {#NAME}: VM backups | `vspc.quotas.vm_backups[{#ID}]` | UNSIGNED | — |
| {#NAME}: server backups | `vspc.quotas.server_backups[{#ID}]` | UNSIGNED | — |
| {#NAME}: workstation backups | `vspc.quotas.workstation_backups[{#ID}]` | UNSIGNED | — |
| {#NAME}: VM quota | `vspc.quotas.vm_quota[{#ID}]` | UNSIGNED | — |
| {#NAME}: server quota | `vspc.quotas.server_quota[{#ID}]` | UNSIGNED | — |
| {#NAME}: workstation quota | `vspc.quotas.workstation_quota[{#ID}]` | UNSIGNED | — |
| {#NAME}: VM quota limited | `vspc.quotas.vm_limited[{#ID}]` | UNSIGNED | — |
| {#NAME}: server quota limited | `vspc.quotas.server_limited[{#ID}]` | UNSIGNED | — |
| {#NAME}: workstation quota limited | `vspc.quotas.workstation_limited[{#ID}]` | UNSIGNED | — |

Graph prototypes
- {#NAME}: Cloud storage quota and usage
- {#NAME}: Cloud storage quota utilization

#### Protected and required workload discovery

Discovery key `vspc.workloads.discovery`.

| Item | Key | Value type | Units |
|---|---|---|---|
| {#NAME}: latest restore point | `vspc.workloads.latest[{#ID}]` | UNSIGNED | unixtime |
| {#NAME}: restore points | `vspc.workloads.points[{#ID}]` | UNSIGNED | — |
| {#NAME}: restore point count available | `vspc.workloads.points_known[{#ID}]` | UNSIGNED | — |
| {#NAME}: included in RPO check | `vspc.workloads.rpo_scope[{#ID}]` | UNSIGNED | — |
| {#NAME}: required by policy | `vspc.workloads.required[{#ID}]` | UNSIGNED | — |
| {#NAME}: in enabled backup job | `vspc.workloads.configured[{#ID}]` | UNSIGNED | — |
| {#NAME}: restore point age | `vspc.workloads.age[{#ID}]` | UNSIGNED | s |

Graph prototypes
- {#NAME}: Restore point age
- {#NAME}: Restore point count

#### VBR and agent discovery

Discovery key `vspc.versions.discovery`.

| Item | Key | Value type | Units |
|---|---|---|---|
| {#NAME}: installed version | `vspc.versions.version[{#ID}]` | CHAR | — |
| {#NAME}: VSPC version status | `vspc.versions.status[{#ID}]` | CHAR | — |
| {#NAME}: application status | `vspc.versions.connection[{#ID}]` | CHAR | — |
| {#NAME}: update attention | `vspc.versions.attention[{#ID}]` | UNSIGNED | — |

#### VBR license discovery

Discovery key `vspc.licenses.discovery`.

| Item | Key | Value type | Units |
|---|---|---|---|
| {#NAME}: license expiration | `vspc.licenses.expires[{#ID}]` | UNSIGNED | unixtime |
| {#NAME}: license status | `vspc.licenses.status[{#ID}]` | CHAR | — |
| {#NAME}: license edition | `vspc.licenses.edition[{#ID}]` | CHAR | — |

#### VSPC alarm discovery

Discovery key `vspc.alarms.discovery`.

| Item | Key | Value type | Units |
|---|---|---|---|
| {#NAME}: affected object | `vspc.alarms.object[{#ID}]` | CHAR | — |
| {#NAME}: active | `vspc.alarms.active[{#ID}]` | UNSIGNED | — |
| {#NAME}: version alarm | `vspc.alarms.version[{#ID}]` | UNSIGNED | — |

#### Cloud Connect tenant discovery

Discovery key `vspc.cloud_tenants.discovery`.

| Item | Key | Value type | Units |
|---|---|---|---|
| {#NAME}: enabled | `vspc.cloud_tenants.enabled[{#ID}]` | UNSIGNED | — |
| {#NAME}: last activity | `vspc.cloud_tenants.last_active[{#ID}]` | UNSIGNED | unixtime |
| {#NAME}: lease expiration | `vspc.cloud_tenants.expires[{#ID}]` | UNSIGNED | unixtime |

### VSPC REST API collections

All paths below are relative to `/api/v3/`.

| Area | Collections |
|---|---|
| Companies and Cloud Connect | `organizations/companies`, `infrastructure/sites/tenants`, `infrastructure/sites/tenants/backupResources`, `infrastructure/sites/tenants/backupResources/usage` |
| VBR, agents and job objects | `infrastructure/backupServers`, `infrastructure/backupAgents`, `infrastructure/backupServers/agents`, `infrastructure/backupServers/jobs`, `infrastructure/backupAgents/jobs`, `infrastructure/backupServers/jobs/backupVmJobs/objects`, `infrastructure/backupServers/jobs/agentJobs/objects` |
| Protected workloads | `protectedWorkloads/virtualMachines`, `protectedWorkloads/virtualMachines/backups`, `protectedWorkloads/computersManagedByBackupServer`, `protectedWorkloads/computersManagedByConsole` |
| Licensing and alarms | `licensing/usage/organizations`, `licensing/backupServers`, `alarms/active`, `alarms/templates` |
