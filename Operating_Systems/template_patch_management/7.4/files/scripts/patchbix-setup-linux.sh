#!/bin/bash
# patchbix-setup-linux.sh - Zabbix patch management on a Linux server without Ansible: setup, check, updates
#
# Paste the whole file into a root shell (sudo -i), or run it as a file: sudo bash patchbix-setup-linux.sh
# or straight from GitHub (no terminal = menu choice 1, settings kept / defaults):
#   curl -fsSL https://raw.githubusercontent.com/DuprTECH/PatchBix-Zabbix-Patch-Management-Windows-Linux/main/scripts/patchbix-setup-linux.sh | sudo bash
# A menu asks what to do (or MODE=update bash patchbix-setup-linux.sh):
#   1 monitor  = like ansible/check-linux.yml: checker patchbix-linux.sh, zabbix-sender, debsecan (Debian), cron (check every
#                12 h and after a reboot, automatic update every 15 min), patch settings /etc/zabbix/patchbix.conf,
#                UserParameter patch.config (host macros {$PATCH.CONF.*}), first check. Running it again updates an installed server and keeps the settings.
#   2 check    = run the update check now (pending updates -> Zabbix) and show the patch settings
#   3 update   = install updates now in the maintenance window,
#                without EXCLUDE packages, reboot when needed and REBOOT="true", result to Zabbix
#   4 force    = like 3, also outside the maintenance window
#
# AUTO_UPDATE="false" in patchbix.conf (default) = the checker only checks; "true" = it installs the
# updates itself in the maintenance window (once per window, like 3).
#
# The checker patchbix-linux.sh is embedded (no internet needed); a copy in /tmp/patchbix-linux.sh wins.
# Supported: apt (Debian / Ubuntu), dnf / yum (RHEL / Rocky / Alma / Oracle / CentOS).
# Docs: README.md (https://github.com/DuprTECH/PatchBix-Zabbix-Patch-Management-Windows-Linux)
#
# Author : Dusan Priechodsky
# Source : https://github.com/DuprTECH/PatchBix-Zabbix-Patch-Management-Windows-Linux
# Contact: info@duprtech.sk
# License: MIT
(
MODE="${MODE:-}"                  # monitor | check | update | force, empty = menu
INTERVAL_HOURS="${INTERVAL_HOURS:-12}"

CHECK=/usr/local/bin/patchbix-linux.sh
CRON=/etc/cron.d/patchbix
CONF=/etc/zabbix/patchbix.conf

warn() { echo "WARNING: $*" >&2; }

# ask <question> <default> -> REPLY (default without a terminal)
ask() {
    local a=""
    [ -t 0 ] && read -r -p "$1 [$2]: " a
    REPLY="${a:-$2}"
}

# Value from the patch settings JSON (patchbix-linux.sh --show-config)
json_get() { printf '%s' "$CFG" | sed -n "s/.*\"$1\": \(\"[^\"]*\"\|[a-z0-9]*\).*/\1/p" | sed 's/^"//; s/"$//'; }

if [ "$(id -u)" -ne 0 ]; then echo "Run as root (sudo -i)." >&2; exit 1; fi
PM=""
for p in apt-get dnf yum; do command -v $p >/dev/null 2>&1 && { PM=$p; break; }; done
[ -n "$PM" ] || { echo "Unsupported package manager (apt, dnf, yum)." >&2; exit 1; }

# ---------------- Checker ----------------
# The checker is embedded before the menu (no internet needed); a newer copy in
# /tmp/patchbix-linux.sh is used instead
get_check() {
    local tmp="$CHECK.new" src="embedded"
    if [ -f /tmp/patchbix-linux.sh ]; then cp /tmp/patchbix-linux.sh "$tmp"; src=/tmp/patchbix-linux.sh
    else printf '%s' "$CHECK_B64" | base64 -d 2>/dev/null | gunzip > "$tmp" 2>/dev/null; fi
    if ! grep -q -- '--auto-update' "$tmp" 2>/dev/null; then
        rm -f "$tmp"
        echo "ERROR: the checker ($src) is damaged or old - copy patchbix-linux.sh to /tmp/patchbix-linux.sh and run again." >&2
        return 1
    fi
    install -m 755 "$tmp" "$CHECK" && rm -f "$tmp"
    echo "Checker: $CHECK ($src)"
}

checker_ok() { [ -x "$CHECK" ] && grep -q -- '--auto-update' "$CHECK"; }

show_config() {
    CFG=$("$CHECK" --show-config)
    local next
    next=$(json_get maintenance_next)
    echo "Maintenance window: $(json_get maintenance_window | sed 's/^$/- (any time)/')$( [ "$(json_get maintenance_active)" = true ] && echo ' - open now')"
    [ -n "$(json_get maintenance_error)" ] && echo "  ERROR: $(json_get maintenance_error)"
    echo "Next window:        $( [ "$next" != null ] && date -d "@$next" '+%Y-%m-%d %H:%M' || echo -)"
    echo "Auto update:        $(json_get auto_update)"
    echo "Excluded:           $(printf '%s' "$CFG" | sed -n 's/.*"exclude": \[\([^]]*\)\].*/\1/p' | tr -d '"' | sed 's/^$/-/')"
    echo "Reboot allowed:     $(json_get reboot_allowed)"
}

# ---------------- 1. Monitor: checker, cron, patch settings ----------------
monitor() {
    echo "=== Update checker for Zabbix"
    get_check || return 1
    # A run of the checker moves the settings of an older version (zbx-patch.conf) to the PatchBix names
    "$CHECK" --show-config >/dev/null 2>&1
    if ! command -v zabbix_sender >/dev/null 2>&1; then
        if [ "$PM" = apt-get ]; then DEBIAN_FRONTEND=noninteractive apt-get install -y -qq zabbix-sender >/dev/null 2>&1
        else $PM install -y -q zabbix-sender >/dev/null 2>&1; fi
        command -v zabbix_sender >/dev/null 2>&1 || warn "zabbix_sender is not installed - install the package zabbix-sender (Zabbix repository)."
    fi
    # Debian: debsecan for the severity of the security updates (Critical / Important / Low, window type crit)
    if [ "$(. /etc/os-release 2>/dev/null && echo "$ID")" = debian ] && ! command -v debsecan >/dev/null 2>&1; then
        # no daily report mails of its own cron job
        echo "debsecan debsecan/report boolean false" | debconf-set-selections 2>/dev/null
        # fresh package lists, without the recommended packages (exim4 - a mail server)
        apt-get update -qq >/dev/null 2>&1
        DEBIAN_FRONTEND=noninteractive apt-get install -y -qq --no-install-recommends debsecan >/dev/null 2>&1 \
            || warn "debsecan is not installed - the severity (critical updates) stays n/a. Install the package debsecan."
    fi
    # Check every INTERVAL_HOURS (shifted by a per-host offset of -30..+30 min) and after a reboot,
    # automatic update every 15 min (installs only with AUTO_UPDATE="true", in the maintenance window)
    local offset minute shift hours h keep win auto excl reboot
    offset=$(( $(uname -n | cksum | cut -d' ' -f1) % 61 - 30 ))
    minute=$(( (offset + 60) % 60 )); shift=0; [ "$offset" -lt 0 ] && shift=-1
    hours=""
    for (( h = 0; h < 24; h += INTERVAL_HOURS )); do
        hours="${hours:+$hours,}$(( (h + shift + 24) % 24 ))"
    done
    rm -f /etc/cron.d/zbx-patch-afterboot /etc/cron.d/zbx-patch-linux   # older versions
    cat > "$CRON" <<EOF
# PatchBix check (template 'PatchBix - Patch management all OS') - installed by patchbix-setup-linux.sh
# check every $INTERVAL_HOURS h, check after a reboot, automatic update (AUTO_UPDATE="true" in $CONF) every 15 min
$minute $hours * * * root $CHECK >/dev/null 2>&1
@reboot root sleep 300; $CHECK >/dev/null 2>&1
*/15 * * * * root $CHECK --auto-update >>/var/log/patchbix-update.log 2>&1
EOF
    chmod 644 "$CRON"
    echo "Cron $CRON: check $minute $hours * * * and after a reboot, auto update every 15 min"
    # Patch settings: only the values that are set are written, the others stay commented out
    # (nothing set = check only: no automatic updates, the defaults apply); the values already in
    # the file are kept, the file is written every time, so new comments / settings are added
    cur() { [ -f "$CONF" ] && grep -qE "^[[:space:]]*$1[[:space:]]*=" "$CONF" || return 1
            sed -n -E "s/^[[:space:]]*$1[[:space:]]*=[[:space:]]*\"?([^\"#]*)\"?.*/\1/p" "$CONF" | tail -n 1 | sed 's/[[:space:]]*$//'; }
    UNSET="(not set)"
    win=$(cur MAINTENANCE_WINDOW)  || win=$UNSET
    [ -z "$win" ] && win=$UNSET
    excl=$(cur EXCLUDE)            || excl=$UNSET
    [ -z "$excl" ] && excl=$UNSET
    reboot=$(cur REBOOT)           || reboot=$UNSET
    auto=$(cur AUTO_UPDATE)        || auto=$UNSET
    keep=n
    if [ -f "$CONF" ]; then
        echo "Patch settings $CONF:"
        printf '  MAINTENANCE_WINDOW: %s\n  AUTO_UPDATE:        %s\n  EXCLUDE:            %s\n  REBOOT:             %s\n' "$win" "$auto" "$excl" "$reboot"
        ask "Keep them? (y/n)" y; keep=$REPLY
    fi
    case "$keep" in
        [Yy]*) ;;
        *)
            echo "Enter = keep the shown value, - = not set (commented out). Automatic updates need a window and AUTO_UPDATE=true."
            echo "Maintenance window = when and which updates are installed automatically: '[<types>] <day> <HH:MM>-<HH:MM>',"
            echo "  several separated by commas. Types: * = all (also without types), crit = critical (dnf / yum only),"
            echo "  sec = security, kernel = kernel packages; several joined with +. Day: 1-7 = Monday-Sunday (or Mon..Sun),"
            echo "  1-5 or Mon-Fri, Tue+Thu = Tuesday and Thursday, * = every day, 2.3 = 2nd Wednesday. Examples: * 3 03:00-05:00 = everything on Wednesday,"
            echo "  crit+sec * 02:00-03:00 = critical and security updates every night, all Tue+Thu 03:00-05:00"
            ask "Maintenance window" "$win"; win=$REPLY
            ask "Automatic updates in the window (true/false, not set = false)" "$auto"; auto=$REPLY
            ask "Excluded packages, comma separated, wildcards allowed" "$excl"; excl=$REPLY
            ask "Reboot after updates when needed (true/false)" "$reboot"; reboot=$REPLY
            ;;
    esac
    # KEY="value" when set, otherwise the commented example
    setting() { case "$2" in "$UNSET"|-|"") echo "#$1=\"$3\"" ;; *) echo "$1=\"$2\"" ;; esac; }
    mkdir -p "$(dirname "$CONF")"
    cat > "$CONF" <<EOF
# patchbix.conf - patch management settings of this host
# Read by the checker patchbix-linux.sh (sent to Zabbix, template 'PatchBix - Patch management all OS')
# and by patchbix-setup-linux.sh (update). Written by patchbix-setup-linux.sh -
# you can edit it, the values are kept when the setup runs again.
# A setting that is commented out is not set: the default applies (nothing set = check only).
# The Zabbix host macros {\$PATCH.CONF.*} win over this file (patchbix-from-zbx-host-macro.cache).
#
# Maintenance window - when and which updates the checker installs itself (with AUTO_UPDATE="true").
#   "[<types>] <day> <HH:MM>-<HH:MM>", several separated by commas, local time of the host
#   types: * = all updates (also without types), crit = critical (dnf / yum severity Critical; Debian: CVEs
#          of high urgency by debsecan; Ubuntu: nothing), sec = security, kernel = kernel packages; several joined with +, for example crit+sec
#   day: 1-7 = Monday-Sunday (or Mon..Sun), a range 1-5 or Mon-Fri, * = every day, 2.3 = 2nd Wednesday of the month,
#        several days joined with + (Tue+Thu = Tuesday and Thursday)
#   an end lower than the start = the window ends the next day (6 22:00-04:00)
#   MAINTENANCE_WINDOW="* 3 03:00-05:00"                         = all updates every Wednesday 03:00-05:00
#   MAINTENANCE_WINDOW="crit+sec * 02:00-03:00, * 6 03:00-06:00"  = critical + security every night, all on Saturday
#   MAINTENANCE_WINDOW="all Tue+Thu 03:00-05:00"                 = all updates on Tuesday and Thursday 03:00-05:00
$(setting MAINTENANCE_WINDOW "$win" "* 3 03:00-05:00")

# Automatic updates: true = the checker installs the update types of the window itself in it (cron every
# 15 min, once per window, log /var/log/patchbix-update.log); false = check only (default) - the windows
# can be set first and the automatic updates turned on later
$(setting AUTO_UPDATE "$auto" true)
# Updates that are not installed, separated by commas: package names, wildcards allowed (default: none)
$(setting EXCLUDE "$excl" "kernel*, docker-ce")

# Reboot after updates when needed: true / false (false = the reboot is only reported to Zabbix; default: true)
$(setting REBOOT "$reboot" false)
EOF
    chmod 644 "$CONF"
    echo "Saved $CONF"
    # Settings from Zabbix: UserParameter patch.config (host macros {$PATCH.CONF.*} -> patchbix-from-zbx-host-macro.cache),
    # the agent is restarted only when its config changed (undone when it doesn't start)
    echo "=== Zabbix agent: UserParameter patch.config (settings from the host macros)"
    "$CHECK" --install-agent-config || warn "UserParameter not installed - the host macros {\$PATCH.CONF.*} don't apply on this host"
    run_check
}

# ---------------- 2. Check now ----------------
run_check() {
    checker_ok || { echo "The checker is not installed (or old) - choose 1 (monitor) first." >&2; return 1; }
    echo "=== Patch settings"
    show_config
    echo "=== Update check (sends to Zabbix)"
    "$CHECK"
}

# ---------------- 3. / 4. Install updates now (the checker does it: --update [--force]) ----------------
update() {
    if ! checker_ok; then
        echo "The update checker is not installed (or old) - installing it first."
        monitor || return 1
    fi
    echo "=== Patch settings"
    show_config
    if [ "$1" = 1 ]; then "$CHECK" --update --force; else "$CHECK" --update; fi
}

# Embedded check script: patchbix-linux.sh from DuprTECH/PatchBix-Zabbix-Patch-Management-Windows-Linux edba3bc (embed-check.sh)
CHECK_B64='
H4sIAAAAAAACA6xb8VvbOJP+PX+F1tCNDXZC6Lb7nWl6S4F+5VqgB3T77UdZHidxiK+JnbUdKAvc
337vjCTbcpy2e8/SPhDL0kiaGc28o5ms/dAdRHF3EGST1prw/sYfkJsH+XAyiL540yhefOnwFHuT
cPg5E/MwHkXxNboMPwfXoVjMR0EeZiKJxTvqLIJ4JDJ0ykQ+CUUaZotpLvJE/DsYgKK4jXKi9ic/
XVHHMHXpPfU+ORMRGmiOMMaocDafgrpov6cFvcJwT/BHMQtizD6jXsF0ioFtELU/h3eZXHxnw2WK
WTALBTcHWbmtW8yS3GadedajhX+Uj06ntQYqZ4v5PElzjJjnwt4PB1EQi674MFjE+cLh/Y3iMVru
FjNhn745eIfPp8nw8x3+7k5nAf6cpMFwGuLD63CUpNSyh6WenKkpfg2mi5AYFORilMTtXIRfoiwv
mWiPwnEUR3mUxC64md5Ew5BZnrmK4yJNptPFHM+jNLoJ08wF3cX8Og1GYYZVpiFJIadtb3WMCYcB
TTgIxSjMw3QWxeFI2IPF9Rjs7YowngTxUHIWywEPaAGYIMrv0IBJJCNEktJ7xR6SarLAZsJBFmIC
F4KfJ1mUJ+mdCG6CaBoMoimRuJ2EsYiTHOtPcrlOeqK1gjfipCDJ0tMTD5MZlj9Ok1kxhbDxZ0Fv
vRzc/hymnRGP7CTptePz+EV6HcZDrHvMj9hhOCJV/vUgo7ZAa7ErJtH1RPTFHuhFw2Dqilk4iiDf
vjickTYEMfgwTW7R8C65lVI8XcQiYg7TXuTqhimYYqchFjwjLR45rhiDVeGXALoMjQjzYZc6dUZd
rY4+aAmxJTa6T8UG/2N63UWWdqcJVsMnfelMipfdUXjTjRfQ/+2XP/ak8oZ5juOZCTuMbyLMw4K8
CdIoGEyhGHKuf+++enX4r6uzg+P9g1M8g/aEzqBxKkXxQ9oY4Bj7ZgenSmvv5Pg1dwY7MeMwicfR
NeuFeJNkeUznsIvlpZDo7jCHyvLo+s/SVExuu0P0ML7aOJKNUSyZKl+5/OA20q4wlPqIbjLP1TDZ
ADmRmqi1K6VJF3FMBo/n3GkkrLUfSil3P8ADb12td54mX+7kcokkzm8grhPieAQ7I5nimJI5/ZUl
gyXCBgRTbT4z7gtOMElhR3GWh8GIFlvlrUHs/cnpOa+zIEYaTUPM2Ure97a2nvUMGm9Ozmo0JpCq
YLFCAmp1wliQlvuOUITFgvt7cTMXyTJU+D/BwYqTgop5jnTrIXxEP7vDnLPORLXJhb85PDs/Of3t
6t3h8cEZnuPFbADOYV04QDAmkZxMWdMJzC/ZqgiEKox4tiWJvd8933tT6rj0JBCGOmxKVZgl5eCK
Whanl5XA4aP63qRhl3O4BZcrTmwcYdtgwSzIqz5LHuij3cPj84Pj3eO9g6uPh8f7Jx/71hC2bBM2
EvZka9vf2vK2nuK3i8fngj96W8/x22oUhhIHObvbSYR1aj+fg1MiA204R5I1vG9GWhxOx8L2vGCR
J57iaWEQ1SKXf6yLF/ndPMxeXooXo+DupXjx5o1/dPTSU38t5Xugblk4D1JQHYkBu4NZkO0IHuxj
R9AMggF9+r1iLr0BO5hmSXFkmQJsNDELw4fK/kOKhYsvnFDpHKSLWjFR4aDYpygXtKPdpkfubgKJ
O7S3IebUbswFTknjkHahPijvlLkrZxqjs9IEKMX0ruTX/yTs2NkKbeIEBnc41t7P6H+UxN4ZXBd4
ho+dDj67ePUMmuGK7c5TdNmG2D+GIxwTjFs1u54JXTJzOmGfL8LN88kCpPCJiLAmoSWlB0JBjSTP
oeykQdDxaFhILA5BORAStDGh3Q/nJ1cf3u/vnh/0rTxdhJakePCvvXcf9tEmGYj9jBJCBt4wtCrT
aL5KPKQhiJwOWOg2mo6GQQoEC21KbuHDmfjpwauTk3M1n1j5k4YD8t7BGOCq2IJEPdgH0R9DA0Ow
hiAS2WHITc6wvK3GGfJGLil7prhEKERbXZ6PAdEKtjeff6VWpMkDgmIgFKVZzgLIFymJG7MQPgeA
Z9OHk0l/5WbkPq7e7+693f0n9pMA1WcZDs80GuDvU7U3Ph+a+cqQZmEhIonj4vBLLkzjYjPSIhW8
+yu76j0TQLwO9AIs8xQxTwczSUwwG3K7IbysTAXMRBaNwgp33b8yo2FuKhJ2dsj/A12UJl7OGlwH
EU4k4ocgJXzJXN/5K1Nqi/D2lfJ6sHpvXz3bevrTTz/1HNKUSKp9dB0nKUPiQl5ay1lprG+otynj
qpZDbtBfUnIYQXS/hR0RSvH/ylaUVs/AkjyMKTLRGo7J0rDiwjPipasWhubSje/8NbVfkpTcF1jG
KryDHRIE6/PB1Yc4Yq2H/borQ68y6LVlTFrZBcWnsjH8MpwuRqF+VJvRzSNXh+MdyfmOskm6P50J
OaYjcZOMUFPCYDiPxB/lpmGjB8LejbMIkYAjTbXnZZPk1pMjO8VUJVFhb4lRlFHwgCl7FKFrf6Uc
zja1gbwrnipYVInN4ZAbZId5mq24K34SA7hHVzyD830udv9cgJkf5EqOmCxszc949w9xtrd3JPe6
xAgEtog4RR5OCabeFgrCKi+ZQR5Fm1A83nXM6ImhixYe27ZZAIOTift1hmkdgmkdibQeXbO1sq36
K+WfHkmoxgt56h4ZKLF5Z6PIYFTuTmFi+wMCgPcAQrOQzW65G8ja89Sjx8M9rQ+3kFaYqYCa/A09
JNVrHtqu9+fgi0db9XirnWEw1JYXimzg1ypWvTra3Ts9cTriEJEMX7RAxiLBCalMwKNchSSjTJ2g
4SSIr7H0CrNLFVQqSYRSWF9fL1/Kp3DcaHHFxdklNI3JFDCcN4FXe/TKWAddFPGxYO7i/KbJMMwy
ivHoMGTSeCD4yO5mg2SamRE82xKaUKqyL5HjhkbUzxhi06zyuPrS6El0Mpvj1PQ1AKS1+xThLPly
V1vZikF1i2HaMkiVPeFIIZMI2zjOBHTSiOzQJKwHLNjdf52dHBPWkaCKo0ZMcetKkX/N0fECMppV
L9TlPajly0MZfgFbCrBLQh/SBSKBhpTNo1qwMjOFuZemqmrWsSh4YoQb3fLezS3stDpSEBKb44hi
FjbUjUtv8CO0WDkUCszhAMUxkPgQSkdrKYRSRQOM3gkINdxxNl9sSLVWG+xsOE1C5sUYOJMDwFjy
zuBYgVmsF/PP1y8vXP4jOp3OZXNEpxEWbVVirNJ4FIBY8lrtS1/EDiNpPe54lY7JiMa5glWMlmBI
Bfp3yiBrGTYgb1+0JVzcaDvNykhHExJXMJLuMLF+dnFdk1Gdu9mUr3hqoGUQYiYCY6UkrxNtIZd/
amJU8uFrC5IRgZCsI06XROtDckrgXRNrKbGqlyT1B7YZD2wlGxfRpDmMe4rz1F1SlK8hMg2z6Oh/
77mx5Yx0avSNNOEvA6U77gqw9I27P8kYlq3ehmsyzXint+goVlbjBKkh8lqWowUdAvgSATWBkNKI
NG2cQofG9RfML8IIzaoKk/SFA+ximN5G4D5ZyqwilWbeTJNrX3RvArrBvC4vgxXiQZu4iQJ526K4
IG+etDOwXsjFvHx4UbHVeFLuBJ+kVr20Vp6zEpmYOMRw2WAs4phIbpahOxYlQ5tM3icRHGmco+zO
l10268yttH8MFXBM2aVl4uQtVPzg9PTktFgZ+XPtBWG3Si/IhlrbvbonrIB0isUYRpmcU2djAB27
TpNFPGo2eXwaArVS40ZQQkc4jETd/maTQcJWjrw1BRal8LXwmpDcV+WCDS3m2ANlVXyxWjx6O1KO
hzELH1SmlIf7HqmQ+Cgc0NEFEyJnhgXLW+WKmoBbgJtFADUGLM/k7efuAv47Fb7YX2Q4bO/TKBxO
klH2mfT/LFnA/eLlJM/nmd/tXuOoLgbYwqy7v5in5wd7b7o6J+hJ+Xn87B0VwYenwmCPU2qU9kni
HEDHBwvGyS8j0MkxZycjx/ouGiK2g5E8Ojz/u/OpoMf2hy60WQ05ETGIYp9+ASRlk0WOlVL0Oif4
nX522axnnuIqISh1D6PEl9FIKbWsBTT+pl/JbmRM20gfycfyBX/I9BrW74mEv+lTTPLmsRV+YTtN
D7T6XzEJ4J6UbXn9a1fiE9nUuZE9Yd9++61zdNTZ37/oxJfC7sQUCsZs9PQRKa496EYQXFDNkUqd
SGNtHic5S+ts7/Tw/fnVrwenZ4cnx31r+3mnt93p/WS1WkZmq2+t3xsNvmcksB6tlpEloP5Gg+89
20KnaCwuhPensNYryS5LXDJoiFv6GA5ruahuUwprxevR11/Lt59aZj6r7LxqDoN4fbiRDmsktLrH
CpJmRq2R5le6SKI78LAFWfB9DL4PwW3x44/VZGOfW9E2SMPgMw8gW9MaRxQVFd71Gwk9YP2heEGG
7SXdZpIn5uQCPAaliZzvkf2wv27PM+GFCOXS66wvtiuZ2QdY5pHwcMwPRDvr/n7xu7jcqG7a3n4Y
OdwqOhtYzYOnA/cL0b/ctOnVptPZ6H562p23QW9CVzsg2HNaikNxhUPfYJhkz3GizTZlKgPtAWVO
MYnlKSff5asoR3ouMwep2CkHFR7KlmnIvqsy7imXNYQ7kpy88E7FxeH7m+eX/Oi4lVRiv0wWN5An
/1TiJp1M7Ihd5WeTmAoOwuLiS46VySmf7z6MhGe/t/1zZwv/ep2VYlYsrbyQY7//9Fdyv1WFrzY3
HrOyw8oD8fBAjIF3WITF+wzKWNO4Cz8DQA79y8sNKZxqS7/6AGVzd4rnNaV3PdI7nvJB8MVaqXwV
BcxWrWgYQFj8PooNc/HpYuPTpb/h1KSyfp89QfPjzlK78bx2UfagDDeNW1vbuPQfxc6OMc+Gv0Gz
iDq9rKGjwx+WF1RdT2W2hskc9eFrk4VZMKzyr6JelGg3zy61fFWo+sh8Taz/D6F+z6L0GSwHLltj
HNo3+oDXKkgw82dEBcWZL67wqkUk0khFunAJkCiZcvVItQZA2N9dHdARH9XdUTFvVC08ICOWyMC2
gMcR1c6UNz7aQNVIu/JeErazsE3LhqXCS3VyVjoWvl99ffiOkUm1V2F0opjNTqEdpBpq0f2ulHB1
nFM3JSN0AA21Hnzq83N3wyp6GYsoHwSPKwVNH9aAZMPpVF6EqKxB/2xve+sfz/n9NeJ/4U3+yET7
d837fltUqcKArNIwUiWSgO2IeybHJlO6XNvwhTUTLmhv1G2zT96+xpKGgYWJrw5cdgFNQ8k2LM05
r71vGqjVwhiY1d7LgZV1EKi10HBPIy5+uXykh1+s1iOduv9eJJTPlllFHSea5y+K54uc1bv1B/FV
htdj0baeZBZpj60bnmT02LMUoIGiffqE//h1vSOyroXPVve67Vg7gieX1S2U+edCu0UM4JBHM4pn
ZnOzlme7c07JVio60NUCyvnDo+cTp8UhBpprkh9J7YOS8GUDKfMvtMLNJ95IcopCStqELWwcD9g3
0RU/i03RE47TWbff7V3tvnvX3xP18YGjWFiP5ZaKdsy6HtFQS3tCMZpQgRFGUJqFRxWFfI6Z3HAr
ETcX0+ZcTEMmiC9MZ8lNWEAyHQRjIjoombwBcNX9rcz/E7dkJWl5oSJv+6hOIOQLrbIG9S7Mq6j3
vkz1+N5jYbjA1AgsXTgWcO8fYmsJDnFhXrFXZo9vJpFKRqxMP/nfkaGqhSAl1Wpm1CRWf9MAsKpA
bv1+/IQAQLH5H7DnpS4EBlSP2c0qAo2DTCPKVlle9EWDbrEdY+7itd5SMW/DwKXOZElLqfZrMl5Z
tfZoLWVIK0HByiTpxqPLd0Z5GBtXRrU7xFriz61fw8F1BZRfZBifc+7/NsJ5ogRhLb9XT06aO5Rt
vgerEaXsXKz18q3ldL+tc+CELuImS/X24Le+xVbWUiUjbX5qU6Qjre+akAXBuUo0TAMZFvEe3PoV
G71t0VaursO8ZvRucLLYFmifVxw2YxvGk9yyRWpO6pXi5VipKpOCq6EWRgeFFq7fr/FL8ir6jNOI
NKTiH7HF3W4MYGrVgOl6byUkBThhv1VM0YBDVeBwYwQOnywgbEx7f7P2yQIm549PnqDZgOKf2mW3
dqVb2+zGaF29WytfFfjc9H437BXyNJqxr5QCQcDV26HfCAgsChWeXPxQ2egjLdIkgz6WDB+qPdFR
+s6GWs51myYlo6u1oqHi0wE80AVwDQN0ohS9ZAqFfN/Jx4P9fq+lOL08SPZ0WDipaF/4i/k8TP3L
Nn2mDB19dkhAIk5U2mrrIRnDFdYm2QJvJV/57tdMePuVBFq9trRSpCuzsxobLGdmVBkq1zcRijdz
Ucr70d3iN4oJa6VzdDlZFn8tV8SpcpbmsryvVsq1KnNfnRz3t1ZLolo59j3iuAuzB84l9h6S2BG1
iXqFNKq732opTLqsXBXHb5KS/r8nX1eJ9eirIjIra35XCIbfyMC6bHVk5qWauTOL8WRVAWfKZGEF
IR7KrdEmHbdItbHE3AL7eKsryHStWJmcQ4gHYxonwpZZS2+pxEvOfTVLRmFhl7XIGpDyN4RUmCFD
WA/YlmPUWxCKpb1WDJdlPZgH7kFuyilHKI5UBvGunFWVb2qamnlU5r5nmMbHVq26s0FhzR5kdta+
ozCRRKXKIOHhp+E4p0IDzp2Rkqi6zGr0EJRfE2MXSvPQCeVbymJGUh751So6dxkBXFNe5nJJeDJa
/SM6EG3794cL4V46b19dbHn/QZeyeHpYd9oV0LvEkZL+p7h5BlIPF2oh6Fo3uP0s2vcF6xPRh5B3
2L3bER7gZCLxoi+OX+PD5ia4NYbyJ6xc9nrkiB/+V3R/1ytc7zpMArqMP0RK/Cf98oXlCstB9K68
Eno8tjm4NgtA1+2KrjdaJKM/5AuqiN5NKkW9nyqI0BmkdBH7tJy+TvXbXlkyUF7xktJ3tSJ3+WTq
QolaPUDh1I5OqP6boOpbKkYjI61QZwWhthgQXQG4nWGjGhMtASZp1FZfvNkXu96/ry43HQPmVG7X
linKaAUxNFkUb4FPc4A9BJ/ZCJC3DK7drisonC6ToRxGqxjRF2fCXgLeYN3eUkTKBk3WYNnyi3a5
cmfaRAbz+TSC7ZOIM0uHNcQ5Xg0zFZY+M+Gmv2fVI6qUsV4liFKHC5jxa4jRqgzDoHsd0CNw4shp
R5knwk1FEPUoC3FXFQuGQPASBZDhz5i5viohXGLp31NACFe7XPrHxXHLgIGIL9V9FmWQLuKI6WIW
Uy67ktIqSwqcFkng8J9XZx+OjnZPf6OjwHINRvWLs4xRq62lzj4LS61d5xtw36S9SYGV2eRvuuLx
Yj27FOvbvlh/SoBZT98AWfXRBp3ll74Xk8m3m7jkPJbbMkq1rUpxC2mP/S3IwhrFlVHYLD9IzPft
keqCZCVWYmJtXr/aplEOWVTfOQAD5WZ0LZwqyyHWqCbf86q7VoZTlYLpnZqo+7t2WqFZK42zFBJT
+I1Po9mltiazREsPl0tkaSisZPRT0QOgi+QYL9GulMS0CaxqeCP7yLo1eyW2k2M2dHcGPm2NeR0O
3w+KKlZfpnwrXzHTgJWv1Ahb1soSOc6iAPzw9VmfXDiX23tpIK5IbuLFixfYpZKb1SLbOZe28547
cMDL4fi8hE7zyumbKx0iEhydz4vovBVlV7oEuHai54Wl1rPR+GKywiCvvKd/9rQ02hdivUfIYX0u
LpcD/+KiQONDeV+6r+97l0Xii6fkjD7SN6B68mtodNPb6XQEfSvtbEGPVFwqUi756Hn0HQD6strr
NKLM74Yu4JP96JtqXfxmgsYX1szb453mr8QV31Fj2MnLvQoBL1v7uwAF9oyy4NDDW7pqnSzEOI1E
BjeSLWKnhTmugF9r3I+q0UCPtfqi5/186Wiv1Sv8lSij4SKTQ/23cFa3waefxDPxXF3XQIq0pIv1
iC5J+vTc+7/ivrSrjStb+7t+RaUsWipQSQgcr77CIpe2ScIyxiywk04DZgkkbC3QEJUEcQT3t797
OmOdkmQn773pTihVnXnaw9n72bWaoqNCElHF3RfFtqkEyOJOcKae4RheDkg9iI6XUTbuXe/yIwze
Q693i86C5g0N5W4LGkiZ0BMEjjV53oKmk8kfFVPSRfsXNdFVboT0cqusVxJ7cMw6hHVwUV9PHC1v
h3T+NAk0Hs/W60/MfkoRW05yHMQtPgvjckeLsnQvUN72LwYk3by5tlZnfsWWiNIlTVlL1xc15SrX
8nRRctLDU5vTOxy0K31BqDuFJuBWp/ilTuyU1sNDM58PKs/lA8Gj70qCC3rd/KqxdwVJ1BJ42p2O
PjFcx15jiV/srdsy7kmd7n0f2Ow+8VS06XOevDviydvSkBC2zy4KDsqZdxX/Xaim0INXfHUNrAdI
vrbjrsUbKBCQopPLvTwjL2+urUQjeDkcTfyjiYRoYAWjP6yXKUjOGf0mKrZhUTFgjJmE8VGjD6mp
kJVplicqsq2nOTMP2NqPMHuKFq9XdoIbncqAzjzCeD5yhx5huBIpeKMMXdigU3UdfsAjUHem8dS3
8hz+tDjVE7ZCDtiAfYav0nA0vvY9DPYVyrP5OX7B6/ZtXgO5zKG9hvQObwmGEdoSkDYI5RMx6iQL
2rZxeYUidmTxamd1dy8kdbySyZi3vtx79f7gl3302WvAmVaTt6fv905Awnbsc8m4XXglXLic8v1v
x/sgWYbUrVaGapboso/2/+0XbfsPmXvfRLSknI0st0uG6ur1avejDQTM6kEb1SGmVusnlWb9pm6g
5GNZshSy6Q5bwzvjIbppRjdb0c02bLMp7Aeka8KW8KCgYuIK12U3YpeAAc7VZpRFIBbCNumOZTJh
lt0tR5dWWF7GKbKIsJIeuNzuGF9ZOSa9duVj9WyzefEDKXYet+DP9kXSgndAGOldki5LUK6YfW5z
q9QY3umB8dHb/kG2PSbPb3wpzR8zLvYh9k2Kbpoy8DlDMXPpfLNt6BwNTJuODRy2NhSww3MBj4bW
EG3jtMBR64OQKyTyxB9xlUg5W6acbaR3Nn+8HNsgIacW2+GeNAu8CQa6LJ5RkBV2iKWmlQRc9foG
ctXQqtzZyxlk+DC5PYLl+TP+7t/KUZdikxSnraukAJOFhQ7D/MXlLogaTVQuQuE/UIlbTokWA+nO
EQ2nZh/oFbVWv8GqaSnIq+9oAHgXtf8HnnowBJYC1Vsn1taWBeNsdsVyBq6BKlqkeoiTSuxSGH/R
WdNO+7GNXGFz81l5/q+9059BRH2Leq2zJgz3evRiE3nE3Mct+JgYBgk2dEEp24tKee6WsmgGnS7R
YUJCYpekRD5K6AXPETISdNTQO3rEd3ju0Bt4iE29err1Axx2ysZmYw21WXjymTc/mnvorjJG+z1K
m9GLrSR4UDgnJq9zY8FTpmO13MWvcVTZWJtFa/B+LUMtiWdyaoiBxf5iqcjeTkMJjHWiI3fBCH9H
wxgeYXu/zDkdS2NQ2+iB/wzioPGrMsmtcm83ZCbO+he8EFBc69nfcVasrzleuqe49EyxJZQbJiL6
54vnm7k8IkEMsZ3M82fWYPHruykXHNqNOaIMR8Xc3aNEnS1BIlNFup9BGjW7mCl6OSuoiym4d5DP
rW/A6Vm/gOOb87LniXGHwNri1ohkapHQGIgw7fRLrZtwt+QrydhEqCzWpJw59MTdUk8W31Mq0X0F
aWJ2oh/fnbwiruc///r35S97hx+Ii9mJjt/8dIrapofPaB0Ch+gzajoZXclSDQrVjju4de9HdZLv
mcUB6wsYf0IwsXCEgeTa9zKfXHUIVgxzHpGtKBsrEWMrfZI+0mk0vxzTLsRT63P/ZupWyrpEv432
3Y9/cUXlEwOgrg+IgrSKXW7jaPcfwBuQB3uT5jfQEMeywB0sUkE7icmbPHfxKqPjJnWNnpxy+ZO7
OtTwBVoYBoPgFuIrMsJzclhuk7nVAp/Ejca3kaGqS7S0pzdkGHPGK3G57llsRXNWlitZmVVzgxWw
vjyZaaszKWKpA2sNr27I6gSSiL2swKXo22klFkENC4BBHgtxQR6DsCCPIUwQqMJ972rgn4IfJS/f
U5Gx2fRhJBfghDeFQBu/urgg1SHysHhRlSiMkMi/6vNMSJV/XnfHAwjpo87FQfmoRwfCsfEAtuy7
ELEPrGk/3ugTCrVqp6LMXJdbPZ4+2FBXfRCb1iPgEaJytBM9RixfahfDSed6igYGtlEBLJoPw6xz
03NmP2tvojJnxBgaSvfkq51E8sM6GEdNK6Md0EMEdojx4iqm6z5tl2LfYlE9SoDfUVc9rWgNsqi7
BqcUGqiSmG7zKvU0PA9RB3gABByLZhORwJAZwcFCVBYgH4x7qMwG6UR+1AdysAA+oJvMdz20bbZ6
h1SA8rsTCxcjv3v4e2J+T/D3zLrqmBGjOrOSzCZCtFnAGFItOYZEqNz8gRTgdG007D12hrBiH1C9
ZSvVpTCWOh5Q4viIwvBe+p9O+ud5VK+1NtKL9bKWQVzioMSL+XlgX4OE8VCxLp8tUh8y3nvYse8X
XElqmJN0Qq0JtqIVOTmDzcGpB6oaMBbc4eWAJDfQ5nMY/vNYpkTKMw3uFM9MR2bG4bg8WzRYOkQK
PM2cb0DYafMtX16Bt8JM2YctTFenwoZiUUNdemolZJFblgydi9imx8y2dIPB6hQPVoCvpkudHo1U
m5aw4uQtAV4v3V5+6V5utGprX714FZWB4egVrF7Yw/Neo7HWWH/yx0GZj1pjoIxNof+94v5PihfL
ZJXFMllpsUz+ymJR1LJSnnzzOhEzJGt4xAQKRmdSPDqzsSWNzWdjGpHv1Krwxk2vCTik/6ZF4TET
MASzccHiwAMcWhheHp61nzUMnl3cOfZ5wXgElgtTuJnRqc0GOS4f6UeAx1/YaTPtMz3vNjyOWgQG
HydgaJCzQWJQy7a2dZgNPAMHWc6uRYNavXrFMvOkLBYKhju/6FzzOxzs3OITtqAdrwQAl/rOGw4b
HcBcy7zBXn8KmjTV8kEGctJPPXrN4PjdPprfttAJtM8uH6pRjFLMNaPhJzGbWZ1YRUKjU54iAUeR
HUT5Ycssdr6463Xue5nPykKam5ve9bQeG88IGm/WwbIgrhTaMCgb7XLlfFjJG4DOdS6ZELHDmg0G
nckXlqX4GVYP8me1HW3whn05WxexWCWay1ODzAWfAl/QhsqZG2D0n6wtd1Ns9njG9jrTUIqEDRGk
w/kdy61+9wbvf4T/B25F2qR3jHcCfMf6l4eCJtHmVr5XxY2m/EHXHtN2Vto8BRstB0cuH8EWIuaW
BX8jPnBDdBBA8KDQig5J4SpkQHAk/FWjB3k32O38mYctRLkq3wWE3+l1cyeWmS3ZVdZciV/vKSqL
lM+gNqw0wO/WoUki5w1CXxhANJGVmlvR58SY5BtEpZpyHx5Z/mHKLfGh05/S9yrOLMorMLy3vHY3
cTpdvKeXBnvDC5AQ/SNKSk8l0f+hWgOXMR85mu92hCx0tdXKllhUQptEFcn//MGcfRrpWd3V5qGm
qu9OIyJXm+kWhxEhnNKawJxmMF7dGcPxQT6CKCGwKU6GImrn3oBbWENcfc4EgDAFO4IFao0JO3mc
vicPl+V+b757JJnL4UsYlcEVVNQik0uxuGzQj9f77/cODpkevDvFsa3BX34LHfzPh5N9/CPJlLuM
O0Aof6+KNmtsQQKos9Uw+iB6HuV9fdIwpL2NQEkORQmC00LlG7n68P78+yBWbVTdm1wHJhbKCoPb
Bkov2SOvpX4zAe0yj/eONQ/4jp9Klsbb6rxWzuU5TJVSJ1SaZtoeVr3Pd/jS1XrlXqNa7YmPV5mj
SuAWugIEr2xKinNsI7QWV9cKPQr33W7/i3yXvtddkj/CqKq1HBvPJ9VX/S3Qcm1twJZPrr0t+UGx
oz6sSPZ1aSgLX/KFUV78ZGMRAmV0+T+WYUrHb37C3f/2uJ3zBW6gctBT5StXiqIs3CCgbBJHqVTo
6aWaa+zTW7LvlVkUo25SB6tbDjRlc4HnFh0U4s3U0Sis+WEKjZBjq6LMVDZFEE9K3PJL5Fcz32C+
vemxTvZA2WwT+fI0Pl6h4UsjmrOjTXnrqRI10FmggS79ibrIwxZNo/Q6WvvNLzKJi9azfSXnL+is
bd+8yZJGB1VzQ9VKN5/8hc1sQOrgkNfVhJarvxdYf8u1bDC3zMlKdt9bOZmoactDm5b1dr4+wUY3
J2050wgOFiFsFcJAVlfAb8xjQyY+M2Fdk9gTN7dMS3LOr+ZqwWGuqswiZRYqDinyDd1PPF3iRJ1z
ROn1nabS8CoyYX6rU0q9oYPU/qkSPEUvvbId1AVc9iAWcQVKM7F1URbDcfxGRcun5kU5bPlhU7pS
zjVRT7aFTm9TqpVyKGx4Xs/W6WxZF9gKsaJiZJIdulKQy3Phkapdvxm7+uDKFseDyHfwKMhlRxqQ
g092cMjPJn1SZwOLEBtR1VYtJ0/xCrYXxQ0gYmVnKGi0cnmRltpuL1b99gFNL5/Iaw6oQNqPUj4b
iE0X7Knc5WKBTCbAKRNzYUiQqsFbxcXwqh1GcXCQUF2gVd7cOEYKm5Dw0RkOH48oNPoUzFQJg2UK
mLBDG5cEnGROzAsitHL/WiLtbL548ZzsPoOwrVR1NoLekRSi7/g0cowroFEJNZbx9JUeI7/WSzLW
jHXo312FcGSCN/XBGSOIVBak+cZeGfYqwTYMB5Uv31FpqcIxoh/KpiAguNONX7TzVkHNwjAgGgGX
mt0jUNc1iF6E2TUbM9BHf8hi8GysRrm9GX2asCMPZm8HJF7H6xwphEhzDqwVW0oz8ibQUHpoO3ic
O9goecUDuyUEN5+4m0/sXLY98xZ4y0J/VHhkL/nTbmNdgkjgQJrVtBWN72afYGAdD+CXMh0q70tK
vFtnq1oeUXVtwuYxinrBt5B9OqGdeVcODTIlD8P4uWaD2Gns7aR316GICQLD9DCa3OLCl+1t76bw
rcGC1qw3ZCDqXWyYVbWX7HxdfHytoSjP4WFNfQIejyze8nkTN8iOnbcwkzskOfS4uS6Hhp7KQNah
yMoeeIqXC1ANZdl8C6hhHt+N95haKMaIlVsc4LJlYdnKEqfURplxebuGMKk67IR1rUu+6tyapNfj
yAaFU4g9XIJJplSB50NgG7td1v3klYyLwNjPh2r7rWWy8VitqHq+uxsFsAUNcVbZJYPavB1qDqz+
cF51mDVtAWNwi8cfdVxql7NjVYg0yO12tWqH+BW3diFho9ldVxOnRCkYCYcbJUYHawZ9wyc9wlXz
BDzptGkQ2gSNVf00FPnFMxl8ReaVkrmrhyfmpCdAcNBnd1SUx4Y9qq1opeYsnkAaFDuCrTdR4lAx
WJZMc4t2H2hqwk1fUFbsghN4MXPzC8m9HEAKC3s5nywOYe7eWCL+Dd3SSgl2v+lTuIP2kiuYoxsP
DI75hLZeJCbuQ8HcIUfRjp310LYPhLP1ixo1Ohfm4Dw+Lzcfz8tb8O82/Psc/v0e/n1xbp+a+k6I
WxbbWNcJj8mqIHHeLSHdC1jRrPIxyMvYuZA1BQ27ahBfxckBq16qJ3cjqfP122Dtljb4fKjucLjh
u6ZB1j4bjLrRi+fPA994CRUf7q0oUFxg27LhnMGXazkRGhwjR7YIlPsW4EOB/fzUIyMyvKgZq8sS
62JFLXX5osw7KQ5FyZqegis9MwX/n+6i3TnD6QjeozFP/Xn0AAIDCUpl6H0QRY+WF8/ai+eFRfHc
5ZeV1bbQJWNV142lJ87Gk7n1ADelpj1bdtGXrrHtC65Xw4nIfHoV7GhhU4l0KAWTRuwBlbY1kubk
EKMLdtFlUzlk8gttVLj56b3gIl9Pc1dwSkOpvyv5E07S+2u0Y77r9cbR9o6VpJ+lEp4sTX+f9Xsq
cc51gPWcvcl9/7onaXT56NDERePjmOFn/kBbtk98uarbiQOlxDjolRQQGGz5wlfb1HhFAayzxnB1
galwb5xRRMyNvwpLRZ1I7SkgroWlbBJCPc7FboNaKoP7UPvkDBE9sduHeMe79pDOaLxRSqteBhhJ
1XR1LhT2tnffU13GTqEwZXc2FfLZn5rOWoAGnhrW2LerrofUEHKfW/6BL3R9VS5eedu0Rh1V85iz
x61oDbaG/LokZYF6Z6m/Lln/FvrCy1q+VCydaswqMPt6luBTckBV8RJol3yZAT9PLnt6418ryPGj
IaHtpqNOL9Sl3mQymqgPotCDn2cV47/D9w+41ciDyrRKDFml2qw3bisAtCCciWUpwRBukEMXOI7R
MovKgIZYTowq0wW8FhMy0a2qVpMWWhCE8q8us16w4+xqJx8kqcLNcd8KHI4uA2jBpbui+B2a/Hhr
TFll4FuiZc70Tm/yAEDW3Nqq6vBrRDhKvDkh/6o4tJI8PDuT0b3lCWUNGeXoWhUym/UyrCz31LwF
0aFNvDcb/zMEB6mIIJqYjXsEl+3EcSstvEO1qs8dR+gQZB8lz6JmfVVwzEW+H9Ap+8rURcxUMq+K
QZ2PY83h2PIBjxFqmcJPa/R4C/KUwlN7ahQf2rBIItYX0TKBd65MYT4HxIqllVjqBdvERZeZEOu2
DJVxN99MQ6rbiIfEvqqVjbXf0rVButaN1n5urb2tJP5MVryyK/7c6hCgrdVuSCtmrgOQWIW35ZVi
s1LTv7yDHjrkiQeIN0aWX5/l7ackDvj/8uW/hUF7Vr2xD9k0tLx49+Fo4NYOMGHBU3PhmofrpS1k
OC8T2dK3GLDsvAZ0cpi6rGZRxHDWdOvLExIBuO+wvwa9zpAU1ywtHe8fvT44+kl1donBQdg2YGXz
A3J//TrzA3s3O2ktIIZFJgoBEGHzzYPyh6Tf2cdD/mjQ7M5morybPZfkLZuxz/XEG+0mzaA37xQf
VuYryy2NbMV+f/UwrnroyCYq3P1hoypl72AZ46jozbHvLK2iEyLvubGFOq0lNVZzmhDkxYKe5Xxv
e+vedU96IOYh7UnR7MNM4Gq5jQ3IsuxKRYfZ6NZyGG0hqzDDgwDWHHTprmV1/zqpxzk8rYJSRcyx
DJPY+DaqWsNpYkDrcwGBwYEqGyGnwIldeB/vqxbxt+sBO5PCGdN3scFdKTs2vJ1xA5qm/H2blaQa
U3CYttt0XcFTEAG3eYwV9pBPBr52N3FNNi2EiQg69xnN8K97J0dw9DhKIM+jj9YAsLZuyB6+9faD
ZGEcQwL7ZcMFCtBXTf9MhNppSqWcbjVDN5z+xdh3xTfpDSd4n3WjXs3HhaxF+UCQ+p0JhYf9seL4
UfySl7D9P+86JkkxDIQbf+2lClo44UbtcphzO9bUSxOGUBu27yYu2poKFIbShSh1ZZ8yWoAII++G
TDsQd5jQr+A4QfVFTS0wuoLCQnAe0DLorjPeiUyQe5xkNvkaXd9G09EoKc2hit519F+7DSjZRGbB
BHjL6u0dSxl3Q2XkbOH/IR/Sh6j5z83N6L8Iv1Pg8DRSnnA96gghPabCxItwQ3UoDpoYaafTCRCT
3qTepXLqo8knDHgwHM0mGcXy5amMGlAVhfbl30kd4/9iWOf4pVCj3eilagNMLU0BoivlQtYree6m
/we8fPXLvg6QO+tPe2hRrsD8CNmvraH/asB5dfuzAbw6GCC+fwfDYSKpb0eHyOCRBx7IHWnM3kTU
VzTTQVV0l5r0Avo2IxdzqCcvFppxIm04RoVHhVUGB6cSNTmk3RWCcQM5HhDOFHGLPBHYCj3cNYp4
EHWuEWxaGR7IgKsQFXre+hnrvYaNTr2kSoAj5N4HLe2i3/T1qEtGJPSM/Wsv6A2cJSUN601XcyMM
VAzyYtbTlgCIgFTPfTUoegev0ZNJ17s4sQT6he3+Gg7et/uY9UkTnH43JmRFHDAnrp4qXeON6S2h
++LvCoNi2XTuvHwbJa4Ew7Oxh4RTb/UGaIX5lA4GGOV5+8WmJ9X6TCHiGCryyXklipnNZnCiw72j
n9qv6GjBox02sOlTmtLadwYgTVH5kfIuITySAYHZkjrJaVZuCJihiGFrpVubW8/T5tb2c5Zrsruo
SiXW6PZ82rv7AmfU+G7E5mc1B0zT4isJr/FZvsG6vW5zC+l2Ke9iR2iNEkvh6Mdotw0cHUxMucnR
EZ41LFNcul/lHe6zvNXyZgTp7fY3Ek6szg+lLzep5Tzx0uvDJZ8BDxsvNZw8bmOU7BbF8L9Z9FQx
sQMcm8zwGrXYpjmtKHTdDapBaOB29cJb5JAmY8xXKPdR5eOzSsC14UCf1IzlmcFfNLUgsUOBB7WU
2XOPw2HhUXp9V3fCNBMGfFv/3IAZvYGC8c4hKb3Z3z++fLN/crR/eNreDpp7SkM0CTORJkKWnYf9
W1Yj7A2zPtpQju86X4BFv21B/24mvewz0vBPk063pxkrMVStER/JdiSasaeDHql5rysAmKJt3lE3
OxiC4dOop090FmaE0NXXCQ4lqwNLAbsLjUuHDMUZdnFSxqMmpo3AllQRWpUQa2sKmxYI2DocpIJO
ZDyf7MFyFIcKlxcIitKG+wDkA6Qg2N32ZjS5hv/0JhMiKnKNcw3831T1ujviQcK09IAiEvwYR8Po
c++ue4kom7I4uBcYvuLOxdPEhAhu8ocCNhE8FBcKHTirFGOWIG/1ZTag6wOLHpTHIf5ojv0pj40p
m3WNYHjm8aAAtEOtMzhmx3gGZNiKGjUBq/2CjuGe8aiW33x0LctxAQ/IrudBYy0AFT+gS57TGNvj
iztg41uKlwqCLoWsUMNGHSrPn6Haz3Zs9miUfRujkuYB89TQFCF9OmAGgmXAQAYIV2oe6xuXrfUf
VgA1sAH7QUYbV4qG1lC0HCuZMZ65unmkoqoa+h+R6eH8Ilwi/AwSwTVLC1kIXQ5XRVsvuyJgvSGi
KMKEpL/P8KYi/TVKb9qV8rx71TqddqazLN27gsV3/wQzc8ytfOJDeOyJ1kzygM4hmev3Xa2fIRnL
1RfYpMl4EKW/d/C+Hc/9OfJcRfUGSw4h7tGKGFqX0bz+THQDtUp2CgD7gkNqAcoNFZYkI+IPUemE
i11Q5YYKVY6osP5AVYew+rSvvzTU9/bndXhkG4OD/D5XqdFXX5ejwkX4vouF+02B1aqliSVTSl2s
VjeSLt53AdOguaVVVZMKO9e69bPzFmMoB73oT98cHB/vv25xlIAcpUoNgZn0rJ04UkQukKmuKTmS
BRL7hHRZWjkHgt5Z31677MuwVdU8S5xkajbyNV7pFLrKWOGG7W85DldrzNLk63sv6wxhuwa3GCIt
UlGRs2FnrAn3V51Zq55VV/0hgk+oIwve/MImjnSKLDis8MZ3+6lSKjyigkdTfW2+d/Lq56dobb5/
/O7Vz0cf3j611uYiNj6la/OT/cP9vVM6xCydqRxf7EWkh4bY4IfGVQ+Gt+crEWUWkEhohhIGDqgD
7R+Zdo2O3Ea8e+u86FhqUA3PK3YNmxcYPUmFdsEdT69hxz85dmCLpwkEMDyRX+//62Dv6PLHk3e4
il+3h6MhLvIJm5zo1KoU4VTS39k7Blg3IJnEu3kpNITEkyUcImEUNyWNZfd5dNcVQskdMmRW3fUJ
H428Mkv8HDdLm5256xPOSmX+UcCb4D+Kb4RVjy0H8faWLHmwOR6NWhomx045ZGTj0AZYQpgVgQwW
HZKvVBesGIR/MOmkudHdohGm967qD/MTaRsaPYmziUeed2XuBQ02FhOmeT/DF2sSWZArzymDQ/Ys
siprd3Lt6VCWc5z2AkCqvSSpvarTL3gH9BpytVrvxhR1o9Vqy7lJds8YlWNJEhxloVBKL6EEQFg5
qkWxf3kp/xRtp4ISpUAYxdBO851T74pG1T9/Qr62f/cYdfsEJMD9yA9G0UA42QJ9DnUy0J1nLCDb
4AJKdy0HMwdrIQV2x6CKsOYJYxz4euSq0k+J84ipSaLP5HL44WN0CTVR5zL0aq0wSoxXD0YhRkWu
HSfGPcNsxa6QLXjK3bq1rG8uMnnvzigT9YrIaLp7VzOY76PR4egaXdvaTXeq8tIHyNHTNoZmIfj5
GH/fTtB3gfUzl4jRUcmtix8PDkmni0ER9k5++uWseQEL5fq+d1ZuXkjYU9SYbVEUU619S2gWTBpi
vfJnXeMjEuyoQW7wGc5aeRNhsq6qjY9nH6sX6+fVRi2K4xp9huNyiEm2JEmrvi5fh0kpKv4HG1id
IjdzvgHzcb7RwG1YpRrh5dlpdiHrrYHTQbQEepiQslVlxP5ITk4Av5OCU8XdV6oEXk1SBgzY/+D4
QyVah/hUMUskLZLdDLsPq6MYE16JP8ZyxtptwNzR34qyazKrAr1Sqa8bOjofK6dwc6qtlAvFVJNr
T6MzdrZUJWDRVCjhFka/++eL/zNKgmP991CQ5WTDeiwk9JrJmA2FzZirZHHIpOIZ31q52t2lyiuS
/sRVIfk6VmEBITBaWDhfe+PM1K50yAoyRnSLcgpXN9glC12yifePUGOKI0GmnVRk5y5pedVhHU7p
UpyqxFZRO6ruan8Ag1BDSLDZHWryPvdgAid6J4lXmLs7tRoPq1UqBffj7X2Oz729Z/YVVtKML1gm
O9FdhkE6Gqh4bdwP0FTnz3TdZ14pGvHjRzfV42OlaLHqawE4/K7RHl0OmV8w3DUCb5BEbI8JLlUT
9zg966R/XsC524AzuHFeb5zDv58qy/hoHA3geVN0zjh+D2QL70HRAoYd8GAjfiRbpLS+npZv76vw
N/nhvOwFisgxwvb2/51hGHscncBeZYH94Owx9IbE61S8txfsJG3iRGubFObNvM5CKylxBV/e9Qd0
SvZzNysFlyb+C0QwJPNP8XU1nf8D5QVEypmOxtN2rtK2O2FJaakMpUoU4a9txS+176xYlEWNOOtF
4AHGedC57bHDl6eUzwmEf7/oUEb9wpfI4vD/4Pl2eH3/TMZcf42FX8qvFzZsUVuC/LRHEi3O2eGU
A3EUdeDFwLeCCIu13GkZZn1XYHZzkbKQZrLKl0cvd+ypcIWQsFi6L4xbaJjk6yQwA7hdZBRWmwwr
g5kXH2TBjoSY8PKlelOhBt75LPqBPm6d7wuW9JIlnqYyiV9SmT2YzbYOrbla36oqfVK06EPOel/f
VBhB1cov7Vdf18ai3Cs22I2H6hIfXMpJ8RatcIr1ysL2yY5YvDYcEJEczXLIzmosFMkK3HA4eoNU
zT17nzErnopnHxKXdNIS+zfEz+aLb03hMDZrKogmwAZPehyoNZ1N+3dZ4mKbW1eyuUoCF7TfaVs5
tzkp8KrjsOtp7kzVbLSQ+KpFmKCZlt5LN1prcP2eJXHhqLmqsK/op9zOBMY8n1KH8Gvm+ApNbL56
xApyrFz9Ts44+Ucx33CsP3yuRuEte0yMrQjH8ot0Qlxqu1z9a1zuSvxsM/HB0bh2O86avCBHpqri
wZM4N08ySNY9BMlUyj+drCja4uFxdII6kR/hzzy6ElUI6i48Xcg86uiPJU9pUSaUzasEC9pUmoJY
XTVFMVpOoeWRk1ObMXGl32HBOu8HOc1MXk4FE7VLBVkt2z96Da1DSl29lXZQq+hHx2sUc/JY7q0U
e3uhNBpyV2ONF08JulhMbkwYUjI/adtmYxXtWJ8Zfft1VE+0rzw7aMV4HrCnhmVBhPaZ5AukYvw8
GDcfeWmcCTWmlTL+ZOegVJt8OCHF8M5htJOTpWHR3QK35LhEgUx3hyahOqAZ1Pmpfy+7QeLIIvB0
u2wFSovuOggOshlNrrxQuZQ2XqChZ7QTKtBpiL05565vDQKOFjnDPCvAb8XAUGLYYrxugk6TKRsq
sbGVWLjTKmWtUX9qnQt8Jmnbo2ZpmSrdHDPNokgmMmIeAxnHiSbFnluufUyapuSDnDwkTOOLUjzT
182ruMO5XnAWZrsT1Mtbub52BciWZV2GVu6QkPC8qnwlNGFJc4Q44cOR7Vfq8vPKfXGZu9g84JoC
tTVNZMa/yz/saQkH7S2aPEvrxXQKhZsORrddUm/Y+8V31YPCp6MZBSl13QThA+/1cLNdxlYzmJpc
n4pDlePMhMh+NYXXL/Z80x6aD8IyohBs/Smh4gmk1jNWR1ghAciP2AG54JP2v9VBgNiICOlkgT8p
Y/TEPmnUrDiL5rsit7Wcb+cK3mrGUHHHtlT0sLEKWlLs5lfUfmXZdIUeuRPlnuaZ8iw6lSQJTfpq
flymyrjmuBT2s6ClKQ2iOQaygPunW3thBSHzm28xnYl863Dh5Itc2uTqIdcTO8ywoQp8vrdV/0NT
ZEk8RUZPklB8/BLXzCVcWGUnJ9TpBeguMxjZ8uQqkrhI0Y97B4do6GS7G4bA84ngwU7btCzqcDe3
Y1VCGSTVuGSaKZ8xXoiCrC2zXa9S5kA7bOCYIg5CCirL8VF1ibpt8mbM6thIZrjA6u4p8W12Tqj8
2Iax0SzfRcgYXn21ypFGKmgS2+9UmWqjMwY8oaHVSIe0xoDZuRuTcP6MrKgkc4gZERx0RdOaqxbM
k0Pl0uOK2e76meSay4C00qOR0djJ5D+tWJzMcmoNpp9x8YFY+mtOw9/oLPyXnIQtD1Zv1+U3cci8
+a+7D4fphaIFOW7X4f+dFml/1U5kpAw16LXoajaNdNAxgmg4p7teB6uITLJlIMRWkdqQB3AS2mzP
/MpY0ZI3hw6t4zkLxOKlilKt9RZbss/MrJlDROK0EAMTk5unhDA3+7z067uTN6655XQCcnxFi6GY
IK5E+/8+eF8qHZxenjDGQ5H7jkrRLJXenV6ilURbKw+gumIHPJN6kVvd/Phk//373yhpKy2TFYby
tcMQZVCK/GpbOovS4d7pe5roFYEm0Cvnja/tl9v7RvThCk6kWcS3c3Qjmq7XopOf9w+VIqghD0p5
KL9mvVsMDIw+QGJe0q58rHI5fLX6KBeqj3LD+giiY2/Sv37M+p+Gve7jfX8ynXXuHu9GD8isDK+/
PIoqV/2tnqWX9Qu8KyxXsBscsgdj+jSC4Xvqmlm2gjg5kW7YF3o26aCBQMKcMFtJQgpU8EMtb/sI
Dzi6mdZP4T8PnUmPa3mro+fUKZLzu4zf76u8LWJkKEoE19N4Odyt64gSnyWuNVSKIflIl/ceZg7o
OOTJ+jf9a2pW9n4kqL814GP+6A9mg9fSYnXiKGBDDEpFZItrYgpmRAIM2rzHMuLQRLDY/h6jJmd4
j5QfLThVBO2vSjEj2s2E/W/HMHWjbv86gqb2soyCCLG9eOaM2atjmMz6K1grPEoUeUgPkVht6SLe
YjwuDZXwry+YGb0jseWn6OvBgSuqmzDjTQ42o6NYVTl2IIV5xjVBrutJvdTBlXGJHr3XUxOwiToD
AoTKrpQurJ/pQH5U22Ww+7MIJxBEKWDnurMJQxhLpMNPbC6vaMkilMTP/UE36+YRULCuNiKKDaF9
va7jTgCcdWM0njY6f14P2ImfzlhLX22+hLXFVDgnQC5NVLcO/+ijIP6h9LRd40T90KEyGt+8F/JK
3iK9LQx520gciGvHh+hdJj8bspkCWmPIgrjl59UzclzC/6yfJ+d6z5UFk1xVP8xXb3QG0JC8LiDT
LsHQFNUSTKrrcMGyTEZcNTldJ2k5Tcvr67E+BuJWDP34GGMPYoWmbsqDBblCaUUnSdw6P8PSL2h8
LjRYOwzHBCe+EleMEUitsdH4ZFUNss3ymt2DaUlnuhShdVmR3uEHfXDnOV8uXTmwEhmky5gPxLgV
xeLTdrEeV2Qq5dzkqeR03gL7TBfdsFDMyNTXoSy2jYnLjYZVM54KULfdfi0h0RH4Cln/83NoTEEv
vr5dpnY8nBQrRGEBaFWFXFqCaxW2MuSuRtXIYqdAYA6UiBAvYQ1flMAZ/c8Xzzc3oyQJhFnHNlpX
MgjMSBG4gByFFHBCfbx36uwujvZXhhMwaQVIW42pH1JDaktUBcHqDoQqmKMnzcqX55OrVvoDvCjP
YZXiI4ob+DOb4i+M0gBPIAWbK7MyPj45mgvvdv0rWg7UzDQeW4va+PKcHHmIblepH+U5dgJblA+d
RNREbBMy2AcuvYW9GaC4sDEWnP6LqXq6rk7GdX0selPqDwB2uCo99gajiNOI8xZaxaVqXctTqbR3
eIiU/3T/1YeTg/e/4TMzrfgEnO5rkAFewZeDV3uHhHn6rw8//Xjwb3rcP/oZlchv94/eoyO1pYlX
3EcAQ4Q1JATuc7r/y6VTNr44eHv87uT9HhXJb1DwOqGomPLi8N2vyKEcHpxyop/h4d3Jb/SswOnU
E/Dee6cgJUD6k/3jd5Tm+M1Pb386acez4e0QxNV4xw6quOkEq4wxpGceie/mJkKpA/G+u72uMnDN
GCEnNRnYnAA1xKi4RelEBfikpp5+OHyP2qqYEH5tTkaM+4rtBJ5F7fA/kS++FKRjSD8ZCajP0fuK
dLdAiZvzzvq9gOmiUW+Kayv92Mxfu9O1bmQAds5eomWv2BXtXkTVlxh/Tv2OXpJrBCaD5fx590JW
9N/gLEAHQ4Ut8xmOHeXiBp5hdnyWzPmQGx9amSKCuqAe49tPchOOHWxHcQDfY5t8D8/PGghezsnK
2zvRJ7L7P7s4uxDDf3Qb8wyDVnMkyMZ3/Sm5ANSimxreWLu3X8jTtcM+Akn0QxQrW7E4aink4BAy
SHwWU1Ex3rBjx/FqvIodQlODGEoi822+fG/RleTNWfNCl0QX6GaUTRvxzCpXH66BRFLwv1AaOcTU
JFjivzNz+lp9P7KdQRJ3ecqW2tA2/qhqKkZ5ymwvHtkgGtfThq9CkXgwEpHpmbpAJg+f+EyVcBGd
KXuwCw1uU6/X0WpVwXxo3wOnBiDBQBKHjY5auTmfHBoJ9LkIL2Bf+YyvNYaNa9I4G14jHxpNOsPb
apaQUwsJU5nrHAOz/hwmm98aABp4va1fI9IMvGjCi01vgYddcnDbfCcGIxOGCcJmoOnHbjRBGw9q
kJiaqG8YN0xbn+AFa8BR5+hHsvSA3IGP85VdcrCBQ2ndXLbm+RnZk2+cX0SUDdqj9o2eetgvk7Ph
BfRiEzdeBDsK2gwv4gu1ZcgEZjNnIMhIAlSeWfPsXWMap4lv8VQrq5MKtFc1C1p8rtfk+YXF6TsU
vayenM+Gvn9DpXrB5GrVTMKm8xpZhW+oB1agrsENMsBZiVPXPNPXViAFE3cV8AUO2tGS3Y+DuFts
t+9tZoUg673QnJGXP17NPaCOpuQ8EK6/hVf6sYGJqIqfxJIySe6u4EDC/wyzqg7JPNvVIuNOJxo7
X+l3ezcdvNgZTfoSvW8L3dPvxDYg1fwcfdenZMCRmmEEYCeFuL6g3TOiXrOp2ujWiEOWc4q4MgkC
ZXc2GIcL2ofVQ44jx8L7t1ofTCOUTVtcbT527h7gwE/iii9fGO626XK3wcH0SFdmCRjK8WRZo7HN
+Ua2WtV3PBPpMX6bDB/3GHEqlfeJ77xjjUKaRhU1YxU2vrE6tvU1HSM0KrIEMchb8pRoY2uz5H4G
fnEEq4EcdFkQHH1qwDg0PvOXOvxWPlosSI9gvcBWhPcUM/Kui7wUWaYwp/rup1NlAAqLvahMX0+o
1HPbvnoOy4sDxmvLvQn/RA4NtjkVEcLtcaNRfjxFVUf6Gi/B0XO1y8QTiRBQtWw6Afa1FjVr0fc+
a9r4WBXbzUdZDo+vQfjiJzagfDxGDgh+yHZJWj4mHq2/a2Jxm4rqloXowvu8J2zmcsOi6dpoRZIp
y2dBms4cclYDJm8yhT+Nc5jFRhKEX6j2xRU4etmOhvB3YyMJNJv4YkhJJZ71L6RN54lq/zjsx0t3
W5BN0kfnVcNmwKdwpnsrhycD3CfyvmYE27L+ViryIaZRb2sbWnJnUO/0PAI7IkVjgcTYFxbKvAny
//B/LIke2H4M/nefy+QupydLOsMdE3tatcz5GNSiKbVBuWq8/+Td5eHB0f5p7JaB++/a7Ywl0dv6
QF1g0y/heoZ49s20+SLJ6QuTAshs4/VsqgvInHZTCOVTq6yQoIG8czOCJhEI2ToZUFSiVPMt7/8b
6W3oVsK5FlA96NbhzGhq/qhESjUbxHR4E8IvtVKg/8K3aDfo9vWmM+gDjV+k2VjaHlFPKA0IpFAo
mOoVouBpVYXoFigAB3yNkcLTwaru9PVqhN+OVpqyn7xql3/g6Cqbm9qIAATFexhaRiTdpNu6ITwh
N0PBimyVzMmrIm0MK1Wsn6xWUtGsuMFuY8WRJ680ZG2Np5x5iatmt87KluilUcMAaR7txjWROlkA
jN9dZaO7HhmkKN4vRpk4u+2Px2JyKZfzJikc9Gja8CQC17aNjFo9FbrdejwE4pr4RGFok4Pz+tnH
+sV6WUtiSqoairOAJQ7RTOl5A8m6S9eB0u094z+oYiaryXICLGBcDVg9z1nZ14peKp81GCB0/kNz
eSWSN6ArdXg/7N1POrt29u9b0hs/u402rTJGL/tZNut1d+0FohYmHMhdK/Rr9OEABOXTdpXbTMcA
m0+luj8Kea4gabJwF8TlOedjh7JFLATD3urJhZYeEQTwPK8E2yLcCByv8/oPZVKF0WC2LfUTBtG6
tyVwk16oew+pnejctj0KYhBvqa6PVVXu49Xs003/j8fe8DPaRaCO/XHYexB9z+NsmI171/2bfq+b
UMNylEoaWt4qhSgpD8L3pAjg5m/rNj6Pnrhd6lscF7b/SbkR/DF1gVNwJNKzj+nFBv9XMxi3nxLj
JwfrCAk0bu2A7o7UdedAsqgv9AQNKoWor/Gz1VvnVGmgUNWCu8doy9qEnYHcsK8ICzju6rMi/bFy
DvTKAkj7O/VNePEzQSUmvN1apoUKaqBC67dtL1We7WsXOIYVUdsLlFTbjpIKVsCCNYz18cqF2uBB
1bUwg7XGIRf8CuZy1pjlveWuO+KZy5tap8yINY5K19GFKedl2DAdXOGu3ov1XEpTHFJ9hTtGRUP3
E10qD8pFvCA9dNykt8YklMnb65KJj8yLkB4ck7CWLqDatnaPT4jMFrsjBjd0/3DXX3D/wLYZJt0S
DbqXJqxBb5qm63auokS3lGUFSrFAMyz95Cp6yEAJCxSSvjJyJaVjQRVa+7igGHXKFJfCysolSslA
XrmSdbPyqg9nsC9u3VzW2s9nldNd8DI5/kfVsD58+/l94oU9RxtPeN8Qb+SGsI+Ym+24KQXklxQU
VL6bS7Yo6rloUqv0EG1Euk/3qIg6O2tlQH56rYuL9eqzx3JSoayJMsXQbuomhjy2124AyMl3S6qi
4Ts/U2ak5xc4foWFUeWlb/ZZZ1/vnLP60UnbBET/akduw6adGOS1kHe1LbPmXasddbO28S7gToN1
CtbKX6zatWpXUQuLRChbZ53X5x+duAZYH6P18/VovaHNxLS6ukjJznYc5BDifGmlWa8X6uqTr/gu
sizwtN+20jaqivKTQsBCHgnzej3o6gxaKX7nSDXvTlGdKmKlBixx2pDa3iUTZ386tp+9IcoYXZYV
prEfDkhqarp7MVwlV0XHjP/y2+p3tc3QGkvpbp8bBFYvVvmZ/aHtnC5fetkjxjp+bCbW5jctpbjP
C+sPj4YsYv5YtIiLteHOGLbsuTb8SkHH7QVU2G+1lr6xz/MFNxRe01dZ5mYzOMr8kFmytTTUdgo3
9a+ujC94Z6EJnaorNzYrz6jZ/F83mWr7Fy9hLQUP+sP+oHOnkYGSVTrwdZNrelE4r/q8KpjV0BUN
GfmPBxQW6wr9SqrqKo7inYk2R1FqREpgnA9zP+NDeR8cnb4Hnvn9wdt9RPImZO8oiOKt8L59daoZ
F6VYnQwte9Wc5jmg3F5Jse2ogY2VbkgN3UWKpdW4rkacwr4qOKsIpHNSHN97x6wLER1ZgXUi+KmI
Z9VyjJ1mAcNbCqbNwaDi8r1CFFEHoBFQPhsOFmZe6y09hSfaiHJUEysU20DsJyXIn4p2UsNtn8QS
Gu9EubMxBgzRoKvR9DPrm/t4hfgNqDABBsTFhDna/3Wf5LX/PTwYc3PIlVu2x+oFwcEYN6v4q80K
TlzMSausWuEQqtqtgM0wL8csaOqzQcdCkYAyLQZPgWKQ30Vbil5Xe/WghIHGAGwOpaMkYgbgmqUE
tHItQnK3oqeJ8Yc1ECJpY9zH9MYyOcfdg6BwegshZEBu70hcuzw4HJkMRGWVSQPBjW7Jc/H8bD2R
yNkcom4OX9bWWutPEhBIYc7u5HEjzdRb8ef62aXGwpcPjocltSSqqjSJuiqxvsa5UCUCgEeDJnKn
Gu0VLGas2srAVuNKULdgxgSHTYDR89ddIrFKKyeakhOVobDGBo4+K8KBB4PO5izl2BYu9PJO49Kr
n/dfvbl89wb2gEwQH0U0R3QawQTpRJtqUkqlueXAmYrX7yiLyHo8Dn6r0/lbrv7Om5IjDRYkVXB8
OrXawsEM2fWkP56aTKevTg6O3+s8oRyjGQblUiKdbR2F10dOKFk3T93coHDSQOl0T2U5rNvO6oXJ
u+IGE6Fk7vppkCssSNvFmcX7m4dLZjCY3HfnVme6Yx8mHqjBUUDbEPak0MnUZVPOxryKXO8lCPFX
sLkSDslGzExfwtXhQYG4gcOumOOwttxy8BNBjoL/lg0XtgPvhAMrG25MOzL7tt8hFAIuNKYnzo7P
5JbCD+rlroK5gGnAW+swS4RxuD4PRt3oxfPnxRm4f9aoBKYIP8vOtnocL0xZh9FC8sgLwIxIeBFY
+cQKysHxCK0ySlbHULoTjOvD9aDb+cFPl6cf3r7dgwNq0YKTsHyRj9QUyGH589YF24Orm+dRf1pp
+rQkbpBqVhHkSXHlZC5rZwg0Vg541UJFzaFZql7h/ynOoG/ytMAWIr/rZMasY8XKvzwfvegC+1Cu
6kenCUH8EnX0FwnsbnWy8XG2YUkdHsZL0mmRqax068tyKCaLVfTLUiOoelRGNeeylJp1KCsCH/uo
g0rzjutGbflwYRrd1eTxC2N9ty5qQWGsBI9UDr8gSw/OpRUWZOnFIyebX6R94UBlFhap7j+tHjuZ
QyXr+4rg/suV3Fc3F5GXO1S2usNYsdUDuc6I3Myhkg8ZYWzJXOmSMfaszmcZM9rwy+hY0vtkLok1
mjypDHs3/WGf+AEMrd6/7qEYqGCUJqO7u9k4i7qTPjI9CuM2y3Hn4WaWb6PNOB+SD73pjNB+37mb
IRfKwC59/zWCAgDL0U+JrZ7iUcmfKOoA+sbBf8YdHN67L6UCTJlOBv0jyBqXW/XSKwaXUip2uBQ8
nnBu3Myq0wZvh5jvUkkYf2FFW5r/xoMrquaPJobn5lU+V0u8lQ4bnScdc0bOJRNnzJwnSQ58qqWo
YU3wHOgF8W7SuLc5mCtUvi8mg0ipkAoy9aquGgwvwQh7OryYQ8l0w4WIt3wqzmaYBljKYiawVa9O
3l2+2f/tFJ1qSblFWDqDDjqftpDAqgRP0G8Gh/l/+sdUWn8TAQA=
'
#
# ---------------- Menu ----------------
if [ -z "$MODE" ]; then
    echo "Zabbix patch management - $(uname -n)"
    echo "  1) monitor - install / update the checker for Zabbix (cron, patchbix.conf incl. AUTO_UPDATE)"
    echo "  2) check   - run the update check now"
    echo "  3) update  - install updates (only in the maintenance window)"
    echo "  4) force   - install updates now (also outside the maintenance window)"
    ask "Choose" 1
    MODE=$REPLY
fi
case "$MODE" in
    1|monitor) monitor ;;
    2|check)   run_check ;;
    3|update)  update 0 ;;
    4|force)   update 1 ;;
    *) echo "Unknown choice: $MODE" >&2; exit 1 ;;
esac
)
