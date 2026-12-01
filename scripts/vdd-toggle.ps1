<#
.SYNOPSIS
    Enable or disable the MttVDD virtual display adapter to match the URXR glasses.

.DESCRIPTION
    MttVDD always exposes at least one virtual monitor, whether or not the glasses
    are connected. Driver.cpp parses <monitors><count> from vdd_settings.xml and
    clamps a count of zero to one, assigns that to numVirtualDisplays and reports
    it as AdapterCaps.MaxMonitorsSupported. So the adapter always has a display,
    and editing the XML cannot remove it.

    The workaround is to keep the adapter disabled and enable it only while the
    URXR glasses are attached. This script does that:

      -Status       Show glasses presence, MttVDD device state and monitor count.
      -Sync         Enable the device when the glasses are attached, otherwise
                    disable it. Idempotent.
      -DryRun       With -Sync, print the commands instead of running them.
      -InstallTask  Register the "MttVDD toggle" scheduled task: run -Sync at
                    start-up and every 5 minutes, as SYSTEM, highest privileges.
      -RemoveTask   Remove those scheduled tasks.

    CAVEAT: disabling a display adapter mid-session can rearrange windows, and can
    move or hide windows that were on the virtual monitor.

    CAVEAT: this script has NOT been run on selenia. It is unverified there. Run it
    interactively first, with -DryRun, and check the output before letting a
    scheduled task run it.

    Needs Windows 10/11 and Administrator for -Sync, -InstallTask and -RemoveTask.
    PowerShell 5.1 compatible, no external modules (uses pnputil.exe and
    schtasks.exe).

.PARAMETER Status
    Print current state. This is the default when no other switch is given.

.PARAMETER Sync
    Enable the MttVDD root device if the glasses are present, disable it if not.

.PARAMETER DryRun
    With -Sync: print the pnputil commands instead of running them.

.PARAMETER InstallTask
    Register scheduled tasks that run -Sync at start-up and every 5 minutes.

.PARAMETER RemoveTask
    Delete those scheduled tasks.

.EXAMPLE
    .\vdd-toggle.ps1 -Status

.EXAMPLE
    .\vdd-toggle.ps1 -Sync -DryRun

.EXAMPLE
    .\vdd-toggle.ps1 -InstallTask
#>

[CmdletBinding()]
param(
    [switch]$Status,
    [switch]$Sync,
    [switch]$DryRun,
    [switch]$InstallTask,
    [switch]$RemoveTask
)

$ErrorActionPreference = 'Stop'

$TaskName      = 'MttVDD toggle'
$LogonTaskName = 'MttVDD toggle at logon'
$SettingsPath  = 'C:\VirtualDisplayDriver\vdd_settings.xml'
$DeviceIdRoot  = 'ROOT\MTTVDD'

# USB IDs seen on the URXR glasses. -match is case-insensitive.
$GlassesVidPid = @('VID_371A&PID_0101', 'VID_2207&PID_0006')

function Test-IsWindows {
    return ($env:OS -eq 'Windows_NT')
}

function Test-IsAdministrator {
    $identity  = [Security.Principal.WindowsIdentity]::GetCurrent()
    $principal = New-Object Security.Principal.WindowsPrincipal($identity)
    return $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}

function Assert-Windows {
    if (-not (Test-IsWindows)) {
        Write-Error 'This script only runs on Windows.'
        exit 1
    }
}

function Assert-Administrator {
    if (-not (Test-IsAdministrator)) {
        Write-Error 'This action needs an elevated PowerShell (Run as Administrator).'
        exit 1
    }
}

function Get-GlassesDevice {
    # Present PnP devices whose instance ID carries one of the URXR USB IDs.
    try {
        $present = @(Get-PnpDevice -PresentOnly -ErrorAction Stop)
    }
    catch {
        Write-Error "Get-PnpDevice failed: $($_.Exception.Message)"
        exit 1
    }

    $found = @($present | Where-Object {
        $instanceId = $_.InstanceId
        $isGlasses  = $false
        foreach ($pattern in $GlassesVidPid) {
            if ($instanceId -match [regex]::Escape($pattern)) { $isGlasses = $true; break }
        }
        $isGlasses
    })

    return $found
}

function Get-MttVddDevice {
    # The root-enumerated device created by devgen, e.g. ROOT\MTTVDD\0001.
    try {
        $all = @(Get-PnpDevice -ErrorAction Stop)
    }
    catch {
        Write-Error "Get-PnpDevice failed: $($_.Exception.Message)"
        exit 1
    }

    $found = @($all | Where-Object {
        $_.InstanceId -like "$DeviceIdRoot*"
    })

    return $found
}

function Get-MonitorCount {
    param([string]$Path)

    if (-not (Test-Path -LiteralPath $Path)) {
        return $null
    }

    try {
        [xml]$xml = Get-Content -LiteralPath $Path -Raw -ErrorAction Stop
    }
    catch {
        return "unreadable ($($_.Exception.Message))"
    }

    $node = $xml.SelectSingleNode('/vdd_settings/monitors/count')
    if ($null -eq $node) {
        return $null
    }

    return $node.InnerText.Trim()
}

function Get-DeviceEnabledState {
    param($Device)

    # A disabled PnP device reports Status 'Error' with problem code 22
    # (CM_PROB_DISABLED). Anything else we treat as enabled.
    if ($Device.Status -eq 'OK') { return $true }
    return $false
}

function Invoke-PnputilDeviceAction {
    param(
        [ValidateSet('enable', 'disable')]
        [string]$Verb,
        [string]$InstanceId,
        [switch]$DryRunMode
    )

    $display = 'pnputil.exe /{0}-device "{1}"' -f $Verb, $InstanceId

    if ($DryRunMode) {
        Write-Host "[dry-run] $display"
        return
    }

    $output = & pnputil.exe "/$Verb-device" $InstanceId 2>&1
    $exit   = $LASTEXITCODE

    if ($exit -ne 0) {
        $text = ($output | Out-String).Trim()
        Write-Error "Command failed with exit code ${exit}: $display`n$text"
        exit 1
    }

    Write-Host "OK: $display"
    if ($output) {
        ($output | Out-String).Trim() -split "`r?`n" | ForEach-Object {
            if ($_ -ne '') { Write-Host "    $_" }
        }
    }
}

function Show-Status {
    Assert-Windows

    Write-Host 'MttVDD state'
    Write-Host '------------'

    # Glasses
    $glasses = @(Get-GlassesDevice)
    if ($glasses.Count -gt 0) {
        Write-Host ("Glasses (URXR):     present ({0} device(s))" -f $glasses.Count)
        foreach ($g in $glasses) {
            Write-Host ("                    {0}  [{1}]" -f $g.InstanceId, $g.Status)
        }
    }
    else {
        Write-Host 'Glasses (URXR):     not present'
    }

    # Root device
    $devices = @(Get-MttVddDevice)
    if ($devices.Count -eq 0) {
        Write-Host "MttVDD root device: NOT FOUND (expected $DeviceIdRoot*)"
    }
    elseif ($devices.Count -eq 1) {
        $enabled = Get-DeviceEnabledState $devices[0]
        $state   = if ($enabled) { 'enabled' } else { 'disabled' }
        Write-Host ("MttVDD root device: {0}  Status={1}  Problem={2}  ({3})" -f `
            $devices[0].InstanceId, $devices[0].Status, $devices[0].Problem, $state)
    }
    else {
        Write-Host ("MttVDD root device: {0} devices found" -f $devices.Count)
        foreach ($d in $devices) {
            Write-Host ("                    {0}  Status={1}  Problem={2}" -f `
                $d.InstanceId, $d.Status, $d.Problem)
        }
    }

    # Monitor count from settings
    $count = Get-MonitorCount -Path $SettingsPath
    if ($null -eq $count) {
        Write-Host ("Monitor count:      not found in {0}" -f $SettingsPath)
    }
    else {
        Write-Host ("Monitor count:      {0}  ({1})" -f $count, $SettingsPath)
    }
}

function Invoke-Sync {
    param([switch]$DryRunMode)

    Assert-Windows
    if (-not $DryRunMode) { Assert-Administrator }

    $glasses = @(Get-GlassesDevice)
    $devices = @(Get-MttVddDevice)

    if ($devices.Count -eq 0) {
        Write-Error "No PnP device matching $DeviceIdRoot* was found. Create it first (see README, devgen.exe)."
        exit 1
    }

    $wantEnabled = ($glasses.Count -gt 0)
    if ($wantEnabled) {
        Write-Host 'Glasses present: enabling MttVDD.'
    }
    else {
        Write-Host 'Glasses absent: disabling MttVDD.'
    }

    $changed = 0
    foreach ($device in $devices) {
        $isEnabled = Get-DeviceEnabledState $device

        if ($isEnabled -eq $wantEnabled) {
            Write-Host ("{0} is already {1}, nothing to do." -f $device.InstanceId,
                $(if ($isEnabled) { 'enabled' } else { 'disabled' }))
            continue
        }

        if ($wantEnabled) {
            Invoke-PnputilDeviceAction -Verb 'enable' -InstanceId $device.InstanceId -DryRunMode:$DryRunMode
        }
        else {
            Write-Host 'NOTE: a display adapter may rearrange windows when disabled.' -ForegroundColor Yellow
            Invoke-PnputilDeviceAction -Verb 'disable' -InstanceId $device.InstanceId -DryRunMode:$DryRunMode
        }
        $changed++
    }

    if ($DryRunMode) {
        Write-Host ("[dry-run] {0} device action(s) would have run." -f $changed)
    }
    else {
        Write-Host ("Done. {0} device action(s) performed." -f $changed)
    }
}

function Invoke-SchTasks {
    param(
        [ValidateSet('create', 'delete')]
        [string]$Verb,
        [string[]]$Arguments,
        [string]$Name
    )

    $output = & schtasks.exe @Arguments 2>&1
    $exit   = $LASTEXITCODE

    if ($exit -ne 0) {
        $text = ($output | Out-String).Trim()
        Write-Error ("schtasks.exe {0} /TN `"{1}`" failed with exit code {2}`n{3}" -f `
            $Verb, $Name, $exit, $text)
        exit 1
    }

    if ($output) {
        ($output | Out-String).Trim() -split "`r?`n" | ForEach-Object {
            if ($_ -ne '') { Write-Host "    $_" }
        }
    }
}

function Install-Tasks {
    Assert-Windows
    Assert-Administrator

    $scriptPath = $PSCommandPath
    if (-not $scriptPath) {
        Write-Error 'Could not determine the path of this script; pass an absolute path when running it.'
        exit 1
    }

    $action = 'powershell.exe -NoProfile -ExecutionPolicy Bypass -File "{0}" -Sync' -f $scriptPath

    Write-Host "Registering '$TaskName' (every 5 minutes)..."
    Invoke-SchTasks -Verb 'create' -Name $TaskName -Arguments @(
        '/Create', '/TN', $TaskName, '/SC', 'MINUTE', '/MO', '5',
        '/RU', 'SYSTEM', '/RL', 'HIGHEST', '/TR', $action, '/F'
    )

    Write-Host "Registering '$LogonTaskName' (at start-up)..."
    Invoke-SchTasks -Verb 'create' -Name $LogonTaskName -Arguments @(
        '/Create', '/TN', $LogonTaskName, '/SC', 'ONLOGON',
        '/RU', 'SYSTEM', '/RL', 'HIGHEST', '/TR', $action, '/F'
    )

    Write-Host 'Scheduled tasks registered.'
    Write-Host ("Action: {0}" -f $action)
}

function Remove-Tasks {
    Assert-Windows
    Assert-Administrator

    foreach ($name in @($TaskName, $LogonTaskName)) {
        # /F also suppresses the confirmation prompt. A missing task is not an
        # error worth stopping for.
        $output = & schtasks.exe /Delete /TN $name /F 2>&1
        $exit   = $LASTEXITCODE

        if ($exit -eq 0) {
            Write-Host ("Removed '{0}'." -f $name)
        }
        else {
            Write-Host ("Could not remove '{0}' (exit {1}): {2}" -f `
                $name, $exit, (($output | Out-String).Trim())) -ForegroundColor Yellow
        }
    }
}

#--- main ---------------------------------------------------------------

if ($InstallTask -and $RemoveTask) {
    Write-Error '-InstallTask and -RemoveTask cannot be combined.'
    exit 1
}

if ($DryRun -and -not $Sync) {
    Write-Error '-DryRun only applies to -Sync.'
    exit 1
}

if ($Sync -and ($InstallTask -or $RemoveTask)) {
    Write-Error '-Sync cannot be combined with -InstallTask or -RemoveTask.'
    exit 1
}

if ($InstallTask) {
    Install-Tasks
    exit 0
}

if ($RemoveTask) {
    Remove-Tasks
    exit 0
}

if ($Sync) {
    Invoke-Sync -DryRunMode:$DryRun
    exit 0
}

Show-Status
exit 0
