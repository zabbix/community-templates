# patchbix-setup-windows.ps1 - Zabbix patch management on a Windows server without Ansible: setup, check, updates
#
# Paste the whole file into PowerShell as administrator, or run it as a file:
#   powershell.exe -NoProfile -ExecutionPolicy Bypass -File patchbix-setup-windows.ps1
# A menu asks what to do (or set $env:PATCHBIX_MODE = 'update' before):
#   1 monitor  = like ansible/check-windows.yml: checker patchbix-windows.ps1, scheduled tasks (check every
#                12 h and after a reboot, automatic update every 15 min), patch settings <Zabbix agent folder>\patchbix.conf,
#                UserParameter patch.config (host macros {$PATCH.CONF.*}), first check. Running it again updates an installed server and keeps the settings.
#   2 check    = run the update check now (pending updates -> Zabbix) and show the patch settings
#   3 update   = install updates now (security, critical, rollups, definitions,
#                updates) in the maintenance window, without EXCLUDE, reboot when needed and REBOOT="true", result to Zabbix
#   4 force    = like 3, also outside the maintenance window
#
# AUTO_UPDATE="false" in patchbix.conf (default) = the checker only checks; "true" = it installs the
# updates itself in the maintenance window (once per window, like 3).
#
# The checker patchbix-windows.ps1 is embedded (no internet needed); a copy in %TEMP% or C:\Temp wins.
# Requires the Zabbix agent 2 (zabbix_sender.exe). Docs: README.md (https://github.com/DuprTECH/PatchBix-Zabbix-Patch-Management-Windows-Linux)
#
# Author : Dusan Priechodsky
# Source : https://github.com/DuprTECH/PatchBix-Zabbix-Patch-Management-Windows-Linux
# Contact: info@duprtech.sk
# License: MIT
& {
$Mode          = "$env:PATCHBIX_MODE"     # monitor | check | update | force, empty = menu
$IntervalHours = 12
$TaskName      = 'PatchBix check'
$AutoTaskName  = 'PatchBix auto update'
#
function Ask([string]$Question, [string]$Default) {
    $a = Read-Host "$Question [$Default]"
    if ([string]::IsNullOrWhiteSpace($a)) { $Default } else { $a.Trim() }
}
#
$admin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
if (-not $admin) { Write-Warning 'Run PowerShell as administrator.'; return }
$AgentDir = @('C:\Program Files\Zabbix Agent 2', 'C:\Program Files\Zabbix Agent') |
    Where-Object { Test-Path (Join-Path $_ 'zabbix_sender.exe') } | Select-Object -First 1
if (-not $AgentDir) { Write-Warning 'zabbix_sender.exe not found - install the Zabbix agent 2 first.'; return }
$ZSender   = Join-Path $AgentDir 'zabbix_sender.exe'
$AgentConf = (Get-ChildItem $AgentDir -Filter 'zabbix_agent*.conf' | Select-Object -First 1).FullName
$Check     = Join-Path $AgentDir 'scripts\patchbix-windows.ps1'
$PatchConf = Join-Path $AgentDir 'patchbix.conf'
#
# ---------------- Checker ----------------
# The checker is embedded before the menu (no internet needed); a newer copy in %TEMP% or C:\Temp is used instead
function Get-Check {
    New-Item -ItemType Directory -Force (Split-Path $Check) | Out-Null
    $tmp   = "$Check.new"
    $local = @("$env:TEMP\patchbix-windows.ps1", 'C:\Temp\patchbix-windows.ps1') | Where-Object { Test-Path $_ } | Select-Object -First 1
    $src   = if ($local) { $local } else { 'embedded' }
    try {
        if ($local) { Copy-Item $local $tmp -Force }
        else {
            # gzip + base64 -> original bytes
            $in  = New-Object IO.MemoryStream(, [Convert]::FromBase64String(($CheckB64 -replace '\s', '')))
            $gz  = New-Object IO.Compression.GZipStream($in, [IO.Compression.CompressionMode]::Decompress)
            $out = New-Object IO.MemoryStream
            $gz.CopyTo($out); $gz.Close()
            [IO.File]::WriteAllBytes($tmp, $out.ToArray())
        }
    } catch {}
    if (-not ((Test-Path $tmp) -and (Select-String -Path $tmp -Pattern 'AutoUpdate' -Quiet))) {
        Remove-Item $tmp -ErrorAction SilentlyContinue
        Write-Warning "The checker ($src) is damaged or old - copy patchbix-windows.ps1 to $env:TEMP and run again."
        return $false
    }
    Move-Item $tmp $Check -Force
    Write-Host "Checker: $Check ($src)"
    return $true
}
function Test-Checker { (Test-Path $Check) -and (Select-String -Path $Check -Pattern 'AutoUpdate' -Quiet) }
function Invoke-Check([string[]]$Extra) {
    $a = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', $Check, '-SenderPath', $ZSender, '-ConfigPath', $AgentConf, '-PatchConfig', $PatchConf) + $Extra
    & powershell.exe @a
}
function Get-PatchSettings {
    if (-not (Test-Checker)) { return $null }
    try { ((Invoke-Check '-ShowConfig') -join '') | ConvertFrom-Json } catch { $null }
}
function Show-PatchSettings($c) {
    $win  = if ($c.maintenance_window) { $c.maintenance_window } else { '- (any time)' }
    $open = if ($c.maintenance_active) { ' - open now' } else { '' }
    $next = if ($c.maintenance_next) { [DateTimeOffset]::FromUnixTimeSeconds([long]$c.maintenance_next).LocalDateTime.ToString('yyyy-MM-dd HH:mm') } else { '-' }
    $excl = if (@($c.exclude).Count -gt 0) { @($c.exclude) -join ', ' } else { '-' }
    Write-Host "Maintenance window: $win$open"
    if ($c.maintenance_error) { Write-Host "  ERROR: $($c.maintenance_error)" }
    Write-Host "Next window:        $next"
    Write-Host "Auto update:        $($c.auto_update)"
    Write-Host "Excluded:           $excl"
    Write-Host "Reboot allowed:     $($c.reboot_allowed)"
}
function Invoke-CheckNow {
    if (-not (Test-Checker)) { Write-Warning 'The checker is not installed (or old) - choose 1 (monitor) first.'; return }
    Write-Host '=== Patch settings'
    $c = Get-PatchSettings
    if ($c) { Show-PatchSettings $c }
    Write-Host '=== Update check (sends to Zabbix, the update search can take a few minutes)'
    Invoke-Check | Out-Host
}
#
# ---------------- 1. Monitor: checker, scheduled tasks, patch settings ----------------
function Install-Monitor {
    Write-Host '=== Update checker for Zabbix'
    if (-not (Get-Check)) { return $false }
    # A run of the checker moves the settings of an older version (zbx-patch.conf) to the PatchBix names
    Invoke-Check '-ShowConfig' | Out-Null
    $principal = New-ScheduledTaskPrincipal -UserId 'SYSTEM' -LogonType ServiceAccount -RunLevel Highest
    $arg = "-NoProfile -ExecutionPolicy Bypass -File `"$Check`" -SenderPath `"$ZSender`" -ConfigPath `"$AgentConf`""
    # Check every IntervalHours (shifted by a per-host offset of -30..+30 min) and 5 min after a reboot
    $hash = 0; foreach ($ch in $env:COMPUTERNAME.ToCharArray()) { $hash = ($hash * 31 + [int]$ch) % 1000003 }
    $offset   = ($hash % 61) - 30
    $times    = foreach ($h in (0..23 | Where-Object { $_ % $IntervalHours -eq 0 })) { (Get-Date).Date.AddHours($h).AddMinutes($offset) }
    $triggers = @($times | ForEach-Object { New-ScheduledTaskTrigger -Daily -At $_ })
    $boot = New-ScheduledTaskTrigger -AtStartup; $boot.Delay = 'PT5M'; $triggers += $boot
    Register-ScheduledTask -TaskName $TaskName -Force -Principal $principal -Trigger $triggers `
        -Action (New-ScheduledTaskAction -Execute 'powershell.exe' -Argument $arg) `
        -Settings (New-ScheduledTaskSettingsSet -StartWhenAvailable -MultipleInstances IgnoreNew -ExecutionTimeLimit (New-TimeSpan -Hours 1)) | Out-Null
    Write-Host ("Scheduled task '{0}': {1} and after a reboot" -f $TaskName, (($times | ForEach-Object { $_.ToString('HH:mm') }) -join ', '))
    # Automatic update every 15 min: installs only with AUTO_UPDATE="true", in the maintenance window, once per window
    $every15 = New-ScheduledTaskTrigger -Daily -At '00:00'
    $every15.Repetition = (New-ScheduledTaskTrigger -Once -At '00:00' -RepetitionInterval (New-TimeSpan -Minutes 15) -RepetitionDuration (New-TimeSpan -Hours 24)).Repetition
    Register-ScheduledTask -TaskName $AutoTaskName -Force -Principal $principal -Trigger $every15 `
        -Action (New-ScheduledTaskAction -Execute 'powershell.exe' -Argument "$arg -AutoUpdate") `
        -Settings (New-ScheduledTaskSettingsSet -StartWhenAvailable -MultipleInstances IgnoreNew -ExecutionTimeLimit (New-TimeSpan -Hours 4)) | Out-Null
    Write-Host "Scheduled task '$AutoTaskName': every 15 min (installs updates only with AUTO_UPDATE=`"true`")"
    Unregister-ScheduledTask -TaskName 'Zabbix patch check after reboot' -Confirm:$false -ErrorAction SilentlyContinue
    # Patch settings: only the values that are set are written, the others stay commented out
    # (nothing set = check only: no automatic updates, the defaults apply); the values already in
    # the file are kept, the file is written every time, so new comments / settings are added
    $unset = '(not set)'
    $cur = @{}
    if (Test-Path $PatchConf) {
        foreach ($l in Get-Content $PatchConf) { if ($l -match '^\s*([A-Z_]+)\s*=\s*"?([^"#]*)"?') { $cur[$Matches[1]] = $Matches[2].Trim() } }
    }
    $win  = if ($cur.ContainsKey('MAINTENANCE_WINDOW') -and $cur['MAINTENANCE_WINDOW']) { $cur['MAINTENANCE_WINDOW'] } else { $unset }
    $ex   = if ($cur.ContainsKey('EXCLUDE') -and $cur['EXCLUDE']) { $cur['EXCLUDE'] } else { $unset }
    $rb   = if ($cur.ContainsKey('REBOOT')) { $cur['REBOOT'] } else { $unset }
    $auto = if ($cur.ContainsKey('AUTO_UPDATE')) { $cur['AUTO_UPDATE'] } else { $unset }
    $keep = 'n'
    if (Test-Path $PatchConf) {
        Write-Host "Patch settings ${PatchConf}:"
        Write-Host "  MAINTENANCE_WINDOW: $win`n  AUTO_UPDATE:        $auto`n  EXCLUDE:            $ex`n  REBOOT:             $rb"
        $keep = Ask 'Keep them? (y/n)' 'y'
    }
    if ($keep -notmatch '^[Yy]') {
        Write-Host 'Enter = keep the shown value, - = not set (commented out). Automatic updates need a window and AUTO_UPDATE=true.'
        Write-Host "Maintenance window = when and which updates are installed automatically: '[<types>] <day> <HH:MM>-<HH:MM>',"
        Write-Host '  several separated by commas. Types: * = all (also without types), crit = critical (Critical Updates or'
        Write-Host '  MSRC severity Critical), sec = security, def = definitions; several joined with +. Day: 1-7 = Monday-Sunday'
        Write-Host '  (or Mon..Sun), 1-5 or Mon-Fri, Tue+Thu = Tuesday and Thursday, * = every day, 2.3 = 2nd Wednesday. Examples: * 3 03:00-05:00 = everything on Wednesday,'
        Write-Host '  crit+sec * 02:00-03:00 = critical and security updates every night, all Tue+Thu 03:00-05:00'
        $win  = Ask 'Maintenance window' $win
        $auto = Ask 'Automatic updates in the window (true/false, not set = false)' $auto
        $ex   = Ask 'Excluded updates, comma separated: KB number or a part of the title' $ex
        $rb   = Ask 'Reboot after updates when needed (true/false)' $rb
    }
    # KEY="value" when set, otherwise the commented example
    function Setting([string]$Key, [string]$Value, [string]$Example) {
        if ($Value -in $unset, '-', '') { "#$Key=`"$Example`"" } else { "$Key=`"$Value`"" }
    }
    @"
# patchbix.conf - patch management settings of this host
# Read by the checker patchbix-windows.ps1 (sent to Zabbix, template 'PatchBix - Patch management all OS')
# and by patchbix-setup-windows.ps1 (update). Written by patchbix-setup-windows.ps1 -
# you can edit it, the values are kept when the setup runs again.
# A setting that is commented out is not set: the default applies (nothing set = check only).
# The Zabbix host macros {`$PATCH.CONF.*} win over this file (patchbix-from-zbx-host-macro.cache).
#
# Maintenance window - when and which updates the checker installs itself (with AUTO_UPDATE="true").
#   "[<types>] <day> <HH:MM>-<HH:MM>", several separated by commas, local time of the host
#   types: * = all updates (also without types), crit = critical (classification Critical Updates or MSRC
#          severity Critical), sec = security, def = definitions; several joined with +, for example crit+sec
#   day: 1-7 = Monday-Sunday (or Mon..Sun), a range 1-5, * = every day, 2.3 = 2nd Wednesday of the month
#   an end lower than the start = the window ends the next day (6 22:00-04:00)
#   MAINTENANCE_WINDOW="* 3 03:00-05:00"                         = all updates every Wednesday 03:00-05:00
#   MAINTENANCE_WINDOW="crit+sec * 02:00-03:00, * 6 03:00-06:00"  = critical + security every night, all on Saturday
$(Setting 'MAINTENANCE_WINDOW' $win '* 3 03:00-05:00')
#
# Automatic updates: true = the checker installs the update types of the window itself in it (task "Zabbix
# patch auto update" every 15 min, once per window, log C:\ProgramData\patchbix\update.log); false = check
# only (default) - the windows can be set first and the automatic updates turned on later
$(Setting 'AUTO_UPDATE' $auto 'true')
#
# Updates that are not installed, separated by commas: KB number or a part of the title (default: none)
$(Setting 'EXCLUDE' $ex 'KB5034441, Preview')
#
# Reboot after updates when needed: true / false (false = the reboot is only reported to Zabbix; default: true)
$(Setting 'REBOOT' $rb 'false')
"@ | Set-Content -Path $PatchConf -Encoding ASCII
    Write-Host "Saved $PatchConf"
    # Settings from Zabbix: UserParameter patch.config (host macros {$PATCH.CONF.*} -> patchbix-from-zbx-host-macro.cache),
    # the agent is restarted only when its config changed (undone when it doesn't start)
    Write-Host '=== Zabbix agent: UserParameter patch.config (settings from the host macros)'
    Invoke-Check '-InstallAgentConfig' | Out-Host
    Invoke-CheckNow
    return $true
}
#
# ---------------- 3. / 4. Install updates now (the checker does it: -Update [-Force]) ----------------
function Install-UpdatesNow([bool]$Force) {
    if (-not (Test-Checker)) {
        Write-Host 'The update checker is not installed (or old) - installing it first.'
        if (-not (Install-Monitor)) { return }
    }
    Write-Host '=== Patch settings'
    $c = Get-PatchSettings
    if ($c) { Show-PatchSettings $c }
    if ($Force) { Invoke-Check '-Update', '-Force' | Out-Host } else { Invoke-Check '-Update' | Out-Host }
}
#
# Embedded check script: patchbix-windows.ps1 from DuprTECH/PatchBix-Zabbix-Patch-Management-Windows-Linux edba3bc (embed-check.sh)
$CheckB64 = @'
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
YpHu9hZ2N1SrKEiU/ardsukqtcCVaVPCzj6CXzq6uDi7oMKE9BI7qVnTS6oLzE0CP2FbrMrqrMZe
sUf2QqYOVMgAiBjyK/S/yvdIYWNFMcg8ve4RFcJnll3J7okM1tjTMBvHmCtUgf9QB+xDSMocGXyu
lePAJaWm7H9g9V0w9z0eq3zVOERmcTqdXe/1GyZEjksHx3KeaWTTdEEjm2SOaYeaKRMwkJs4WmHI
o6qAK+EAjbr3aRqG7s4CP5LZJAIqwClA+otOOI8Ba81n8it02bnBDQDeqyWEAB+yoSBJIYhHMZj8
8/5AOjjqexb6o7qPLXun0hXrykh38W9EilVmtjbXa6BAtvhD3a0nkgkO5oXEygLAimzv0VXYq9wP
q5EsvqM7JebeIbvURQAxWVosMB9gIsuO/jU8Of90JC0ICpc4mQmI7+JeMOc0gkhCNDtH95CUo/c+
j+aB98DePSx5Ajnie5zNTFy1a9xl0oKjT8/GR/LiHOLpDDg/YIerBBgBZie8WeQn32THZCSvCQds
lqbLZLC9fQOhbjUB1i+2D1fLeHx08GFbX4MrnXLot3OS3YU7KtVxqLyX9/VRmIJBYsI4jd76cFIq
8CZRJiufgGEhNqZOjseVF28qmMstLJq6ApUAtb6u5dddMLrPqnlwZUh58kUpvbxUb39ZuwerNooH
5ldhP3Ugyb5Nulg+0bz1whPL8/qWiipoYx48H0waNz9yvtfU+yHf8GbXteeucUpgjGuIAhh9TF6w
liZknlUazBOw0gSVBCXQhSyxNCdTytIhhaRsIzs3YrruU8o05g7TrlRq0nr32S8idQ4xPai8YPp9
Cdl0fnshb2Q3XaWDX/jtN/fkxD08vHLDa2a5IcaPMAs56DizxhJ2vpmjh4NUJo0ynGROVtWHCKVS
G9G/Gq19Vm/vuK222+rWEV1VNpTuIo4PoS6ew2krjlDyVyt2pXZQWJrAiW+/y6Ajdrxpq9NrOl6z
NXG6ra7v8J3W1GnvdHz40ep0Jl0MSlVd9cu7oGpzylvtZst3up1O0+lOed/pc7HnTPq7u93dzmSn
223RPt03UPtEc7e/t9PuO55o9p1ut7PrTMRu12l393qTfrc97XYmtC/vJaidO32vN2nyjuO3+I7T
7fU6DhfdPQeQ6PDdfhv+31cQ8/cqam+7P/H6/aZwmr29ttP1JlOnP93rOd7u3qS1u9dq+b0p7S08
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
YXgtdz2Bj22L5BjY+KsckdkB+f8BWK4JnaABAQA=
'@
#
# ---------------- Menu ----------------
if (-not $Mode) {
    Write-Host "Zabbix patch management - $env:COMPUTERNAME"
    Write-Host '  1) monitor - install / update the checker for Zabbix (scheduled tasks, patchbix.conf incl. AUTO_UPDATE)'
    Write-Host '  2) check   - run the update check now'
    Write-Host '  3) update  - install updates (only in the maintenance window)'
    Write-Host '  4) force   - install updates now (also outside the maintenance window)'
    $Mode = Ask 'Choose' '1'
}
switch -Regex ($Mode) {
    '^(1|monitor)$' { [void](Install-Monitor) }
    '^(2|check)$'   { Invoke-CheckNow }
    '^(3|update)$'  { Install-UpdatesNow $false }
    '^(4|force)$'   { Install-UpdatesNow $true }
    default         { Write-Warning "Unknown choice: $Mode" }
}
}
