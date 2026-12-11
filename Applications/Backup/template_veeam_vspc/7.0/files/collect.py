#!/usr/bin/env python3
"""Publish VSPC REST API snapshots to Zabbix. Requires Python 3.10+."""
import argparse
from collections import defaultdict
from datetime import datetime
import fcntl
import hashlib
import json
import os
from pathlib import Path
import ssl
import subprocess
import sys
import tempfile
import time
from urllib.error import HTTPError
from urllib.parse import urlencode, urlsplit
from urllib.request import HTTPRedirectHandler, HTTPSHandler, Request, build_opener

ENDPOINTS = {
    "companies": "organizations/companies",
    "tenants": "infrastructure/sites/tenants",
    "quotas": "infrastructure/sites/tenants/backupResources",
    "quota_usage": "infrastructure/sites/tenants/backupResources/usage",
    "vbr": "infrastructure/backupServers",
    "agents": "infrastructure/backupAgents",
    "vbr_agents": "infrastructure/backupServers/agents",
    "jobs": "infrastructure/backupServers/jobs",
    "agent_jobs": "infrastructure/backupAgents/jobs",
    "vm_objects": "infrastructure/backupServers/jobs/backupVmJobs/objects",
    "pc_objects": "infrastructure/backupServers/jobs/agentJobs/objects",
    "vm": "protectedWorkloads/virtualMachines",
    "vm_backups": "protectedWorkloads/virtualMachines/backups",
    "pc": "protectedWorkloads/computersManagedByBackupServer",
    "console_pc": "protectedWorkloads/computersManagedByConsole",
    "licensing": "licensing/usage/organizations",
    "licenses": "licensing/backupServers",
    "alarms": "alarms/active",
    "alarm_templates": "alarms/templates",
}
TENANT_DATA = ("jobs", "quotas", "workloads", "versions", "licenses", "alarms", "cloud_tenants")
STATUS = {"success": 1, "warning": 2, "failed": 3, "failure": 3, "running": 4}

class NoRedirect(HTTPRedirectHandler):
    def redirect_request(self, *_args):
        return None


class Vspc:
    def __init__(self, config, token):
        self.base = config["vspc_url"].rstrip("/")
        parsed = urlsplit(self.base)
        if (parsed.scheme != "https" or not parsed.hostname or parsed.username
                or parsed.password or parsed.query or parsed.fragment):
            raise ValueError("vspc_url must be an HTTPS URL without credentials or a query")
        context = ssl.create_default_context(cafile=config.get("ca_file"))
        self.opener = build_opener(NoRedirect(), HTTPSHandler(context=context))
        self.headers = {"Authorization": "Bearer " + token, "Accept": "application/json",
                        "x-client-version": config.get("api_version", "3.6.2")}
        self.rate_retries = int(config.get("rate_limit_retries", 2))

    def collection(self, path):
        rows = []
        while True:
            query = urlencode({"limit": 100, "offset": len(rows)})
            request = Request(f"{self.base}/api/v3/{path}?{query}", headers=self.headers)
            for attempt in range(self.rate_retries + 1):
                try:
                    with self.opener.open(request, timeout=25) as response:
                        page = json.load(response)
                    break
                except HTTPError as error:
                    if error.code != 429 or attempt == self.rate_retries:
                        raise RuntimeError(f"{path}: HTTP {error.code}") from None
                    retry_after = max(1, int(error.headers.get("Retry-After", "60")))
                    if retry_after > 120:
                        raise RuntimeError(f"{path}: retry after {retry_after}s") from None
                    time.sleep(retry_after)
            batch = page["data"]
            paging = page["meta"]["pagingInfo"]
            if not isinstance(batch, list) or paging["count"] != len(batch) or paging["offset"] != len(rows):
                raise ValueError(f"{path}: invalid pagination")
            rows.extend(batch)
            if len(rows) == paging["total"]:
                return rows
            if not batch or len(rows) > paging["total"]:
                raise ValueError(f"{path}: incomplete pagination")


def timestamp(value):
    if not value:
        return 0
    return max(0, int(datetime.fromisoformat(value.replace("Z", "+00:00")).timestamp()))


def stable_id(*parts):
    return hashlib.sha256(json.dumps(parts).encode()).hexdigest()[:32]


def machine_name(name):
    return name.strip().casefold()


def numeric(value):
    return max(0, value) if isinstance(value, (int, float)) else 0


def inventory(data, config, old_failures, now):
    clients = {row["instanceUid"]: row["name"] for row in data["companies"]}
    cloud_owners = {}
    for row in data["tenants"]:
        uid = row["instanceUid"]
        owner = row.get("assignedForCompany")
        if owner in clients:
            cloud_owners[uid] = owner
        elif not owner:
            clients.setdefault(uid, row["name"])
            cloud_owners[uid] = uid

    snapshots = {uid: {key: {} for key in TENANT_DATA} for uid in clients}
    for row in data["tenants"]:
        uid = row["instanceUid"]
        org = cloud_owners.get(uid)
        if org:
            snapshots[org]["cloud_tenants"][uid] = {
                "name": row["name"], "enabled": int(bool(row.get("isEnabled"))),
                "last_active": timestamp(row.get("lastActive")),
                "expires": timestamp(row.get("leaseExpirationDate")) if row.get("isLeaseExpirationEnabled") else 0,
            }
    members = {uid: {} for uid in clients}
    failures = {}
    jobs = {}
    computer_retention = defaultdict(list)
    source_refs = defaultdict(set)
    by_server = {r["instanceUid"]: r for r in data["vbr"]}
    by_agent = {r["instanceUid"]: r for r in data["agents"]}

    for row in data["jobs"] + data["agent_jobs"]:
        org = row.get("mappedOrganizationUid") or row.get("organizationUid")
        if org not in clients:
            continue
        uid = row["instanceUid"]
        jobs[uid] = org, row
        result = STATUS.get(str(row.get("status")).lower(), 0)
        if row.get("isEnabled") and (result == 3 or (result == 4 and uid in old_failures)):
            ended = timestamp(row.get("lastEndTime"))
            failures[uid] = old_failures.get(uid, min(ended, now) if ended else now)
        snapshots[org]["jobs"][uid] = {
            "name": row["name"], "status": result, "enabled": int(bool(row.get("isEnabled"))),
            "last_run": timestamp(row.get("lastRun")), "last_end": timestamp(row.get("lastEndTime")),
            "duration": numeric(row.get("lastDuration")), "failed_since": failures.get(uid, 0),
            "transferred": numeric(row.get("transferredData")),
            "message": str(row.get("failureMessage") or "")[:2000],
        }

    for kind, rows in (("vm", data["vm_objects"]), ("computer", data["pc_objects"])):
        for row in rows:
            job_uid = row["jobUid"]
            if job_uid not in jobs or row.get("isExcluded"):
                continue
            org, job = jobs[job_uid]
            name = (row.get("name") or row.get("computer") or "").strip()
            identity = row.get("hierarchyRef") if kind == "vm" else row.get("instanceUid")
            if not name or not (identity or row.get("instanceUid")):
                continue
            machine = stable_id(kind, job.get("backupServerUid"), identity or row["instanceUid"])
            members[org][job_uid + "/" + machine] = [machine, name, job["name"], kind,
                                                     int(bool(job.get("isEnabled")))]
            if job.get("isEnabled"):
                ref = row.get("hierarchyRef") if kind == "vm" else row.get("agentUid")
                if ref:
                    source_refs[org, kind, machine_name(name)].add(ref)
            if kind == "computer" and job.get("isEnabled"):
                computer_retention[org].append((machine, name, job, row.get("restorePointsCount")))

    for row in data["agent_jobs"]:
        if row["instanceUid"] in jobs and row.get("backupAgentUid") in by_agent:
            org, job = jobs[row["instanceUid"]]
            agent = by_agent[row["backupAgentUid"]]
            machine = stable_id("console", row["backupAgentUid"])
            members[org][job["instanceUid"] + "/" + machine] = [
                machine, agent["name"], job["name"], "computer", int(bool(job.get("isEnabled")))]
            if job.get("isEnabled"):
                source_refs[org, "computer", machine_name(agent["name"])].add(row["backupAgentUid"])
                computer_retention[org].append((machine, agent["name"], job, job.get("restorePoints")))

    usage = {row["backupResourceUid"]: row for row in data["quota_usage"]}
    for row in data["quotas"]:
        uid = row["instanceUid"]
        org = row.get("companyUid") or cloud_owners.get(row.get("tenantUid"))
        if org not in clients:
            continue
        used = usage.get(uid)
        capacity = numeric(row.get("storageQuota"))
        space = numeric(used.get("usedStorageQuota")) if used else numeric(row.get("usedSpace"))
        available_usage = bool(used and used.get("usedStorageQuota") is not None) or row.get("usedSpace") is not None
        snapshots[org]["quotas"][uid] = {
            "name": row.get("cloudRepositoryName") or uid, "tenant": row.get("tenantUid") or "",
            "capacity": capacity, "used": space, "usage_known": int(available_usage),
            "free": max(capacity - space, 0), "percent": space * 100 / capacity if capacity else 0,
            "vm_backups": numeric((used or {}).get("vmBackups")),
            "server_backups": numeric((used or {}).get("serverBackups")),
            "workstation_backups": numeric((used or {}).get("workstationBackups")),
            "vm_quota": numeric(row.get("vmsQuota")), "server_quota": numeric(row.get("serversQuota")),
            "workstation_quota": numeric(row.get("workstationsQuota")),
            "vm_limited": int(row.get("isVmsQuotaUnlimited") is False),
            "server_limited": int(row.get("isServersQuotaUnlimited") is False),
            "workstation_limited": int(row.get("isWorkstationsQuotaUnlimited") is False),
        }

    for kind, rows in (("VBR", data["vbr"]), ("Backup agent", data["agents"]), ("VBR-managed agent", data["vbr_agents"])):
        for row in rows:
            server = by_server.get(row.get("backupServerUid"), {})
            org = row.get("organizationUid") or server.get("organizationUid")
            if org not in clients:
                continue
            label = row.get("name") or row.get("machineName") or row["instanceUid"]
            status = row.get("versionStatus") or "Unknown"
            snapshots[org]["versions"][stable_id(kind, row["instanceUid"])] = {
                "name": f"{kind} / {label}", "version": row.get("displayVersion") or row.get("version") or "",
                "status": status, "attention": int(status.casefold() in
                    {"outofdate", "outdated", "updateavailable", "upgradeavailable", "patchavailable", "manualupgraderequired"}),
                "connection": row.get("status") or row.get("installationStatus") or "Unknown",
            }

    for row in data["licenses"]:
        uid = row["backupServerUid"]
        server = by_server.get(uid, {})
        org = server.get("organizationUid")
        if org in clients:
            snapshots[org]["licenses"][uid] = {
                "name": server["name"], "expires": timestamp(row.get("expirationDate")),
                "status": row.get("status") or "Unknown", "edition": row.get("edition") or "",
            }

    alarm_templates = {row["instanceUid"]: row for row in data["alarm_templates"]}
    for row in data["alarms"]:
        obj = row.get("object") or {}
        org = obj.get("organizationUid") or row.get("organizationUid")
        if org in clients:
            template = alarm_templates.get(row.get("alarmTemplateUid"), {})
            title = template.get("name") or obj.get("objectName") or obj.get("computerName") or row["instanceUid"]
            snapshots[org]["alarms"][row["instanceUid"]] = {
                "name": title, "object": obj.get("objectName") or obj.get("computerName") or "", "active": 1,
                "version": int("version" in title.lower() and "out-of-date" in title.lower()),
            }

    license_orgs = {row["organizationUid"]: row for row in data["licensing"]}
    vm_backups = defaultdict(list)
    for row in data["vm_backups"]:
        vm_backups[row["virtualMachineUid"]].append(row)
    for org, snap in snapshots.items():
        vm_rows = [r for r in data["vm"] if r.get("organizationUid") == org]
        pc_rows = [r for r in data["pc"] if r.get("organizationUid") == org]
        console_rows = [r for r in data["console_pc"] if r.get("organizationUid") == org]
        active_members = [entry for entry in members[org].values() if entry[4]]
        policy = config.get("required_machines", {}).get(org, [])
        qualified = defaultdict(set)
        names = [entry[1] for entry in active_members if entry[3] == "computer"]
        names.extend(r["name"] for r in pc_rows + console_rows)
        names.extend(r["name"] for r in policy if r["type"] == "computer")
        for raw_name in names:
            name = machine_name(raw_name)
            head, dot, _ = name.partition(".")
            if dot and not head.isdecimal():
                qualified[head].add(name)

        def workload_key(kind, raw_name):
            name = machine_name(raw_name)
            candidates = qualified.get(name, set()) if kind == "computer" else set()
            if len(candidates) == 1:
                name = next(iter(candidates))
            return kind, name

        quantities = defaultdict(list)
        for kind, rows in (("vm", vm_rows), ("computer", pc_rows + console_rows)):
            for row in rows:
                quantities[workload_key(kind, row["name"])].append(row)

        configured = {workload_key(entry[3], entry[1]) for entry in active_members}
        required = {workload_key(r["type"], r["name"]): r["name"] for r in policy}
        refs_by_key = defaultdict(set)
        for entry in active_members:
            kind, raw_name = entry[3], entry[1]
            refs_by_key[workload_key(kind, raw_name)].update(source_refs[org, kind, machine_name(raw_name)])
        for key in configured | required.keys():
            rows = quantities[key]
            refs = refs_by_key[key]
            if refs:
                rows = [r for r in rows if refs.intersection(
                    (r.get("hierarchyRef"), r.get("sourceInstanceUid"), r.get("backupAgentUid")))]
            name = required.get(key) or next((r["name"] for r in rows), key[1])
            latest = max((timestamp(r.get("latestRestorePointDate")) for r in rows), default=0)
            uid = stable_id(*key, "overall")
            snap["workloads"][uid] = {
                "name": name, "latest": latest, "points": 0, "points_known": 0,
                "rpo_scope": 1, "configured": int(key in configured), "required": int(key in required),
            }
            if key[0] != "vm":
                continue
            for row in rows:
                for chain in vm_backups[row["instanceUid"]]:
                    if chain.get("jobUid") not in jobs or jobs[chain["jobUid"]][0] != org:
                        continue
                    destination = chain.get("repositoryUid") or chain["instanceUid"]
                    detail_id = stable_id(*key, destination)
                    item = snap["workloads"].setdefault(detail_id, {
                        "name": f"{name} / {chain.get('targetType') or 'repository'} ({destination[:8]})",
                        "latest": 0, "points": 0, "points_known": 1,
                        "rpo_scope": 0, "configured": 1, "required": 0,
                    })
                    item["latest"] = max(item["latest"], timestamp(chain.get("latestRestorePointDate")))
                    item["points"] += numeric(chain.get("restorePoints"))
                    item["points_known"] &= int(chain.get("restorePoints") is not None)

        for machine, name, job, count in computer_retention[org]:
            snap["workloads"][stable_id(machine, job["instanceUid"])] = {
                "name": f"{name} / {job['name']}", "latest": 0, "points": numeric(count),
                "points_known": int(count is not None), "rpo_scope": 0, "configured": 1, "required": 0,
            }
        license_row = license_orgs.get(org, {})
        units = [unit for server in license_row.get("servers") or [] for unit in server.get("workloads") or []]
        snap["summary"] = {
            "vms": len({machine_name(r["name"]) for r in vm_rows}),
            "computers": len({machine_name(r["name"]) for r in pc_rows + console_rows}),
            "agents": sum(r.get("organizationUid") == org for r in data["agents"])
                      + sum(by_server.get(r.get("backupServerUid"), {}).get("organizationUid") == org
                            for r in data["vbr_agents"]),
            "tenants": len(snap["cloud_tenants"]),
            "license_reported": int(org in license_orgs),
            "license_points": sum(numeric(u.get("rentalUnits")) for u in units
                                  if str(u.get("unitType")).casefold() == "points"),
        }

    return clients, snapshots, members, failures


def changes(clients, previous, current):
    for org, after in current.items():
        if org not in previous:
            continue
        before = {key: value for key, value in previous[org].items() if value[4]}
        after = {key: value for key, value in after.items() if value[4]}
        for added, keys, source in ((True, after.keys() - before.keys(), after),
                                    (False, before.keys() - after.keys(), before)):
            for key in sorted(keys):
                _, machine, job, kind, _ = source[key]
                verb = "added to" if added else "removed from"
                yield f"{clients[org]} | {machine} ({kind}) {verb} {job}"


def save_state(path, data):
    with tempfile.NamedTemporaryFile(mode="w", encoding="utf-8", dir=path.parent, delete=False) as file:
        name = file.name
        json.dump(data, file, ensure_ascii=False)
        file.flush()
        os.fsync(file.fileno())
    try:
        os.replace(name, path)
    finally:
        Path(name).unlink(missing_ok=True)


def send(config, rows, *, strict=True):
    if not rows:
        return True
    lines = "".join(f"{json.dumps(host, ensure_ascii=False)} {key} "
                    f"{json.dumps(value, ensure_ascii=False)}\n" for host, key, value in rows)
    args = [config.get("sender", "zabbix_sender"), "-z", config["zabbix_address"], "-p",
            str(config.get("zabbix_port", 10051)), "-i", "-"] + config.get("sender_options", [])
    result = subprocess.run(args, input=lines, encoding="utf-8", capture_output=True, timeout=60, check=False)
    if result.returncode == 0:
        return True
    if not strict and result.returncode == 2:
        return False
    raise RuntimeError(f"zabbix_sender rejected or could not deliver {len(rows)} value(s), exit {result.returncode}")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("config", type=Path)
    parser.add_argument("--check", action="store_true", help="Collect and validate without sending or saving state")
    options = parser.parse_args()
    config = json.loads(options.config.read_text())
    token = Path(config["token_file"]).read_text().strip()
    if not token or any(c.isspace() for c in token):
        raise ValueError("token_file must contain only the API key")
    api = Vspc(config, token)
    state_path = Path(config["state_file"])
    with (open(os.devnull) if options.check else state_path.with_suffix(".lock").open("a")) as lock:
        if not options.check:
            fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        old = json.loads(state_path.read_text()) if state_path.exists() else {}
        data = {}
        for key, path in ENDPOINTS.items():
            data[key] = api.collection(path)
        now = int(time.time())
        clients, snapshots, members, failures = inventory(data, config, old.get("failures", {}), now)
        if options.check:
            print(json.dumps({"collections": {key: len(rows) for key, rows in data.items()},
                              "clients": len(clients), "jobs": sum(len(x["jobs"]) for x in snapshots.values()),
                              "coverage_links": sum(map(len, members.values()))}))
            return
        central = config["zabbix_host"]
        send(config, [(central, "vspc.companies.discovery", json.dumps([
            {"{#COMPANY.UID}": uid, "{#COMPANY.NAME}": name} for uid, name in sorted(clients.items())
        ]))])
        # Newly discovered hosts may need a server configuration cache refresh.
        pending = list(old.get("events", [])) + list(changes(clients, old.get("members", {}), members))
        state = {"events": pending, "members": members, "failures": failures}
        save_state(state_path, state)
        rejected = 0
        for org, snap in snapshots.items():
            snap["collected"] = now
            accepted = send(config, [(f"VSPC tenant {org}", "vspc.snapshot", json.dumps(snap))], strict=False)
            if not accepted:
                rejected += 1
                print(f"Snapshot rejected for {org}; check discovery, sender routing and allowed hosts", file=sys.stderr)
        while pending:
            send(config, [(central, "vspc.coverage.event", pending[0])])
            pending.pop(0)
            save_state(state_path, state)
        send(config, [(central, "vspc.collector.heartbeat", str(now)),
                      (central, "vspc.collector.rejected", str(rejected))])


if __name__ == "__main__":
    try:
        main()
    except (OSError, ValueError, RuntimeError, KeyError, subprocess.SubprocessError) as error:
        print(f"Collection failed: {error}", file=sys.stderr)
        sys.exit(1)
