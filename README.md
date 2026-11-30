# Fix Windows RDP port 3389 when UMBus is disabled

[简体中文](README.zh-CN.md)

On an affected Windows 11 Pro PC, Remote Desktop Services (`TermService`) was running, but `rdp-tcp` was missing and TCP 3389 had no listener. The **UMBus Root Bus Enumerator** showed Device Manager Code 22 (disabled). `pnputil /enable-device` failed with error 1167. Enabling the device through Windows SetupAPI, rescanning, and restarting Remote Desktop Services restored the listener on IPv4 and IPv6.

Use this guide on a Windows PC with the built-in Remote Desktop host and UMBus showing Code 22. You need administrator access and a way to use the PC locally after a restart. First, make sure Remote Desktop is enabled in **Settings → System → Remote Desktop**.

## Check whether this matches your PC

Run these commands **on the PC you want to connect to**, from an administrator PowerShell window.

```powershell
Get-Service TermService
qwinsta
netstat -ano | findstr :3389
pnputil /enum-devices /instanceid 'ROOT\UMBUS\0000' /problem 22
```

| Check | Result that matches this case |
| --- | --- |
| `Get-Service TermService` | The service is `Running` |
| `qwinsta` | No `rdp-tcp` row in the `Listen` state |
| `netstat -ano` | No `LISTENING` row with the configured RDP port in the **Local Address** column |
| `pnputil /enum-devices` | Device instance `ROOT\UMBUS\0000` has problem code 22 |

You can also check the device status under **Device Manager → System devices → UMBus Root Bus Enumerator → Properties**. If you've configured a different RDP port, replace 3389 in the commands with that port. To read the built-in listener's configured port, run the following command.

```powershell
Get-ItemPropertyValue -LiteralPath 'HKLM:\SYSTEM\CurrentControlSet\Control\Terminal Server\WinStations\RDP-Tcp' -Name PortNumber
```

RDP initialization also logged `0x80070490` on the affected PC. Several conditions can produce that error, so check for **UMBus Code 22** before using this repair. If the device is enabled or missing, or `TermService` is stopped, continue with [Microsoft's RDP listener troubleshooting guide](https://learn.microsoft.com/en-us/troubleshoot/windows-server/remote/remote-desktop-cannot-connect-remote-computer).

## Enable UMBus

1. In Device Manager, right-click **UMBus Root Bus Enumerator** and choose **Enable device**. You can also run the following commands from an administrator PowerShell window and check the exit code.

   ```powershell
   pnputil /enable-device 'ROOT\UMBUS\0000'
   $LASTEXITCODE
   ```

2. If the device enables successfully, continue to step 3. If the command returns **1167** (`ERROR_DEVICE_NOT_CONNECTED`) and the device still shows Code 22, save the raw [Enable-DisabledRdpUmBus.ps1](Enable-DisabledRdpUmBus.ps1) file. Review the script, then run these commands from its directory in **Windows PowerShell 5.1 as Administrator**. The first command previews the change and the second applies it.

   ```powershell
   .\Enable-DisabledRdpUmBus.ps1 -WhatIf
   .\Enable-DisabledRdpUmBus.ps1
   ```

   The script checks for Code 22 on `ROOT\UMBUS\0000` before attempting PnPUtil. If PnPUtil returns 1167, it uses Windows SetupAPI's `DIF_PROPERTYCHANGE` to enable that device. If the preview shows no enable action, check the device instance and status in Device Manager again.

   If PowerShell blocks a reviewed download because it is marked as coming from the Internet, see [Microsoft's instructions for unblocking a single file](https://learn.microsoft.com/en-us/powershell/module/microsoft.powershell.utility/unblock-file?view=powershell-5.1). If enabling the device fails with a different error or the script fails, keep the error output and recheck the device status.

3. After a successful manual enable, request a rescan with the command below. The script handles the rescan on its normal success path. If PnPUtil returns 3010 or the script reports that a restart is required, proceed straight to the restart. Save your work and restart Windows from the local console. A restart disconnects existing sessions.

   ```powershell
   pnputil /scan-devices /instanceid 'HTREE\ROOT\0'
   ```

## Verify the listener and connect

After Windows restarts, check that Code 22 is gone in Device Manager. Run these commands on the RDP host.

```powershell
qwinsta
netstat -ano | findstr :3389
Get-CimInstance Win32_Service -Filter "Name='TermService'" |
    Select-Object State, ProcessId
```

Look for `rdp-tcp` in the listen state and a `LISTENING` row with the exact configured port in the **Local Address** column. The PID in the last column of `netstat` should match the `TermService` process ID. The affected PC showed `0.0.0.0:3389` for IPv4 and `[::]:3389` for IPv6 after the listener recovered. Check the protocols and port configured on your PC.

On the **Windows client**, replace `rdp-host.example` with the host name or IP address and test TCP connectivity.

```powershell
Test-NetConnection -ComputerName rdp-host.example -Port 3389
```

- If `TcpTestSucceeded` is `True`, sign in with the Remote Desktop client to verify the connection and authentication.
- If the host has a listener and the client TCP test fails, check the network path and the host's Remote Desktop firewall rules.
- If the host still has no listener, check UMBus, `qwinsta`, and the local port again, then continue with [Microsoft's RDP listener troubleshooting guide](https://learn.microsoft.com/en-us/troubleshoot/windows-server/remote/remote-desktop-cannot-connect-remote-computer).

The verified case used the built-in Windows 11 Pro Remote Desktop host. Check your Windows edition's support for [hosting Remote Desktop connections](https://learn.microsoft.com/en-us/windows-server/remote/remote-desktop-services/remotepc/remote-desktop-allow-access).

## References

- [Microsoft Learn · Device Manager Code 22](https://learn.microsoft.com/en-us/windows-hardware/drivers/install/cm-prob-disabled)
- [Microsoft Learn · PnPUtil command syntax](https://learn.microsoft.com/en-us/windows-hardware/drivers/devtest/pnputil-command-syntax)
- [Microsoft Learn · SetupAPI device state changes](https://learn.microsoft.com/en-us/windows-hardware/drivers/install/dif-propertychange)
- [Microsoft Learn · Default RDP port and location of PortNumber](https://learn.microsoft.com/en-us/windows-server/remote/remote-desktop-services/remotepc/change-listening-port)
- [Microsoft Q&A · Windows Server case that suggests checking UMBus](https://learn.microsoft.com/en-us/answers/questions/261811/rdp-not-working-windows-server-2019-standard)
