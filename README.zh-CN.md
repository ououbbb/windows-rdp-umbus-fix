# UMBus 被禁用导致 Windows RDP 3389 不监听的修复

[English](README.md)

一台 Windows 11 专业版电脑上，远程桌面服务（`TermService`）正常运行，但 `rdp-tcp` 监听器缺失，TCP 3389 没有监听。设备管理器显示 **UMBus Root Bus Enumerator** 已禁用（代码 22），`pnputil /enable-device` 返回错误 1167。通过 Windows SetupAPI 启用该设备、重新扫描设备并重启远程桌面服务后，IPv4 和 IPv6 的监听均恢复。

本文适用于运行 Windows 内置远程桌面主机、并且确认 UMBus 设备显示代码 22 的情况。需要管理员权限，建议在电脑旁操作，以便在重启后继续验证。先在 **设置 → 系统 → 远程桌面**中确认远程桌面已启用。

## 判断你的电脑是否符合这个案例

在**被远程连接的电脑**上，以管理员身份打开 PowerShell 并运行以下命令。

```powershell
Get-Service TermService
qwinsta
netstat -ano | findstr :3389
pnputil /enum-devices /instanceid 'ROOT\UMBUS\0000' /problem 22
```

| 检查 | 符合本案例的结果 |
| --- | --- |
| `Get-Service TermService` | 服务状态为 `Running` |
| `qwinsta` | 没有处于 `Listen`（监听）状态的 `rdp-tcp` 行 |
| `netstat -ano` | **本地地址**列中，RDP 实际使用的 TCP 端口没有 `LISTENING` 条目 |
| `pnputil /enum-devices` | 实例 `ROOT\UMBUS\0000` 的问题代码为 22 |

也可以打开**设备管理器 → 系统设备 → UMBus Root Bus Enumerator → 属性**，查看设备状态。若已配置自定义 RDP 端口，用实际端口替换下文命令里的 3389。不确定端口时，可以读取内置监听器的 `PortNumber`。

```powershell
Get-ItemPropertyValue -LiteralPath 'HKLM:\SYSTEM\CurrentControlSet\Control\Terminal Server\WinStations\RDP-Tcp' -Name PortNumber
```

实测案例在 RDP 初始化阶段还出现了 `0x80070490`。该错误有多种可能原因，**UMBus 代码 22**才是使用下方修复流程的前提。如果设备已启用、找不到该实例，或 `TermService` 未运行，请转到[微软的 RDP 排查文档](https://learn.microsoft.com/en-us/troubleshoot/windows-server/remote/remote-desktop-cannot-connect-remote-computer)。

## 启用 UMBus

1. 在设备管理器中右键单击 **UMBus Root Bus Enumerator**，选择**启用设备**。也可以在管理员 PowerShell 中运行下面的命令，查看退出码。

   ```powershell
   pnputil /enable-device 'ROOT\UMBUS\0000'
   $LASTEXITCODE
   ```

2. 启用成功后转到第 3 步。若返回 **1167**（`ERROR_DEVICE_NOT_CONNECTED`）且设备仍显示代码 22，打开 [Enable-DisabledRdpUmBus.ps1](Enable-DisabledRdpUmBus.ps1) 并下载原始文件。检查脚本内容后，在脚本所在目录以**管理员身份运行 Windows PowerShell 5.1**，执行下面的命令。第一条只预览，第二条执行启用操作。

   ```powershell
   .\Enable-DisabledRdpUmBus.ps1 -WhatIf
   .\Enable-DisabledRdpUmBus.ps1
   ```

   脚本会先检查 `ROOT\UMBUS\0000` 的问题代码。确认是 22 后，再尝试 PnPUtil。只有 PnPUtil 返回 1167 才会调用 Windows SetupAPI 的 `DIF_PROPERTYCHANGE` 来启用该设备。如果预览没有显示启用操作，请回到设备管理器核对实例及状态。

   如果确认过内容的脚本因为带有互联网下载标记而被 PowerShell 阻止，可查阅[微软关于解除单个文件阻止的说明](https://learn.microsoft.com/en-us/powershell/module/microsoft.powershell.utility/unblock-file?view=powershell-5.1)。如果启用设备时遇到其他错误，或脚本执行失败，请保留错误输出，回到设备管理器复查。

3. 手动启用成功后，请执行下方命令重新扫描设备。脚本在正常启用成功后会自动请求重新扫描。如果 PnPUtil 返回 3010 或脚本提示需要重启，可直接进行重启。保存工作后从本机控制台重启 Windows。重启会断开现有会话。

   ```powershell
   pnputil /scan-devices /instanceid 'HTREE\ROOT\0'
   ```

## 验证监听和实际连接

重启后先回到设备管理器确认代码 22 已消失。在远程桌面主机上运行下面的命令。

```powershell
qwinsta
netstat -ano | findstr :3389
Get-CimInstance Win32_Service -Filter "Name='TermService'" |
    Select-Object State, ProcessId
```

`qwinsta` 应显示 `rdp-tcp` 处于监听状态。`netstat` 应显示对应本地端口处于 `LISTENING`，最后一列 PID 应与 `TermService` 的进程 ID 对上。本案例中，恢复后的本地地址为 `0.0.0.0:3389` 和 `[::]:3389`，分别对应 IPv4 和 IPv6。其他环境请以实际启用的协议和配置端口为准。

然后在**发起连接的 Windows 客户端**上，将 `rdp-host.example` 替换成主机名或 IP，测试 TCP 连通性。

```powershell
Test-NetConnection -ComputerName rdp-host.example -Port 3389
```

- `TcpTestSucceeded` 为 `True` 后，用远程桌面客户端实际登录一次，确认连接和认证均正常。
- 如果主机已监听，但另一台电脑测试为 `False`，继续检查网络路径与主机的远程桌面防火墙规则。
- 如果主机仍未监听，复查 UMBus 状态、`qwinsta` 和本地端口，再按[微软的 RDP 监听器排查文档](https://learn.microsoft.com/en-us/troubleshoot/windows-server/remote/remote-desktop-cannot-connect-remote-computer)继续。

本案例使用 Windows 11 专业版内置的远程桌面。可查阅[微软的远程桌面主机版本要求](https://learn.microsoft.com/en-us/windows-server/remote/remote-desktop-services/remotepc/remote-desktop-allow-access)。

## 参考资料

- [Microsoft Learn · 设备管理器代码 22](https://learn.microsoft.com/en-us/windows-hardware/drivers/install/cm-prob-disabled)
- [Microsoft Learn · PnPUtil 命令语法](https://learn.microsoft.com/en-us/windows-hardware/drivers/devtest/pnputil-command-syntax)
- [Microsoft Learn · SetupAPI 设备状态变更](https://learn.microsoft.com/en-us/windows-hardware/drivers/install/dif-propertychange)
- [Microsoft Learn · RDP 默认端口和 PortNumber 的位置](https://learn.microsoft.com/en-us/windows-server/remote/remote-desktop-services/remotepc/change-listening-port)
- [Microsoft Q&A · 提到检查 UMBus 的 Windows Server 案例](https://learn.microsoft.com/en-us/answers/questions/261811/rdp-not-working-windows-server-2019-standard)
