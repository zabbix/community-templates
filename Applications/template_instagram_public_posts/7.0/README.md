# Instagram public posts by HTTP

Zabbix 7.0 template by Mattbusel. No agent, external script or login is required.

## Setup

1. Import the YAML file under Data collection / Templates.
2. Use one disabled host per public profile. Link **Instagram public posts by HTTP**.
3. Set the host macro **{$INSTAGRAM.USERNAME}** to a public handle without the at sign. Use only a username you intend to share with the external service.
4. Allow outbound HTTPS from the server or proxy to tools.tensorust.com with a trusted CA bundle. Enable monitoring on the host.
5. Check Latest data after the first poll. Newly discovered post items can take one more interval to receive values.

One HTTP agent request every 30 minutes sends the configured username, JSON format and a static Zabbix source label to the [public feed](https://tools.tensorust.com/research-api/openapi.json). The free service can be rate limited. There is no paid activity in the template.

## Measurements

- Sample size is the number of visible posts returned, up to 12. It is not the profile's total.
- Sample truncated is 1 if the public page exposed more posts than fit in the sample. For manual comparisons beyond the sample the [interactive report](https://tools.tensorust.com/instagram-posts?channel=zabbix) offers separate paid options.
- Source observation time shows when the sample was collected. Cached data can retain an earlier time.
- Low-level discovery creates separate like and comment histories by stable post ID. Hidden and missing counts produce gaps. A reported zero is recorded as zero. Leaving the sample does not imply that a post was deleted.

A warning fires if there has been no observation for 90 minutes or the source timestamp differs from the server clock by more than 90 minutes. Check the host macro, time synchronization, public visibility, TLS trust and connectivity. A sample of zero visible posts is a valid observation.
