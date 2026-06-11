# Check if running as administrator
$currentUser = [Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()
$isElevated = $currentUser.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)

if (-not $isElevated) {
    # Relaunch the script with Administrator rights
    $myInvocationFile = $MyInvocation.MyCommand.Path
    Start-Process powershell -Verb RunAs -ArgumentList "-File", "`"$myInvocationFile`""
    exit
}

# Elevated script logic
try {
    Write-Host "Enabling Developer Mode..." -ForegroundColor Green
    reg add 'HKEY_LOCAL_MACHINE\SOFTWARE\Microsoft\Windows\CurrentVersion\AppModelUnlock' /t REG_DWORD /f /v 'AllowDevelopmentWithoutDevLicense' /d '1' | Out-Null

    # Resolve Flutter SDK path from android/local.properties
    $localPropertiesPath = Join-Path $PSScriptRoot "android\local.properties"
    $flutterSdkPath = "C:\Users\TravisHamersley\flutterSDK\flutter" # fallback
    if (Test-Path $localPropertiesPath) {
        $properties = ConvertFrom-StringData (Get-Content $localPropertiesPath -Raw)
        if ($properties.ContainsKey('flutter.sdk')) {
            $flutterSdkPath = $properties['flutter.sdk'].Replace('\\', '\')
        }
    }
    $flutterBat = Join-Path $flutterSdkPath "bin\flutter.bat"

    Write-Host "Running flutter build apk..." -ForegroundColor Cyan
    Set-Location $PSScriptRoot
    & $flutterBat build apk

} finally {
    Write-Host "Disabling Developer Mode..." -ForegroundColor Yellow
    reg add 'HKEY_LOCAL_MACHINE\SOFTWARE\Microsoft\Windows\CurrentVersion\AppModelUnlock' /t REG_DWORD /f /v 'AllowDevelopmentWithoutDevLicense' /d '0' | Out-Null
    
    Read-Host "Build finished. Press Enter to close"
}
