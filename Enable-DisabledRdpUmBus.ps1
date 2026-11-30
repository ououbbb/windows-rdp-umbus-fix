#Requires -Version 5.1
#Requires -RunAsAdministrator

[CmdletBinding(SupportsShouldProcess)]
param()

$ErrorActionPreference = 'Stop'
$PSNativeCommandUseErrorActionPreference = $false
$instanceId = 'ROOT\UMBUS\0000'
$pnpUtil = Join-Path $env:SystemRoot 'System32\pnputil.exe'

$device = Get-PnpDevice -InstanceId $instanceId
if ($null -eq $device.Problem) {
    throw "Could not determine the problem code for $instanceId. Check the device in Device Manager."
}
if ([int]$device.Problem -ne 22) {
    Write-Output "No action taken. $instanceId does not have Device Manager Code 22."
    return
}
if (-not $PSCmdlet.ShouldProcess($instanceId, 'Enable UMBus Root Bus Enumerator and rescan devices')) {
    return
}

& $pnpUtil /enable-device $instanceId
$enableResult = $LASTEXITCODE
switch ($enableResult) {
    0 { }
    3010 {
        Write-Output 'PnPUtil requested a restart. Restart Windows and check the RDP listener.'
        return
    }
    1167 {
        Write-Output 'PnPUtil returned 1167. Trying Windows SetupAPI.'
        if (-not ('RdpUmBus.DeviceInstaller' -as [type])) {
            Add-Type -TypeDefinition @'
using System;
using System.ComponentModel;
using System.Runtime.InteropServices;

namespace RdpUmBus
{
    public static class DeviceInstaller
    {
        private const uint DIF_PROPERTYCHANGE = 0x12;
        private const uint DICS_ENABLE = 1;
        private const uint DICS_FLAG_GLOBAL = 1;

        [StructLayout(LayoutKind.Sequential)]
        private struct SP_DEVINFO_DATA
        {
            public uint Size;
            public Guid ClassGuid;
            public uint DevInst;
            public UIntPtr Reserved;
        }

        [StructLayout(LayoutKind.Sequential)]
        private struct SP_CLASSINSTALL_HEADER
        {
            public uint Size;
            public uint InstallFunction;
        }

        [StructLayout(LayoutKind.Sequential)]
        private struct SP_PROPCHANGE_PARAMS
        {
            public SP_CLASSINSTALL_HEADER Header;
            public uint StateChange;
            public uint Scope;
            public uint HardwareProfile;
        }

        [DllImport("setupapi.dll", SetLastError = true)]
        private static extern IntPtr SetupDiCreateDeviceInfoList(IntPtr classGuid, IntPtr parent);

        [DllImport("setupapi.dll", CharSet = CharSet.Unicode, SetLastError = true)]
        private static extern bool SetupDiOpenDeviceInfo(
            IntPtr set, string instanceId, IntPtr parent, uint flags, ref SP_DEVINFO_DATA device);

        [DllImport("setupapi.dll", CharSet = CharSet.Unicode, SetLastError = true)]
        private static extern bool SetupDiSetClassInstallParams(
            IntPtr set, ref SP_DEVINFO_DATA device, ref SP_PROPCHANGE_PARAMS change, uint size);

        [DllImport("setupapi.dll", SetLastError = true)]
        private static extern bool SetupDiCallClassInstaller(
            uint installFunction, IntPtr set, ref SP_DEVINFO_DATA device);

        [DllImport("setupapi.dll")]
        private static extern bool SetupDiDestroyDeviceInfoList(IntPtr set);

        public static void EnableGlobally(string instanceId)
        {
            IntPtr set = SetupDiCreateDeviceInfoList(IntPtr.Zero, IntPtr.Zero);
            if (set == new IntPtr(-1))
                throw new Win32Exception(Marshal.GetLastWin32Error(), "SetupDiCreateDeviceInfoList failed.");

            try
            {
                var device = new SP_DEVINFO_DATA { Size = (uint)Marshal.SizeOf(typeof(SP_DEVINFO_DATA)) };
                if (!SetupDiOpenDeviceInfo(set, instanceId, IntPtr.Zero, 0, ref device))
                    throw new Win32Exception(Marshal.GetLastWin32Error(), "SetupDiOpenDeviceInfo failed.");

                var change = new SP_PROPCHANGE_PARAMS
                {
                    Header = new SP_CLASSINSTALL_HEADER
                    {
                        Size = (uint)Marshal.SizeOf(typeof(SP_CLASSINSTALL_HEADER)),
                        InstallFunction = DIF_PROPERTYCHANGE
                    },
                    StateChange = DICS_ENABLE,
                    Scope = DICS_FLAG_GLOBAL
                };
                uint size = (uint)Marshal.SizeOf(typeof(SP_PROPCHANGE_PARAMS));
                if (!SetupDiSetClassInstallParams(set, ref device, ref change, size))
                    throw new Win32Exception(Marshal.GetLastWin32Error(), "SetupDiSetClassInstallParams failed.");
                if (!SetupDiCallClassInstaller(DIF_PROPERTYCHANGE, set, ref device))
                    throw new Win32Exception(Marshal.GetLastWin32Error(), "SetupDiCallClassInstaller failed.");
            }
            finally
            {
                SetupDiDestroyDeviceInfoList(set);
            }
        }
    }
}
'@
        }
        try {
            [RdpUmBus.DeviceInstaller]::EnableGlobally($instanceId)
        } catch {
            $failure = $_.Exception.GetBaseException()
            if ($failure -is [System.ComponentModel.Win32Exception]) {
                throw "$($failure.Message) Win32 error $($failure.NativeErrorCode)."
            }
            throw
        }
    }
    default { throw "PnPUtil could not enable $instanceId (exit code $enableResult)." }
}

& $pnpUtil /scan-devices /instanceid 'HTREE\ROOT\0'
if ($LASTEXITCODE -ne 0) {
    Write-Warning "Device rescan failed (exit code $LASTEXITCODE)."
}
Write-Output 'The enable request succeeded. Restart Windows from the local console, then check the device and RDP listener.'
