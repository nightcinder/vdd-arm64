# MttVDD HDR for Windows 11 ARM64

The [ARM64 workflow](https://github.com/nightcinder/vdd-arm64/actions/workflows/arm64.yml) builds Release for ARM64 from [upstream commit `d7244969b2aa8bb38e76d79505eda217996cefea`](https://github.com/VirtualDrivers/Virtual-Display-Driver/commit/d7244969b2aa8bb38e76d79505eda217996cefea). Download `MttVDD-HDR-ARM64` from a successful run and extract it.

On Windows 11 ARM64 with test signing enabled, open PowerShell as Administrator in the extracted folder:

```powershell
certutil.exe -addstore Root .\MttVDD-Test.cer
certutil.exe -addstore TrustedPublisher .\MttVDD-Test.cer
pnputil.exe /add-driver .\MttVDD.inf /install
```

Alternatively, use `certlm.msc` to import the certificate into the **Local Computer** stores **Trusted Root Certification Authorities** and **Trusted Publishers**. Each workflow run generates its own certificate.

For the upstream sample monitor settings, copy the included XML before creating the device:

```powershell
New-Item -ItemType Directory -Force C:\VirtualDisplayDriver | Out-Null
Copy-Item .\vdd_settings.xml C:\VirtualDisplayDriver
```

Use the ARM64 [DevGen tool from the WDK](https://learn.microsoft.com/windows-hardware/drivers/devtest/devgen-command-syntax) to create the persistent root device once. Run these commands with `devgen.exe` on your PATH or use its full path.

```powershell
devgen.exe /add /bus ROOT /hardwareid 'Root\MttVDD'
pnputil.exe /scan-devices
pnputil.exe /enum-devices /deviceids /class Display
```

If you already have an ARM64 DevCon, `devcon.exe install .\MttVDD.inf 'Root\MttVDD'` can create the device and bind the package in one command.

See the [upstream project](https://github.com/VirtualDrivers/Virtual-Display-Driver) for configuration and source information.

## Installed on selenia (2026-12-01)

The driver is installed on `selenia` (Windows 11 ARM64, Snapdragon, test signing enabled) as a root-enumerated `MttVDD` device, built from this fork's ARM64 workflow at upstream commit [`d7244969b2aa8bb38e76d79505eda217996cefea`](https://github.com/VirtualDrivers/Virtual-Display-Driver/commit/d7244969b2aa8bb38e76d79505eda217996cefea) (see the install steps above).

Settings live in `C:\VirtualDisplayDriver\vdd_settings.xml`.

### The virtual monitor is always present

Known behaviour: the virtual monitor stays present whether or not the glasses are connected. This is not a settings problem, it is how the driver loads its configuration.

`vdd_settings.xml` is parsed in `Virtual Display Driver (HDR)/MttVDD/Driver.cpp` and a monitor count of zero is clamped to one (`<count>` is read at line 2600, the clamp is lines 2601-2604 at the pinned commit):

```cpp
if (monitorcount == 0) {
    monitorcount = 1;
    vddlog("i", "Loading singular monitor (Monitor Count is not valid)");
}
```

That value is assigned to `numVirtualDisplays` (line 2686) and reported to Windows as `AdapterCaps.MaxMonitorsSupported` (line 3711). The adapter therefore always exposes at least one display. Editing the XML cannot remove it, and any edit only takes effect when the driver restarts.

### Workaround: enable the device only while the glasses are attached

`scripts/vdd-toggle.ps1` enables the `MttVDD` root device while the URXR glasses are attached and disables it otherwise. `-Sync` does the work; `-InstallTask` registers a scheduled task (`MttVDD toggle`) that runs it at start-up and every 5 minutes as `SYSTEM`.

```powershell
.\scripts\vdd-toggle.ps1 -Status      # glasses present? device state? configured monitor count?
.\scripts\vdd-toggle.ps1 -Sync -DryRun   # show the pnputil commands without running them
.\scripts\vdd-toggle.ps1 -Sync
```

**The script has not been run on `selenia`** - the machine was unreachable when it was written, so it is unverified there. First use should be interactive, with `-DryRun`. Disabling a display adapter mid-session can rearrange windows.

### Proper fix (not implemented)

The long-term fix is to let the monitor count be zero and to create and destroy monitors on demand through a control interface, instead of wiring the count into `MaxMonitorsSupported` at adapter start. The vendor's `XRMultiMonitorVDD` fork does exactly this: a control interface with GUID `{599132a6-f9e8-4fed-a9de-72bda277b644}`, settings under `SOFTWARE\XRMultiMonitor\VirtualDisplayDriver`, and monitors named `XRMonitor-%02u`. With that, no monitor exists until one is requested, and the device never has to be disabled.
