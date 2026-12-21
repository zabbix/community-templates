# Wazuh by HTTP

Monitors Wazuh Manager, Indexer and Dashboard in Zabbix 8.0. The YAML export contains four templates. **Wazuh by HTTP** links **Wazuh Manager by HTTP**, **Wazuh Indexer by HTTP**, and **Wazuh Dashboard by HTTP**. The manager checks support the Wazuh 4.14 and 5.0 API layouts.

The 8.0 edition builds on Rémi Piazza's 7.0 edition. The HTTP templates retain their UUIDs and existing item keys, discovery rules, graphs, and dashboards. The API scripts automatically select the manager endpoints by major version.

## Setup

1. Import [template_wazuh_by_http.yaml](template_wazuh_by_http.yaml). For an existing installation, enable updating existing objects and review the import preview. Keep any host-level monitoring settings that are still relevant.
2. Link **Wazuh by HTTP** for an all-in-one deployment. For a distributed deployment, link the individual component templates to their corresponding Zabbix hosts.
3. Set separate read-only accounts for the Wazuh manager and indexer. Use secret host macros for their passwords. Verify that the collector can reach the manager API, indexer, and dashboard. For a containerized indexer, use a private path from the collector to the indexer and set the indexer port macro to the destination port. TLS terminates at the indexer.
4. Install the issuing CAs in the system trust store of the Zabbix server or proxy that executes the checks. For a container, this means the trust store inside the collector's container. Use a DNS name or IP address present in each service certificate.

| Component | Host macros |
| --- | --- |
| Manager | `{$WAZUH.API.HOST}` optionally overrides the interface address, `{$WAZUH.API.PORT}` defaults to 55000, and `{$WAZUH.API.USER}` and `{$WAZUH.API.PASSWORD}` are the API account. `{$WAZUH.API.NODE}` optionally names a specific Wazuh 5 node. |
| Indexer | `{$WAZUH.INDEXER.HOST}` optionally overrides the interface address, `{$WAZUH.INDEXER.PORT}` defaults to 9200, and `{$WAZUH.INDEXER.USER}` and `{$WAZUH.INDEXER.PASSWORD}` are the OpenSearch account. |
| Dashboard | The address comes from `{HOST.CONN}`. `{$WAZUH.DASHBOARD.PORT}` defaults to 443. `{$WAZUH.DASHBOARD.PATH}` and `{$WAZUH.DASHBOARD.STATUS.PATH}` default to `/app/login` and `/api/status`. Set both paths if the deployment uses a base path. |

All remote checks use HTTPS with certificate-chain and hostname verification. The corresponding 7.0 scheme macros are obsolete for this edition. The manager and indexer use the collector's system trust store through the Zabbix JavaScript HTTP client. The dashboard HTTP Agent also supports the collector's `SSLCALocation` setting. An all-in-one installation with separate service certificates can use the dashboard DNS name on the host interface and the respective manager and indexer DNS names in their host macros. [Zabbix JavaScript HTTP client](https://www.zabbix.com/documentation/8.0/en/manual/config/items/preprocessing/javascript/javascript_objects#httprequest) · [Zabbix HTTP Agent](https://www.zabbix.com/documentation/8.0/en/manual/config/items/itemtypes/http)

### Monitoring accounts

- **Manager** — Start with a dedicated Wazuh read-only account. Check access to API version, agents, cluster status and nodes, manager readiness, validation and daemon stats. The 5.x agent listener TLS endpoint also needs read access. When listener metadata is outside this account's scope, set `{$WAZUH.API.REMOTED.TLS.MONITOR}` to `0`. This setting controls collection of listener metadata. The collector continues to verify the API connection. [Wazuh API use cases](https://documentation.wazuh.com/current/user-manual/api/use-cases.html) · [Wazuh 5.0 OpenAPI specification](https://github.com/wazuh/wazuh/blob/v5.0.0/api/api/spec/spec.yaml)
- **Indexer** — Use a dedicated account with the OpenSearch `cluster_monitor` action group. The queries are limited to cluster health and node statistics. [OpenSearch default action groups](https://docs.opensearch.org/latest/security/access-control/default-action-groups/) · [OpenSearch Nodes Stats API](https://docs.opensearch.org/latest/api-reference/nodes-apis/nodes-stats/)
- **Dashboard** — The login page and the optional service state require endpoints reachable from the collector. The service-state item expects a JSON response from `/api/status`. When that route requires authentication, disable both `wazuh.dashboard.api.status.get` and `wazuh.dashboard.api.state` on the monitored host. The login page continues to be checked over HTTPS.

## Checks

| Template | Coverage |
| --- | --- |
| Wazuh Manager by HTTP | API availability and version, local daemon discovery, readiness on Wazuh 5, configuration validation, cluster state and node count, agent counts and per-agent status, version and last keepalive. |
| Wazuh Manager by HTTP, Wazuh 5 telemetry | Engine throughput, dropped events and queue pressure, legacy agent traffic and sessions, HTTPS agent requests rejected by backpressure or authentication, enrollment rate, stateful request latency, vulnerability detector state and last successful update, vulnerability scans blocked by indexer availability, agent listener certificate expiry and chain health. |
| Wazuh Indexer by HTTP | Cluster status and node counts, active and unassigned shards, pending tasks, maximum task wait and in-flight fetches. Per-node discovery covers heap, CPU, space, file descriptors, search and write queues and rejection rates, and parent circuit-breaker trips. |
| Wazuh Dashboard by HTTP | Login-page HTTP status and overall service state when the status API exposes it. |

In Wazuh 5, the cluster API reports whether the cluster is running. Set `{$WAZUH.CLUSTER.ENABLED}` to `1` for clustered deployments that should alert when the cluster daemon stops and set `{$WAZUH.CLUSTER.NODES.MIN}` to the expected minimum node count. Use `0` for standalone. In `auto`, the template records an enabled state when the API reports the cluster running. The 4.x group configuration sync counter remains available for managers that expose it. [Wazuh 5.0 release notes](https://documentation.wazuh.com/current/release-notes/release-5-0-0.html)

For Wazuh 5, set `{$WAZUH.API.NODE}` on separate monitoring hosts to monitor particular workers through the main API. Configure component templates individually if more than one worker needs its own readiness and agent listener metrics.

## Upgrading from an earlier bundle

Use the import preview to update the four HTTP templates. If the earlier bundle installed either local manager agent template, check whether any host or template uses it before deleting it from the Zabbix catalog. For host-level and container checks, use the appropriate operating system or Docker templates.

## Validation

The YAML was exported from Zabbix 8.0.0 after the template set was verified on Wazuh 5.0.0. Live checks confirmed manager readiness and configuration validation, agent discovery, indexer cluster and node data, and HTTP 200 on the dashboard login page. The manager API 4.14 code path was tested with representative API responses. A fresh 8.0.0 import reproduced the same export and linked 52 items and three discovery rules to a test host.

## License

MIT
