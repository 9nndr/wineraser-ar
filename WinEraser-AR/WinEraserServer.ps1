#Requires -Version 5.1
<#
.SYNOPSIS
    WinEraser AR (مِمْحاة ويندوز) - Local Backend Server for Real Windows App & System App Removal.
    Zero external dependencies. Uses built-in .NET HttpListener, System.Drawing, Registry & Appx cmdlets.
#>

$ErrorActionPreference = 'SilentlyContinue'
[Console]::OutputEncoding = [System.Text.Encoding]::UTF8

Add-Type -AssemblyName System.Drawing
Add-Type -AssemblyName System.Web

$ScriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$UiPath = Join-Path $ScriptDir 'ui\index.html'

# Check Admin
$IsAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole(
    [Security.Principal.WindowsBuiltInRole]::Administrator
)

# Protected Core Windows Packages (double-confirmation required)
$ProtectedPatterns = @(
    '^Microsoft\.WindowsStore$',
    '^Microsoft\.DesktopAppInstaller$',
    '^Microsoft\.VCLibs',
    '^Microsoft\.UI\.Xaml',
    '^Microsoft\.NET\.Native',
    '^Microsoft\.Windows\.ShellExperienceHost$',
    '^Microsoft\.Windows\.StartMenuExperienceHost$',
    '^Microsoft\.AAD\.BrokerPlugin$',
    '^Microsoft\.AccountsControl$',
    '^Microsoft\.Windows\.CloudExperienceHost$',
    '^Microsoft\.Windows\.SecHealthUI$',
    '^Microsoft\.LockApp$',
    '^windows\.immersivecontrolpanel$'
)

# Global in-memory app cache: id -> hashtable
$Script:AppCache = @{}
$Script:IconCache = @{}

function Test-IsProtected([string]$Name) {
    foreach ($pat in $ProtectedPatterns) {
        if ($Name -match $pat) { return $true }
    }
    return $false
}

function Convert-PngToBytes([System.Drawing.Image]$Img) {
    if ($null -eq $Img) { return $null }
    $ms = New-Object System.IO.MemoryStream
    try {
        $bmp = New-Object System.Drawing.Bitmap(64, 64)
        $g = [System.Drawing.Graphics]::FromImage($bmp)
        $g.SmoothingMode = [System.Drawing.Drawing2D.SmoothingMode]::HighQuality
        $g.InterpolationMode = [System.Drawing.Drawing2D.InterpolationMode]::HighQualityBicubic
        $g.PixelOffsetMode = [System.Drawing.Drawing2D.PixelOffsetMode]::HighQuality
        $g.Clear([System.Drawing.Color]::Transparent)
        $g.DrawImage($Img, 0, 0, 64, 64)
        $g.Dispose()
        $bmp.Save($ms, [System.Drawing.Imaging.ImageFormat]::Png)
        $bmp.Dispose()
        return $ms.ToArray()
    } catch {
        return $null
    } finally {
        $ms.Dispose()
    }
}

function Get-ExePathFromCommand([string]$Cmd) {
    if ([string]::IsNullOrWhiteSpace($Cmd)) { return $null }
    $trimmed = $Cmd.Trim()
    if ($trimmed.StartsWith('"')) {
        $end = $trimmed.IndexOf('"', 1)
        if ($end -gt 1) { return $trimmed.Substring(1, $end - 1) }
    }
    $parts = $trimmed -split '\s+'
    if ($parts.Count -gt 0 -and (Test-Path -LiteralPath $parts[0] -PathType Leaf)) {
        return $parts[0]
    }
    if ($trimmed -match '([A-Za-z]:\\[^"]+?\.exe)') {
        return $matches[1]
    }
    return $null
}

function Resolve-AppxLogoPath([string]$InstallLocation, [string]$LogoRel) {
    if ([string]::IsNullOrWhiteSpace($InstallLocation) -or [string]::IsNullOrWhiteSpace($LogoRel)) { return $null }
    $candidate = Join-Path $InstallLocation $LogoRel
    if (Test-Path -LiteralPath $candidate -PathType Leaf) { return $candidate }

    $dir = Split-Path -Parent $candidate
    $base = [System.IO.Path]::GetFileNameWithoutExtension($candidate)
    $ext = [System.IO.Path]::GetExtension($candidate)
    if (-not (Test-Path -LiteralPath $dir -PathType Container)) { return $null }

    $matches = Get-ChildItem -LiteralPath $dir -Filter "$base*$ext" -File -ErrorAction SilentlyContinue |
        Where-Object { $_.Name -notmatch 'contrast-' } |
        Sort-Object Length -Descending
    if ($matches -and $matches.Count -gt 0) {
        return $matches[0].FullName
    }
    return $null
}

function Extract-IconBytes($App) {
    if ($Script:IconCache.ContainsKey($App.id)) {
        return $Script:IconCache[$App.id]
    }

    $bytes = $null
    try {
        if ($App.type -eq 'uwp' -or $App.type -eq 'system') {
            $loc = $App.installLocation
            if ($loc -and (Test-Path -LiteralPath (Join-Path $loc 'AppxManifest.xml'))) {
                [xml]$manifest = Get-Content -LiteralPath (Join-Path $loc 'AppxManifest.xml') -Encoding UTF8 -ErrorAction SilentlyContinue
                $logoRel = $null
                $ve = $manifest.Package.Applications.Application | Select-Object -First 1
                if ($ve -and $ve.VisualElements) {
                    $logoRel = $ve.VisualElements.Square44x44Logo
                    if (-not $logoRel) { $logoRel = $ve.VisualElements.Square150x150Logo }
                    if (-not $logoRel) { $logoRel = $ve.VisualElements.Logo }
                }
                if (-not $logoRel -and $manifest.Package.Properties.Logo) {
                    $logoRel = $manifest.Package.Properties.Logo
                }
                $logoPath = Resolve-AppxLogoPath $loc $logoRel
                if ($logoPath -and (Test-Path -LiteralPath $logoPath)) {
                    $img = [System.Drawing.Image]::FromFile($logoPath)
                    $bytes = Convert-PngToBytes $img
                    $img.Dispose()
                }
            }
        } else {
            $iconSource = $null
            if ($App.displayIcon) {
                $clean = ($App.displayIcon -split ',')[0].Trim().Trim('"')
                if (Test-Path -LiteralPath $clean -PathType Leaf) { $iconSource = $clean }
            }
            if (-not $iconSource) {
                $exe = Get-ExePathFromCommand $App.uninstallString
                if ($exe -and (Test-Path -LiteralPath $exe -PathType Leaf) -and $exe -notmatch 'msiexec\.exe$') {
                    $iconSource = $exe
                }
            }
            if (-not $iconSource -and $App.installLocation -and (Test-Path -LiteralPath $App.installLocation -PathType Container)) {
                $firstExe = Get-ChildItem -LiteralPath $App.installLocation -Filter '*.exe' -File -ErrorAction SilentlyContinue |
                    Where-Object { $_.Name -notmatch 'unins|setup|update|crash' } |
                    Sort-Object Length -Descending |
                    Select-Object -First 1
                if ($firstExe) { $iconSource = $firstExe.FullName }
            }

            if ($iconSource) {
                if ($iconSource -match '\.(png|jpg|jpeg|bmp)$') {
                    $img = [System.Drawing.Image]::FromFile($iconSource)
                    $bytes = Convert-PngToBytes $img
                    $img.Dispose()
                } else {
                    $ico = [System.Drawing.Icon]::ExtractAssociatedIcon($iconSource)
                    if ($ico) {
                        $bmp = $ico.ToBitmap()
                        $bytes = Convert-PngToBytes $bmp
                        $bmp.Dispose()
                        $ico.Dispose()
                    }
                }
            }
        }
    } catch {
        $bytes = $null
    }

    $Script:IconCache[$App.id] = $bytes
    return $bytes
}

function Get-FriendlyAppxName([string]$PkgName) {
    $map = @{
        'Microsoft.WindowsCalculator'     = 'الآلة الحاسبة (Calculator)'
        'Microsoft.WindowsCamera'         = 'الكاميرا (Camera)'
        'Microsoft.WindowsAlarms'         = 'المنبه والساعة (Clock)'
        'Microsoft.WindowsSoundRecorder'  = 'مسجل الصوت (Sound Recorder)'
        'Microsoft.WindowsNotepad'        = 'المفكرة (Notepad)'
        'Microsoft.Paint'                 = 'الرسام (Paint)'
        'Microsoft.ScreenSketch'          = 'أداة القصاصة (Snipping Tool)'
        'Microsoft.WindowsFeedbackHub'    = 'مركز الملاحظات (Feedback Hub)'
        'Microsoft.GetHelp'               = 'الحصول على المساعدة (Get Help)'
        'Microsoft.Getstarted'            = 'نصائح ويندوز (Tips)'
        'Microsoft.BingNews'              = 'أخبار مايكروسوفت (News)'
        'Microsoft.BingWeather'           = 'الطقس (Weather)'
        'Microsoft.MicrosoftSolitaireCollection' = 'ألعاب سوليتير (Solitaire)'
        'Microsoft.ZuneMusic'             = 'مشغل الوسائط (Media Player)'
        'Microsoft.ZuneVideo'             = 'الأفلام والتلفاز (Movies & TV)'
        'Microsoft.YourPhone'             = 'ربط الهاتف (Phone Link)'
        'Microsoft.People'                = 'جهات الاتصال (People)'
        'Microsoft.MicrosoftStickyNotes'  = 'الملاحظات الملصقة (Sticky Notes)'
        'Microsoft.WindowsMaps'           = 'خرائط ويندوز (Maps)'
        'Microsoft.549981C3F5F10'         = 'كورتانا (Cortana)'
        'Microsoft.Copilot'               = 'كوبايلوت (Copilot)'
        'Clipchamp.Clipchamp'             = 'كليب تشامب (Clipchamp)'
        'Microsoft.GamingApp'             = 'تطبيق Xbox'
        'Microsoft.XboxGamingOverlay'     = 'شريط ألعاب Xbox (Game Bar)'
        'Microsoft.MicrosoftOfficeHub'    = 'مركز Microsoft 365'
        'Microsoft.Todos'                 = 'مهام مايكروسوفت (To Do)'
        'microsoft.windowscommunicationsapps' = 'البريد والتقويم (Mail & Calendar)'
    }
    if ($map.ContainsKey($PkgName)) { return $map[$PkgName] }
    $clean = $PkgName -replace '^Microsoft\.', '' -replace '^Windows\.', '' -replace '\.', ' '
    return $clean
}

function Load-AllApps {
    $Script:AppCache = @{}
    $list = New-Object System.Collections.Generic.List[object]
    $seenWin32 = @{}

    # 1. Traditional Win32 Programs from Registry
    $regPaths = @(
        'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*',
        'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*',
        'HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*'
    )

    foreach ($rp in $regPaths) {
        $items = Get-ItemProperty -Path $rp -ErrorAction SilentlyContinue
        foreach ($item in $items) {
            if ([string]::IsNullOrWhiteSpace($item.DisplayName)) { continue }
            if ($item.SystemComponent -eq 1) { continue }
            $uninst = $item.UninstallString
            if ([string]::IsNullOrWhiteSpace($uninst)) { continue }

            $dedupeKey = "$($item.DisplayName)|$($item.DisplayVersion)".ToLower()
            if ($seenWin32.ContainsKey($dedupeKey)) { continue }
            $seenWin32[$dedupeKey] = $true

            $id = "win32_" + [Convert]::ToBase64String([System.Text.Encoding]::UTF8.GetBytes($item.PSPath)).Replace('+','-').Replace('/','_').TrimEnd('=')
            $sizeMB = 0
            if ($item.EstimatedSize) {
                $sizeMB = [math]::Round(([double]$item.EstimatedSize) / 1024, 1)
            }
            $dateStr = ''
            if ($item.InstallDate -and $item.InstallDate -match '^\d{8}$') {
                $dateStr = "$($item.InstallDate.Substring(0,4))-$($item.InstallDate.Substring(4,2))-$($item.InstallDate.Substring(6,2))"
            }

            $obj = [PSCustomObject]@{
                id                   = $id
                name                 = [string]$item.DisplayName
                packageName          = [string]$item.PSChildName
                publisher            = if ($item.Publisher) { [string]$item.Publisher } else { 'غير معروف' }
                version              = if ($item.DisplayVersion) { [string]$item.DisplayVersion } else { '-' }
                sizeMB               = $sizeMB
                installDate          = $dateStr
                type                 = 'win32'
                isSystem             = $false
                isProtected          = $false
                installLocation      = [string]$item.InstallLocation
                uninstallString      = [string]$uninst
                quietUninstallString = [string]$item.QuietUninstallString
                displayIcon          = [string]$item.DisplayIcon
            }
            $Script:AppCache[$id] = $obj
            $list.Add($obj)
        }
    }

    # 2. UWP / Microsoft Store / Built-in System Apps
    $appxList = if ($IsAdmin) {
        Get-AppxPackage -AllUsers -ErrorAction SilentlyContinue
    } else {
        Get-AppxPackage -ErrorAction SilentlyContinue
    }

    foreach ($pkg in $appxList) {
        if (-not $pkg.PackageFullName) { continue }
        # Skip pure framework libraries unless non-removable system apps we want visible
        if ($pkg.IsFramework -and $pkg.SignatureKind -ne 'System') { continue }

        $isSystem = ($pkg.SignatureKind -eq 'System' -or $pkg.NonRemovable -eq $true -or $pkg.Name -match '^Microsoft\.Windows')
        $isProtected = (Test-IsProtected $pkg.Name) -or ($pkg.IsFramework -eq $true)
        $type = if ($isSystem) { 'system' } else { 'uwp' }
        $id = "appx_" + [Convert]::ToBase64String([System.Text.Encoding]::UTF8.GetBytes($pkg.PackageFullName)).Replace('+','-').Replace('/','_').TrimEnd('=')

        $sizeMB = 0
        if ($pkg.InstallLocation -and (Test-Path -LiteralPath $pkg.InstallLocation -PathType Container)) {
            try {
                $sum = (Get-ChildItem -LiteralPath $pkg.InstallLocation -Recurse -File -ErrorAction SilentlyContinue |
                    Measure-Object -Property Length -Sum).Sum
                if ($sum) { $sizeMB = [math]::Round($sum / 1MB, 1) }
            } catch {}
        }

        $friendly = Get-FriendlyAppxName $pkg.Name
        $pub = $pkg.Publisher -replace '^CN=', ''
        if ($pub -match '^([^,]+)') { $pub = $matches[1] }

        $obj = [PSCustomObject]@{
            id                   = $id
            name                 = $friendly
            packageName          = [string]$pkg.PackageFullName
            shortName            = [string]$pkg.Name
            publisher            = if ($pub) { $pub } else { 'Microsoft' }
            version              = [string]$pkg.Version
            sizeMB               = $sizeMB
            installDate          = ''
            type                 = $type
            isSystem             = $isSystem
            isProtected          = $isProtected
            nonRemovable         = [bool]$pkg.NonRemovable
            installLocation      = [string]$pkg.InstallLocation
            uninstallString      = "Remove-AppxPackage -Package `"$($pkg.PackageFullName)`""
            quietUninstallString = ''
            displayIcon          = ''
        }
        $Script:AppCache[$id] = $obj
        $list.Add($obj)
    }

    return $list | Sort-Object name
}

function Invoke-RealUninstall($Payload) {
    $id = [string]$Payload.id
    if (-not $Script:AppCache.ContainsKey($id)) {
        return @{ ok = $false; message = 'التطبيق غير موجود في الذاكرة. حدّث القائمة.'; log = '' }
    }
    $app = $Script:AppCache[$id]
    $silent = [bool]$Payload.silent
    $removeProvisioned = [bool]$Payload.removeProvisioned
    $logs = New-Object System.Collections.Generic.List[string]

    try {
        if ($app.type -eq 'uwp' -or $app.type -eq 'system') {
            $logs.Add("بدء حذف حزمة ويندوز: $($app.packageName)")
            if ($IsAdmin) {
                Remove-AppxPackage -Package $app.packageName -AllUsers -ErrorAction Stop
            } else {
                Remove-AppxPackage -Package $app.packageName -ErrorAction Stop
            }
            $logs.Add("تم تنفيذ Remove-AppxPackage بنجاح.")

            if ($removeProvisioned -and $IsAdmin -and $app.shortName) {
                $prov = Get-AppxProvisionedPackage -Online -ErrorAction SilentlyContinue |
                    Where-Object { $_.DisplayName -eq $app.shortName }
                foreach ($p in $prov) {
                    Remove-AppxProvisionedPackage -Online -PackageName $p.PackageName -ErrorAction SilentlyContinue | Out-Null
                    $logs.Add("تمت إزالة الحزمة التمهيدية: $($p.PackageName)")
                }
            }

            $Script:AppCache.Remove($id) | Out-Null
            return @{
                ok = $true
                message = "تم حذف «$($app.name)» بنجاح."
                log = ($logs -join "`n")
            }
        } else {
            $cmd = if ($silent -and $app.quietUninstallString) { $app.quietUninstallString } else { $app.uninstallString }
            if ($silent -and -not $app.quietUninstallString -and $cmd -match 'msiexec(\.exe)?\s+/I(\{[A-Fa-f0-9\-]+\})') {
                $cmd = "msiexec.exe /X$($matches[2]) /qn /norestart"
            } elseif ($cmd -match 'msiexec(\.exe)?\s+/I(\{[A-Fa-f0-9\-]+\})') {
                $cmd = "msiexec.exe /X$($matches[2])"
            }

            $logs.Add("تنفيذ أمر الحذف: $cmd")
            $proc = Start-Process -FilePath 'cmd.exe' -ArgumentList "/c $cmd" -Wait -PassThru -WindowStyle Normal
            $exitCode = $proc.ExitCode
            $logs.Add("رمز الخروج (Exit Code): $exitCode")

            if ($exitCode -eq 0 -or $exitCode -eq 3010) {
                if ($Payload.removeLeftovers -and $app.installLocation -and (Test-Path -LiteralPath $app.installLocation)) {
                    # Safety guard: never delete root/Windows/Program Files directly
                    $safeLoc = $app.installLocation.TrimEnd('\')
                    if ($safeLoc.Length -gt 12 -and $safeLoc -notmatch '^[A-Za-z]:\\(Windows|Program Files|Program Files \(x86\)|Users)$') {
                        Remove-Item -LiteralPath $safeLoc -Recurse -Force -ErrorAction SilentlyContinue
                        $logs.Add("تم تنظيف بقايا المجلد: $safeLoc")
                    }
                }
                $Script:AppCache.Remove($id) | Out-Null
                return @{
                    ok = $true
                    exitCode = $exitCode
                    message = "تم حذف «$($app.name)» بنجاح."
                    log = ($logs -join "`n")
                }
            } else {
                return @{
                    ok = $false
                    exitCode = $exitCode
                    message = "انتهى برنامج الإزالة برمز ($exitCode) — قد يكون المستخدم ألغى العملية."
                    log = ($logs -join "`n")
                }
            }
        }
    } catch {
        $errMsg = $_.Exception.Message
        $logs.Add("خطأ: $errMsg")
        return @{
            ok = $false
            message = "تعذّر حذف «$($app.name)»: $errMsg"
            log = ($logs -join "`n")
        }
    }
}

function Send-Json($Resp, $Obj, [int]$Status = 200) {
    $json = $Obj | ConvertTo-Json -Depth 6 -Compress
    $bytes = [System.Text.Encoding]::UTF8.GetBytes($json)
    $Resp.StatusCode = $Status
    $Resp.ContentType = 'application/json; charset=utf-8'
    $Resp.Headers.Add('Cache-Control', 'no-store')
    $Resp.ContentLength64 = $bytes.Length
    $Resp.OutputStream.Write($bytes, 0, $bytes.Length)
    $Resp.Close()
}

# Find a free localhost port (avoiding 45157/45158)
$Port = 48731
$Listener = $null
for ($i = 0; $i -lt 30; $i++) {
    try {
        $tryPort = $Port + $i
        $l = New-Object System.Net.HttpListener
        $l.Prefixes.Add("http://127.0.0.1:$tryPort/")
        $l.Start()
        $Listener = $l
        $Port = $tryPort
        break
    } catch {
        continue
    }
}

if (-not $Listener) {
    Write-Host "[X] تعذّر فتح منفذ محلي للخادم." -ForegroundColor Red
    exit 1
}

$Url = "http://127.0.0.1:$Port/"
Write-Host "  [+] الخادم يعمل على: $Url" -ForegroundColor Green
Write-Host "  [+] صلاحيات المسؤول: $IsAdmin" -ForegroundColor Cyan

# Launch in standalone desktop window (Edge / Chrome app mode), fallback to default browser
$edge = "${env:ProgramFiles(x86)}\Microsoft\Edge\Application\msedge.exe"
if (-not (Test-Path $edge)) { $edge = "$env:ProgramFiles\Microsoft\Edge\Application\msedge.exe" }
$chrome = "$env:ProgramFiles\Google\Chrome\Application\chrome.exe"
if (-not (Test-Path $chrome)) { $chrome = "${env:ProgramFiles(x86)}\Google\Chrome\Application\chrome.exe" }

if (Test-Path $edge) {
    Start-Process -FilePath $edge -ArgumentList "--app=$Url", "--window-size=1320,840", "--disable-extensions"
} elseif (Test-Path $chrome) {
    Start-Process -FilePath $chrome -ArgumentList "--app=$Url", "--window-size=1320,840"
} else {
    Start-Process $Url
}

Write-Host "  [*] اترك هذه النافذة مفتوحة أثناء استخدام الأداة..." -ForegroundColor DarkGray

$Running = $true
try {
    while ($Running -and $Listener.IsListening) {
        $Context = $Listener.GetContext()
        $Req = $Context.Request
        $Resp = $Context.Response
        $Path = $Req.Url.AbsolutePath

        if ($Path -eq '/' -or $Path -eq '/index.html') {
            if (Test-Path -LiteralPath $UiPath) {
                $htmlBytes = [System.IO.File]::ReadAllBytes($UiPath)
                $Resp.StatusCode = 200
                $Resp.ContentType = 'text/html; charset=utf-8'
                $Resp.ContentLength64 = $htmlBytes.Length
                $Resp.OutputStream.Write($htmlBytes, 0, $htmlBytes.Length)
                $Resp.Close()
            } else {
                Send-Json $Resp @{ error = 'UI file missing' } 404
            }
            continue
        }

        if ($Path -eq '/api/status') {
            $os = Get-CimInstance Win32_OperatingSystem -ErrorAction SilentlyContinue
            $sysDrive = Get-PSDrive -Name C -ErrorAction SilentlyContinue
            $freeGB = if ($sysDrive) { [math]::Round($sysDrive.Free / 1GB, 1) } else { 0 }
            Send-Json $Resp @{
                live = $true
                isAdmin = $IsAdmin
                computerName = $env:COMPUTERNAME
                osName = if ($os) { $os.Caption } else { 'Windows' }
                osBuild = if ($os) { $os.BuildNumber } else { '' }
                freeGB = $freeGB
                psVersion = $PSVersionTable.PSVersion.ToString()
            }
            continue
        }

        if ($Path -eq '/api/apps') {
            $apps = Load-AllApps
            $slim = foreach ($a in $apps) {
                [PSCustomObject]@{
                    id = $a.id
                    name = $a.name
                    packageName = $a.packageName
                    publisher = $a.publisher
                    version = $a.version
                    sizeMB = $a.sizeMB
                    installDate = $a.installDate
                    type = $a.type
                    isSystem = $a.isSystem
                    isProtected = $a.isProtected
                    installLocation = $a.installLocation
                    iconUrl = "/api/icon?id=$([Uri]::EscapeDataString($a.id))"
                }
            }
            Send-Json $Resp @{ ok = $true; count = $slim.Count; apps = $slim }
            continue
        }

        if ($Path -eq '/api/icon') {
            $id = $Req.QueryString['id']
            if ($id -and $Script:AppCache.ContainsKey($id)) {
                $pngBytes = Extract-IconBytes $Script:AppCache[$id]
                if ($pngBytes -and $pngBytes.Length -gt 0) {
                    $Resp.StatusCode = 200
                    $Resp.ContentType = 'image/png'
                    $Resp.Headers.Add('Cache-Control', 'public, max-age=3600')
                    $Resp.ContentLength64 = $pngBytes.Length
                    $Resp.OutputStream.Write($pngBytes, 0, $pngBytes.Length)
                    $Resp.Close()
                    continue
                }
            }
            $Resp.StatusCode = 404
            $Resp.Close()
            continue
        }

        if ($Path -eq '/api/uninstall' -and $Req.HttpMethod -eq 'POST') {
            $reader = New-Object System.IO.StreamReader($Req.InputStream, [System.Text.Encoding]::UTF8)
            $body = $reader.ReadToEnd()
            $reader.Close()
            $payload = $body | ConvertFrom-Json
            $res = Invoke-RealUninstall $payload
            Send-Json $Resp $res
            continue
        }

        if ($Path -eq '/api/restore-point' -and $Req.HttpMethod -eq 'POST') {
            try {
                if (-not $IsAdmin) {
                    Send-Json $Resp @{ ok = $false; message = 'يتطلب إنشاء نقطة الاستعادة صلاحيات المسؤول.' }
                    continue
                }
                Checkpoint-Computer -Description "WinEraser AR - $(Get-Date -Format 'yyyy-MM-dd HH:mm')" -RestorePointType 'MODIFY_SETTINGS' -ErrorAction Stop
                Send-Json $Resp @{ ok = $true; message = 'تم إنشاء نقطة استعادة النظام بنجاح!' }
            } catch {
                Send-Json $Resp @{ ok = $false; message = "تعذّر إنشاء نقطة الاستعادة: $($_.Exception.Message)" }
            }
            continue
        }

        if ($Path -eq '/api/open-location' -and $Req.HttpMethod -eq 'POST') {
            $reader = New-Object System.IO.StreamReader($Req.InputStream, [System.Text.Encoding]::UTF8)
            $body = $reader.ReadToEnd()
            $reader.Close()
            $payload = $body | ConvertFrom-Json
            $loc = [string]$payload.path
            if ($loc -and (Test-Path -LiteralPath $loc)) {
                Start-Process explorer.exe -ArgumentList "`"$loc`""
                Send-Json $Resp @{ ok = $true }
            } else {
                Send-Json $Resp @{ ok = $false; message = 'المسار غير متوفر.' }
            }
            continue
        }

        if ($Path -eq '/api/shutdown' -and $Req.HttpMethod -eq 'POST') {
            Send-Json $Resp @{ ok = $true; message = 'جاري إغلاق الخادم...' }
            $Running = $false
            continue
        }

        Send-Json $Resp @{ error = 'Not Found' } 404
    }
} finally {
    if ($Listener) {
        $Listener.Stop()
        $Listener.Close()
    }
}
