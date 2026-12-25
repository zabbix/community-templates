# TeamPager webhook

## Overview

This media type sends Zabbix problems to [TeamPager](https://www.teampager.io), an on-call pager. A problem pages whoever is on call and escalates until someone acknowledges it. When the problem is resolved in Zabbix, the page resolves itself and escalation stops.

### How it works

* Problem: the webhook posts the alert subject and message to TeamPager. The event ID is the deduplication key (`zabbix-<event ID>`), so repeated notifications for the same problem do not open a second page.
* Resolved, or closed manually in Zabbix: the webhook posts `resolved` with the same key, and TeamPager resolves the page.
* Problem updates (acknowledgements, comments, severity changes) are not sent. Acknowledge the page in TeamPager.
* Discovery and autoregistration events open a page and never resolve it, as they have no recovery.

The request is a JSON `POST` to your TeamPager webhook URL, with the webhook secret in an `X-Webhook-Key` header. The webhook is documented at https://www.teampager.io/docs/incoming-webhook

## Requirements

Zabbix version: 7.0 and higher.

## Parameters

### Configurable parameters

|Name|Value|Description|
|----|-----|-----------|
|teampager_url|\<PUT YOUR WEBHOOK URL HERE\>|The webhook URL shown in TeamPager, for example `https://hooks.teampager.io/webhooks/<organization ID>`. To page one board only, use the URL that ends with `?scheduleId=<board ID>`.|
|teampager_secret|\<PUT YOUR WEBHOOK SECRET HERE\>|The webhook secret shown in TeamPager. It starts with `tpwh_`.|
|zabbix_url|\{$ZABBIX\.URL\}|Current Zabbix URL. When set, the page details end with a link to the problem in Zabbix.|
|HTTPProxy||Optional HTTP proxy for requests to TeamPager.|

### Internal parameters

Internal parameters are reserved for predefined macros that are not meant to be changed.

|Name|Value|Description|
|----|-----|-----------|
|alert_subject|\{ALERT\.SUBJECT\}|'Default subject' value from the message template. It becomes the page title.|
|alert_message|\{ALERT\.MESSAGE\}|'Default message' value from the message template. It becomes the page details.|
|event_id|\{EVENT\.ID\}|Numeric ID of the event. Used as the deduplication key.|
|event_source|\{EVENT\.SOURCE\}|Numeric value of the event source. Possible values: 0 - Trigger, 1 - Discovery, 2 - Autoregistration, 3 - Internal, 4 - Service.|
|event_value|\{EVENT\.VALUE\}|Numeric value of the event (1 for problem, 0 for recovery).|
|event_update_status|\{EVENT\.UPDATE\.STATUS\}|1 when the webhook is called by an update operation.|
|trigger_id|\{TRIGGER\.ID\}|Numeric ID of the trigger, for the link to the problem.|

## TeamPager setup

1. In TeamPager, go to **Organization → Integrations** (owners only).
2. Copy the **webhook URL**. To page one board only, copy the address shown for that board.
3. Show the **webhook secret** and copy it.

## Zabbix setup

1. [Import](https://www.zabbix.com/documentation/7.0/manual/web_interface/frontend_sections/alerts/mediatypes) the media type from the file `mediatype_teampager.xml`.
2. Open the **TeamPager** media type and set `teampager_url` and `teampager_secret` to the values copied from TeamPager. Enable the media type.
3. Optionally, set the global macro `{$ZABBIX.URL}` to your Zabbix frontend URL (for example `https://zabbix.example.com`) so that pages link back to the problem.
4. Click **Test** next to the media type. Macros are not resolved in a test, so set `alert_subject` to some text, `event_id` to any number, `event_source` to `0`, `event_update_status` to `0` and `event_value` to `1`: TeamPager opens a page with that subject. Run the test again with `event_value` set to `0` to resolve it.
5. Create a user (for example "TeamPager") or use an existing one, and add the **TeamPager** media to it. The **Send to** field is not used: enter any value, such as `TeamPager`. The user needs read access to the hosts whose problems should page.
6. In **Alerts → Actions → Trigger actions**, create or edit an action that sends to this user through the TeamPager media type, with **Recovery operations** set to notify the same user. Without a recovery operation, pages are not resolved automatically.

## Troubleshooting

* `Request failed with status code 401: unauthorized. Check the webhook secret.`: the secret is wrong or was rotated in TeamPager, or the URL belongs to another organization. Copy both again.
* `Request failed with status code 400: invalid_org_id`: the URL is incomplete. Copy it again from TeamPager.
* A page never resolves: check that the action has a recovery operation for the TeamPager user.
* More detail is written to the Zabbix server log at debug level 4, prefixed with `[ TeamPager Webhook ]`.

## Feedback

Please report any issues with the media type at https://github.com/zabbix/community-templates/issues

Maintained by TeamPager.
