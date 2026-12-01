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
