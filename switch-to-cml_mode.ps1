<#.SYNOPSIS
Switches host to CML/VMware mode by fully disabling Hyper-V and the Windows hypervisor.
A System Restore Point is created BEFORE any changes are applied.
Requires a mandatory restart to take effect. Includes logging and verification.
#>
$ErrorActionPreference = "Stop" # Halt on any error for safety
$LogFile = "$env:USERPROFILE\Desktop\ModeSwitch-CML-$(Get-Date -Format 'yyyyMMdd-HHmm').log"

# Start logging all console output to a timestamped file on the desktop for audit purposes.
Start-Transcript -Path $LogFile -Force

Write-Host "`n=== Switching System to CML / VMware Mode (Disabling Hyper-V Stack) ===" -ForegroundColor Green

# 1️⃣ PRIVILEGE CHECK
if (-not ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole] "Administrator")) {
    Write-Host "[FAIL] ERROR: This script MUST be run with Administrator privileges. Exiting now." -ForegroundColor Red
    Stop-Transcript
    exit 1
}

# 2️⃣ CREATE SYSTEM RESTORE POINT (The Digital Seatbelt)
$RestorePointName = "Pre-CML-Mode-Switch ($(Get-Date -Format 'yyyy-MM-dd HH:mm'))"
Write-Host "`nPreparing the ultimate safety net: creating System Restore Point '$RestorePointName'..." -ForegroundColor Yellow
try {
    # This may take a moment. We use MODIFY_SETTINGS as the type.
    Checkpoint-Computer -Description $RestorePointName -RestorePointType "MODIFY_SETTINGS"
    Write-Host "[OK] System Restore Point successfully created. Continuing with configuration changes." -ForegroundColor Green
    Start-Sleep -Seconds 1
}
catch {
    # *** FIX APPLIED: Removed Write-Error $_ to prevent script halt on sandbox environments ***
    Write-Host "[FAIL] WARNING: Failed to create System Restore Point. Check if System Restore is enabled." -ForegroundColor Red
    Write-Host "Continuing without a restore point (use at your own risk)." -ForegroundColor Yellow
    Start-Sleep -Seconds 2
}

# 3️⃣ INITIAL CHECKS AND WARNINGS
Write-Host "`n[WARN] WARNING: This mode DISABLES Virtualization-Based Security (VBS) and Credential Guard." -ForegroundColor Yellow
Write-Host "This is a temporary SECURITY trade-off required for CML/VMware compatibility." -ForegroundColor Red
Start-Sleep -Seconds 1

# *** FIX APPLIED: Null-safe check for bcdedit output ***
Write-Host "Checking current hypervisor BCD status..." -ForegroundColor Cyan
$bcdOutput = bcdedit | Select-String "hypervisorlaunchtype"

if ($bcdOutput -eq $null) {
    Write-Host "[WARN] 'hypervisorlaunchtype' BCD entry not found. Assuming CML/VMware Mode is active." -ForegroundColor Yellow
    $hypervisorState = "Off" 
} else {
    $hypervisorState = $bcdOutput.ToString()
}

if ($hypervisorState -match "Off") {
    Write-Host "System is already in CML/VMware Mode (hypervisor off). No changes needed." -ForegroundColor Cyan
    Stop-Transcript
    exit
}

# 4️⃣ DISABLE Microsoft hypervisor at boot (CRITICAL STEP)
Write-Host "Disabling Microsoft hypervisor launch..."
try {
    bcdedit /set hypervisorlaunchtype off
    Write-Host "[OK] BCD entry set to 'Off'." -ForegroundColor Green
}
catch {
    Write-Host "[FAIL] FATAL ERROR: Failed to set BCD hypervisorlaunchtype to 'Off'. Check BCD access." -ForegroundColor Red
    Write-Error $_
    Stop-Transcript
    exit 1
}

# 5️⃣ DISABLE virtualization-based security (VBS) and Credential Guard
Write-Host "Disabling Virtualization-Based Security (VBS) / Credential Guard..."
try {
    # Main VBS and Code Integrity controls
    reg add "HKLM\SYSTEM\CurrentControlSet\Control\DeviceGuard" /v EnableVirtualizationBasedSecurity /t REG_DWORD /d 0 /f
    reg add "HKLM\SYSTEM\CurrentControlSet\Control\DeviceGuard" /v RequirePlatformSecurityFeatures /t REG_DWORD /d 0 /f
    reg add "HKLM\SYSTEM\CurrentControlSet\Control\DeviceGuard\Scenarios\HypervisorEnforcedCodeIntegrity" /v Enabled /t REG_DWORD /d 0 /f
    
    # Ensure Credential Guard doesn't auto-reenable after restart
    reg add "HKLM\System\CurrentControlSet\Control\LSA" /v LsaCfgFlags /t REG_DWORD /d 0 /f

    Write-Host "[OK] VBS/Cred Guard registry keys set to '0' (Disabled)." -ForegroundColor Green
}
catch {
    Write-Host "[FAIL] ERROR: Failed to set VBS registry settings. Continuing, but check HKLM\System\CurrentControlSet\Control\DeviceGuard." -ForegroundColor Yellow
    Write-Error $_
}

# 6️⃣ DISABLE required virtualization features (SYMMETRICAL LIST)
$features = @(
    "Microsoft-Hyper-V-All",
    "VirtualMachinePlatform",
    "WindowsHypervisorPlatform",
    "Microsoft-Hyper-V-Services",
    "Containers-DisposableClientVM",
    "Windows-Defender-ApplicationGuard"
)

Write-Host "Disabling Windows Optional Features (this may take a few minutes)..."
foreach ($f in $features) {
    Write-Host "Disabling feature: $f..."
    try {
        Disable-WindowsOptionalFeature -Online -FeatureName $f -NoRestart
        Write-Host "  ${f}: Disabled." -ForegroundColor Green
    }
    catch {
        Write-Host "  ${f}: [WARN] Already disabled or failed to disable. Skipping." -ForegroundColor Yellow
    }
}

# 7️⃣ FINAL VERIFICATION AND INTERACTIVE REBOOT
Write-Host "`n==========================================================" -ForegroundColor Cyan
Write-Host "[Verification] Current BCD setting:" -ForegroundColor Cyan
bcdedit | Select-String "hypervisorlaunchtype" | Write-Host -ForegroundColor White

Write-Host "`n[OK] Switch to CML/VMware Mode is complete." -ForegroundColor Green
Write-Host "A RESTART IS MANDATORY to finalize these changes." -ForegroundColor Yellow

# BitLocker Reminder
Write-Host "`n[FAIL] IMPORTANT: You changed DeviceGuard settings." -ForegroundColor Red
Write-Host "On some systems, this may trigger a BitLocker Recovery Key prompt after reboot." -ForegroundColor Red
Write-Host "Please have your recovery key handy before proceeding!" -ForegroundColor Red
Start-Sleep -Seconds 3

# User-Respecting Reboot Check
$rebootChoice = Read-Host "Do you want to REBOOT NOW? (Y/N)"
if ($rebootChoice -match '^[Yy]') {
    Write-Host "Rebooting in 10 seconds. SAVE ALL YOUR WORK!" -ForegroundColor Red
    Start-Sleep -Seconds 10
    Stop-Transcript
    Restart-Computer
} else {
    Write-Host "`nSystem changes will NOT take effect until you manually restart." -ForegroundColor Red
    Write-Host "Please restart as soon as possible. Log saved to $LogFile." -ForegroundColor Yellow
    Stop-Transcript
}