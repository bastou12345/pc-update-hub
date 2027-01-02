# ============================================================
#  PC Update Hub  -  v2
#  Detecte le matériel, centralise les mises à jour, et se met
#  a jour tout seul depuis GitHub.
#  Lancer avec "Lancer PC Update Hub.bat" (double-clic).
# ============================================================
param([switch]$Background, [switch]$Relaunch)
$script:AppVersion = '2.16.0'
$script:Bg = [bool]$Background
$script:RepoRawUrl = 'https://raw.githubusercontent.com/bastou12345/pc-update-hub/main'
$script:ScriptPath = $PSCommandPath

# --- Nettete sur ecrans haute resolution (avant toute fenetre) ---
try {
    Add-Type -Namespace Win32 -Name Dwm -MemberDefinition '[DllImport("dwmapi.dll")] public static extern int DwmSetWindowAttribute(IntPtr hwnd, int attr, ref int val, int size); [DllImport("uxtheme.dll", CharSet = CharSet.Unicode)] public static extern int SetWindowTheme(IntPtr hwnd, string app, string idlist);'
} catch {}
try {
    Add-Type -Namespace Win32 -Name Native -MemberDefinition '[DllImport("user32.dll")] public static extern bool DestroyIcon(IntPtr hIcon);'
} catch {}
try {
    Add-Type -Namespace Win32 -Name Mem -MemberDefinition '[DllImport("psapi.dll")] public static extern bool EmptyWorkingSet(IntPtr hProcess);'
} catch {}
try {
    Add-Type -Namespace Win32 -Name Dpi -MemberDefinition '[DllImport("user32.dll")] public static extern bool SetProcessDPIAware();'
    [Win32.Dpi]::SetProcessDPIAware() | Out-Null
} catch {}

# --- Relance automatique en administrateur ---
$isAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
if (-not $isAdmin) {
    try {
        $bgArg = ''
        if ($Background) { $bgArg = ' -Background' }
        if ($Relaunch) { $bgArg += ' -Relaunch' }
        Start-Process powershell -Verb RunAs -WindowStyle Hidden -ArgumentList "-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File `"$PSCommandPath`"$bgArg"
    } catch {}
    exit
}

# --- Une seule instance a la fois (si deja ouverte : on la reaffiche) ---
$script:Mutex = New-Object System.Threading.Mutex($false, 'Global\PCUpdateHubSingleton')
$got = $false
$waitMs = 0
if ($Relaunch) { $waitMs = 8000 }
try { $got = $script:Mutex.WaitOne($waitMs) } catch [System.Threading.AbandonedMutexException] { $got = $true }
if (-not $got) {
    try { $ev0 = [System.Threading.EventWaitHandle]::OpenExisting('Global\PCUpdateHubShow'); [void]$ev0.Set() } catch {}
    exit
}
$script:ShowEvent = New-Object System.Threading.EventWaitHandle($false, [System.Threading.EventResetMode]::AutoReset, 'Global\PCUpdateHubShow')

try { [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12 } catch {}

Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing
[System.Windows.Forms.Application]::EnableVisualStyles()

if (-not ('BufferedPanel' -as [type])) {
    Add-Type -ReferencedAssemblies 'System.Windows.Forms', 'System.Drawing' -TypeDefinition @"
using System.Windows.Forms;
public class BufferedPanel : Panel {
    public BufferedPanel() {
        this.SetStyle(ControlStyles.AllPaintingInWmPaint | ControlStyles.UserPaint | ControlStyles.OptimizedDoubleBuffer | ControlStyles.ResizeRedraw, true);
        this.UpdateStyles();
    }
}
"@
}

# ============================================================
#  COULEURS + OUTILS DE DESSIN
# ============================================================
function Rgb([int]$r, [int]$g, [int]$b, [int]$a = 255) { return [System.Drawing.Color]::FromArgb($a, $r, $g, $b) }

$script:C = @{
    Bg         = (Rgb 14 15 22)
    Side       = (Rgb 20 22 32)
    Card       = (Rgb 27 30 43)
    CardBorder = (Rgb 44 49 70)
    Text       = (Rgb 236 240 250)
    Muted      = (Rgb 140 148 172)
    Accent     = (Rgb 108 99 255)
    Accent2    = (Rgb 0 200 255)
    Banner     = (Rgb 17 18 27)
    Good       = (Rgb 60 220 150)
    Warn       = (Rgb 255 190 70)
}

function New-RoundRect([single]$x, [single]$y, [single]$w, [single]$h, [single]$r) {
    $p = New-Object System.Drawing.Drawing2D.GraphicsPath
    $d = [Math]::Min($r * 2, [Math]::Min($w, $h))
    if ($d -lt 1) { $d = 1 }
    $p.AddArc($x, $y, $d, $d, 180, 90)
    $p.AddArc($x + $w - $d, $y, $d, $d, 270, 90)
    $p.AddArc($x + $w - $d, $y + $h - $d, $d, $d, 0, 90)
    $p.AddArc($x, $y + $h - $d, $d, $d, 90, 90)
    $p.CloseFigure()
    return $p
}

function New-RainbowBrush([int]$width, [single]$phase) {
    $w = [Math]::Max(10, $width)
    $br = [System.Drawing.Drawing2D.LinearGradientBrush]::new([System.Drawing.Rectangle]::new(0, 0, $w, 10), [System.Drawing.Color]::Red, [System.Drawing.Color]::Red, [single]0)
    $cb = [System.Drawing.Drawing2D.ColorBlend]::new(7)
    $cb.Colors = [System.Drawing.Color[]]@(
        (Rgb 255 31 90), (Rgb 255 170 0), (Rgb 120 255 60), (Rgb 0 230 190),
        (Rgb 0 150 255), (Rgb 170 70 255), (Rgb 255 31 90))
    $cb.Positions = [single[]]@(0, 0.1667, 0.3333, 0.5, 0.6667, 0.8333, 1)
    $br.InterpolationColors = $cb
    $br.WrapMode = [System.Drawing.Drawing2D.WrapMode]::Tile
    $br.TranslateTransform($phase, 0)
    return $br
}

function New-FlatButton([string]$text, [int]$w, [int]$h, [bool]$primary = $false) {
    $b = New-Object System.Windows.Forms.Button
    $b.Text = $text
    $b.Size = New-Object System.Drawing.Size($w, $h)
    $b.FlatStyle = 'Flat'
    $b.FlatAppearance.BorderSize = 1
    $b.Cursor = [System.Windows.Forms.Cursors]::Hand
    $b.Font = New-Object System.Drawing.Font('Segoe UI Semibold', 10)
    $b.ForeColor = $script:C.Text
    if ($primary) {
        $b.BackColor = $script:C.Accent
        $b.FlatAppearance.BorderColor = $script:C.Accent
        $b.FlatAppearance.MouseOverBackColor = (Rgb 130 122 255)
    } else {
        $b.BackColor = (Rgb 38 42 60)
        $b.FlatAppearance.BorderColor = $script:C.CardBorder
        $b.FlatAppearance.MouseOverBackColor = (Rgb 52 58 82)
    }
    return $b
}

# Carte peinte (titre + valeur) : le texte est dessine, pas de Label -> pas de rectangles parasites
function New-Card([int]$w, [int]$h, [string]$title, [string]$value, [single]$valueSize = 11) {
    $p = New-Object BufferedPanel
    $p.Size = New-Object System.Drawing.Size($w, $h)
    $p.Margin = New-Object System.Windows.Forms.Padding(0, 0, 16, 16)
    $p.BackColor = $script:C.Bg
    $p.Tag = @{ Title = $title; Value = $value; Sub = ''; Size = $valueSize; Reserve = 0; Color = $null }
    $p.Add_Paint({
        param($s, $e)
        $g = $e.Graphics
        $g.SmoothingMode = 'AntiAlias'
        $g.TextRenderingHint = 'ClearTypeGridFit'
        $path = New-RoundRect 0.5 0.5 ($s.Width - 2) ($s.Height - 2) 14
        $fill = New-Object System.Drawing.SolidBrush $script:C.Card
        $pen = New-Object System.Drawing.Pen $script:C.CardBorder
        $g.FillPath($fill, $path)
        $g.DrawPath($pen, $path)
        $t = $s.Tag
        $fTitle = New-Object System.Drawing.Font('Segoe UI', 9)
        $fVal = New-Object System.Drawing.Font('Segoe UI Semibold', [single]$t.Size)
        $fSub = New-Object System.Drawing.Font('Segoe UI', 9)
        $bMuted = New-Object System.Drawing.SolidBrush $script:C.Muted
        $vc = $script:C.Text
        if ($t.Color) { $vc = $t.Color }
        $bText = New-Object System.Drawing.SolidBrush $vc
        $g.DrawString([string]$t.Title.ToUpper(), $fTitle, $bMuted, 18, 14)
        $rect = New-Object System.Drawing.RectangleF(18, 38, ($s.Width - 36), ($s.Height - 46 - $t.Reserve))
        $g.DrawString([string]$t.Value, $fVal, $bText, $rect)
        if ($t.Sub) {
            $g.DrawString([string]$t.Sub, $fSub, $bMuted, 18, ($s.Height - 30 - $t.Reserve))
        }
        foreach ($o in @($path, $fill, $pen, $fTitle, $fVal, $fSub, $bMuted, $bText)) { $o.Dispose() }
    })
    return $p
}

function Set-CardValue($card, [string]$value, [string]$sub = '', $color = $null) {
    $card.Tag.Value = $value
    $card.Tag.Sub = $sub
    $card.Tag.Color = $color
    $card.Invalidate()
}

# ============================================================
#  PARAMETRES
# ============================================================
$script:DataDir      = Join-Path $env:APPDATA 'PCUpdateHub'
$script:SettingsFile = Join-Path $script:DataDir 'settings.json'
$script:Settings     = @{ AutoUpdateApp = $true; AutoScanSoftware = $true; LastAutoTarget = ''; RunInBackground = $true; AutostartAsked = $false; CheckEveryHours = 6 }

function Load-Settings {
    try {
        if (Test-Path $script:SettingsFile) {
            $o = Get-Content $script:SettingsFile -Raw -Encoding UTF8 | ConvertFrom-Json
            foreach ($k in @('AutoUpdateApp', 'AutoScanSoftware', 'RunInBackground', 'AutostartAsked')) {
                if ($null -ne $o.$k) { $script:Settings[$k] = [bool]$o.$k }
            }
            if ($null -ne $o.LastAutoTarget) { $script:Settings.LastAutoTarget = [string]$o.LastAutoTarget }
            if ($null -ne $o.CheckEveryHours) { $script:Settings.CheckEveryHours = [int]$o.CheckEveryHours }
        }
    } catch {}
}

function Save-Settings {
    try {
        New-Item -ItemType Directory -Force -Path $script:DataDir | Out-Null
        ($script:Settings | ConvertTo-Json) | Set-Content -Path $script:SettingsFile -Encoding UTF8
    } catch {}
}

# ============================================================
#  DETECTION DU MATERIEL
# ============================================================
$script:Hw = $null
$script:CpuVendor = ''
$script:BoardVendor = ''
$script:BoardProduct = ''
$script:GpuList = @()

function Get-HardwareInfo {
    $hw = [pscustomobject]@{
        Windows = ''; Processeur = ''; Coeurs = ''; CarteMere = ''; BIOS = ''
        Graphique = @(); Memoire = ''; Stockage = @(); Espace = @(); EspaceCourt = ''
    }
    $script:GpuList = @()

    try {
        $os = Get-CimInstance Win32_OperatingSystem
        $hw.Windows = ("{0} (build {1})" -f $os.Caption.Trim(), $os.BuildNumber)
    } catch {}

    try {
        $cpu = Get-CimInstance Win32_Processor | Select-Object -First 1
        $script:CpuVendor = [string]$cpu.Manufacturer
        $hw.Processeur = $cpu.Name.Trim()
        $hw.Coeurs = ("{0} cœurs / {1} threads" -f $cpu.NumberOfCores, $cpu.NumberOfLogicalProcessors)
    } catch {}

    try {
        $bb = Get-CimInstance Win32_BaseBoard
        $bios = Get-CimInstance Win32_BIOS
        $script:BoardVendor = [string]$bb.Manufacturer
        $script:BoardProduct = [string]$bb.Product
        $hw.CarteMere = ("{0} {1}" -f $bb.Manufacturer, $bb.Product)
        $hw.BIOS = ("BIOS {0} ({1:dd/MM/yyyy})" -f $bios.SMBIOSBIOSVersion, $bios.ReleaseDate)
    } catch {}

    try {
        $gpus = @()
        foreach ($g in (Get-CimInstance Win32_VideoController)) {
            if ($g.Name -match 'Basic Display|Remote|Virtual') { continue }
            $script:GpuList += [string]$g.Name
            $ver = [string]$g.DriverVersion
            if ($g.Name -match 'NVIDIA' -and $ver) {
                $digits = $ver -replace '\.', ''
                if ($digits.Length -ge 5) {
                    $n = $digits.Substring($digits.Length - 5)
                    $ver = "{0}.{1}" -f $n.Substring(0, 3), $n.Substring(3)
                }
            }
            $gpus += ("{0} - pilote {1}" -f $g.Name, $ver)
        }
        $hw.Graphique = $gpus
    } catch {}

    try {
        $ram = @(Get-CimInstance Win32_PhysicalMemory)
        if ($ram.Count -gt 0) {
            $totalGo = [math]::Round((($ram | Measure-Object Capacity -Sum).Sum) / 1GB)
            $type = switch ($ram[0].SMBIOSMemoryType) { 34 { 'DDR5' } 26 { 'DDR4' } 24 { 'DDR3' } default { 'RAM' } }
            $speed = ($ram | Measure-Object ConfiguredClockSpeed -Maximum).Maximum
            $hw.Memoire = ("{0} Go {1} à {2} MHz ({3} barrette(s))" -f $totalGo, $type, $speed, $ram.Count)
        }
    } catch {}

    try {
        $disks = @()
        foreach ($d in (Get-PhysicalDisk)) {
            $disks += ("{0} - {1} Go - {2} - {3}" -f $d.FriendlyName, [math]::Round($d.Size / 1GB), $d.MediaType, $d.HealthStatus)
        }
        $hw.Stockage = $disks
    } catch {}

    try {
        $vols = @(); $short = @()
        foreach ($v in (Get-CimInstance Win32_LogicalDisk -Filter 'DriveType=3')) {
            if (-not $v.Size) { continue }
            $totGo = [math]::Round($v.Size / 1GB)
            $libGo = [math]::Round($v.FreeSpace / 1GB)
            $pct = [math]::Round(100 * $v.FreeSpace / $v.Size)
            $vols += ("{0} {1} Go libres sur {2} Go ({3} %)" -f $v.DeviceID, $libGo, $totGo, $pct)
            $short += ("{0} {1} Go libres sur {2}" -f $v.DeviceID, $libGo, $totGo)
        }
        $hw.Espace = $vols
        $hw.EspaceCourt = ($short -join ' · ')
    } catch {}

    return $hw
}

function Format-HardwareText($hw) {
    $L = New-Object System.Collections.Generic.List[string]
    $pad = ' ' * 19
    $L.Add(('{0,-17}: {1}' -f 'Windows', $hw.Windows))
    $L.Add(('{0,-17}: {1}' -f 'Processeur', $hw.Processeur))
    $L.Add($pad + $hw.Coeurs)
    $L.Add(('{0,-17}: {1}' -f 'Carte mère', $hw.CarteMere))
    $L.Add($pad + $hw.BIOS)
    foreach ($g in $hw.Graphique) { $L.Add(('{0,-17}: {1}' -f 'Carte graphique', $g)) }
    $L.Add(('{0,-17}: {1}' -f 'Mémoire', $hw.Memoire))
    foreach ($d in $hw.Stockage) { $L.Add(('{0,-17}: {1}' -f 'Stockage', $d)) }
    foreach ($v in $hw.Espace) { $L.Add(('{0,-17}: {1}' -f 'Place restante', $v)) }
    return ($L -join "`r`n")
}

# ============================================================
#  ETAT GLOBAL + BANDEAU DU BAS
# ============================================================
$script:Busy        = $false   # file de taches winget en cours
$script:AppBusy     = $false   # mise à jour de l'application en cours
$script:Progress    = 0
$script:Indeter     = $false
$script:Phase       = [single]0
$script:StatusText  = 'Prêt'
$script:SubText     = 'PC Update Hub est à jour.'
$script:StatusColor = $script:C.Good

function Set-Status([string]$text, [string]$sub = '') {
    $script:StatusText = $text
    $script:SubText = $sub
    if ($script:Banner) { $script:Banner.Invalidate() }
}

function Paint-Banner($g, [int]$W, [int]$H) {
    $g.SmoothingMode = 'AntiAlias'
    $g.TextRenderingHint = 'ClearTypeGridFit'
    $active = ($script:Busy -or $script:AppBusy -or $script:SpaceBusy)

    $bgBrush = New-Object System.Drawing.SolidBrush $script:C.Banner
    $g.FillRectangle($bgBrush, 0, 0, $W, $H)
    $bgBrush.Dispose()

    if ($active) {
        $rb = New-RainbowBrush $W $script:Phase
        $g.FillRectangle($rb, 0, 0, $W, 24)
        $fade = [System.Drawing.Drawing2D.LinearGradientBrush]::new(
            [System.Drawing.Rectangle]::new(0, 0, $W, 25),
            (Rgb 17 18 27 0), (Rgb 17 18 27 255), [single]90)
        $g.FillRectangle($fade, 0, 0, $W, 25)
        $g.FillRectangle($rb, 0, 0, $W, 3)
        $fade.Dispose(); $rb.Dispose()
    } else {
        $dim = New-Object System.Drawing.SolidBrush (Rgb 48 52 74)
        $g.FillRectangle($dim, 0, 0, $W, 2)
        $dim.Dispose()
    }

    $fTitle = New-Object System.Drawing.Font('Segoe UI Semibold', 11)
    $fSub = New-Object System.Drawing.Font('Segoe UI', 9)
    $bText = New-Object System.Drawing.SolidBrush $script:C.Text
    $bMuted = New-Object System.Drawing.SolidBrush $script:C.Muted
    $g.DrawString($script:StatusText, $fTitle, $bText, 24, 13)
    $g.DrawString($script:SubText, $fSub, $bMuted, 24, 37)

    $trackX = 24; $trackW = $W - 48; $trackY = $H - 20; $trackH = 8
    if ($trackW -gt 20) {
        $trackPath = New-RoundRect $trackX $trackY $trackW $trackH 4
        $trackBrush = New-Object System.Drawing.SolidBrush (Rgb 36 40 58)
        $g.FillPath($trackBrush, $trackPath)
        $trackBrush.Dispose()

        $g.SetClip($trackPath)
        if ($script:Indeter -and $active) {
            $chunk = 180
            $x = $trackX + (($script:Phase * 3) % ($trackW + $chunk)) - $chunk
            $rb2 = New-RainbowBrush $W $script:Phase
            $g.FillRectangle($rb2, [single]$x, $trackY, $chunk, $trackH)
            $rb2.Dispose()
        } elseif ($script:Progress -gt 0) {
            $fw = [single]($trackW * [Math]::Min(100, $script:Progress) / 100)
            if ($active) {
                $rb3 = New-RainbowBrush $W $script:Phase
                $g.FillRectangle($rb3, $trackX, $trackY, $fw, $trackH)
                $rb3.Dispose()
            } else {
                $done = New-Object System.Drawing.SolidBrush $script:StatusColor
                $g.FillRectangle($done, $trackX, $trackY, $fw, $trackH)
                $done.Dispose()
            }
        }
        $g.ResetClip()
        $trackPath.Dispose()
    }

    if ($script:Progress -gt 0 -and -not $script:Indeter) {
        $pct = "{0} %" -f $script:Progress
        $sz = $g.MeasureString($pct, $fTitle)
        $xRight = $W - 24 - $sz.Width
        if ($script:BtnApp -and $script:BtnApp.Visible) { $xRight = $script:BtnApp.Left - 16 - $sz.Width }
        $g.DrawString($pct, $fTitle, $bText, [single]$xRight, 13)
    }
    foreach ($o in @($fTitle, $fSub, $bText, $bMuted)) { $o.Dispose() }
}

# ============================================================
#  LISTE DES LOGICIELS (winget)
# ============================================================
function Get-Slice([string]$s, [int]$a, [int]$b) {
    if ($a -ge $s.Length) { return '' }
    if ($b -lt 0 -or $b -gt $s.Length) { $b = $s.Length }
    if ($b -le $a) { return '' }
    return $s.Substring($a, $b - $a).Trim()
}

function Parse-WingetList([string]$text) {
    $items = @()
    $lines = $text -split "`r?`n"
    $dash = -1
    for ($i = 0; $i -lt $lines.Count; $i++) {
        if ($lines[$i] -match '^-{5,}\s*$') { $dash = $i; break }
    }
    if ($dash -lt 1) { return @() }
    $hdr = $lines[$dash - 1]
    $cols = [regex]::Matches($hdr, '\S+(?: \S+)*')
    if ($cols.Count -lt 4) { return @() }
    $st = @($cols | ForEach-Object { $_.Index })

    for ($j = $dash + 1; $j -lt $lines.Count; $j++) {
        $line = $lines[$j]
        if ($line.Trim() -eq '') { continue }
        if ($line.Length -le $st[1]) { break }
        if ($line -match '^\d+\s+(mises?|upgrades?|package|paquet)') { break }
        $end4 = -1
        if ($st.Count -gt 4) { $end4 = $st[4] }
        $it = [pscustomobject]@{
            Name      = (Get-Slice $line 0 $st[1])
            Id        = (Get-Slice $line $st[1] $st[2])
            Version   = (Get-Slice $line $st[2] $st[3])
            Available = (Get-Slice $line $st[3] $end4)
        }
        if ($it.Id -match '^[\w\.\-\+]+$') { $items += $it }
    }
    return $items
}

# ============================================================
#  FILE DE TACHES winget (une tache a la fois, progression reelle)
# ============================================================
$script:Queue    = New-Object System.Collections.Queue
$script:Current  = $null
$script:JobsTotal = 0
$script:JobsDone  = 0
$script:OkCount   = 0
$script:FailCount = 0
$script:LogAccum  = ''
$script:Updates   = @()
$script:ActionButtons = @()

function Set-ActionsEnabled([bool]$enabled) {
    foreach ($b in $script:ActionButtons) { $b.Enabled = $enabled }
}

function Read-LiveLog([string]$file) {
    if (-not $file -or -not (Test-Path $file)) { return '' }
    try {
        $fs = [System.IO.File]::Open($file, 'Open', 'Read', 'ReadWrite')
        $sr = New-Object System.IO.StreamReader($fs, [System.Text.Encoding]::UTF8)
        $raw = $sr.ReadToEnd()
        $sr.Close(); $fs.Close()
    } catch { return '' }
    $blocks = [char[]]@([char]0x2588, [char]0x2592)
    $clean = $raw -split "`r`n|`r|`n" | Where-Object {
        $_.Trim() -ne '' -and
        $_ -notmatch '^\s*[-\\|/]\s*$' -and
        $_.IndexOfAny($blocks) -lt 0
    }
    return ($clean -join "`r`n")
}

function Show-Log([string]$live) {
    if (-not $script:LogBox) { return }
    $script:LogBox.Text = $script:LogAccum + $live
    $script:LogBox.SelectionStart = $script:LogBox.Text.Length
    $script:LogBox.ScrollToCaret()
}

function Write-Log([string]$text) {
    $script:LogAccum += $text + "`r`n"
    Show-Log ''
}

$script:Feed = New-Object System.Collections.ArrayList
$script:FeedPanel = $null
$script:LastScanTime = $null

function Add-Feed([string]$text, [string]$kind = 'info') {
    [void]$script:Feed.Insert(0, @{ Text = $text; Kind = $kind; Time = (Get-Date) })
    while ($script:Feed.Count -gt 12) { $script:Feed.RemoveAt($script:Feed.Count - 1) }
    if ($script:FeedPanel) { $script:FeedPanel.Invalidate() }
}

function Get-FriendlyName([string]$n) {
    $x = ($n -replace '\s+version\s+[\d\.]+\s*$', '').Trim()
    if (-not $x) { $x = $n }
    return $x
}

function Set-ItemStatus([string]$id, [string]$text) {
    if (-not $script:ListView) { return }
    foreach ($li in $script:ListView.Items) {
        if ([string]$li.Tag -eq $id) { $li.SubItems[3].Text = $text }
    }
}

function Start-Anim {
    try { if ($script:AnimTimer -and -not $script:AnimTimer.Enabled) { $script:AnimTimer.Start() } } catch {}
}

function Add-Job([string]$title, [string]$wingetArgs, [string]$kind, [string]$id = '', [string]$name = '') {
    $script:Queue.Enqueue(@{ Title = $title; Args = $wingetArgs; Kind = $kind; Id = $id; Name = $name; File = $null; Proc = $null })
}
function Update-Progress {
    if ($script:JobsTotal -gt 0) {
        $script:Progress = [int](100 * $script:JobsDone / $script:JobsTotal)
    }
}

function Start-Queue {
    if ($script:Busy -or $script:Queue.Count -eq 0) { return }
    if (-not (Get-Command winget -ErrorAction SilentlyContinue)) {
        $script:Queue.Clear()
        Set-Status 'winget est introuvable' "Installe 'Programme d'installation d'application' depuis le Microsoft Store."
        return
    }
    $script:JobsTotal = $script:Queue.Count
    $script:JobsDone = 0
    $script:OkCount = 0
    $script:FailCount = 0
    $script:Progress = 0
    $script:Indeter = ($script:JobsTotal -le 1)
    $script:Busy = $true
    Start-Anim
    $script:StatusColor = $script:C.Good
    Set-ActionsEnabled $false
    $script:JobTimer.Start()
    Start-NextJob
}

function Start-NextJob {
    if ($script:Queue.Count -eq 0) { Finish-Queue; return }
    $job = $script:Queue.Dequeue()
    $job.File = Join-Path $env:TEMP ('pchub_' + [guid]::NewGuid().ToString('N') + '.log')
    $cmd = 'chcp 65001 >nul & winget ' + $job.Args + ' > "' + $job.File + '" 2>&1'
    $job.Proc = Start-Process -FilePath cmd.exe -ArgumentList ('/s /c "' + $cmd + '"') -WindowStyle Hidden -PassThru
    $script:Current = $job
    $step = $script:JobsDone + 1
    Set-Status $job.Title ("Étape {0} sur {1}" -f $step, $script:JobsTotal)
    if ($job.Kind -eq 'scan') {
        Add-Feed 'Recherche des mises à jour en cours...' 'run'
    } elseif ($job.Kind -eq 'upgrade') {
        $nm = [string]$job.Name
        if (-not $nm) { $nm = 'tes logiciels' }
        Add-Feed ('Mise à jour de ' + $nm + ' en cours...') 'run'
        if ($job.Id) { Set-ItemStatus $job.Id 'En cours...' }
    }
}
function Complete-Job {
    $job = $script:Current
    $live = Read-LiveLog $job.File
    $code = $job.Proc.ExitCode
    $script:LogAccum += ">>> " + $job.Title + "`r`n" + $live + "`r`n`r`n"
    Remove-Item $job.File -Force -ErrorAction SilentlyContinue
    if ($job.Kind -eq 'scan') {
        $script:Updates = @(Parse-WingetList $live)
        Update-SoftwareView
        $n = @($script:Updates).Count
        if ($n -eq 0) { Add-Feed 'Tous tes logiciels sont à jour.' 'ok' }
        elseif ($n -eq 1) { Add-Feed '1 logiciel peut être mis à jour.' 'info' }
        else { Add-Feed ("$n logiciels peuvent être mis à jour.") 'info' }
    } elseif ($job.Kind -eq 'upgrade') {
        $nm = [string]$job.Name
        if (-not $nm) { $nm = 'Tes logiciels' }
        if ($code -eq 0) {
            $script:OkCount++
            Add-Feed ($nm + ' est à jour.') 'ok'
            if ($job.Id) { Set-ItemStatus $job.Id 'Terminé' }
        } else {
            $script:FailCount++
            Add-Feed ($nm + ' : la mise à jour n''a pas abouti, réessaie plus tard.') 'warn'
            if ($job.Id) { Set-ItemStatus $job.Id 'À revoir' }
        }
    }
    $script:JobsDone++
    Update-Progress
    $script:Current = $null
    Start-NextJob
}
function Finish-Queue {
    $script:JobTimer.Stop()
    $script:Busy = $false
    $script:Indeter = $false
    $script:Progress = 100
    Set-ActionsEnabled $true
    Show-Log ''
    if ($script:FailCount -gt 0) {
        $script:StatusColor = $script:C.Warn
        Set-Status 'Terminé avec quelques avertissements' ("{0} réussie(s), {1} à revoir. Clique sur Détails techniques pour comprendre." -f $script:OkCount, $script:FailCount)
    } elseif ($script:OkCount -gt 0) {
        $script:StatusColor = $script:C.Good
        Set-Status 'Mises à jour terminées' ("{0} logiciel(s) mis à jour." -f $script:OkCount)
    } else {
        $script:StatusColor = $script:C.Good
        $n = @($script:Updates).Count
        if ($n -gt 0) { Set-Status 'Recherche terminée' ("{0} mise(s) à jour disponible(s)." -f $n) }
        else { Set-Status 'Tout est à jour' 'Aucun logiciel à mettre à jour.' }
    }
    Update-Badge
    $script:Banner.Invalidate()
}
function Update-SoftwareView {
    if ($script:ListView) {
        $script:ListView.BeginUpdate()
        $script:ListView.Items.Clear()
        foreach ($u in $script:Updates) {
            $li = New-Object System.Windows.Forms.ListViewItem (Get-FriendlyName $u.Name)
            [void]$li.SubItems.Add($u.Version)
            [void]$li.SubItems.Add($u.Available)
            [void]$li.SubItems.Add('À mettre à jour')
            $li.Tag = $u.Id
            $li.Checked = $true
            [void]$script:ListView.Items.Add($li)
        }
        $script:ListView.EndUpdate()
    }
    $script:LastScanTime = Get-Date
    Update-Badge
}
$script:CommonArgs = '--silent --accept-package-agreements --accept-source-agreements --disable-interactivity'

function Start-Scan {
    if ($script:Busy) { return }
    Add-Job 'Recherche des mises à jour' 'upgrade --accept-source-agreements' 'scan'
    Start-Queue
}

function Start-UpgradeIds($items) {
    if ($script:Busy) { return }
    $items = @($items)
    if ($items.Count -eq 0) {
        Set-Status 'Rien à mettre à jour' 'Lance d''abord une recherche, ou coche au moins un logiciel.'
        return
    }
    foreach ($u in $items) {
        if ($u.Id -match '^[\w\.\-\+]+$') {
            $nm = Get-FriendlyName $u.Name
            Add-Job ('Mise à jour : ' + $nm) ('upgrade --id ' + $u.Id + ' --exact ' + $script:CommonArgs) 'upgrade' $u.Id $nm
        }
    }
    Add-Job 'Vérification finale' 'upgrade --accept-source-agreements' 'scan'
    Start-Queue
}
function Start-UpgradeAll {
    if ($script:Busy) { return }
    if (@($script:Updates).Count -gt 0) {
        Start-UpgradeIds $script:Updates
    } else {
        Add-Job 'Mise à jour de tous les logiciels' ('upgrade --all ' + $script:CommonArgs) 'upgrade' '' 'tous tes logiciels'
        Add-Job 'Vérification finale' 'upgrade --accept-source-agreements' 'scan'
        Start-Queue
    }
}

# ============================================================
#  AUTO-MISE A JOUR DE L'APPLICATION (GitHub)
# ============================================================
$script:UpdateInfo   = $null
$script:AppState     = 'idle'     # idle | checking | available | downloading | restarting
$script:AppAuto      = $false
$script:AppManual    = $false
$script:NetProc      = $null
$script:NetFile      = $null
$script:RestartAt    = $null

function Start-NetDownload([string]$url, [string]$outFile) {
    Remove-Item $outFile -Force -ErrorAction SilentlyContinue
    $ps = "[Net.ServicePointManager]::SecurityProtocol=[Net.SecurityProtocolType]::Tls12; try { Invoke-WebRequest -UseBasicParsing -Uri '$url' -OutFile '$outFile' -TimeoutSec 25 } catch { exit 1 }"
    $enc = [Convert]::ToBase64String([System.Text.Encoding]::Unicode.GetBytes($ps))
    $script:NetFile = $outFile
    $script:NetProc = Start-Process powershell -ArgumentList "-NoProfile -ExecutionPolicy Bypass -EncodedCommand $enc" -WindowStyle Hidden -PassThru
    $script:NetTimer.Start()
}

function Start-AppCheck([bool]$manual) {
    if ($script:AppState -ne 'idle') { return }
    $script:AppManual = $manual
    $script:AppState = 'checking'
    if ($manual) { Set-Status 'Recherche de mise à jour de PC Update Hub' 'Connexion à GitHub...' }
    $url = $script:RepoRawUrl + '/version.json?t=' + [DateTime]::UtcNow.Ticks
    Start-NetDownload $url (Join-Path $env:TEMP 'pchub_version.json')
}

function Start-AppDownload {
    $info = $script:UpdateInfo
    $script:AppState = 'downloading'
    $script:AppBusy = $true
    Start-Anim
    $script:Indeter = $true
    $script:Progress = 0
    if ($script:BtnApp) { $script:BtnApp.Visible = $false }
    Set-Status ("Mise à jour de PC Update Hub vers la version " + $info.version) 'Téléchargement...'
    $url = $script:RepoRawUrl + '/' + $info.file + '?t=' + [DateTime]::UtcNow.Ticks
    Start-NetDownload $url (Join-Path $env:TEMP 'pchub_new.ps1')
}

function Stop-AppUpdate([string]$title, [string]$sub) {
    $script:AppState = 'idle'
    $script:AppBusy = $false
    $script:Indeter = $false
    $script:Progress = 0
    Set-Status $title $sub
}

function Install-AppUpdate {
    $info = $script:UpdateInfo
    $tmp = $script:NetFile
    if (-not (Test-Path $tmp) -or (Get-Item $tmp).Length -lt 2000) {
        Stop-AppUpdate 'Mise à jour annulée' 'Fichier téléchargé invalide.'
        return
    }
    if ($info.sha256) {
        $h = (Get-FileHash -Algorithm SHA256 -Path $tmp).Hash
        if ($h -ne ([string]$info.sha256).ToUpper()) {
            Stop-AppUpdate 'Mise à jour annulée' 'Contrôle d''intégrité (SHA256) échoué.'
            return
        }
    }
    $errs = $null; $toks = $null
    [void][System.Management.Automation.Language.Parser]::ParseFile($tmp, [ref]$toks, [ref]$errs)
    if ($errs -and $errs.Count -gt 0) {
        Stop-AppUpdate 'Mise à jour annulée' 'La nouvelle version contient une erreur : elle n''est pas installée.'
        return
    }
    try {
        Copy-Item $script:ScriptPath ($script:ScriptPath + '.bak') -Force
        Copy-Item $tmp $script:ScriptPath -Force
    } catch {
        Stop-AppUpdate 'Mise à jour impossible' ('Écriture refusée : ' + $_.Exception.Message)
        return
    }
    $script:AppState = 'restarting'
    $script:Indeter = $false
    $script:Progress = 100
    Set-Status ("PC Update Hub " + $info.version + " installé") 'Redémarrage de l''application...'
    $script:RestartAt = (Get-Date).AddMilliseconds(1600)
    $script:NetTimer.Start()
}

function Handle-NetTick {
    if ($script:AppState -eq 'restarting') {
        if ((Get-Date) -ge $script:RestartAt) {
            $script:NetTimer.Stop()
            $bgArg = ' -Relaunch'
            if (-not $script:Form.Visible) { $bgArg += ' -Background' }
            $script:Quitting = $true
            $exe = Get-LauncherExe
            if ($exe) {
                Start-Process -FilePath $exe -ArgumentList $bgArg.Trim() -WindowStyle Hidden
            } else {
                Start-Process powershell -ArgumentList ('-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File "' + $script:ScriptPath + '"' + $bgArg) -WindowStyle Hidden
            }
            $script:Form.Close()
        }
        return
    }
    if (-not $script:NetProc -or -not $script:NetProc.HasExited) { return }
    $script:NetTimer.Stop()
    $ok = ($script:NetProc.ExitCode -eq 0 -and (Test-Path $script:NetFile))

    if ($script:AppState -eq 'checking') {
        $newer = $false
        if ($ok) {
            try {
                $script:UpdateInfo = Get-Content $script:NetFile -Raw -Encoding UTF8 | ConvertFrom-Json
                $newer = ([version]$script:UpdateInfo.version -gt [version]$script:AppVersion) -and ($script:UpdateInfo.file -match '^[A-Za-z0-9_\.\-]+$')
            } catch { $ok = $false }
        }
        if ($newer) {
            $alreadyTried = ([string]$script:Settings.LastAutoTarget -eq [string]$script:UpdateInfo.version)
            if ($script:AppAuto -and -not $alreadyTried) {
                $script:Settings.LastAutoTarget = [string]$script:UpdateInfo.version
                Save-Settings
                Start-AppDownload
            } else {
                $script:AppState = 'available'
                $script:BtnApp.Text = 'Installer la v' + $script:UpdateInfo.version
                $script:BtnApp.Visible = $true
                Set-Status ("Nouvelle version disponible : " + $script:UpdateInfo.version) ([string]$script:UpdateInfo.notes)
                Update-Badge
                Start-StartupScan
            }
            return
        }
        $script:AppState = 'idle'
        if ($script:AppManual) {
            if ($ok) { Set-Status 'PC Update Hub est à jour' ("Version " + $script:AppVersion) }
            else { Set-Status 'Vérification impossible' 'Pas de connexion à GitHub (ou dépôt introuvable).' }
        }
        Start-StartupScan
        return
    }

    if ($script:AppState -eq 'downloading') {
        if ($ok) { Install-AppUpdate }
        else { Stop-AppUpdate 'Téléchargement impossible' 'Réessaie plus tard.' }
        if ($script:AppState -eq 'idle') { Start-StartupScan }
    }
}

$script:StartupScanDone = $false
function Start-StartupScan {
    if ($script:StartupScanDone) { return }
    $script:StartupScanDone = $true
    if ($script:Settings.AutoScanSoftware) { Start-Scan }
}

# ============================================================
#  ACTIONS PILOTES (sites officiels)
# ============================================================
function Show-DriverInfo([string]$text) {
    if ($script:DriverMsg) { $script:DriverMsg.Text = $text }
    Write-Log $text
}

function Open-GpuDriver {
    $names = $script:GpuList -join ' '
    if ($names -match 'NVIDIA') {
        $model = ''
        if ($names -match 'RTX\s*(\d)(\d)(\d\d)\s*(Ti\s*SUPER|Ti|SUPER)?') {
            $model = ('GeForce RTX {0}{1}{2} {3}' -f $Matches[1], $Matches[2], $Matches[3], $Matches[4]).Trim()
            $serie = ('GeForce RTX {0}{1} Series' -f $Matches[1], $Matches[2])
        } elseif ($names -match 'GTX\s*(\d{3,4})\s*(Ti|SUPER)?') {
            $model = ('GeForce GTX {0} {1}' -f $Matches[1], $Matches[2]).Trim()
            $serie = 'GeForce GTX Series'
        }
        try { if ($model) { [System.Windows.Forms.Clipboard]::SetText($model) } } catch {}
        Start-Process 'https://www.nvidia.com/fr-fr/drivers/'
        if ($model) {
            Show-DriverInfo ("Page officielle NVIDIA ouverte. Choisis : Type de produit = GeForce | Série = $serie | Produit = $model | Système = Windows 11 | Type de pilote = Game Ready | puis Rechercher. Le modèle est copié dans le presse-papiers. Compare avec ta version actuelle affichée dans Matériel.")
        } else {
            Show-DriverInfo "Page officielle NVIDIA ouverte. Utilise la détection automatique ou l'application NVIDIA."
        }
    } elseif ($names -match 'Radeon') {
        Start-Process 'https://www.amd.com/fr/support/download/drivers.html'
        Show-DriverInfo "Page AMD ouverte. Clique sur Graphiques, puis ta Radeon, ou installe AMD Software Adrenalin qui détecte tout seul."
    } elseif ($names -match 'Intel') {
        Start-Process 'https://www.intel.com/content/www/us/en/support/detect.html'
        Show-DriverInfo "Page de détection Intel ouverte."
    } else {
        Show-DriverInfo "Carte graphique non reconnue. Actualise le matériel puis réessaie."
    }
}

function Open-ChipsetDriver {
    if ($script:CpuVendor -match 'AMD') {
        $p = [string]$script:BoardProduct
        $chip = ''
        if ($p -match '(X870E|X870|B850|B840|A620|B650E|B650|X670E|X670)') { $chip = $Matches[1].ToLower(); $sock = 'am5' }
        elseif ($p -match '(X570|B550|A520|B450|X470|B350|A320|X370)') { $chip = $Matches[1].ToLower(); $sock = 'am4' }
        if ($chip) {
            Start-Process ("https://www.amd.com/en/support/downloads/drivers.html/chipsets/$sock/$chip.html")
            Show-DriverInfo ("Page officielle AMD des pilotes chipset $($chip.ToUpper()) ouverte (socket $($sock.ToUpper())). Télécharge 'AMD Chipset Drivers' en haut de la liste. Pour le comparer, regarde la version dans 'Ajouter ou supprimer des programmes' (AMD Chipset Software).")
        } else {
            Start-Process 'https://www.amd.com/fr/support/download/drivers.html'
            Show-DriverInfo "Processeur AMD détecté. Dans la page : Chipsets, puis ton socket, puis ton chipset."
        }
    } elseif ($script:CpuVendor -match 'Intel') {
        Start-Process 'https://www.intel.com/content/www/us/en/support/detect.html'
        Show-DriverInfo "Processeur Intel détecté. Utilise l'Intel Driver and Support Assistant."
    } else {
        Show-DriverInfo "Fabricant de processeur non reconnu."
    }
}

function Open-BoardSupport {
    $v = [string]$script:BoardVendor
    $p = [string]$script:BoardProduct
    $url = $null
    $note = ''
    if ($v -match 'GIGABYTE' -and $p -eq 'B850 GAMING WIFI6') {
        $url = 'https://www.gigabyte.com/Motherboard/B850-GAMING-WIFI6-rev-1x/support'
        $note = "Page exacte de ta carte ouverte : onglet Downloads, puis BIOS (version la plus haute) et Driver (Chipset, Audio, LAN, WLAN+BT)."
    } else {
        $url = 'https://www.google.com/search?q=' + [uri]::EscapeDataString("$v $p support drivers BIOS")
        $note = "Recherche Google ouverte pour ta carte : clique sur le résultat du site officiel du fabricant, puis Support, puis Downloads."
    }
    try { [System.Windows.Forms.Clipboard]::SetText($p) } catch {}
    Start-Process $url
    Show-DriverInfo ("$v $p. $note BIOS : ne le mets à jour que si nécessaire, et ne coupe jamais le PC pendant l'opération.")
}

function Save-Report {
    $desktop = [Environment]::GetFolderPath('Desktop')
    $path = Join-Path $desktop ("Rapport_PC_{0:yyyyMMdd_HHmm}.txt" -f (Get-Date))
    $content = "Rapport PC Update Hub - {0:dd/MM/yyyy HH:mm}`r`n`r`n{1}" -f (Get-Date), (Format-HardwareText $script:Hw)
    Set-Content -Path $path -Value $content -Encoding UTF8
    Set-Status 'Rapport enregistré' $path
}

# ============================================================
#  FENETRE
# ============================================================
Load-Settings

$script:Form = New-Object System.Windows.Forms.Form
$script:Form.Text = "PC Update Hub"
$script:Form.StartPosition = 'CenterScreen'
$script:Form.ClientSize = New-Object System.Drawing.Size(1160, 760)
$script:Form.MinimumSize = New-Object System.Drawing.Size(1040, 700)
$script:Form.Font = New-Object System.Drawing.Font('Segoe UI', 10)
$script:Form.BackColor = $script:C.Bg
$script:Form.ForeColor = $script:C.Text

$icoPath = Join-Path (Split-Path -Parent $script:ScriptPath) 'PC_Update_Hub.ico'
$script:LogoBitmap = $null
if (Test-Path $icoPath) {
    try {
        $script:Form.Icon = New-Object System.Drawing.Icon($icoPath)
        $script:LogoBitmap = (New-Object System.Drawing.Icon($icoPath, 64, 64)).ToBitmap()
    } catch {}
}

# --- Zone de contenu (ajoutee en premier = remplit l'espace restant) ---
$script:Content = New-Object System.Windows.Forms.Panel
$script:Content.Dock = 'Fill'
$script:Content.BackColor = $script:C.Bg
$script:Form.Controls.Add($script:Content)

# --- Menu lateral ---
$side = New-Object BufferedPanel
$side.Dock = 'Left'
$side.Width = 236
$side.BackColor = $script:C.Side
$side.Add_Paint({
    param($s, $e)
    $g = $e.Graphics
    $g.SmoothingMode = 'AntiAlias'
    $g.TextRenderingHint = 'ClearTypeGridFit'
    if ($script:LogoBitmap) { $g.DrawImage($script:LogoBitmap, 22, 22, 48, 48) }
    $f1 = New-Object System.Drawing.Font('Segoe UI Semibold', 14)
    $f2 = New-Object System.Drawing.Font('Segoe UI', 9)
    $b1 = New-Object System.Drawing.SolidBrush $script:C.Text
    $b2 = New-Object System.Drawing.SolidBrush $script:C.Muted
    $g.DrawString('PC Update', $f1, $b1, 78, 20)
    $g.DrawString('Hub', $f1, $b1, 78, 42)
    $g.DrawString(('Version ' + $script:AppVersion), $f2, $b2, 22, ($s.Height - 34))
    foreach ($o in @($f1, $f2, $b1, $b2)) { $o.Dispose() }
})
$script:Form.Controls.Add($side)

# --- Bandeau du bas (RGB pendant les mises à jour) ---
$script:Banner = New-Object BufferedPanel
$script:Banner.Dock = 'Bottom'
$script:Banner.Height = 84
$script:Banner.BackColor = $script:C.Banner
$script:Banner.Add_Paint({
    param($s, $e)
    Paint-Banner $e.Graphics $s.Width $s.Height
})
$script:Form.Controls.Add($script:Banner)

$script:BtnApp = New-FlatButton 'Installer la mise à jour' 220 36 $true
$script:BtnApp.Anchor = 'Top, Right'
$script:BtnApp.Visible = $false
$script:Banner.Controls.Add($script:BtnApp)
$script:Banner.Add_Resize({ $script:BtnApp.Location = New-Object System.Drawing.Point(($script:Banner.Width - 24 - $script:BtnApp.Width), 12) })
$script:BtnApp.Location = New-Object System.Drawing.Point(900, 12)
$script:BtnApp.Add_Click({ if ($script:AppState -eq 'available') { Start-AppDownload } })

# ============================================================
#  PAGES
# ============================================================
$script:Pages = @{}
function New-Page([string]$key) {
    $p = New-Object System.Windows.Forms.Panel
    $p.Dock = 'Fill'
    $p.BackColor = $script:C.Bg
    $p.Padding = New-Object System.Windows.Forms.Padding(34, 28, 34, 16)
    $p.AutoScroll = $true
    $p.Visible = $false
    $script:Content.Controls.Add($p)
    $script:Pages[$key] = $p
    return $p
}

function New-Heading($parent, [string]$title, [string]$sub) {
    $l = New-Object System.Windows.Forms.Label
    $l.Text = $title
    $l.Font = New-Object System.Drawing.Font('Segoe UI Semibold', 20)
    $l.ForeColor = $script:C.Text
    $l.AutoSize = $true
    $l.Location = New-Object System.Drawing.Point(34, 22)
    $parent.Controls.Add($l)
    $s = New-Object System.Windows.Forms.Label
    $s.Text = $sub
    $s.Font = New-Object System.Drawing.Font('Segoe UI', 10)
    $s.ForeColor = $script:C.Muted
    $s.AutoSize = $true
    $s.Location = New-Object System.Drawing.Point(36, 64)
    $parent.Controls.Add($s)
}

# ---------- Page : Tableau de bord ----------
$pgDash = New-Page 'dash'
New-Heading $pgDash 'Tableau de bord' 'Ton PC en un coup d''œil, et toutes les mises à jour au même endroit.'

$script:HeroCard = New-Card 820 128 'Mises à jour à faire' 'Recherche en cours...' 26
$script:HeroCard.Tag.Reserve = 0
$script:HeroCard.Location = New-Object System.Drawing.Point(34, 100)
$script:HeroCard.Size = New-Object System.Drawing.Size(820, 128)
$pgDash.Controls.Add($script:HeroCard)

$btnHeroScan = New-FlatButton 'Rechercher' 150 40 $false
$btnHeroScan.Location = New-Object System.Drawing.Point(($script:HeroCard.Width - 18 - 150 - 14 - 190), ($script:HeroCard.Height - 58))
$btnHeroScan.Add_Click({ Start-Scan })
$script:HeroCard.Controls.Add($btnHeroScan)
$btnHeroAll = New-FlatButton 'Tout mettre à jour' 190 40 $true
$btnHeroAll.Location = New-Object System.Drawing.Point(($script:HeroCard.Width - 18 - 190), ($script:HeroCard.Height - 58))
$btnHeroAll.Add_Click({ Start-UpgradeAll })
$script:HeroCard.Controls.Add($btnHeroAll)
$script:ActionButtons += $btnHeroScan
$script:ActionButtons += $btnHeroAll

$tiles = New-Object System.Windows.Forms.FlowLayoutPanel
$tiles.Location = New-Object System.Drawing.Point(34, 244)
$tiles.Size = New-Object System.Drawing.Size(860, 120)
$tiles.Anchor = 'Top, Left'
$tiles.BackColor = $script:C.Bg
$tiles.WrapContents = $true
$tiles.AutoSize = $true
$tiles.AutoSizeMode = 'GrowAndShrink'
$tiles.AutoScroll = $false
$pgDash.Controls.Add($tiles)

$script:TileCpu   = New-Card 262 112 'Processeur' '...' 10.5
$script:TileGpu   = New-Card 262 112 'Carte graphique' '...' 10.5
$script:TileRam   = New-Card 262 112 'Mémoire' '...' 10.5
$script:TileBoard = New-Card 262 112 'Carte mère' '...' 10.5
$script:TileDisk  = New-Card 262 112 'Stockage' '...' 10.5
$script:TileOs    = New-Card 262 112 'Windows' '...' 10.5
foreach ($t in @($script:TileCpu, $script:TileGpu, $script:TileRam, $script:TileBoard, $script:TileDisk, $script:TileOs)) { $tiles.Controls.Add($t) }

function Update-Dashboard {
    $hw = $script:Hw
    if (-not $hw) { return }
    Set-CardValue $script:TileCpu $hw.Processeur $hw.Coeurs
    Set-CardValue $script:TileGpu (($hw.Graphique | ForEach-Object { ($_ -split ' - pilote ')[0] }) -join "`n") ''
    Set-CardValue $script:TileRam $hw.Memoire ''
    Set-CardValue $script:TileBoard $hw.CarteMere $hw.BIOS
    Set-CardValue $script:TileDisk (($hw.Stockage | ForEach-Object { ($_ -split ' - ')[0] + ' - ' + ($_ -split ' - ')[1] }) -join "`n") $hw.EspaceCourt
    Set-CardValue $script:TileOs $hw.Windows ''
    if ($script:HwBox) { $script:HwBox.Text = (Format-HardwareText $hw) }
}

function Refresh-Hardware {
    $script:Hw = Get-HardwareInfo
    Update-Dashboard
}

# ---------- Page : Logiciels ----------
$pgSoft = New-Page 'soft'
New-Heading $pgSoft 'Logiciels' 'Tes applications qui ont une nouvelle version disponible.'

$btnScan = New-FlatButton 'Rechercher' 140 38 $false
$btnScan.Location = New-Object System.Drawing.Point(34, 100)
$btnScan.Add_Click({ Start-Scan })
$pgSoft.Controls.Add($btnScan)
$btnSel = New-FlatButton 'Mettre à jour la sélection' 230 38 $true
$btnSel.Location = New-Object System.Drawing.Point(184, 100)
$btnSel.Add_Click({
    $sel = @()
    foreach ($li in $script:ListView.CheckedItems) { $sel += [pscustomobject]@{ Name = $li.Text; Id = [string]$li.Tag } }
    Start-UpgradeIds $sel
})
$pgSoft.Controls.Add($btnSel)
$btnAll = New-FlatButton 'Tout mettre à jour' 190 38 $false
$btnAll.Location = New-Object System.Drawing.Point(424, 100)
$btnAll.Add_Click({ Start-UpgradeAll })
$pgSoft.Controls.Add($btnAll)
$script:ActionButtons += @($btnScan, $btnSel, $btnAll)

$script:ListView = New-Object System.Windows.Forms.ListView
$script:ListView.View = 'Details'
$script:ListView.CheckBoxes = $true
$script:ListView.FullRowSelect = $true
$script:ListView.GridLines = $false
$script:ListView.BorderStyle = 'None'
$script:ListView.BackColor = $script:C.Card
$script:ListView.ForeColor = $script:C.Text
$script:ListView.Font = New-Object System.Drawing.Font('Segoe UI', 10)
[void]$script:ListView.Columns.Add('Logiciel', 380)
[void]$script:ListView.Columns.Add('Installée', 140)
[void]$script:ListView.Columns.Add('Nouvelle version', 160)
[void]$script:ListView.Columns.Add('État', 170)
$script:ListView.Location = New-Object System.Drawing.Point(34, 152)
$script:ListView.Size = New-Object System.Drawing.Size(900, 250)
$script:ListView.Anchor = 'Top, Left'
$pgSoft.Controls.Add($script:ListView)

$logLbl = New-Object System.Windows.Forms.Label
$logLbl.Text = 'Activité'
$logLbl.Font = New-Object System.Drawing.Font('Segoe UI Semibold', 11)
$logLbl.ForeColor = $script:C.Muted
$logLbl.AutoSize = $true
$logLbl.Location = New-Object System.Drawing.Point(34, 414)
$logLbl.Anchor = 'Top, Left'
$pgSoft.Controls.Add($logLbl)

$script:FeedPanel = New-Object BufferedPanel
$script:FeedPanel.Location = New-Object System.Drawing.Point(34, 442)
$script:FeedPanel.Size = New-Object System.Drawing.Size(900, 150)
$script:FeedPanel.Anchor = 'Top, Left'
$script:FeedPanel.BackColor = $script:C.Bg
$script:FeedPanel.Add_Paint({
    param($s, $e)
    $g = $e.Graphics
    $g.SmoothingMode = 'AntiAlias'
    $g.TextRenderingHint = 'ClearTypeGridFit'
    $path = New-RoundRect 0.5 0.5 ($s.Width - 2) ($s.Height - 2) 12
    $fill = New-Object System.Drawing.SolidBrush $script:C.Card
    $pen = New-Object System.Drawing.Pen $script:C.CardBorder
    $g.FillPath($fill, $path)
    $g.DrawPath($pen, $path)
    $f = New-Object System.Drawing.Font('Segoe UI', 10)
    $fs = New-Object System.Drawing.Font('Segoe UI', 9)
    $bT = New-Object System.Drawing.SolidBrush $script:C.Text
    $bM = New-Object System.Drawing.SolidBrush $script:C.Muted
    if ($script:Feed.Count -eq 0) {
        $g.DrawString('Rien pour le moment. Clique sur Rechercher pour voir ce qui peut être mis à jour.', $f, $bM, 18, 16)
    } else {
        $y = 12
        foreach ($it in $script:Feed) {
            if (($y + 24) -gt $s.Height) { break }
            $col = $script:C.Muted
            if ($it.Kind -eq 'ok') { $col = $script:C.Good }
            elseif ($it.Kind -eq 'warn') { $col = $script:C.Warn }
            elseif ($it.Kind -eq 'run') { $col = $script:C.Accent2 }
            $dot = New-Object System.Drawing.SolidBrush $col
            $g.FillEllipse($dot, 18, ($y + 6), 10, 10)
            $dot.Dispose()
            $g.DrawString([string]$it.Text, $f, $bT, 38, $y)
            $g.DrawString(([datetime]$it.Time).ToString('HH:mm'), $fs, $bM, ($s.Width - 56), ($y + 2))
            $y += 26
        }
    }
    foreach ($o in @($path, $fill, $pen, $f, $fs, $bT, $bM)) { $o.Dispose() }
})
$pgSoft.Controls.Add($script:FeedPanel)

$script:LogBox = New-Object System.Windows.Forms.TextBox
$script:LogBox.Multiline = $true
$script:LogBox.ReadOnly = $true
$script:LogBox.ScrollBars = 'Both'
$script:LogBox.WordWrap = $false
$script:LogBox.Font = New-Object System.Drawing.Font('Consolas', 9.5)
$script:LogBox.BackColor = (Rgb 10 11 16)
$script:LogBox.ForeColor = (Rgb 190 240 210)
$script:LogBox.BorderStyle = 'None'
$script:LogBox.Location = New-Object System.Drawing.Point(34, 442)
$script:LogBox.Size = New-Object System.Drawing.Size(900, 150)
$script:LogBox.Anchor = 'Top, Left'
$script:LogBox.Visible = $false
$pgSoft.Controls.Add($script:LogBox)

$btnTech = New-FlatButton 'Détails techniques' 170 28 $false
$btnTech.Font = New-Object System.Drawing.Font('Segoe UI', 9)
$btnTech.Location = New-Object System.Drawing.Point(764, 410)
$btnTech.Anchor = 'Top, Left'
$btnTech.Add_Click({
    if ($script:LogBox.Visible) {
        $script:LogBox.Visible = $false
        $script:FeedPanel.Visible = $true
        $btnTech.Text = 'Détails techniques'
    } else {
        $script:FeedPanel.Visible = $false
        $script:LogBox.Visible = $true
        $btnTech.Text = 'Retour'
    }
})
$pgSoft.Controls.Add($btnTech)

# ---------- Page : Pilotes ----------
$script:DrvCards = @{}
$script:DrvResult = @{}
$script:DrvScanned = $false

function Get-VerKey([string]$v) {
    $k = ''
    foreach ($g in ($v -split '\.')) { $k += (($g -replace '[^0-9]', '').TrimStart('0')) }
    return $k.TrimEnd('0')
}

function Compare-DriverVersion([string]$kind, [string]$installed, [string]$latest) {
    if (-not $installed -or -not $latest) { return $null }
    if ($kind -eq 'bios') {
        $a = [regex]::Match($installed, '^[Ff](\d+)([A-Za-z]*)')
        $b = [regex]::Match($latest, '^[Ff](\d+)([A-Za-z]*)')
        if (-not $a.Success -or -not $b.Success) { return $null }
        $na = [int]$a.Groups[1].Value
        $nb = [int]$b.Groups[1].Value
        if ($na -lt $nb) { return -1 }
        if ($na -gt $nb) { return 1 }
        $r = [string]::Compare($a.Groups[2].Value, $b.Groups[2].Value, $true)
        if ($r -lt 0) { return -1 }
        if ($r -gt 0) { return 1 }
        return 0
    }
    if ($kind -eq 'lan') {
        # Realtek : Windows affiche un prefixe different (ex. 1168.29.50.202) de celui du site (11.29.50.0202) : on compare les 3 derniers groupes
        $ga = @(($installed -split '\.') | Select-Object -Last 3 | ForEach-Object { [long]($_ -replace '[^0-9]', '0') })
        $gb = @(($latest -split '\.') | Select-Object -Last 3 | ForEach-Object { [long]($_ -replace '[^0-9]', '0') })
        for ($i = 0; $i -lt [Math]::Min($ga.Count, $gb.Count); $i++) {
            if ($ga[$i] -lt $gb[$i]) { return -1 }
            if ($ga[$i] -gt $gb[$i]) { return 1 }
        }
        return 0
    }
    if ($kind -eq 'steelseries') {
        # version classique a points (ex. 126.0.0) : comparaison exacte, groupe par groupe
        try {
            $pa = @(($installed -replace '[^0-9\.]', '').Trim('.') -split '\.'); while ($pa.Count -lt 4) { $pa += '0' }
            $pb = @(($latest -replace '[^0-9\.]', '').Trim('.') -split '\.'); while ($pb.Count -lt 4) { $pb += '0' }
            $va = [version](($pa | Select-Object -First 4) -join '.')
            $vb = [version](($pb | Select-Object -First 4) -join '.')
            return $va.CompareTo($vb)
        } catch { return $null }
    }
    $ka = Get-VerKey $installed
    $kb = Get-VerKey $latest
    if ($ka -eq '' -or $kb -eq '') { return $null }
    if ($ka -eq $kb) { return 0 }
    $len = [Math]::Max($ka.Length, $kb.Length)
    $r = [string]::CompareOrdinal($ka.PadRight($len, '0'), $kb.PadRight($len, '0'))
    if ($r -lt 0) { return -1 }
    return 1
}

function Get-InstalledDrivers {
    $r = @{}
    $pnp = @()
    try { $pnp = @(Get-CimInstance Win32_PnPSignedDriver -ErrorAction Stop | Where-Object { $_.DeviceName -and $_.DriverVersion }) } catch {}
    $pick = {
        param($cls, $incl, $excl)
        $pnp | Where-Object { $_.DeviceClass -eq $cls -and $_.DeviceName -match $incl -and ((-not $excl) -or ($_.DeviceName -notmatch $excl)) } | Sort-Object DriverDate -Descending | Select-Object -First 1
    }
    $m = & $pick 'MEDIA' '^Realtek' $null
    if ($m) { $r['audio'] = @{ Version = [string]$m.DriverVersion; Name = [string]$m.DeviceName } }
    $m = & $pick 'NET' 'Realtek' 'Wi-?Fi|Wireless|WLAN|Bluetooth|88\d\d'
    if ($m) { $r['lan'] = @{ Version = [string]$m.DriverVersion; Name = [string]$m.DeviceName } }
    $m = & $pick 'NET' 'Realtek.*(Wi-?Fi|Wireless|WLAN|88\d\d)' $null
    if ($m) { $r['wifi'] = @{ Version = [string]$m.DriverVersion; Name = [string]$m.DeviceName } }
    try {
        $bios = Get-CimInstance Win32_BIOS
        $r['bios'] = @{ Version = [string]$bios.SMBIOSBIOSVersion; Name = ([string]$script:BoardVendor + ' ' + [string]$script:BoardProduct) }
    } catch {}
    try {
        $keys = @('HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*', 'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*')
        $app = Get-ItemProperty $keys -ErrorAction SilentlyContinue | Where-Object { $_.DisplayName -like 'AMD Chipset*' } | Select-Object -First 1
        if ($app -and $app.DisplayVersion) { $r['chipset'] = @{ Version = [string]$app.DisplayVersion; Name = [string]$app.DisplayName } }
    } catch {}
    try {
        $ssKeys = @('HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*', 'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*', 'HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*')
        $ss = Get-ItemProperty $ssKeys -ErrorAction SilentlyContinue | Where-Object { $_.DisplayName -like 'SteelSeries GG*' -and $_.DisplayVersion } | Select-Object -First 1
        if ($ss) { $r['steelseries'] = @{ Version = [string]$ss.DisplayVersion; Name = [string]$ss.DisplayName } }
    } catch {}
    try {
        foreach ($g in (Get-CimInstance Win32_VideoController)) {
            if ($g.Name -match 'NVIDIA' -and $g.DriverVersion) {
                $d = ([string]$g.DriverVersion) -replace '\.', ''
                if ($d.Length -ge 5) {
                    $n = $d.Substring($d.Length - 5)
                    $r['gpu'] = @{ Version = ('{0}.{1}' -f $n.Substring(0, 3), $n.Substring(3)); Name = [string]$g.Name }
                    break
                }
            }
        }
    } catch {}
    return $r
}

function Get-DriverCatalog {
    $url = $script:RepoRawUrl + '/drivers.json?t=' + [DateTime]::UtcNow.Ticks
    try {
        $resp = Invoke-WebRequest -UseBasicParsing -Uri $url -TimeoutSec 15
        return ($resp.Content | ConvertFrom-Json)
    } catch { return $null }
}

function Format-ShortDate([string]$d) {
    try { return ([datetime]::Parse($d, [Globalization.CultureInfo]::InvariantCulture)).ToString('dd/MM/yyyy') } catch { return $d }
}

$script:DrvAdvice = @{
    gpu     = @{ ok = 'Tout est bon. Les pilotes NVIDIA sortent souvent : en installer un de temps en temps, ou avant un gros jeu, suffit.'
                 update = 'Installe-le avant ton prochain gros jeu : ça apporte souvent des gains de performance et des corrections de bugs.' }
    chipset = @{ ok = 'Parfait, rien à faire. Ce pilote aide ton processeur à bien gérer l''énergie et les performances.'
                 update = 'Je te le recommande : il améliore les performances et la stabilité du processeur. Installe-le puis redémarre le PC.' }
    bios    = @{ ok = 'Tu as la dernière version, ne touche à rien.'
                 update = 'Pas urgent : si ton PC fonctionne bien, laisse-le comme ça. Ne mets le BIOS à jour que si tu as un souci précis (plantages, mémoire, démarrage).' }
    audio   = @{ ok = 'Tout va bien, rien à faire.'
                 update = 'À faire seulement si tu as un souci de son (grésillements, micro). Sinon, ça peut attendre.' }
    lan     = @{ ok = 'Ta connexion filaire est à jour, rien à faire.'
                 update = 'À installer si ta connexion coupe ou ralentit. Sinon, ça peut attendre.' }
    wifi    = @{ ok = 'Ton Wi-Fi est à jour, rien à faire.'
                 update = 'À installer si ton Wi-Fi décroche ou ralentit. Sinon, ça peut attendre.' }
    steelseries = @{ ok = 'Ton casque est à jour, rien à faire.'
                 update = 'Je te le recommande : ça apporte les corrections et les nouveautés du casque (son, micro, batterie). Télécharge SteelSeries GG puis lance l''installeur.' }
}
$script:AdviceUnknown = 'Je n''arrive pas à lire ta version avec certitude. Compare-la à la main avec celle du site.'
$script:AdviceNoCatalog = 'Je n''ai pas pu joindre le catalogue en ligne : vérifie ta connexion puis relance l''analyse.'

function Set-DriverCard([string]$key, [string]$status, $color, [string]$advice, [string]$versions, [string]$meta) {
    $c = $script:DrvCards[$key]
    $c.Tag.Status = $status
    $c.Tag.Color = $color
    $c.Tag.Advice = $advice
    $c.Tag.Versions = $versions
    $c.Tag.Meta = $meta
    $c.Invalidate()
}

function Scan-Drivers {
    $script:Form.Cursor = [System.Windows.Forms.Cursors]::WaitCursor
    try {
        Set-Status 'Analyse des pilotes...' 'Lecture des versions installées et du catalogue en ligne.'
        try { $script:Form.Refresh() } catch {}
        $inst = Get-InstalledDrivers
        $cat = Get-DriverCatalog
        $catOk = ($cat -and ([string]$cat.board -eq [string]$script:BoardProduct))
        $todo = 0
        foreach ($k in @('gpu', 'chipset', 'bios', 'audio', 'lan', 'wifi', 'steelseries')) {
            $btn = $script:DrvCards[$k].Tag.Button
            $iv = ''; $name = ''
            if ($inst.ContainsKey($k)) { $iv = [string]$inst[$k].Version; $name = [string]$inst[$k].Name }
            $lv = ''; $ld = ''; $url = ''
            if ($catOk) {
                $latest = $cat.items.$k
                if ($latest) { $lv = [string]$latest.version; $ld = [string]$latest.date; $url = [string]$latest.url }
            }
            $script:DrvResult[$k] = @{ Url = $url; Latest = $lv; Pending = $false; Installed = $iv }
            $shownInst = 'non détectée'
            if ($iv) { $shownInst = $iv }
            $versions = 'Installée : ' + $shownInst
            if ($lv) { $versions += '      Dernière : ' + $lv }
            $short = $name
            if ($short.Length -gt 36) { $short = $short.Substring(0, 36) + '...' }
            $meta = $short
            if ($ld) { $meta = 'Publiée le ' + (Format-ShortDate $ld) + '  -  ' + $short }

            if (-not $catOk) {
                Set-DriverCard $k 'Catalogue indisponible' $script:C.Muted $script:AdviceNoCatalog $versions $meta
                $btn.Enabled = ($k -eq 'gpu')
                if ($k -eq 'gpu') { $btn.Text = 'Ouvrir la page NVIDIA' }
                continue
            }
            if ($k -eq 'steelseries' -and -not $iv) {
                Set-DriverCard $k 'Non installé' $script:C.Muted 'SteelSeries GG n''est pas installé sur ce PC : rien à faire ici.' 'Installée : non détectée' $meta
                $btn.Enabled = $false
                $btn.Text = 'Rien à faire'
                continue
            }
            $cmp = Compare-DriverVersion $k $iv $lv
            if ($k -eq 'gpu') { $btn.Text = 'Ouvrir la page NVIDIA' }
            elseif ($k -eq 'steelseries') { $btn.Text = 'Ouvrir la page SteelSeries GG' }
            else { $btn.Text = 'Télécharger la v' + $lv }
            if ($null -eq $cmp) {
                if ($iv) { Set-DriverCard $k 'À vérifier' $script:C.Warn $script:AdviceUnknown $versions $meta }
                else { Set-DriverCard $k 'Version installée non détectée' $script:C.Warn $script:AdviceUnknown $versions $meta }
                $btn.Enabled = $true
            } elseif ($cmp -ge 0) {
                Set-DriverCard $k 'À jour' $script:C.Good $script:DrvAdvice[$k].ok $versions $meta
                $btn.Enabled = $false
                $btn.Text = 'Rien à faire'
            } else {
                Set-DriverCard $k 'Mise à jour disponible' $script:C.Warn $script:DrvAdvice[$k].update $versions $meta
                $btn.Enabled = $true
                if ($k -ne 'bios') { $script:DrvResult[$k].Pending = $true; $todo++ }
            }
        }
        if (-not $cat) {
            Set-Status 'Catalogue en ligne inaccessible' 'Vérifie ta connexion. Les versions installées sont quand même affichées.'
            Show-DriverInfo 'Impossible de lire le catalogue des dernières versions (GitHub).'
        } elseif (-not $catOk) {
            Set-Status 'Matériel non couvert par le catalogue' ('Le catalogue est prévu pour : ' + [string]$cat.board + '. Ta carte : ' + [string]$script:BoardProduct)
            Show-DriverInfo ('Le catalogue de pilotes est prévu pour la carte ' + [string]$cat.board + ', pas pour ' + [string]$script:BoardProduct + '.')
        } elseif ($todo -gt 0) {
            Set-Status 'Analyse des pilotes terminée' ("$todo pilote(s) peuvent être mis à jour. Lis mon conseil dans chaque case.")
        } else {
            Set-Status 'Analyse des pilotes terminée' 'Tous tes pilotes suivis sont à jour.'
        }
        Update-Badge
    } finally {
        $script:Form.Cursor = [System.Windows.Forms.Cursors]::Default
    }
}
function Open-DriverDownload([string]$key) {
    if ($key -eq 'gpu') { Open-GpuDriver; return }
    $res = $script:DrvResult[$key]
    if (-not $res -or -not $res.Url) { Show-DriverInfo 'Lien indisponible : clique sur Analyser mes pilotes (connexion requise).'; return }
    if ($res.Url -notmatch '^https://(download\.gigabyte\.com|www\.nvidia\.com|www\.amd\.com|(www\.)?steelseries\.com)/') { Show-DriverInfo 'Lien refusé (domaine non autorisé).'; return }
    if ($key -eq 'bios') {
        $msg = "Tu vas télécharger le BIOS " + $res.Latest + ".`n`nMise à jour du BIOS : à faire uniquement si nécessaire, PC branché, sans jamais l'éteindre pendant l'opération.`n`nContinuer ?"
        $ans = [System.Windows.Forms.MessageBox]::Show($msg, 'Mise à jour du BIOS', 'YesNo', 'Warning')
        if ($ans -ne 'Yes') { return }
    }
    Start-Process $res.Url
    if ($key -eq 'steelseries') {
        Show-DriverInfo ("Page SteelSeries GG ouverte (dernière version : " + $res.Latest + "). Clique sur Télécharger, lance l'installeur, puis redémarre SteelSeries GG.")
    } elseif ($key -eq 'bios') {
        Show-DriverInfo ("Téléchargement du BIOS " + $res.Latest + " lancé. Ensuite : dézippe, copie le fichier sur une clé USB (FAT32), redémarre, entre dans le BIOS (touche Suppr) puis utilise Q-Flash.")
    } else {
        Show-DriverInfo ("Téléchargement lancé (version " + $res.Latest + "). Ensuite : dézippe le fichier, lance l'installeur à l'intérieur (clic droit, Exécuter en tant qu'administrateur), puis redémarre le PC.")
    }
}

$pgDrv = New-Page 'drivers'
New-Heading $pgDrv 'Pilotes' 'Compare tes versions installées avec les dernières, et télécharge directement la bonne.'

$btnDrvScan = New-FlatButton 'Analyser mes pilotes' 240 38 $true
$btnDrvScan.Location = New-Object System.Drawing.Point(34, 100)
$btnDrvScan.Add_Click({ Scan-Drivers })
$pgDrv.Controls.Add($btnDrvScan)

$drvFlow = New-Object System.Windows.Forms.FlowLayoutPanel
$drvFlow.Location = New-Object System.Drawing.Point(34, 206)
$drvFlow.Size = New-Object System.Drawing.Size(860, 220)
$drvFlow.Anchor = 'Top, Left'
$drvFlow.BackColor = $script:C.Bg
$drvFlow.WrapContents = $true
$drvFlow.AutoSize = $true
$drvFlow.AutoSizeMode = 'GrowAndShrink'
$drvFlow.AutoScroll = $false
$pgDrv.Controls.Add($drvFlow)

function New-DriverCard([string]$key, [string]$title) {
    $c = New-Object BufferedPanel
    $c.Size = New-Object System.Drawing.Size(420, 218)
    $c.Margin = New-Object System.Windows.Forms.Padding(0, 0, 16, 16)
    $c.BackColor = $script:C.Bg
    $c.Tag = @{ Title = $title; Status = 'En attente d''analyse'; Color = $script:C.Muted; Advice = ''; Versions = ''; Meta = ''; Button = $null }
    $c.Add_Paint({
        param($s, $e)
        $g = $e.Graphics
        $g.SmoothingMode = 'AntiAlias'
        $g.TextRenderingHint = 'ClearTypeGridFit'
        $path = New-RoundRect 0.5 0.5 ($s.Width - 2) ($s.Height - 2) 14
        $fill = New-Object System.Drawing.SolidBrush $script:C.Card
        $pen = New-Object System.Drawing.Pen $script:C.CardBorder
        $g.FillPath($fill, $path)
        $g.DrawPath($pen, $path)
        $t = $s.Tag
        $fTitle = New-Object System.Drawing.Font('Segoe UI', 9)
        $fStatus = New-Object System.Drawing.Font('Segoe UI Semibold', 12.5)
        $fLab = New-Object System.Drawing.Font('Segoe UI Semibold', 9)
        $fAdv = New-Object System.Drawing.Font('Segoe UI', 9.5)
        $fSmall = New-Object System.Drawing.Font('Segoe UI', 8.5)
        $bMuted = New-Object System.Drawing.SolidBrush $script:C.Muted
        $bStatus = New-Object System.Drawing.SolidBrush $t.Color
        $bAcc = New-Object System.Drawing.SolidBrush $script:C.Accent2
        $bAdv = New-Object System.Drawing.SolidBrush (Rgb 205 212 232)
        $g.DrawString([string]$t.Title.ToUpper(), $fTitle, $bMuted, 18, 14)
        $g.DrawString([string]$t.Status, $fStatus, $bStatus, 18, 34)
        if ($t.Advice) {
            $g.DrawString('Mon conseil', $fLab, $bAcc, 18, 66)
            $rect = New-Object System.Drawing.RectangleF(18, 83, ($s.Width - 36), 54)
            $g.DrawString([string]$t.Advice, $fAdv, $bAdv, $rect)
        }
        $g.DrawString([string]$t.Versions, $fSmall, $bMuted, 18, 142)
        $g.DrawString([string]$t.Meta, $fSmall, $bMuted, 18, 158)
        foreach ($o in @($path, $fill, $pen, $fTitle, $fStatus, $fLab, $fAdv, $fSmall, $bMuted, $bStatus, $bAcc, $bAdv)) { $o.Dispose() }
    })
    $b = New-FlatButton 'Télécharger' 270 34 $true
    $b.Tag = $key
    $b.Location = New-Object System.Drawing.Point(18, 178)
    $b.Add_Click({ param($s, $e) Open-DriverDownload ([string]$s.Tag) })
    $c.Controls.Add($b)
    $c.Tag.Button = $b
    $drvFlow.Controls.Add($c)
    $script:DrvCards[$key] = $c
}
New-DriverCard 'gpu' 'Carte graphique'
New-DriverCard 'chipset' 'Chipset AMD'
New-DriverCard 'bios' 'Carte mère (BIOS)'
New-DriverCard 'audio' 'Audio'
New-DriverCard 'lan' 'Réseau (LAN)'
New-DriverCard 'wifi' 'Wi-Fi'
New-DriverCard 'steelseries' 'Casque Arctis Nova 5 (SteelSeries GG)'

$script:DriverMsg = New-Object System.Windows.Forms.Label
$script:DriverMsg.Text = ''
$script:DriverMsg.ForeColor = $script:C.Muted
$script:DriverMsg.Font = New-Object System.Drawing.Font('Segoe UI', 10)
$script:DriverMsg.Location = New-Object System.Drawing.Point(34, 150)
$script:DriverMsg.Size = New-Object System.Drawing.Size(860, 48)
$script:DriverMsg.Anchor = 'Top, Left'
$pgDrv.Controls.Add($script:DriverMsg)

# ---------- Page : Nettoyage ----------
function Format-Size([double]$b) {
    if ($b -ge 1GB) { return ('{0:N1} Go' -f ($b / 1GB)) }
    if ($b -ge 1MB) { return ('{0:N0} Mo' -f ($b / 1MB)) }
    if ($b -gt 0) { return ('{0:N0} Ko' -f [Math]::Max(1, $b / 1KB)) }
    return '0'
}

$script:CleanSizes = @{}
$script:CleanItems = @(
    @{ Key = 'tmpuser'; Name = 'Fichiers temporaires de ton compte'; Desc = 'Restes de programmes et d''installations'; Path = $env:TEMP; Age = 1; Mode = 'files'; On = $true },
    @{ Key = 'tmpwin'; Name = 'Fichiers temporaires de Windows'; Desc = 'Brouillons que Windows ne réutilise plus'; Path = (Join-Path $env:windir 'Temp'); Age = 1; Mode = 'files'; On = $true },
    @{ Key = 'thumbs'; Name = 'Aperçus d''images en cache'; Desc = 'Windows les recrée tout seul'; Path = (Join-Path $env:LOCALAPPDATA 'Microsoft\Windows\Explorer'); Filter = 'thumbcache_*.db'; Age = 0; Mode = 'files'; On = $true },
    @{ Key = 'wu'; Name = 'Anciens fichiers de mise à jour Windows'; Desc = 'Déjà installés, ils ne servent plus'; Path = (Join-Path $env:windir 'SoftwareDistribution\Download'); Age = 0; Mode = 'wu'; On = $true },
    @{ Key = 'wer'; Name = 'Rapports de plantage'; Desc = 'Anciens rapports d''erreurs envoyés à Microsoft'; Path = (Join-Path $env:ProgramData 'Microsoft\Windows\WER'); Age = 0; Mode = 'files'; On = $true },
    @{ Key = 'bin'; Name = 'Corbeille'; Desc = 'Ce que tu as déjà supprimé'; Path = ''; Age = 0; Mode = 'bin'; On = $true },
    @{ Key = 'dl'; Name = 'Vieux téléchargements (plus de 90 jours)'; Desc = 'Envoyés dans la Corbeille, tu peux les récupérer'; Path = (Join-Path $env:USERPROFILE 'Downloads'); Age = 90; Mode = 'recycle'; On = $false }
)

function Get-ItemBytes($p) {
    try {
        if ($p.PSIsContainer) {
            $m = Get-ChildItem -LiteralPath $p.FullName -Recurse -Force -File -ErrorAction SilentlyContinue | Measure-Object Length -Sum
            return [double]$m.Sum
        }
        return [double]$p.Length
    } catch { return 0 }
}

function Get-CleanBytes($it) {
    $total = [double]0
    try {
        if ($it.Mode -eq 'bin') {
            $root = Join-Path $env:SystemDrive '$Recycle.Bin'
            $m = Get-ChildItem -LiteralPath $root -Recurse -Force -File -ErrorAction SilentlyContinue | Measure-Object Length -Sum
            return [double]$m.Sum
        }
        if (-not (Test-Path -LiteralPath $it.Path)) { return 0 }
        $cut = (Get-Date).AddDays(-[double]$it.Age)
        if ($it.Mode -eq 'recycle') {
            foreach ($c in (Get-ChildItem -LiteralPath $it.Path -Force -ErrorAction SilentlyContinue)) {
                if ($c.LastWriteTime -lt $cut) { $total += (Get-ItemBytes $c) }
            }
            return $total
        }
        $args2 = @{ LiteralPath = $it.Path; Recurse = $true; Force = $true; File = $true; ErrorAction = 'SilentlyContinue' }
        if ($it.Filter) { $args2.Filter = $it.Filter }
        $m = Get-ChildItem @args2 | Where-Object { $_.LastWriteTime -lt $cut } | Measure-Object Length -Sum
        return [double]$m.Sum
    } catch { return 0 }
}

function Invoke-Clean($it) {
    try {
        switch ($it.Mode) {
            'bin' { Clear-RecycleBin -Force -ErrorAction SilentlyContinue }
            'recycle' {
                Add-Type -AssemblyName Microsoft.VisualBasic
                $cut = (Get-Date).AddDays(-[double]$it.Age)
                foreach ($c in (Get-ChildItem -LiteralPath $it.Path -Force -ErrorAction SilentlyContinue)) {
                    if ($c.LastWriteTime -ge $cut) { continue }
                    try {
                        if ($c.PSIsContainer) { [Microsoft.VisualBasic.FileIO.FileSystem]::DeleteDirectory($c.FullName, 'OnlyErrorDialogs', 'SendToRecycleBin') }
                        else { [Microsoft.VisualBasic.FileIO.FileSystem]::DeleteFile($c.FullName, 'OnlyErrorDialogs', 'SendToRecycleBin') }
                    } catch {}
                }
            }
            'wu' {
                $svc = Get-Service wuauserv -ErrorAction SilentlyContinue
                $was = ($svc -and $svc.Status -eq 'Running')
                if ($was) { Stop-Service wuauserv -Force -ErrorAction SilentlyContinue }
                Get-ChildItem -LiteralPath $it.Path -Force -ErrorAction SilentlyContinue | Remove-Item -Recurse -Force -ErrorAction SilentlyContinue
                if ($was) { Start-Service wuauserv -ErrorAction SilentlyContinue }
            }
            default {
                if (Test-Path -LiteralPath $it.Path) {
                    $cut = (Get-Date).AddDays(-[double]$it.Age)
                    $args2 = @{ LiteralPath = $it.Path; Recurse = $true; Force = $true; File = $true; ErrorAction = 'SilentlyContinue' }
                    if ($it.Filter) { $args2.Filter = $it.Filter }
                    Get-ChildItem @args2 | Where-Object { $_.LastWriteTime -lt $cut } | Remove-Item -Force -ErrorAction SilentlyContinue
                    if (-not $it.Filter) {
                        Get-ChildItem -LiteralPath $it.Path -Recurse -Force -Directory -ErrorAction SilentlyContinue |
                            Sort-Object { $_.FullName.Length } -Descending |
                            Where-Object { -not (Get-ChildItem -LiteralPath $_.FullName -Force -ErrorAction SilentlyContinue) } |
                            Remove-Item -Force -ErrorAction SilentlyContinue
                    }
                }
            }
        }
    } catch {}
}

$pgHub = New-Page 'clean'
New-Heading $pgHub 'Nettoyage et tri' 'Tous mes conseils au même endroit : fichiers inutiles, programmes à désinstaller et dossiers à trier.'
$script:CleanTabBtns = @()
$script:CleanTabs = @{}
$script:TabPanels = @()
$tx = 34
foreach ($td in @(@('home', 'Mes conseils', 150), @('clean', 'Fichiers inutiles', 170), @('apps', 'Tous mes logiciels', 210), @('folders', 'Mes dossiers', 150))) {
    $tb = New-FlatButton $td[1] $td[2] 34 $false
    $tb.Location = New-Object System.Drawing.Point($tx, 92)
    $tb.Tag = $td[0]
    $tb.Add_Click({ param($s, $e) Show-CleanTab ([string]$s.Tag) })
    $pgHub.Controls.Add($tb)
    $script:CleanTabBtns += $tb
    $tx += $td[2] + 10
}
function New-TabPanel([string]$key) {
    $p = New-Object System.Windows.Forms.Panel
    $p.Location = New-Object System.Drawing.Point(0, 40)
    $p.Size = New-Object System.Drawing.Size(960, 620)
    $p.BackColor = $script:C.Bg
    $p.Visible = $false
    $pgHub.Controls.Add($p)
    $script:CleanTabs[$key] = $p
    $script:TabPanels += $p
    return $p
}
$script:TabHome = New-TabPanel 'home'
$script:TabClean = New-TabPanel 'clean'
$script:TabApps = New-TabPanel 'apps'
$script:TabFolders = New-TabPanel 'folders'
$pgClean = $script:TabClean
$pgApps = $script:TabApps
$pgBr = $script:TabFolders

function Show-CleanTab([string]$key) {
    foreach ($k in @($script:CleanTabs.Keys)) { $script:CleanTabs[$k].Visible = ($k -eq $key) }
    foreach ($b in $script:CleanTabBtns) {
        if ([string]$b.Tag -eq $key) { $b.BackColor = $script:C.Accent; $b.FlatAppearance.BorderColor = $script:C.Accent }
        else { $b.BackColor = (Rgb 38 42 60); $b.FlatAppearance.BorderColor = $script:C.CardBorder }
    }
    if ($key -eq 'apps' -and -not $script:AppScanned) { $script:AppScanned = $true; try { Scan-Apps } catch {} }
    if ($key -eq 'folders' -and -not $script:BrowseLoaded) { $script:BrowseLoaded = $true; Load-Folder (Join-Path $env:USERPROFILE 'Downloads') }
}

function Fit-LastColumn($lv) {
    try {
        $n = $lv.Columns.Count; $sum = 0
        for ($i = 0; $i -lt $n - 1; $i++) { $sum += $lv.Columns[$i].Width }
        $w = $lv.ClientSize.Width - $sum - 2
        if ($w -gt 120) { $lv.Columns[$n - 1].Width = $w }
    } catch {}
}

$btnCleanScan = New-FlatButton 'Analyser' 140 38 $false
$btnCleanScan.Location = New-Object System.Drawing.Point(34, 100)
$pgClean.Controls.Add($btnCleanScan)
$btnCleanGo = New-FlatButton 'Nettoyer la sélection' 240 38 $true
$btnCleanGo.Location = New-Object System.Drawing.Point(184, 100)
$pgClean.Controls.Add($btnCleanGo)
$btnCleanDl = New-FlatButton 'Trier mes dossiers' 220 38 $false
$btnCleanDl.Location = New-Object System.Drawing.Point(434, 100)
$btnCleanDl.Add_Click({
    Show-CleanTab 'folders'
    $script:BrowseLoaded = $true
    Analyse-Folders
    Select-Recommended
})
$pgClean.Controls.Add($btnCleanDl)

$script:CleanList = New-Object System.Windows.Forms.ListView
$script:CleanList.View = 'Details'
$script:CleanList.CheckBoxes = $true
$script:CleanList.FullRowSelect = $true
$script:CleanList.GridLines = $false
$script:CleanList.BorderStyle = 'None'
$script:CleanList.BackColor = $script:C.Card
$script:CleanList.ForeColor = $script:C.Text
$script:CleanList.Font = New-Object System.Drawing.Font('Segoe UI', 10.5)
[void]$script:CleanList.Columns.Add('Ce qu''on peut nettoyer', 340)
[void]$script:CleanList.Columns.Add('Place gagnée', 120)
[void]$script:CleanList.Columns.Add('Pourquoi c''est sans risque', 400)
$script:CleanList.Location = New-Object System.Drawing.Point(34, 152)
$script:CleanList.Size = New-Object System.Drawing.Size(900, 250)
$script:CleanList.Anchor = 'Top, Left'
$pgClean.Controls.Add($script:CleanList)
foreach ($ci in $script:CleanItems) {
    $li = New-Object System.Windows.Forms.ListViewItem($ci.Name)
    [void]$li.SubItems.Add('...')
    [void]$li.SubItems.Add($ci.Desc)
    $li.Tag = $ci.Key
    $li.Checked = [bool]$ci.On
    [void]$script:CleanList.Items.Add($li)
}

$script:CleanMsg = New-Object System.Windows.Forms.Label
$script:CleanMsg.Text = 'Clique sur Analyser pour voir la place que tu peux récupérer.'
$script:CleanMsg.ForeColor = $script:C.Muted
$script:CleanMsg.Font = New-Object System.Drawing.Font('Segoe UI', 10.5)
$script:CleanMsg.Location = New-Object System.Drawing.Point(34, 416)
$script:CleanMsg.Size = New-Object System.Drawing.Size(900, 60)
$script:CleanMsg.Anchor = 'Top, Left'
$pgClean.Controls.Add($script:CleanMsg)

function Scan-Clean {
    $script:Form.Cursor = [System.Windows.Forms.Cursors]::WaitCursor
    try {
        $script:CleanMsg.Text = 'Analyse en cours...'
        $script:CleanMsg.Refresh()
        $sum = [double]0
        foreach ($li in $script:CleanList.Items) {
            $ci = $script:CleanItems | Where-Object { $_.Key -eq $li.Tag } | Select-Object -First 1
            $b = Get-CleanBytes $ci
            $script:CleanSizes[[string]$ci.Key] = $b
            $li.SubItems[1].Text = (Format-Size $b)
            if ($li.Checked) { $sum += $b }
            $script:CleanList.Refresh()
        }
        $script:CleanSum = $sum
        $adv = 'Ton PC est déjà propre, rien d''urgent.'
        if ($sum -ge 5GB) { $adv = 'Ça vaut vraiment le coup, lance le nettoyage.' }
        elseif ($sum -ge 1GB) { $adv = 'Ça vaut le coup, lance le nettoyage.' }
        elseif ($sum -ge 200MB) { $adv = 'Un petit nettoyage suffit, sans urgence.' }
        $script:CleanMsg.Text = ('Tu peux récupérer environ ' + (Format-Size $sum) + ' avec la sélection actuelle. Mon conseil : ' + $adv + ' Refais-le une fois par mois. Pour tes téléchargements, clique sur « Trier mes dossiers » : je te dis fichier par fichier ce que tu peux supprimer.')
    } finally { $script:Form.Cursor = [System.Windows.Forms.Cursors]::Default }
}

$btnCleanScan.Add_Click({ Scan-Clean })
$btnCleanGo.Add_Click({
    $sel = @($script:CleanList.CheckedItems)
    if ($sel.Count -eq 0) { $script:CleanMsg.Text = 'Coche au moins une ligne.'; return }
    $dl = ($sel | Where-Object { $_.Tag -eq 'dl' })
    $q = 'Nettoyer ' + $sel.Count + ' élément(s) ?'
    if ($dl) { $q += "`n`nLes vieux téléchargements iront dans la Corbeille (récupérables)." }
    if ([System.Windows.Forms.MessageBox]::Show($q, 'Nettoyage', 'YesNo', 'Question') -ne 'Yes') { return }
    $script:Form.Cursor = [System.Windows.Forms.Cursors]::WaitCursor
    try {
        $freed = [double]0
        foreach ($li in $sel) {
            $ci = $script:CleanItems | Where-Object { $_.Key -eq $li.Tag } | Select-Object -First 1
            $script:CleanMsg.Text = 'Nettoyage : ' + $ci.Name + '...'
            $script:CleanMsg.Refresh()
            $before = Get-CleanBytes $ci
            Invoke-Clean $ci
            $after = Get-CleanBytes $ci
            $freed += [Math]::Max([double]0, [double]($before - $after))
            $li.SubItems[1].Text = (Format-Size $after)
        }
        $script:CleanMsg.Text = ('Terminé : environ ' + (Format-Size $freed) + ' libérés.' + $(if ($dl) { ' (Les vieux téléchargements sont dans la Corbeille : vide-la pour récupérer la place.)' } else { '' }))
        Set-Status 'Nettoyage terminé' ('Environ ' + (Format-Size $freed) + ' libérés.')
        try { Refresh-Hardware } catch {}
    } finally { $script:Form.Cursor = [System.Windows.Forms.Cursors]::Default }
})

# ---------- Page : Programmes ----------
$script:AppProtect = 'Microsoft|Windows|\.NET|WebView2|NVIDIA|AMD |Radeon|Realtek|Intel|GIGABYTE|Gigabyte|Chipset|Driver|PC Update Hub|Visual C\+\+'
$script:AppComponent = 'Service|Common Components|Runtime|Redistributable|Control Panels?|Helper|Component|Plug-?in|Framework|SDK|Updater|Bridge|Agent|Codec|Toolkit|Extension|Connector|Bundle|Support'
$script:AppRows = @()
$script:AppShowAll = $true
$script:AppShowSys = $false
$script:AppClaude = $false
$script:AppSort = ''
$script:AppSortDesc = $false
$script:AppScanned = $false
$script:UninstProc = $null
$script:UninstApp = $null

function Get-AppRoot($loc) {
    if (-not $loc) { return $null }
    $l = ([string]$loc).Trim().Trim('"').TrimEnd('\')
    if ($l -and (Test-Path -LiteralPath $l)) { return $l }
    return $null
}

function Get-NormName([string]$n) {
    $x = $n.ToLower() -replace '\(.*?\)', '' -replace '[0-9][0-9\.\-_]*', ''
    return ($x -replace '[^a-z]', '')
}

function ConvertFrom-Rot13([string]$s) {
    $sb = New-Object System.Text.StringBuilder
    foreach ($ch in $s.ToCharArray()) {
        $c = [int]$ch
        if ($c -ge 97 -and $c -le 122) { [void]$sb.Append([char]((($c - 97 + 13) % 26) + 97)) }
        elseif ($c -ge 65 -and $c -le 90) { [void]$sb.Append([char]((($c - 65 + 13) % 26) + 65)) }
        else { [void]$sb.Append($ch) }
    }
    return $sb.ToString()
}

# Windows note la derniere fois qu'un programme est lance depuis un raccourci (cle "UserAssist")
function Get-UsageIndex {
    $kf = @{}
    $pairs = @(
        @('{6D809377-6AF0-444B-8957-A3773F02200E}', $env:ProgramW6432), @('{7C5A40EF-A0FB-4BFC-874A-C0F2E0B9FA8E}', ${env:ProgramFiles(x86)}),
        @('{905E63B6-C1BF-494E-B29C-65B732D3D21A}', $env:ProgramFiles), @('{F38BF404-1D43-42F2-9305-67DE0B28FC23}', $env:windir),
        @('{1AC14E77-02E7-4E5D-B744-2EB1AE5198B7}', (Join-Path $env:windir 'System32')), @('{D65231B0-B2F1-4857-A4CE-A8E7C6EA7D27}', (Join-Path $env:windir 'SysWOW64')),
        @('{F1B32785-6FBA-4FCF-9D55-7B8E7F157091}', $env:LOCALAPPDATA), @('{3EB685DB-65F9-4CF6-A03A-E3EF65729F3D}', $env:APPDATA),
        @('{5E6C858F-0E22-4760-9AFE-EA3317B67173}', $env:USERPROFILE), @('{62AB5D82-FDC1-4DC3-A9DD-070D1D495D97}', $env:ProgramData),
        @('{FDD39AD0-238F-46AF-ADB4-6C85480369C7}', [Environment]::GetFolderPath('MyDocuments')), @('{B4BFCC3A-DB2C-424C-B029-7FE99A87C641}', [Environment]::GetFolderPath('Desktop')),
        @('{374DE290-123F-4565-9164-39C4925E467B}', (Join-Path $env:USERPROFILE 'Downloads')),
        @('{A77F5D77-2E2B-44C3-A6A2-ABA601054A51}', (Join-Path $env:APPDATA 'Microsoft\Windows\Start Menu\Programs')),
        @('{0139D44E-6AFE-49F2-8690-3DAFCAE6FFB8}', (Join-Path $env:ProgramData 'Microsoft\Windows\Start Menu\Programs'))
    )
    foreach ($p in $pairs) { if ($p[1]) { $kf[$p[0]] = [string]$p[1] } }

    $list = New-Object System.Collections.Generic.List[object]
    try {
        $base = 'HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\Explorer\UserAssist'
        foreach ($g in (Get-ChildItem $base -ErrorAction SilentlyContinue)) {
            $key = Get-Item -LiteralPath ($g.PSPath + '\Count') -ErrorAction SilentlyContinue
            if (-not $key) { continue }
            foreach ($vn in $key.GetValueNames()) {
                $data = $key.GetValue($vn)
                if (($data -isnot [byte[]]) -or $data.Length -lt 68) { continue }
                $ft = [BitConverter]::ToInt64($data, 60)
                if ($ft -le 0) { continue }
                $when = $null
                try { $when = [DateTime]::FromFileTime($ft) } catch { continue }
                $path = ConvertFrom-Rot13 $vn
                if ($path -match '^(\{[0-9A-Fa-f\-]{36}\})\\?(.*)$') {
                    $bs = $kf[$Matches[1].ToUpper()]
                    if ($bs) { $path = (Join-Path $bs $Matches[2]) }
                }
                $leaf = ''
                try { $leaf = [IO.Path]::GetFileNameWithoutExtension(($path -split '\\')[-1]) } catch {}
                $list.Add([pscustomobject]@{ Path = $path; Norm = (Get-NormName $leaf); When = $when })
            }
        }
    } catch {}
    try {
        foreach ($f in (Get-ChildItem 'C:\Windows\Prefetch\*.pf' -ErrorAction SilentlyContinue)) {
            if ($f.Name -match '^(.+)-[0-9A-F]{8}\.pf$') {
                $list.Add([pscustomobject]@{ Path = ''; Norm = (Get-NormName ([IO.Path]::GetFileNameWithoutExtension($Matches[1]))); When = $f.LastWriteTime })
            }
        }
    } catch {}
    return $list
}

function Format-Ago($when) {
    $d = [int]((Get-Date) - $when).TotalDays
    if ($d -le 1) { return 'aujourd''hui' }
    if ($d -lt 60) { return "il y a $d j" }
    return ('il y a ' + [int]($d / 30) + ' mois')
}

function Get-InstalledApps {
    $keys = @('HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*', 'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*', 'HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*')
    $raw = @(Get-ItemProperty -Path $keys -ErrorAction SilentlyContinue | Where-Object { $_.DisplayName -and -not $_.SystemComponent -and -not $_.ParentKeyName -and ($_.UninstallString -or $_.QuietUninstallString) })

    $usage = Get-UsageIndex
    $runPaths = @(); $runNorms = @()
    try {
        foreach ($pr in (Get-Process -ErrorAction SilentlyContinue)) {
            $runNorms += (Get-NormName $pr.ProcessName)
            try { if ($pr.Path) { $runPaths += $pr.Path } } catch {}
        }
    } catch {}
    $startup = @()
    foreach ($rk in @('HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Run', 'HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\Run')) {
        try { $o = Get-ItemProperty $rk -ErrorAction SilentlyContinue; foreach ($p in $o.PSObject.Properties) { if ($p.Name -notmatch '^PS') { $startup += [string]$p.Value } } } catch {}
    }

    $rows = @(); $seen = @{}
    foreach ($a in $raw) {
        $name = [string]$a.DisplayName
        if ($seen.ContainsKey($name)) { continue }
        $seen[$name] = $true
        $nn = Get-NormName $name
        $root = Get-AppRoot $a.InstallLocation
        if (-not $root -and $a.DisplayIcon) {
            $ic = ([string]$a.DisplayIcon -split ',')[0].Trim('"')
            try { $root = Get-AppRoot (Split-Path -Parent $ic) } catch {}
        }
        if ($root -and ($root -match '^[A-Za-z]:\\?$' -or $root -eq $env:windir -or $root -eq $env:ProgramFiles -or $root -eq ${env:ProgramFiles(x86)})) { $root = $null }

        $when = $null
        foreach ($u in $usage) {
            $hit = $false
            if ($root -and $u.Path -and $u.Path.StartsWith($root + '\', [StringComparison]::OrdinalIgnoreCase)) { $hit = $true }
            elseif ($nn.Length -ge 5 -and $u.Norm.Length -ge 5 -and ($u.Norm -eq $nn -or $u.Norm.StartsWith($nn) -or $nn.StartsWith($u.Norm))) { $hit = $true }
            if ($hit -and (-not $when -or $u.When -gt $when)) { $when = $u.When }
        }
        $isRun = $false; $atStart = $false
        if ($root) {
            foreach ($rp in $runPaths) { if ($rp.StartsWith($root + '\', [StringComparison]::OrdinalIgnoreCase)) { $isRun = $true; break } }
            foreach ($sp in $startup) { if ($sp -like ('*' + $root + '*')) { $atStart = $true; break } }
        }
        if (-not $isRun -and $nn.Length -ge 5) { foreach ($rn in $runNorms) { if ($rn.Length -ge 5 -and ($rn -eq $nn -or $rn.StartsWith($nn))) { $isRun = $true; break } } }

        $size = 0
        if ($a.EstimatedSize) { $size = [double]$a.EstimatedSize * 1KB }
        $installed = $null
        try { if ($a.InstallDate -match '^\d{8}$') { $installed = [datetime]::ParseExact([string]$a.InstallDate, 'yyyyMMdd', $null) } } catch {}
        $isProt = ($name -match $script:AppProtect -or [string]$a.Publisher -match 'Microsoft')
        $isComp = ($name -match $script:AppComponent)
        $sz = ''; if ($size -gt 0) { $sz = ' Il libère ' + (Format-Size $size) + '.' }

        $level = 0; $state = 'Aucune trace'; $adv = ''
        if ($isRun) { $state = 'En cours maintenant' }
        elseif ($when) { $state = Format-Ago $when }
        if ($isProt) { $adv = 'Important pour Windows, tes pilotes ou cette appli : ne pas toucher.' }
        elseif ($isRun) { $adv = 'Tu t''en sers en ce moment : garde-le.' }
        elseif ($isComp -and -not $when) { $adv = 'Composant utilisé par un autre programme : garde-le tant que tu utilises le programme principal.' }
        elseif ($when) {
            $days = [int]((Get-Date) - $when).TotalDays
            if ($days -le 30) { $adv = 'Tu l''utilises régulièrement : garde-le.' }
            elseif ($days -le 180) { $level = 2; $adv = 'Rarement utilisé (' + (Format-Ago $when) + ') : garde-le si tu y tiens, sinon désinstalle.' + $sz }
            else { $level = 1; $adv = 'Dormant depuis ' + [int]($days / 30) + ' mois : je te conseille de le désinstaller.' + $sz }
        } else {
            $old = ((-not $installed) -or (((Get-Date) - $installed).TotalDays -gt 90))
            if ($size -ge 200MB -and $old -and -not $isComp) { $level = 2; $adv = 'Aucune trace d''utilisation : à vérifier (garde-le si tu t''en sers sans raccourci).' + $sz }
            else { $adv = 'Pas assez d''infos : décide selon ton usage.' }
        }
        if ($atStart -and $level -ge 1) { $adv += ' Il se lance aussi au démarrage de Windows.' }
        if ($isProt) { $level = 0 }

        $cmd = [string]$a.QuietUninstallString
        if (-not $cmd) { $cmd = [string]$a.UninstallString }
        $rows += [pscustomobject]@{
            Name = $name; Size = $size; When = $when; State = $state; Level = $level; Advice = $adv; Running = $isRun
            Start = $atStart; Root = $root; Cmd = $cmd; Key = [string]$a.PSPath; Protected = $isProt
        }
    }
    # Applications du Microsoft Store (celles de ton compte, sans les composants techniques)
    try {
        $sysStore = '^(Microsoft\.(Windows|Store|DesktopAppInstaller|VCLibs|NET|UI\.Xaml|WindowsAppRuntime|SecHealthUI|AAD|AccountsControl|Win32WebViewHost|LockApp|CredDialogHost|BioEnrollment|ECApp|AsyncTextService|XboxGameCallableUI|XboxIdentityProvider|MicrosoftEdge|Edge)|Windows\.|MicrosoftWindows\.|NcsiUwp|c5e2524a)'
        $have = @{}
        foreach ($r0 in $rows) { $have[([string]$r0.Name).ToLower()] = $true }
        foreach ($pk in @(Get-AppxPackage -ErrorAction Stop | Where-Object { -not $_.IsFramework -and -not $_.IsResourcePackage -and -not $_.NonRemovable -and $_.SignatureKind -eq 'Store' })) {
            $pn = [string]$pk.Name
            $full = [string]$pk.PackageFullName
            if ($full -notmatch '^[A-Za-z0-9._~-]+$') { continue }
            $disp = ($pn -creplace '^[^.]+\.', '') -creplace '([a-z])([A-Z])', '$1 $2'
            $disp = $disp.Trim()
            if (-not $disp) { $disp = $pn }
            $disp = $disp + ' (Microsoft Store)'
            if ($have.ContainsKey($disp.ToLower())) { continue }
            $have[$disp.ToLower()] = $true
            $isSys = ($pn -match $sysStore)
            $adv = 'Application du Microsoft Store : désinstalle-la si tu ne t''en sers plus (tu pourras la réinstaller depuis le Store).'
            if ($isSys) { $adv = 'Composant de Windows : ne pas toucher.' }
            $rows += [pscustomobject]@{
                Name = $disp; Size = [double]0; When = $null; State = 'Microsoft Store'; Level = 0; Advice = $adv; Running = $false
                Start = $false; Root = $null; Cmd = ('powershell.exe -NoProfile -WindowStyle Hidden -Command Remove-AppxPackage -Package ' + $full)
                Key = ('appx:' + $pn); Protected = $isSys; Kind = 'store'; PkgName = $pn
            }
        }
    } catch {}
    return @($rows | Sort-Object @{ Expression = 'Level'; Descending = $true }, @{ Expression = 'Size'; Descending = $true })
}

$btnAppsScan = New-FlatButton 'Analyser' 160 38 $true
$btnAppsScan.Location = New-Object System.Drawing.Point(34, 100)
$pgApps.Controls.Add($btnAppsScan)
$btnAppsDel = New-FlatButton 'Désinstaller' 150 38 $false
$btnAppsDel.Location = New-Object System.Drawing.Point(204, 100)
$pgApps.Controls.Add($btnAppsDel)
$btnAppsDir = New-FlatButton 'Ouvrir son dossier' 190 38 $false
$btnAppsDir.Location = New-Object System.Drawing.Point(364, 100)
$pgApps.Controls.Add($btnAppsDir)
$btnAppsStart = New-FlatButton 'Au démarrage' 150 38 $false
$btnAppsStart.Location = New-Object System.Drawing.Point(564, 100)
$pgApps.Controls.Add($btnAppsStart)
$btnAppsFilter = New-FlatButton 'Voir tous' 150 38 $false
$btnAppsFilter.Location = New-Object System.Drawing.Point(724, 100)
$pgApps.Controls.Add($btnAppsFilter)

$script:AppList = New-Object System.Windows.Forms.ListView
$script:AppList.View = 'Details'
$script:AppList.FullRowSelect = $true
$script:AppList.HideSelection = $false
$script:AppList.MultiSelect = $false
$script:AppList.BorderStyle = 'None'
$script:AppList.BackColor = $script:C.Card
$script:AppList.ForeColor = $script:C.Text
$script:AppList.Font = New-Object System.Drawing.Font('Segoe UI', 10.5)
[void]$script:AppList.Columns.Add('Programme', 270)
[void]$script:AppList.Columns.Add('Taille', 80)
[void]$script:AppList.Columns.Add('Dernier usage', 140)
[void]$script:AppList.Columns.Add('Démarrage', 90)
[void]$script:AppList.Columns.Add('Mon conseil', 320)
$script:AppList.Location = New-Object System.Drawing.Point(34, 192)
$script:AppList.Size = New-Object System.Drawing.Size(900, 322)
$script:AppList.Anchor = 'Top, Left'
$pgApps.Controls.Add($script:AppList)

$lblAppSearch = New-Object System.Windows.Forms.Label
$lblAppSearch.Text = 'Rechercher :'
$lblAppSearch.ForeColor = $script:C.Muted
$lblAppSearch.Font = New-Object System.Drawing.Font('Segoe UI', 10.5)
$lblAppSearch.AutoSize = $true
$lblAppSearch.Location = New-Object System.Drawing.Point(34, 156)
$pgApps.Controls.Add($lblAppSearch)
$script:AppSearch = New-Object System.Windows.Forms.TextBox
$script:AppSearch.Font = New-Object System.Drawing.Font('Segoe UI', 10.5)
$script:AppSearch.BackColor = $script:C.Card
$script:AppSearch.ForeColor = $script:C.Text
$script:AppSearch.BorderStyle = 'FixedSingle'
$script:AppSearch.Location = New-Object System.Drawing.Point(132, 153)
$script:AppSearch.Size = New-Object System.Drawing.Size(260, 28)
$pgApps.Controls.Add($script:AppSearch)
$script:AppClaudeChk = New-Object System.Windows.Forms.CheckBox
$script:AppClaudeChk.Text = 'Suggestions de Claude'
$script:AppClaudeChk.ForeColor = $script:C.Accent2
$script:AppClaudeChk.Font = New-Object System.Drawing.Font('Segoe UI', 10)
$script:AppClaudeChk.AutoSize = $true
$script:AppClaudeChk.Location = New-Object System.Drawing.Point(740, 156)
$pgApps.Controls.Add($script:AppClaudeChk)
$script:AppSysCheck = New-Object System.Windows.Forms.CheckBox
$script:AppSysCheck.Text = 'Composants système'
$script:AppSysCheck.ForeColor = $script:C.Muted
$script:AppSysCheck.Font = New-Object System.Drawing.Font('Segoe UI', 10)
$script:AppSysCheck.AutoSize = $true
$script:AppSysCheck.Location = New-Object System.Drawing.Point(410, 156)
$pgApps.Controls.Add($script:AppSysCheck)

$script:AppMsg = New-Object System.Windows.Forms.Label
$script:AppMsg.Text = 'Clique sur Analyser : je liste tous tes logiciels (programmes et applications du Microsoft Store). Les composants système sont masqués. Utilise la recherche ou clique sur un titre de colonne pour trier.'
$script:AppMsg.ForeColor = $script:C.Muted
$script:AppMsg.Font = New-Object System.Drawing.Font('Segoe UI', 10.5)
$script:AppMsg.Location = New-Object System.Drawing.Point(34, 526)
$script:AppMsg.Size = New-Object System.Drawing.Size(900, 60)
$script:AppMsg.Anchor = 'Top, Left'
$pgApps.Controls.Add($script:AppMsg)

function Show-Apps {
    $rows = @($script:AppRows)
    if (-not $script:AppShowSys) { $rows = @($rows | Where-Object { -not $_.Protected }) }
    $rec = @($rows | Where-Object { $_.Level -ge 1 })
    $auto = $false
    if ($script:AppClaude) { $rows = @($rows | Where-Object { ([string]$_.Name) -match $script:ClaudeAppRx }) }
    elseif (-not $script:AppShowAll) {
        if ($rec.Count -gt 0) { $rows = $rec } else { $auto = $true }
    }
    $flt = ''
    if ($script:AppSearch) { $flt = $script:AppSearch.Text.Trim() }
    if ($flt) { $rows = @($rows | Where-Object { ([string]$_.Name).IndexOf($flt, [StringComparison]::OrdinalIgnoreCase) -ge 0 }) }
    $desc = [bool]$script:AppSortDesc
    switch ($script:AppSort) {
        'Name' { $rows = @($rows | Sort-Object @{ Expression = { $_.Name }; Descending = $desc }) }
        'Size' { $rows = @($rows | Sort-Object @{ Expression = { $_.Size }; Descending = $desc }) }
        'When' { $rows = @($rows | Sort-Object @{ Expression = { if ($_.When) { $_.When } else { [datetime]::MinValue } }; Descending = $desc }) }
    }
    $btnAppsFilter.Text = $(if ($script:AppShowAll -or $auto) { 'Mes conseils' } else { 'Voir tous' })
    $script:AppList.BeginUpdate()
    $script:AppList.Items.Clear()
    foreach ($r in $rows) {
        $li = New-Object System.Windows.Forms.ListViewItem($r.Name)
        $sz = '?'; if ($r.Size -gt 0) { $sz = Format-Size $r.Size }
        [void]$li.SubItems.Add($sz)
        [void]$li.SubItems.Add($r.State)
        [void]$li.SubItems.Add($(if ($r.Start) { 'Oui' } else { '' }))
        $advTxt = [string]$r.Advice
        if ($script:AppClaude) { $advTxt = 'Suggestion de Claude : à désinstaller si tu ne t''en sers plus. ' + $advTxt }
        [void]$li.SubItems.Add($advTxt)
        $li.Tag = $r.Name
        if ($script:AppClaude) { $li.ForeColor = (Rgb 200 170 120) }
        elseif ($r.Level -eq 1) { $li.ForeColor = $script:C.Warn }
        elseif ($r.Level -eq 2) { $li.ForeColor = (Rgb 200 170 120) }
        elseif ($r.Running) { $li.ForeColor = $script:C.Good }
        [void]$script:AppList.Items.Add($li)
    }
    $script:AppList.EndUpdate()
    Fit-LastColumn $script:AppList
}

function Scan-Apps {
    $script:Form.Cursor = [System.Windows.Forms.Cursors]::WaitCursor
    try {
        $script:AppMsg.Text = 'Analyse en cours, ça peut prendre une minute...'
        $script:AppMsg.Refresh()
        $script:AppRows = @(Get-InstalledApps)
        $l1 = @($script:AppRows | Where-Object { $_.Level -eq 1 })
        $l2 = @($script:AppRows | Where-Object { $_.Level -eq 2 })
        $s1 = [double]0; foreach ($r in $l1) { $s1 += $r.Size }
        $startN = @($script:AppRows | Where-Object { $_.Start }).Count
        $txt = "$($script:AppRows.Count) programmes analysés. "
        if ($l1.Count -gt 0) { $txt += "Mon conseil : désinstalle les $($l1.Count) programme(s) en orange (" + (Format-Size $s1) + ' à récupérer). ' }
        if ($l2.Count -gt 0) { $txt += "$($l2.Count) autre(s) sont à vérifier (en beige). " }
        if ($l1.Count -eq 0 -and $l2.Count -eq 0) { $txt += 'Rien à désinstaller en priorité, ton PC est bien tenu. ' }
        if ($startN -gt 8) { $txt += "$startN programmes démarrent avec Windows : vérifie-les avec le bouton « Au démarrage ». " }
        $script:AppMsg.Text = $txt + 'Clique sur un programme pour lire mon conseil.'
        Show-Apps
    } finally { $script:Form.Cursor = [System.Windows.Forms.Cursors]::Default }
}

function Get-SelectedApp {
    if ($script:AppList.SelectedItems.Count -eq 0) { return $null }
    $n = [string]$script:AppList.SelectedItems[0].Tag
    return ($script:AppRows | Where-Object { $_.Name -eq $n } | Select-Object -First 1)
}

$btnAppsScan.Add_Click({ Scan-Apps })
$btnAppsFilter.Add_Click({
    if ($script:AppRows.Count -eq 0) { Scan-Apps; return }
    $script:AppShowAll = -not $script:AppShowAll
    Show-Apps
})
$btnAppsStart.Add_Click({ try { Start-Process 'ms-settings:startupapps' } catch {} })
$script:AppSearch.Add_TextChanged({ Show-Apps })
$script:AppClaudeChk.Add_CheckedChanged({ $script:AppClaude = $script:AppClaudeChk.Checked; Show-Apps })
$script:AppSysCheck.Add_CheckedChanged({ $script:AppShowSys = $script:AppSysCheck.Checked; Show-Apps })
$script:AppList.Add_ColumnClick({
    param($s, $e)
    $key = ''
    if ($e.Column -eq 0) { $key = 'Name' } elseif ($e.Column -eq 1) { $key = 'Size' } elseif ($e.Column -eq 2) { $key = 'When' } else { return }
    if ($script:AppSort -eq $key) { $script:AppSortDesc = -not $script:AppSortDesc }
    else { $script:AppSort = $key; $script:AppSortDesc = ($key -ne 'Name') }
    Show-Apps
})
$script:AppList.Add_SelectedIndexChanged({
    $a = Get-SelectedApp
    if ($a) { $script:AppMsg.Text = $a.Name + ' - ' + $a.Advice }
})
$btnAppsDir.Add_Click({
    $a = Get-SelectedApp
    if (-not $a) { $script:AppMsg.Text = 'Sélectionne d''abord un programme.'; return }
    if ($a.Root) { try { Start-Process explorer.exe $a.Root } catch {} } else { $script:AppMsg.Text = 'Je n''ai pas trouvé son dossier.' }
})
$script:UninstQueue = New-Object System.Collections.Queue
$script:UninstFromHome = $false
$script:LeftoverRoots = @()

function Start-Uninstall($a) {
    try {
        $script:UninstApp = $a
        $script:UninstProc = Start-Process -FilePath 'cmd.exe' -ArgumentList ('/c "' + $a.Cmd + '"') -PassThru -WindowStyle Hidden
        $m = 'Désinstallation de ' + $a.Name + ' en cours... suis la fenêtre du désinstalleur si elle apparaît.'
        if ($script:UninstQueue.Count -gt 0) { $m += ' (' + $script:UninstQueue.Count + ' autre(s) ensuite)' }
        $script:AppMsg.Text = $m
        if ($script:HomeMsg) { $script:HomeMsg.Text = $m }
        $script:UninstTimer.Start()
    } catch {
        $script:UninstProc = $null; $script:UninstApp = $null
        $script:AppMsg.Text = 'Impossible de lancer la désinstallation de ' + $a.Name + ' : ' + $_.Exception.Message
        if ($script:UninstQueue.Count -gt 0) { Start-Uninstall ($script:UninstQueue.Dequeue()) }
    }
}

$btnAppsDel.Add_Click({
    $a = Get-SelectedApp
    if (-not $a) { $script:AppMsg.Text = 'Sélectionne d''abord un programme dans la liste.'; return }
    if ($script:UninstProc) { $script:AppMsg.Text = 'Une désinstallation est déjà en cours.'; return }
    if ($a.Protected) { $script:AppMsg.Text = 'Ce composant est important pour Windows, tes pilotes ou cette appli : je ne propose pas de le supprimer.'; return }
    $q = 'Désinstaller « ' + $a.Name + ' » ?' + "`n`nMon conseil : " + $a.Advice + "`n`nJe lance son désinstalleur officiel. Ensuite je regarde s'il reste un dossier et je te propose de le mettre à la Corbeille. Tes documents personnels ne sont pas touchés."
    if ([System.Windows.Forms.MessageBox]::Show($q, 'Désinstaller', 'YesNo', 'Question') -ne 'Yes') { return }
    $script:UninstFromHome = $false
    Start-Uninstall $a
})

$script:UninstTimer = New-Object System.Windows.Forms.Timer
$script:UninstTimer.Interval = 1500
$script:UninstTimer.Add_Tick({
    if (-not $script:UninstProc -or -not $script:UninstProc.HasExited) { return }
    $script:UninstTimer.Stop()
    $a = $script:UninstApp
    $script:UninstProc = $null; $script:UninstApp = $null
    Start-Sleep -Milliseconds 800
    if ([string]$a.Kind -eq 'store') { $gone = -not (@(Get-AppxPackage -Name $a.PkgName -ErrorAction SilentlyContinue).Count -gt 0) }
    else { $gone = -not (Test-Path -LiteralPath $a.Key) }
    $msg = $a.Name + ' est toujours installé (désinstallation annulée ou refusée).'
    if ($gone) {
        $msg = $a.Name + ' est désinstallé.'
        $allowed = @($env:ProgramFiles, ${env:ProgramFiles(x86)}, (Join-Path $env:LOCALAPPDATA 'Programs')) | Where-Object { $_ }
        $ok = $false
        if ($a.Root -and (Test-Path -LiteralPath $a.Root)) {
            foreach ($al in $allowed) { if ($a.Root.StartsWith($al + '\', [StringComparison]::OrdinalIgnoreCase)) { $ok = $true } }
        }
        if ($ok) {
            if ($script:UninstFromHome) { $script:LeftoverRoots += $a.Root }
            else {
                $q2 = 'Il reste le dossier :' + "`n" + $a.Root + "`n`nLe mettre à la Corbeille pour un nettoyage complet ?"
                if ([System.Windows.Forms.MessageBox]::Show($q2, 'Nettoyage complet', 'YesNo', 'Question') -eq 'Yes') {
                    try { Add-Type -AssemblyName Microsoft.VisualBasic; [Microsoft.VisualBasic.FileIO.FileSystem]::DeleteDirectory($a.Root, 'OnlyErrorDialogs', 'SendToRecycleBin'); $msg += ' Dossier restant mis à la Corbeille.' } catch {}
                }
            }
        }
    }
    if ($script:UninstQueue.Count -gt 0) {
        $script:AppMsg.Text = $msg
        Start-Uninstall ($script:UninstQueue.Dequeue())
        return
    }
    if ($script:UninstFromHome) {
        $script:UninstFromHome = $false
        $left = @($script:LeftoverRoots)
        $script:LeftoverRoots = @()
        if ($left.Count -gt 0) {
            $q3 = 'Il reste ' + $left.Count + ' dossier(s) de programmes désinstallés :' + "`n" + (($left | ForEach-Object { '- ' + $_ }) -join "`n") + "`n`nLes mettre à la Corbeille pour un nettoyage complet ?"
            if ([System.Windows.Forms.MessageBox]::Show($q3, 'Nettoyage complet', 'YesNo', 'Question') -eq 'Yes') {
                try { Add-Type -AssemblyName Microsoft.VisualBasic } catch {}
                foreach ($d in $left) { try { [Microsoft.VisualBasic.FileIO.FileSystem]::DeleteDirectory($d, 'OnlyErrorDialogs', 'SendToRecycleBin') } catch {} }
            }
        }
        Scan-All
        $script:HomeMsg.Text = 'Désinstallations terminées. ' + $script:HomeMsg.Text
    } else {
        Scan-Apps
        $script:AppMsg.Text = $msg + ' ' + $script:AppMsg.Text
    }
    try { Refresh-Hardware } catch {}
})

# ---------- Page : Dossiers ----------
$script:BrowsePath = ''
$script:BrowseEntries = @()
$script:BrowseSort = 'Name'
$script:BrowseMode = 'folder'
$script:BrowseDesc = $false
$script:BrowseLoaded = $false
$script:BrowseBlock = @($env:windir, $env:ProgramFiles, ${env:ProgramFiles(x86)}, $env:ProgramData, ($env:USERPROFILE + '\AppData')) | Where-Object { $_ }
$script:BrowseNoOpen = '\.(exe|bat|cmd|ps1|msi|scr|vbs|js|com|lnk|reg)$'

function Test-BrowseProtected([string]$path) {
    foreach ($b in $script:BrowseBlock) {
        if ($path -eq $b -or $path.StartsWith($b + '\', [StringComparison]::OrdinalIgnoreCase)) { return $true }
    }
    if ($path -match '^[A-Za-z]:\\?$') { return $true }
    if ($path -match '\\(\$Recycle\.Bin|System Volume Information)(\\|$)') { return $true }
    return $false
}

function Get-FileAdvice($c, [bool]$isDir, [string]$folder, $nameSet) {
    $r = @{ Level = 0; Text = '' }
    try {
        if (Test-BrowseProtected $c.FullName) { $r.Text = 'Important : ne pas toucher'; return $r }
        if ($c.Name -ieq 'desktop.ini' -or $c.Name -ieq 'thumbs.db' -or (($c.Attributes -band [System.IO.FileAttributes]::System) -ne 0)) { $r.Text = 'Fichier système : ne pas toucher'; return $r }
        $age = ((Get-Date) - $c.LastWriteTime).TotalDays
        $inDl = ($folder -match '\\(Downloads|Téléchargements)(\\|$)')
        $name = [string]$c.Name
        if ($isDir) {
            $has = Get-ChildItem -LiteralPath $c.FullName -Force -ErrorAction SilentlyContinue | Select-Object -First 1
            if (-not $has) { $r.Level = 1; $r.Text = 'Dossier vide : tu peux le supprimer'; return $r }
            if ($inDl -and $age -ge 90) { $r.Level = 2; $r.Text = 'Ancien dossier téléchargé : à vérifier'; return $r }
            return $r
        }
        $ext = ([string]$c.Extension).ToLower()
        if ($ext -in @('.tmp', '.crdownload', '.part', '.partial', '.download') -or $name.StartsWith('~$')) {
            $r.Level = 1; $r.Text = 'Fichier temporaire ou téléchargement incomplet'; return $r
        }
        if ($name -match '^(.*)\s\((\d+)\)(\.[^.]*)?$') {
            $orig = ($Matches[1] + $Matches[3]).ToLower()
            if ($nameSet.ContainsKey($orig)) {
                if ($c.LastWriteTime -le $nameSet[$orig]) { $r.Level = 1; $r.Text = 'Doublon plus ancien que l''original : tu peux le supprimer' }
                else { $r.Level = 2; $r.Text = 'Doublon plus récent que l''original : garde celui-ci, supprime plutôt l''original' }
                return $r
            }
        }
        if ($ext -eq '.exe' -and $name -match '^(\d{3}\.\d{2})-.*desktop') {
            $inst = ''; if ($script:DrvResult.ContainsKey('gpu')) { $inst = [string]$script:DrvResult['gpu'].Installed }
            if ($inst -and ([double]$Matches[1] -le [double]$inst)) { $r.Level = 1; $r.Text = 'Pilote NVIDIA déjà installé (' + $inst + ') : l''installeur ne sert plus'; return $r }
            if ($inst) { $r.Level = 2; $r.Text = 'Pilote NVIDIA plus récent que le tien : garde-le pour l''installer'; return $r }
        }
        if ($ext -eq '.exe' -and $name -match '^amd_chipset_software_(\d+(\.\d+){2,3})') {
            $inst = ''; if ($script:DrvResult.ContainsKey('chipset')) { $inst = [string]$script:DrvResult['chipset'].Installed }
            if ($inst) {
                if ([version]$Matches[1] -le [version]$inst) { $r.Level = 1; $r.Text = 'Pilote chipset AMD déjà installé (' + $inst + ') : l''installeur ne sert plus'; return $r }
                $r.Level = 2; $r.Text = 'Pilote chipset plus récent que le tien : garde-le pour l''installer'; return $r
            }
        }
        if ($inDl -and $ext -in @('.exe', '.msi', '.msix', '.iso') -and $age -ge 7) {
            $r.Level = 2; $r.Text = 'Installeur : si le programme est installé, tu peux le supprimer'; return $r
        }
        if ($c.Length -ge 500MB -and $age -ge 60) { $r.Level = 2; $r.Text = 'Gros fichier ancien (' + (Format-Size $c.Length) + ') : à vérifier'; return $r }
        if ($inDl -and $age -ge 90) { $r.Level = 2; $r.Text = 'Ancien téléchargement (plus de 90 jours)'; return $r }
    } catch {}
    return $r
}


function New-BrButton([string]$text, [int]$w, [int]$x, [int]$y, [bool]$primary = $false) {
    $b = New-FlatButton $text $w 34 $primary
    $b.Location = New-Object System.Drawing.Point($x, $y)
    $pgBr.Controls.Add($b)
    return $b
}
# les 3 etapes, dans l'ordre : analyser -> selectionner mes conseils -> corbeille (vert)
function New-StepButton($parent, [string]$text, [int]$x, [bool]$green) {
    $b = New-FlatButton $text 270 42 (-not $green)
    $b.Location = New-Object System.Drawing.Point($x, 96)
    if ($green) {
        $b.BackColor = $script:C.Good
        $b.ForeColor = (Rgb 8 30 20)
        $b.FlatAppearance.BorderColor = $script:C.Good
        $b.FlatAppearance.MouseOverBackColor = (Rgb 100 238 180)
    }
    $parent.Controls.Add($b)
    return $b
}
$btnBrScan = New-StepButton $pgBr '1   Analyser mes dossiers' 34 $false
$btnBrAdv  = New-StepButton $pgBr '2   Sélectionner mes conseils' 314 $false
$btnBrDel  = New-StepButton $pgBr '3   Mettre à la Corbeille' 594 $true
# raccourcis d'acces (secondaires)
$btnBrUp   = New-BrButton '↑ Dossier parent' 150 34 150
$btnBrPc   = New-BrButton 'Ce PC' 90 192 150
$btnBrDesk = New-BrButton 'Bureau' 100 290 150
$btnBrDoc  = New-BrButton 'Documents' 120 398 150
$btnBrDl   = New-BrButton 'Téléchargements' 170 526 150
$btnBrImg  = New-BrButton 'Images' 100 704 150
$btnBrVid  = New-BrButton 'Vidéos' 100 812 150
$btnBrSize = New-BrButton 'Calculer les tailles' 190 34 190
$btnBrOpen = New-BrButton 'Ouvrir dans Windows' 190 232 190

$script:BrowsePathLbl = New-Object System.Windows.Forms.Label
$script:BrowsePathLbl.ForeColor = $script:C.Accent2
$script:BrowsePathLbl.Font = New-Object System.Drawing.Font('Segoe UI Semibold', 10.5)
$script:BrowsePathLbl.AutoSize = $false
$script:BrowsePathLbl.Location = New-Object System.Drawing.Point(36, 236)
$script:BrowsePathLbl.Size = New-Object System.Drawing.Size(900, 24)
$pgBr.Controls.Add($script:BrowsePathLbl)

$script:BrowseList = New-Object System.Windows.Forms.ListView
$script:BrowseList.View = 'Details'
$script:BrowseList.FullRowSelect = $true
$script:BrowseList.MultiSelect = $true
$script:BrowseList.HideSelection = $false
$script:BrowseList.BorderStyle = 'None'
$script:BrowseList.BackColor = $script:C.Card
$script:BrowseList.ForeColor = $script:C.Text
$script:BrowseList.Font = New-Object System.Drawing.Font('Segoe UI', 10.5)
[void]$script:BrowseList.Columns.Add('Nom', 320)
[void]$script:BrowseList.Columns.Add('Taille', 90)
[void]$script:BrowseList.Columns.Add('Modifié le', 130)
[void]$script:BrowseList.Columns.Add('Mon conseil', 340)
$script:BrowseList.Location = New-Object System.Drawing.Point(34, 262)
$script:BrowseList.Size = New-Object System.Drawing.Size(900, 280)
$script:BrowseList.Anchor = 'Top, Left'
$pgBr.Controls.Add($script:BrowseList)

$script:BrowseMsg = New-Object System.Windows.Forms.Label
$script:BrowseMsg.ForeColor = $script:C.Muted
$script:BrowseMsg.Font = New-Object System.Drawing.Font('Segoe UI', 10.5)
$script:BrowseMsg.Location = New-Object System.Drawing.Point(34, 548)
$script:BrowseMsg.Size = New-Object System.Drawing.Size(900, 50)
$script:BrowseMsg.Anchor = 'Top, Left'
$script:BrowseMsg.Text = 'Fais les 3 étapes dans l''ordre : 1 Analyser, 2 Sélectionner mes conseils, 3 Mettre à la Corbeille. Les boutons du dessous servent à naviguer à la main.'
$pgBr.Controls.Add($script:BrowseMsg)

function Show-Folder {
    $e = @($script:BrowseEntries)
    switch ($script:BrowseSort) {
        'Size' { $e = @($e | Sort-Object @{ Expression = { $_.Size }; Descending = $script:BrowseDesc }, Name) }
        'Date' { $e = @($e | Sort-Object @{ Expression = { if ($_.Date) { $_.Date } else { [datetime]::MinValue } }; Descending = $script:BrowseDesc }) }
        'Advice' { $e = @($e | Sort-Object @{ Expression = { $_.Level }; Descending = $true }, Name) }
        default { $e = @($e | Sort-Object @{ Expression = { -not $_.IsDir } }, @{ Expression = { $_.Name }; Descending = $script:BrowseDesc }) }
    }
    $script:BrowseList.BeginUpdate()
    $script:BrowseList.Items.Clear()
    foreach ($x in $e) {
        $li = New-Object System.Windows.Forms.ListViewItem($x.Name)
        $sz = '—'; if ($x.Size -ge 0) { $sz = Format-Size $x.Size }
        $dt = ''; if ($x.Date) { $dt = $x.Date.ToString('dd/MM/yyyy HH:mm') }
        [void]$li.SubItems.Add($sz)
        [void]$li.SubItems.Add($dt)
        [void]$li.SubItems.Add($x.Advice)
        $li.Tag = $x.Path
        if ($x.Level -eq 1) { $li.ForeColor = $script:C.Warn }
        elseif ($x.Level -eq 2) { $li.ForeColor = (Rgb 200 170 120) }
        elseif ($x.IsDir) { $li.ForeColor = $script:C.Accent2 }
        [void]$script:BrowseList.Items.Add($li)
    }
    $script:BrowseList.EndUpdate()
    Fit-LastColumn $script:BrowseList
    $where = 'Ce PC'; if ($script:BrowsePath) { $where = $script:BrowsePath }
    if ($script:BrowseMode -eq 'analysis') { $where = 'Résultat de l''analyse : Téléchargements, Bureau, Documents, Images, Vidéos' }
    $script:BrowsePathLbl.Text = $where
    $nd = @($e | Where-Object { $_.IsDir }).Count
    $rec = @($e | Where-Object { $_.Level -eq 1 })
    $recSize = [double]0
    foreach ($q in $rec) { if ($q.Size -gt 0) { $recSize += $q.Size } }
    $txt = ("$nd dossier(s), " + ($e.Count - $nd) + ' fichier(s). ')
    if ($script:BrowseMode -eq 'analysis') {
        if ($e.Count -eq 0) { $txt = 'Rien à supprimer dans tes dossiers principaux : tout est propre.' }
        else { $txt = ('Mon conseil : ' + $rec.Count + ' élément(s) à supprimer (' + (Format-Size $recSize) + '), en orange. ' + ($e.Count - $rec.Count) + ' autre(s) à vérifier, en beige. Étape suivante : « 2 Sélectionner mes conseils ».') }
    }
    elseif ($rec.Count -gt 0) { $txt += ('Mon conseil : ' + $rec.Count + ' élément(s) à supprimer (' + (Format-Size $recSize) + '), en orange. Clique sur « 2 Sélectionner mes conseils ». ') }
    else { $txt += 'Je ne vois rien d''évident à supprimer ici. ' }
    $script:BrowseMsg.Text = $txt
}

function Get-FolderEntries([string]$path) {
    $ents = @()
    try {
        if (-not $path) {
            foreach ($d in (Get-CimInstance Win32_LogicalDisk -Filter 'DriveType=3' -ErrorAction Stop)) {
                $ents += [pscustomobject]@{ Name = ($d.DeviceID + '\'); Path = ($d.DeviceID + '\'); IsDir = $true; Size = [double]($d.Size - $d.FreeSpace); Date = $null; Type = 'Disque'; Level = 0; Advice = '' }
            }
        } else {
            $items = @(Get-ChildItem -LiteralPath $path -Force -ErrorAction Stop)
            $nameSet = @{}
            foreach ($c in $items) { $nameSet[([string]$c.Name).ToLower()] = $c.LastWriteTime }
            foreach ($c in $items) {
                $isDir = [bool]$c.PSIsContainer
                $sz = [double]-1; $ty = 'Dossier'
                if (-not $isDir) { $sz = [double]$c.Length; $ty = (($c.Extension.TrimStart('.').ToUpper() + ' fichier').Trim()) }
                $adv = Get-FileAdvice $c $isDir $path $nameSet
                $ents += [pscustomobject]@{ Name = $c.Name; Path = $c.FullName; IsDir = $isDir; Size = $sz; Date = $c.LastWriteTime; Type = $ty; Level = [int]$adv.Level; Advice = [string]$adv.Text }
            }
        }
    } catch { return $null }
    return ,$ents
}

function Load-Folder([string]$path) {
    $ents = Get-FolderEntries $path
    if ($null -eq $ents) {
        $script:BrowseMsg.Text = 'Je ne peux pas ouvrir ce dossier (accès refusé ou introuvable).'
        return
    }
    $script:BrowseMode = 'folder'
    $script:BrowsePath = $path
    $script:BrowseEntries = @($ents)
    Show-Folder
}

function Get-AnalysisEntries {
    $targets = @(
        @('Téléchargements', (Join-Path $env:USERPROFILE 'Downloads')),
        @('Bureau', [Environment]::GetFolderPath('Desktop')),
        @('Documents', [Environment]::GetFolderPath('MyDocuments')),
        @('Images', [Environment]::GetFolderPath('MyPictures')),
        @('Vidéos', [Environment]::GetFolderPath('MyVideos'))
    )
    $all = @(); $seen = @{}
    foreach ($t in $targets) {
        if (-not $t[1] -or -not (Test-Path -LiteralPath $t[1])) { continue }
        $ents = Get-FolderEntries $t[1]
        if ($null -eq $ents) { continue }
        foreach ($x in $ents) {
            if ($x.Level -lt 1 -or $seen.ContainsKey($x.Path)) { continue }
            $seen[$x.Path] = $true
            $all += [pscustomobject]@{ Name = ($t[0] + '\' + $x.Name); Path = $x.Path; IsDir = $x.IsDir; Size = $x.Size; Date = $x.Date; Type = $x.Type; Level = $x.Level; Advice = $x.Advice }
        }
    }
    return ,$all
}

function Analyse-Folders {
    $script:Form.Cursor = [System.Windows.Forms.Cursors]::WaitCursor
    try {
        $script:BrowseMsg.Text = 'Analyse de tes dossiers principaux...'
        $script:BrowseMsg.Refresh()
        $ents = Get-AnalysisEntries
        $script:BrowseMode = 'analysis'
        $script:BrowsePath = ''
        $script:BrowseEntries = @($ents)
        $script:BrowseSort = 'Advice'; $script:BrowseDesc = $true
        Show-Folder
    } finally { $script:Form.Cursor = [System.Windows.Forms.Cursors]::Default }
}

$btnBrScan.Add_Click({ Analyse-Folders })
$btnBrUp.Add_Click({
    if (-not $script:BrowsePath) { return }
    $par = ''
    try { $par = Split-Path -Parent $script:BrowsePath } catch {}
    Load-Folder $par
})
$btnBrPc.Add_Click({ Load-Folder '' })
$btnBrDesk.Add_Click({ Load-Folder ([Environment]::GetFolderPath('Desktop')) })
$btnBrDoc.Add_Click({ Load-Folder ([Environment]::GetFolderPath('MyDocuments')) })
$btnBrDl.Add_Click({ Load-Folder (Join-Path $env:USERPROFILE 'Downloads') })
$btnBrImg.Add_Click({ Load-Folder ([Environment]::GetFolderPath('MyPictures')) })
$btnBrVid.Add_Click({ Load-Folder ([Environment]::GetFolderPath('MyVideos')) })

$script:BrowseList.Add_DoubleClick({
    if ($script:BrowseList.SelectedItems.Count -eq 0) { return }
    $p = [string]$script:BrowseList.SelectedItems[0].Tag
    $ent = $script:BrowseEntries | Where-Object { $_.Path -eq $p } | Select-Object -First 1
    if (-not $ent) { return }
    if ($ent.IsDir) { Load-Folder $p; return }
    if ($p -match $script:BrowseNoOpen) { $script:BrowseMsg.Text = 'Je n''ouvre pas les programmes depuis ici, par sécurité.'; return }
    try { Start-Process -FilePath $p } catch { $script:BrowseMsg.Text = 'Impossible d''ouvrir ce fichier.' }
})

$script:BrowseList.Add_ColumnClick({
    param($s, $e)
    $key = 'Name'
    if ($e.Column -eq 1) { $key = 'Size' } elseif ($e.Column -eq 2) { $key = 'Date' } elseif ($e.Column -eq 3) { $key = 'Advice' }
    if ($script:BrowseSort -eq $key) { $script:BrowseDesc = -not $script:BrowseDesc }
    else { $script:BrowseSort = $key; $script:BrowseDesc = ($key -ne 'Name') }
    Show-Folder
})

$script:BrowseList.Add_SelectedIndexChanged({
    $n = $script:BrowseList.SelectedItems.Count
    if ($n -eq 0) { return }
    $tot = [double]0; $unknown = 0
    foreach ($it in $script:BrowseList.SelectedItems) {
        $ent = $script:BrowseEntries | Where-Object { $_.Path -eq [string]$it.Tag } | Select-Object -First 1
        if ($ent -and $ent.Size -ge 0) { $tot += $ent.Size } else { $unknown++ }
    }
    $t = "$n sélectionné(s) : " + (Format-Size $tot)
    if ($unknown -gt 0) { $t += " (+ $unknown dossier(s) dont la taille n'est pas calculée)" }
    $script:BrowseMsg.Text = $t
})

$btnBrSize.Add_Click({
    if ($script:BrowseMode -ne 'analysis' -and -not $script:BrowsePath) { $script:BrowseMsg.Text = 'Entre d''abord dans un disque.'; return }
    $dirs = @($script:BrowseEntries | Where-Object { $_.IsDir -and $_.Size -lt 0 })
    if ($dirs.Count -eq 0) { $script:BrowseMsg.Text = 'Toutes les tailles sont déjà calculées.'; return }
    $script:Form.Cursor = [System.Windows.Forms.Cursors]::WaitCursor
    try {
        $i = 0
        foreach ($d in $dirs) {
            $i++
            $script:BrowseMsg.Text = "Calcul $i/$($dirs.Count) : $($d.Name)..."
            $script:BrowseMsg.Refresh()
            [System.Windows.Forms.Application]::DoEvents()
            try { $d.Size = (Get-ItemBytes (Get-Item -LiteralPath $d.Path -Force -ErrorAction Stop)) } catch { $d.Size = 0 }
        }
        $script:BrowseSort = 'Size'; $script:BrowseDesc = $true
        Show-Folder
        $script:BrowseMsg.Text = 'Tailles calculées, triées du plus gros au plus petit. ' + $script:BrowseMsg.Text
    } finally { $script:Form.Cursor = [System.Windows.Forms.Cursors]::Default }
})

function Select-Recommended {
    $map = @{}
    foreach ($x in $script:BrowseEntries) { $map[$x.Path] = $x }
    $script:BrowseList.SelectedItems.Clear()
    $n = 0; $tot = [double]0
    foreach ($li in $script:BrowseList.Items) {
        $x = $map[[string]$li.Tag]
        if ($x -and $x.Level -eq 1) { $li.Selected = $true; $n++; if ($x.Size -gt 0) { $tot += $x.Size } }
    }
    try { $script:BrowseList.Focus() } catch {}
    if ($n -eq 0) { $script:BrowseMsg.Text = 'Je n''ai rien à te conseiller de supprimer dans ce dossier.' }
    else { $script:BrowseMsg.Text = "$n élément(s) sélectionné(s) (" + (Format-Size $tot) + '). Vérifie la liste : décoche avec Ctrl + clic ce que tu veux garder, puis clique sur « Mettre à la Corbeille ».' }
}
$btnBrAdv.Add_Click({ Select-Recommended })

$btnBrDel.Add_Click({
    $paths = @($script:BrowseList.SelectedItems | ForEach-Object { [string]$_.Tag })
    if ($paths.Count -eq 0) { $script:BrowseMsg.Text = 'Sélectionne d''abord ce que tu veux supprimer (Ctrl + clic pour en choisir plusieurs).'; return }
    foreach ($p in $paths) {
        if (Test-BrowseProtected $p) { $script:BrowseMsg.Text = 'Je ne supprime pas ' + $p + ' : c''est un dossier important pour Windows ou tes programmes.'; return }
    }
    $names = ($paths | Select-Object -First 5 | ForEach-Object { '- ' + (Split-Path -Leaf $_) }) -join "`n"
    if ($paths.Count -gt 5) { $names += "`n... et " + ($paths.Count - 5) + ' autre(s)' }
    $q = "Mettre ces $($paths.Count) élément(s) à la Corbeille ?`n`n$names`n`nTu pourras les récupérer depuis la Corbeille."
    if ([System.Windows.Forms.MessageBox]::Show($q, 'Mettre à la Corbeille', 'YesNo', 'Question') -ne 'Yes') { return }
    Add-Type -AssemblyName Microsoft.VisualBasic
    $ok = 0
    foreach ($p in $paths) {
        try {
            if (Test-Path -LiteralPath $p -PathType Container) { [Microsoft.VisualBasic.FileIO.FileSystem]::DeleteDirectory($p, 'OnlyErrorDialogs', 'SendToRecycleBin') }
            else { [Microsoft.VisualBasic.FileIO.FileSystem]::DeleteFile($p, 'OnlyErrorDialogs', 'SendToRecycleBin') }
            $ok++
        } catch {}
    }
    if ($script:BrowseMode -eq 'analysis') { Analyse-Folders } else { Load-Folder $script:BrowsePath }
    $script:BrowseMsg.Text = "$ok élément(s) mis à la Corbeille. " + $script:BrowseMsg.Text
    try { Refresh-Hardware } catch {}
})

$btnBrOpen.Add_Click({
    try {
        if ($script:BrowseList.SelectedItems.Count -gt 0) { Start-Process explorer.exe ('/select,"' + [string]$script:BrowseList.SelectedItems[0].Tag + '"') }
        elseif ($script:BrowsePath) { Start-Process explorer.exe ('"' + $script:BrowsePath + '"') }
        else { Start-Process 'shell:MyComputerFolder' }
    } catch {}
})

# ---------- Onglet : Mes conseils ----------
$pgHome = $script:TabHome
$script:CleanSum = [double]0

$btnHomeScan = New-StepButton $pgHome '1   Analyser tout' 34 $false
$btnHomeAdv  = New-StepButton $pgHome '2   Sélectionner mes conseils' 314 $false
$btnHomeDel  = New-StepButton $pgHome '3   Mettre à la Corbeille' 594 $true

$script:HomeList = New-Object System.Windows.Forms.ListView
$script:HomeList.View = 'Details'
$script:HomeList.CheckBoxes = $true
$script:HomeList.ShowGroups = $true
$script:HomeList.FullRowSelect = $true
$script:HomeList.HideSelection = $false
$script:HomeList.BorderStyle = 'None'
$script:HomeList.BackColor = $script:C.Card
$script:HomeList.ForeColor = $script:C.Text
$script:HomeList.Font = New-Object System.Drawing.Font('Segoe UI', 10.5)
[void]$script:HomeList.Columns.Add('Ce que je te conseille', 400)
[void]$script:HomeList.Columns.Add('Place gagnée', 100)
[void]$script:HomeList.Columns.Add('Pourquoi', 380)
$script:HomeList.Location = New-Object System.Drawing.Point(34, 152)
$script:HomeList.Size = New-Object System.Drawing.Size(900, 330)
$script:HomeList.Anchor = 'Top, Left'
$pgHome.Controls.Add($script:HomeList)

$script:HomeMsg = New-Object System.Windows.Forms.Label
$script:HomeMsg.Text = 'Fais les 3 étapes dans l''ordre : 1 Analyser tout (fichiers, programmes, dossiers), 2 Sélectionner mes conseils, 3 Mettre à la Corbeille. Tu peux cocher ou décocher chaque ligne.'
$script:HomeMsg.ForeColor = $script:C.Muted
$script:HomeMsg.Font = New-Object System.Drawing.Font('Segoe UI', 10.5)
$script:HomeMsg.Location = New-Object System.Drawing.Point(34, 494)
$script:HomeMsg.Size = New-Object System.Drawing.Size(900, 80)
$script:HomeMsg.Anchor = 'Top, Left'
$pgHome.Controls.Add($script:HomeMsg)

function Add-HomeItem($group, [string]$text, [double]$size, [string]$advice, [int]$level, $tag) {
    $li = New-Object System.Windows.Forms.ListViewItem($text)
    $sz = ''; if ($size -gt 0) { $sz = Format-Size $size }
    [void]$li.SubItems.Add($sz)
    [void]$li.SubItems.Add($advice)
    $li.Tag = $tag
    if ($group) { $li.Group = $group }
    if ($level -eq 1) { $li.ForeColor = $script:C.Warn } elseif ($level -eq 2) { $li.ForeColor = (Rgb 200 170 120) }
    [void]$script:HomeList.Items.Add($li)
}

function Scan-All {
    $script:Form.Cursor = [System.Windows.Forms.Cursors]::WaitCursor
    try {
        $script:HomeMsg.Text = 'Analyse en cours : fichiers, programmes, dossiers... ça peut prendre une minute.'
        $script:HomeMsg.Refresh()
        Scan-Clean
        Scan-Apps
        $dlAll = Get-AnalysisEntries
        $files = @($dlAll | Where-Object { $_.Level -ge 1 })

        $script:HomeList.BeginUpdate()
        $script:HomeList.Items.Clear()
        $script:HomeList.Groups.Clear()
        $gC = New-Object System.Windows.Forms.ListViewGroup('Fichiers inutiles', 'Fichiers inutiles')
        $gA = New-Object System.Windows.Forms.ListViewGroup('Programmes', 'Programmes')
        $gF = New-Object System.Windows.Forms.ListViewGroup('Dans tes dossiers', 'Dans tes dossiers')
        [void]$script:HomeList.Groups.Add($gC); [void]$script:HomeList.Groups.Add($gA); [void]$script:HomeList.Groups.Add($gF)

        $nC = 0; $nA = 0; $nF = 0
        foreach ($ci in $script:CleanItems) {
            if (-not $ci.On) { continue }
            $b = [double]0
            if ($script:CleanSizes.ContainsKey($ci.Key)) { $b = [double]$script:CleanSizes[$ci.Key] }
            if ($b -lt 1MB) { continue }
            Add-HomeItem $gC $ci.Name $b $ci.Desc 1 ([pscustomobject]@{ Kind = 'clean'; Item = $ci; Size = $b; Level = 1 })
            $nC++
        }
        foreach ($r in $script:AppRows) {
            if ($r.Level -lt 1 -or $r.Protected) { continue }
            Add-HomeItem $gA $r.Name $r.Size $r.Advice $r.Level ([pscustomobject]@{ Kind = 'app'; Item = $r; Size = [double]$r.Size; Level = $r.Level })
            $nA++
        }
        foreach ($x in $files) {
            $sz = [double]0; if ($x.Size -gt 0) { $sz = [double]$x.Size }
            Add-HomeItem $gF $x.Name $sz $x.Advice $x.Level ([pscustomobject]@{ Kind = 'file'; Item = $x; Size = $sz; Level = $x.Level })
            $nF++
        }
        $gC.Header = "Fichiers inutiles ($nC)"; $gA.Header = "Programmes à désinstaller ou vérifier ($nA)"; $gF.Header = "Dans tes dossiers ($nF)"
        if ($script:HomeList.Items.Count -eq 0) {
            $li = New-Object System.Windows.Forms.ListViewItem('Rien à faire pour l''instant : ton PC est bien tenu.')
            [void]$script:HomeList.Items.Add($li)
        }
        $script:HomeList.EndUpdate()
        Fit-LastColumn $script:HomeList

        $tot = [double]0; $n1 = 0
        foreach ($li in $script:HomeList.Items) { if ($li.Tag -and $li.Tag.Level -eq 1) { $tot += $li.Tag.Size; $n1++ } }
        $startN = @($script:AppRows | Where-Object { $_.Start }).Count
        if ($n1 -gt 0) { $t = "$n1 conseil(s) à appliquer, environ " + (Format-Size $tot) + ' à récupérer. Étape suivante : « 2 Sélectionner mes conseils ». Les lignes en beige sont à vérifier : coche-les toi-même si tu veux.' }
        else { $t = 'Analyse terminée : rien d''urgent à supprimer.' }
        if ($startN -gt 8) { $t += " Astuce : $startN programmes démarrent avec Windows, vérifie-les dans Paramètres Windows > Applications > Démarrage." }
        $script:HomeMsg.Text = $t
    } catch {
        try { $script:HomeList.EndUpdate() } catch {}
        $script:HomeMsg.Text = 'L''analyse a rencontré un problème : ' + $_.Exception.Message
    } finally { $script:Form.Cursor = [System.Windows.Forms.Cursors]::Default }
}

function Select-HomeAdvice {
    $n = 0; $tot = [double]0
    foreach ($li in $script:HomeList.Items) {
        if ($li.Tag -and $li.Tag.Level -eq 1) { $li.Checked = $true; $n++; $tot += $li.Tag.Size } else { $li.Checked = $false }
    }
    if ($n -eq 0) { $script:HomeMsg.Text = 'Je n''ai rien à te conseiller. Clique d''abord sur « 1 Analyser tout ».' }
    else { $script:HomeMsg.Text = "$n ligne(s) cochée(s), environ " + (Format-Size $tot) + '. Décoche ce que tu veux garder, puis clique sur « 3 Mettre à la Corbeille ».' }
}

function Invoke-HomeApply {
    $items = @($script:HomeList.CheckedItems | ForEach-Object { $_.Tag } | Where-Object { $_ })
    if ($items.Count -eq 0) { $script:HomeMsg.Text = 'Coche au moins une ligne (ou clique sur « 2 Sélectionner mes conseils »).'; return }
    $cl = @($items | Where-Object { $_.Kind -eq 'clean' })
    $fi = @($items | Where-Object { $_.Kind -eq 'file' })
    $ap = @($items | Where-Object { $_.Kind -eq 'app' })
    $q = 'Voici ce que je vais faire :'
    if ($cl.Count -gt 0) { $q += "`n- Nettoyer $($cl.Count) type(s) de fichiers inutiles (supprimés pour de bon, sans danger)" }
    if ($fi.Count -gt 0) { $q += "`n- Mettre $($fi.Count) fichier(s) ou dossier(s) à la Corbeille (récupérables)" }
    if ($ap.Count -gt 0) { $q += "`n- Désinstaller $($ap.Count) programme(s), un par un, avec leur désinstalleur officiel (pas de Corbeille pour ceux-là)" }
    $q += "`n`nContinuer ?"
    if ([System.Windows.Forms.MessageBox]::Show($q, 'Mettre à la Corbeille', 'YesNo', 'Question') -ne 'Yes') { return }
    $script:Form.Cursor = [System.Windows.Forms.Cursors]::WaitCursor
    $freed = [double]0; $okF = 0
    try {
        # 1. nettoyages (la Corbeille est videe AVANT d'y mettre tes fichiers : ils restent donc recuperables)
        foreach ($c in $cl) {
            $script:HomeMsg.Text = 'Nettoyage : ' + $c.Item.Name + '...'
            $script:HomeMsg.Refresh()
            $before = Get-CleanBytes $c.Item
            Invoke-Clean $c.Item
            $after = Get-CleanBytes $c.Item
            $freed += [Math]::Max([double]0, [double]($before - $after))
        }
        # 2. fichiers et dossiers -> Corbeille
        if ($fi.Count -gt 0) { Add-Type -AssemblyName Microsoft.VisualBasic }
        foreach ($f in $fi) {
            $p = [string]$f.Item.Path
            if (Test-BrowseProtected $p) { continue }
            $script:HomeMsg.Text = 'Corbeille : ' + (Split-Path -Leaf $p) + '...'
            $script:HomeMsg.Refresh()
            try {
                if (Test-Path -LiteralPath $p -PathType Container) { [Microsoft.VisualBasic.FileIO.FileSystem]::DeleteDirectory($p, 'OnlyErrorDialogs', 'SendToRecycleBin') }
                else { [Microsoft.VisualBasic.FileIO.FileSystem]::DeleteFile($p, 'OnlyErrorDialogs', 'SendToRecycleBin') }
                $okF++
                if ($f.Size -gt 0) { $freed += $f.Size }
            } catch {}
        }
        Set-Status 'Nettoyage terminé' ('Environ ' + (Format-Size $freed) + ' libérés.')
        # 3. programmes : un par un
        if ($ap.Count -gt 0) {
            $script:UninstQueue = New-Object System.Collections.Queue
            foreach ($a in $ap) { if (-not $a.Item.Protected) { $script:UninstQueue.Enqueue($a.Item) } }
            $script:LeftoverRoots = @()
            $script:UninstFromHome = $true
            if ($script:UninstQueue.Count -gt 0 -and -not $script:UninstProc) { Start-Uninstall ($script:UninstQueue.Dequeue()) }
        } else {
            Scan-All
            $script:HomeMsg.Text = "Terminé : environ $(Format-Size $freed) libérés. " + $script:HomeMsg.Text
            try { Refresh-Hardware } catch {}
        }
    } catch {
        $script:HomeMsg.Text = 'Un problème est survenu : ' + $_.Exception.Message
    } finally { $script:Form.Cursor = [System.Windows.Forms.Cursors]::Default }
}

$btnHomeScan.Add_Click({ Scan-All })
$btnHomeAdv.Add_Click({ Select-HomeAdvice })
$btnHomeDel.Add_Click({ Invoke-HomeApply })

Show-CleanTab 'home'

# ---------- Page : Materiel ----------
$pgHw = New-Page 'hardware'
New-Heading $pgHw 'Matériel' 'Le détail complet de ta configuration.'

$script:HwBox = New-Object System.Windows.Forms.TextBox
$script:HwBox.Multiline = $true
$script:HwBox.ReadOnly = $true
$script:HwBox.ScrollBars = 'Vertical'
$script:HwBox.Font = New-Object System.Drawing.Font('Consolas', 10.5)
$script:HwBox.BackColor = $script:C.Card
$script:HwBox.ForeColor = $script:C.Text
$script:HwBox.BorderStyle = 'None'
$script:HwBox.Location = New-Object System.Drawing.Point(34, 150)
$script:HwBox.Size = New-Object System.Drawing.Size(900, 300)
$script:HwBox.Anchor = 'Top, Left'
$pgHw.Controls.Add($script:HwBox)

$btnRefresh = New-FlatButton 'Actualiser' 140 38 $false
$btnRefresh.Location = New-Object System.Drawing.Point(34, 100)
$btnRefresh.Add_Click({ Refresh-Hardware; Set-Status 'Matériel actualisé' '' })
$pgHw.Controls.Add($btnRefresh)
$btnReport = New-FlatButton 'Enregistrer le rapport sur le Bureau' 320 38 $true
$btnReport.Location = New-Object System.Drawing.Point(184, 100)
$btnReport.Add_Click({ Save-Report })
$pgHw.Controls.Add($btnReport)

function Get-LauncherExe {
    try {
        $x = Join-Path (Split-Path -Parent $script:ScriptPath) 'PC Update Hub.exe'
        if (Test-Path $x) { return $x }
    } catch {}
    return $null
}

function Test-Autostart {
    try { return [bool](Get-ScheduledTask -TaskName 'PC Update Hub' -ErrorAction SilentlyContinue) } catch { return $false }
}

function Set-Autostart([bool]$on) {
    try {
        if ($on) {
            $user = $env:USERDOMAIN + '\' + $env:USERNAME
            $exe = Get-LauncherExe
            if ($exe) {
                $action = New-ScheduledTaskAction -Execute $exe -Argument '-Background'
            } else {
                $action = New-ScheduledTaskAction -Execute 'powershell.exe' -Argument ('-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File "' + $script:ScriptPath + '" -Background')
            }
            $trigger = New-ScheduledTaskTrigger -AtLogOn -User $user
            $trigger.Delay = 'PT30S'
            $principal = New-ScheduledTaskPrincipal -UserId $user -LogonType Interactive -RunLevel Highest
            $set = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -ExecutionTimeLimit ([TimeSpan]::Zero)
            Register-ScheduledTask -TaskName 'PC Update Hub' -Action $action -Trigger $trigger -Principal $principal -Settings $set -Force -ErrorAction Stop | Out-Null
        } elseif (Test-Autostart) {
            Unregister-ScheduledTask -TaskName 'PC Update Hub' -Confirm:$false -ErrorAction Stop
        }
        return $true
    } catch { return $false }
}


# ---------- Page : Paramètres ----------
$pgSet = New-Page 'settings'
New-Heading $pgSet 'Paramètres' 'Mises à jour automatiques et fonctionnement en arrière-plan.'
$script:NoEvents = $false

function New-SettingCheck([string]$text, [bool]$checked, [int]$top) {
    $c = New-Object System.Windows.Forms.CheckBox
    $c.Text = $text
    $c.Checked = $checked
    $c.AutoSize = $true
    $c.Font = New-Object System.Drawing.Font('Segoe UI', 11)
    $c.ForeColor = $script:C.Text
    $c.Location = New-Object System.Drawing.Point(36, $top)
    $pgSet.Controls.Add($c)
    return $c
}

$chkApp = New-SettingCheck 'Mettre à jour PC Update Hub automatiquement' ([bool]$script:Settings.AutoUpdateApp) 112
$chkApp.Add_CheckedChanged({ $script:Settings.AutoUpdateApp = $chkApp.Checked; $script:AppAuto = $chkApp.Checked; Save-Settings })

$chkScan = New-SettingCheck 'Chercher automatiquement les mises à jour des logiciels' ([bool]$script:Settings.AutoScanSoftware) 148
$chkScan.Add_CheckedChanged({ $script:Settings.AutoScanSoftware = $chkScan.Checked; Save-Settings })

$chkBg = New-SettingCheck 'Rester actif en arrière-plan (icône près de l''horloge)' ([bool]$script:Settings.RunInBackground) 184
$chkBg.Add_CheckedChanged({ $script:Settings.RunInBackground = $chkBg.Checked; Save-Settings })

$chkAuto = New-SettingCheck 'Démarrer avec Windows (surveillance automatique)' (Test-Autostart) 220
$chkAuto.Add_CheckedChanged({
    if ($script:NoEvents) { return }
    $want = $chkAuto.Checked
    if (-not (Set-Autostart $want)) {
        $script:NoEvents = $true
        $chkAuto.Checked = (-not $want)
        $script:NoEvents = $false
        [System.Windows.Forms.MessageBox]::Show('Impossible de modifier le démarrage automatique.', 'PC Update Hub', 'OK', 'Warning') | Out-Null
    } elseif ($want) {
        $chkBg.Checked = $true
    }
})

$lblEvery = New-Object System.Windows.Forms.Label
$lblEvery.Text = 'Vérifier les mises à jour toutes les'
$lblEvery.Font = New-Object System.Drawing.Font('Segoe UI', 11)
$lblEvery.ForeColor = $script:C.Text
$lblEvery.AutoSize = $true
$lblEvery.Location = New-Object System.Drawing.Point(36, 266)
$pgSet.Controls.Add($lblEvery)

$script:EveryMap = @(1, 3, 6, 12, 24)
$cmbEvery = New-Object System.Windows.Forms.ComboBox
$cmbEvery.DropDownStyle = 'DropDownList'
$cmbEvery.Font = New-Object System.Drawing.Font('Segoe UI', 10)
[void]$cmbEvery.Items.AddRange(@('1 heure', '3 heures', '6 heures', '12 heures', '24 heures'))
$idx = [Array]::IndexOf($script:EveryMap, [int]$script:Settings.CheckEveryHours)
if ($idx -lt 0) { $idx = 2 }
$cmbEvery.SelectedIndex = $idx
$cmbEvery.Location = New-Object System.Drawing.Point(318, 262)
$cmbEvery.Width = 130
$cmbEvery.Add_SelectedIndexChanged({
    if ($cmbEvery.SelectedIndex -ge 0) {
        $script:Settings.CheckEveryHours = [int]$script:EveryMap[$cmbEvery.SelectedIndex]
        $script:NextCycle = (Get-Date).AddHours([int]$script:Settings.CheckEveryHours)
        Save-Settings
    }
})
$pgSet.Controls.Add($cmbEvery)

$btnCheckApp = New-FlatButton "Vérifier les mises à jour de l'application" 380 40 $true
$btnCheckApp.Location = New-Object System.Drawing.Point(36, 322)
$btnCheckApp.Add_Click({ Start-AppCheck $true })
$pgSet.Controls.Add($btnCheckApp)

$btnPin = New-FlatButton 'Épingler à la barre des tâches' 300 40 $false
$btnPin.Location = New-Object System.Drawing.Point(430, 322)
$btnPin.Add_Click({
    $msg = "Windows 11 interdit aux programmes de s'épingler tout seuls : c'est toi qui valides, mais c'est rapide.`n`n" +
           "Le plus simple :`n1. Fais un clic droit sur l'icône de PC Update Hub dans la barre des tâches (en bas, elle est ouverte en ce moment).`n2. Clique sur « Épingler à la barre des tâches ».`n`n" +
           "Autre méthode : clic droit sur le raccourci du Bureau, puis « Afficher plus d'options » > « Épingler à la barre des tâches ».`n`nJe te montre le raccourci du Bureau maintenant ?"
    $ans = [System.Windows.Forms.MessageBox]::Show($msg, 'Épingler à la barre des tâches', 'YesNo', 'Information')
    if ($ans -eq 'Yes') {
        try {
            $lnk = Join-Path ([Environment]::GetFolderPath('Desktop')) 'PC Update Hub.lnk'
            if (Test-Path -LiteralPath $lnk) { Start-Process explorer.exe ('/select,"' + $lnk + '"') }
            else { $x = Get-LauncherExe; if ($x) { Start-Process explorer.exe ('/select,"' + $x + '"') } }
        } catch {}
    }
})
$pgSet.Controls.Add($btnPin)

$about = New-Object System.Windows.Forms.Label
$about.Text = ("Version installée : {0}`r`nSource des mises à jour : {1}`r`nDonnées : {2}" -f $script:AppVersion, $script:RepoRawUrl, $script:DataDir)
$about.ForeColor = $script:C.Muted
$about.Font = New-Object System.Drawing.Font('Segoe UI', 10)
$about.AutoSize = $true
$about.Location = New-Object System.Drawing.Point(36, 392)
$pgSet.Controls.Add($about)

# ---------- Page : Espace disque ----------
$pgSpace = New-Page 'space'
New-Heading $pgSpace 'Espace disque' 'Vois ce qui prend de la place sur ton PC. Rien n''est supprimé sans ta confirmation (tout part dans la Corbeille).'
$script:SpaceDrives = @()
$script:SpaceCancel = $false
$script:SpaceBusy = $false
$script:SpaceEntries = @()
$script:SpacePath = ''
$script:SpaceMode = 'folder'

function Get-SpaceDrives {
    $l = @()
    try {
        foreach ($d in [System.IO.DriveInfo]::GetDrives()) {
            if ($d.DriveType -eq 'Fixed' -and $d.IsReady) {
                $l += [pscustomobject]@{ Name = $d.Name; Label = [string]$d.VolumeLabel; Total = [double]$d.TotalSize; Free = [double]$d.AvailableFreeSpace }
            }
        }
    } catch {}
    return $l
}
$script:SpaceDrives = @(Get-SpaceDrives)
$driveRows = [Math]::Max(1, [Math]::Min(4, $script:SpaceDrives.Count))

$script:DrivePanel = New-Object BufferedPanel
$script:DrivePanel.BackColor = $script:C.Card
$script:DrivePanel.Location = New-Object System.Drawing.Point(34, 100)
$script:DrivePanel.Size = New-Object System.Drawing.Size(900, (16 + 58 * $driveRows))
$script:DrivePanel.Add_Paint({
    param($s, $e)
    $g = $e.Graphics
    $g.SmoothingMode = 'AntiAlias'
    $fT = New-Object System.Drawing.Font('Segoe UI Semibold', 11)
    $fS = New-Object System.Drawing.Font('Segoe UI', 10)
    $bT = New-Object System.Drawing.SolidBrush($script:C.Text)
    $bM = New-Object System.Drawing.SolidBrush($script:C.Muted)
    $bBg = New-Object System.Drawing.SolidBrush((Rgb 44 49 70))
    $i = 0
    foreach ($d in @($script:SpaceDrives | Select-Object -First 4)) {
        $y = 10 + 58 * $i
        $used = $d.Total - $d.Free
        $pct = 0; if ($d.Total -gt 0) { $pct = $used / $d.Total }
        $name = $d.Name; if ($d.Label) { $name += '  (' + $d.Label + ')' }
        $g.DrawString($name, $fT, $bT, 14, $y)
        $txt = (Format-Size $d.Free) + ' libres sur ' + (Format-Size $d.Total) + '  -  ' + ('{0:N0} %' -f ($pct * 100)) + ' utilisé'
        $sz = $g.MeasureString($txt, $fS)
        $g.DrawString($txt, $fS, $bM, [single]($s.Width - 14 - $sz.Width), [single]($y + 2))
        $bw = $s.Width - 28
        $g.FillRectangle($bBg, 14, ($y + 28), $bw, 12)
        $col = $script:C.Accent
        if ($pct -ge 0.9) { $col = (Rgb 255 99 110) } elseif ($pct -ge 0.8) { $col = $script:C.Warn }
        $bf = New-Object System.Drawing.SolidBrush($col)
        $g.FillRectangle($bf, 14, ($y + 28), [int]($bw * $pct), 12)
        $bf.Dispose()
        $i++
    }
    if ($script:SpaceDrives.Count -eq 0) { $g.DrawString('Aucun disque détecté.', $fS, $bM, 14, 14) }
    $fT.Dispose(); $fS.Dispose(); $bT.Dispose(); $bM.Dispose(); $bBg.Dispose()
})
$pgSpace.Controls.Add($script:DrivePanel)

$ry = 100 + (16 + 58 * $driveRows) + 14
$script:SpaceCombo = New-Object System.Windows.Forms.ComboBox
$script:SpaceCombo.DropDownStyle = 'DropDownList'
$script:SpaceCombo.Font = New-Object System.Drawing.Font('Segoe UI', 11)
$script:SpaceCombo.Location = New-Object System.Drawing.Point(34, ($ry + 3))
$script:SpaceCombo.Size = New-Object System.Drawing.Size(90, 30)
foreach ($d in $script:SpaceDrives) { [void]$script:SpaceCombo.Items.Add($d.Name) }
if ($script:SpaceCombo.Items.Count -gt 0) { $script:SpaceCombo.SelectedIndex = 0 }
$pgSpace.Controls.Add($script:SpaceCombo)

function New-SpaceButton([string]$text, [int]$w, [int]$x, [int]$y, [bool]$primary = $false) {
    $b = New-FlatButton $text $w 36 $primary
    $b.Location = New-Object System.Drawing.Point($x, $y)
    $pgSpace.Controls.Add($b)
    return $b
}
$btnSpScan = New-SpaceButton 'Analyser ce disque' 190 134 $ry $true
$btnSpBig  = New-SpaceButton 'Trouver les gros fichiers' 220 334 $ry $false
$btnSpStop = New-SpaceButton 'Arrêter' 100 564 $ry $false
$btnSpStop.Enabled = $false
$btnSpQuick = New-SpaceButton 'Fichiers temporaires et Corbeille' 270 674 $ry $false
$ry2 = $ry + 46
$btnSpUp   = New-SpaceButton '↑ Dossier parent' 150 34 $ry2 $false
$btnSpOpen = New-SpaceButton 'Ouvrir dans Windows' 190 194 $ry2 $false
$btnSpDel  = New-SpaceButton 'Mettre à la Corbeille' 220 394 $ry2 $false
$btnSpDel.BackColor = $script:C.Good
$btnSpDel.ForeColor = (Rgb 8 30 20)
$btnSpDel.FlatAppearance.BorderColor = $script:C.Good
$btnSpDel.FlatAppearance.MouseOverBackColor = (Rgb 100 238 180)
$btnSpWin = New-SpaceButton 'Nettoyage Windows' 170 624 $ry2 $false
$btnSpProj = New-SpaceButton 'Mes projets' 130 804 $ry2 $false

$script:SpacePathLbl = New-Object System.Windows.Forms.Label
$script:SpacePathLbl.ForeColor = $script:C.Accent2
$script:SpacePathLbl.Font = New-Object System.Drawing.Font('Segoe UI Semibold', 10.5)
$script:SpacePathLbl.Location = New-Object System.Drawing.Point(36, ($ry2 + 94))
$script:SpacePathLbl.Size = New-Object System.Drawing.Size(900, 24)
$pgSpace.Controls.Add($script:SpacePathLbl)

$script:SpaceList = New-Object System.Windows.Forms.ListView
$script:SpaceList.View = 'Details'
$script:SpaceList.FullRowSelect = $true
$script:SpaceList.MultiSelect = $true
$script:SpaceList.HideSelection = $false
$script:SpaceList.BorderStyle = 'None'
$script:SpaceList.BackColor = $script:C.Card
$script:SpaceList.ForeColor = $script:C.Text
$script:SpaceList.Font = New-Object System.Drawing.Font('Segoe UI', 10.5)
[void]$script:SpaceList.Columns.Add('Nom', 330)
[void]$script:SpaceList.Columns.Add('Taille', 100)
[void]$script:SpaceList.Columns.Add('Part', 70)
[void]$script:SpaceList.Columns.Add('Mon conseil', 330)
$script:SpaceList.Location = New-Object System.Drawing.Point(34, ($ry2 + 122))
$script:SpaceList.Size = New-Object System.Drawing.Size(900, 300)
$pgSpace.Controls.Add($script:SpaceList)

$script:SpaceMsg = New-Object System.Windows.Forms.Label
$script:SpaceMsg.ForeColor = $script:C.Muted
$script:SpaceMsg.Font = New-Object System.Drawing.Font('Segoe UI', 10.5)
$script:SpaceMsg.Location = New-Object System.Drawing.Point(34, ($ry2 + 430))
$script:SpaceMsg.Size = New-Object System.Drawing.Size(900, 60)
$script:SpaceMsg.Text = 'Choisis un disque puis clique sur « Analyser ce disque » : je liste ses dossiers du plus gros au plus petit. Double-clique sur un dossier pour voir ce qu''il contient.'
$pgSpace.Controls.Add($script:SpaceMsg)
$script:SpaceProg = New-Object System.Windows.Forms.ProgressBar
$script:SpaceProg.Style = 'Marquee'
$script:SpaceProg.MarqueeAnimationSpeed = 30
$script:SpaceProg.Location = New-Object System.Drawing.Point(34, ($ry2 + 423))
$script:SpaceProg.Size = New-Object System.Drawing.Size(900, 7)
$script:SpaceProg.Visible = $false
$pgSpace.Controls.Add($script:SpaceProg)

function Set-SpaceBusy([bool]$busy) {
    $script:SpaceBusy = $busy
    $btnSpStop.Enabled = $busy
    if ($busy) {
        $script:Indeter = $true; $script:Progress = 0
        Set-Status 'Espace disque : travail en cours...' 'Patiente, ça peut prendre quelques minutes. Tu peux cliquer sur Arrêter.'
        if ($script:AnimTimer) { $script:AnimTimer.Start() }
    } else {
        $script:Indeter = $false; $script:Progress = 100
        Set-Status 'Espace disque : terminé' 'Résultat affiché dans la liste.'
    }
    foreach ($b in @($btnSpScan, $btnSpBig, $btnSpUp, $btnSpOpen, $btnSpDel, $btnSpQuick, $btnSpWin, $btnSpProj, $btnSpClaude, $btnSpZip, $btnSpCompact, $btnSpSmart, $btnSpUndo)) { $b.Enabled = -not $busy }
    $script:SpaceCombo.Enabled = -not $busy
    if ($busy) { $script:Form.Cursor = [System.Windows.Forms.Cursors]::AppStarting } else { $script:Form.Cursor = [System.Windows.Forms.Cursors]::Default }
}

# Taille d'un dossier (sans suivre les raccourcis de dossiers). Renvoie -1 si l'utilisateur arrete.
# Si $big est fourni : on y range aussi les fichiers d'au moins $minBig octets.
function Get-DirBytes([string]$path, $big = $null, [double]$minBig = 0, [bool]$skipProtected = $false) {
    $total = [double]0
    $n = 0
    $stack = New-Object System.Collections.Generic.Stack[string]
    $stack.Push($path)
    while ($stack.Count -gt 0) {
        if ($script:SpaceCancel) { return -1 }
        $d = $stack.Pop()
        if ($skipProtected -and $d -ne $path -and (Test-BrowseProtected $d)) { continue }
        try {
            $di = New-Object System.IO.DirectoryInfo $d
            foreach ($f in $di.GetFiles()) {
                $total += [double]$f.Length
                if ($null -ne $big -and [double]$f.Length -ge $minBig) { [void]$big.Add([pscustomobject]@{ Path = $f.FullName; Size = [double]$f.Length; Date = $f.LastWriteTime }) }
            }
            foreach ($s in $di.GetDirectories()) {
                if (-not ($s.Attributes -band [System.IO.FileAttributes]::ReparsePoint)) { $stack.Push($s.FullName) }
            }
        } catch {}
        $n++
        if (($n % 100) -eq 0) {
            $script:SpaceMsg.Text = 'Analyse en cours : ' + $d
            [System.Windows.Forms.Application]::DoEvents()
        }
    }
    return $total
}

# Ce que je refuse toujours de supprimer (en plus des dossiers Windows et programmes)
function Test-SpaceNoDelete([string]$path) {
    if (Test-BrowseProtected $path) { return $true }
    $leaf = Split-Path -Leaf $path
    if ($leaf -match '^(pagefile|hiberfil|swapfile)\.sys$|^(bootmgr|BOOTNXT|DumpStack\.log(\.tmp)?)$') { return $true }
    if ($path -match '^[A-Za-z]:\\(Users|Recovery|Boot|EFI|PerfLogs|Documents and Settings)\\?$') { return $true }
    if ($path -match '^[A-Za-z]:\\Users\\[^\\]+\\?$') { return $true }
    try { if ($path.TrimEnd('\') -eq $env:USERPROFILE.TrimEnd('\')) { return $true } } catch {}
    return $false
}

function Get-SpaceAdvice([string]$path, [bool]$isDir) {
    if (Test-SpaceNoDelete $path) { return 'Système ou programmes : ne pas toucher' }
    $leaf = Split-Path -Leaf $path
    if ($leaf -match '^(pagefile|hiberfil|swapfile)\.sys$') { return 'Fichier Windows : ne pas toucher' }
    if ($isDir) {
        if ($path -match '\\Downloads$') { return 'Vieux téléchargements : à trier' }
        if ($path -match '\\(Windows|Program Files|Program Files \(x86\)|ProgramData)$') { return 'Système ou programmes : ne pas toucher' }
        return 'Ouvre-le (double-clic) pour voir le détail'
    }
    switch -Regex ($leaf) {
        '\.(iso|img)$' { return 'Image disque : souvent inutile après installation' }
        '\.(zip|rar|7z)$' { return 'Archive : à supprimer si déjà décompressée' }
        '\.(msi|exe)$' { return 'Installateur : à supprimer si déjà installé' }
        '\.(mp4|mkv|avi|mov)$' { return 'Vidéo : garde-la ou déplace-la sur un disque externe' }
        '\.(vhdx|vmdk|vdi)$' { return 'Machine virtuelle : gros fichier, à vérifier' }
        '\.(tmp|log|dmp)$' { return 'Fichier temporaire : sans risque en général' }
        default { return 'À toi de voir' }
    }
}

function Show-SpaceList {
    $e = @($script:SpaceEntries | Sort-Object Size -Descending)
    $sum = [double]0
    foreach ($x in $e) { $sum += [Math]::Max([double]0, [double]$x.Size) }
    $script:SpaceList.BeginUpdate()
    $script:SpaceList.Items.Clear()
    foreach ($x in $e) {
        $nm = $x.Name; if ($x.IsDir) { $nm = '[Dossier]  ' + $nm }
        $li = New-Object System.Windows.Forms.ListViewItem($nm)
        [void]$li.SubItems.Add((Format-Size $x.Size))
        $part = ''; if ($sum -gt 0) { $part = ('{0:N0} %' -f (100 * $x.Size / $sum)) }
        [void]$li.SubItems.Add($part)
        [void]$li.SubItems.Add($x.Advice)
        $li.Tag = $x.Path
        if ($x.Advice -like 'Système*' -or $x.Advice -like 'Fichier Windows*') { $li.ForeColor = $script:C.Muted }
        [void]$script:SpaceList.Items.Add($li)
    }
    $script:SpaceList.EndUpdate()
    Fit-LastColumn $script:SpaceList
}

function Load-SpaceFolder([string]$path) {
    if ($script:SpaceBusy -or -not $path) { return }
    $script:SpaceCancel = $false
    Set-SpaceBusy $true
    try {
        $script:SpaceMode = 'folder'
        $script:SpacePath = $path
        $script:SpacePathLbl.Text = $path
        $script:SpaceEntries = @()
        $script:SpaceList.Items.Clear()
        $di = New-Object System.IO.DirectoryInfo $path
        $items = @()
        try { $items += @($di.GetDirectories()) } catch {}
        try { $items += @($di.GetFiles()) } catch {}
        $i = 0; $stopped = $false
        $res = @()
        $errN = 0; $errMsg = ''
        foreach ($it in $items) {
            $i++
            try {
                $isDir = ($it -is [System.IO.DirectoryInfo])
                $script:SpaceMsg.Text = "Calcul $i/$($items.Count) : $($it.Name)..."
                [System.Windows.Forms.Application]::DoEvents()
                if ($script:SpaceCancel) { $stopped = $true; break }
                $sz = [double]0
                if ($isDir) {
                    if ($it.Attributes -band [System.IO.FileAttributes]::ReparsePoint) { continue }
                    $szr = @(Get-DirBytes $it.FullName)
                    $sz = [double]0
                    if ($szr.Count -gt 0) { $sz = [double]$szr[$szr.Count - 1] }
                    if ($sz -lt 0) { $stopped = $true; break }
                } else { $sz = [double]$it.Length }
                $res += [pscustomobject]@{ Name = $it.Name; Path = $it.FullName; IsDir = $isDir; Size = $sz; Advice = (Get-SpaceAdvice $it.FullName $isDir) }
                $script:SpaceEntries = $res
                Show-SpaceList
            } catch { $errN++; if (-not $errMsg) { $errMsg = $it.Name + ' : ' + $_.Exception.Message } }
        }
        $script:SpaceEntries = $res
        Show-SpaceList
        $tot = [double]0; foreach ($x in $res) { $tot += $x.Size }
        if ($stopped) { $script:SpaceMsg.Text = 'Analyse arrêtée : résultat partiel (' + (Format-Size $tot) + ' vus).' }
        else { $script:SpaceMsg.Text = 'Total de ce dossier : ' + (Format-Size $tot) + '. Double-clique sur un dossier pour voir son contenu, ou sélectionne des éléments puis « Mettre à la Corbeille ».' }
        if ($errN -gt 0) { $script:SpaceMsg.Text += " ($errN élément(s) illisible(s), ex. $errMsg)" }
    } catch {
        $script:SpaceMsg.Text = 'Impossible de lire ce dossier : ' + $_.Exception.Message
    } finally { Set-SpaceBusy $false }
}

function Find-BigFiles {
    if ($script:SpaceBusy -or $script:SpaceCombo.SelectedIndex -lt 0) { return }
    $root = [string]$script:SpaceCombo.SelectedItem
    $script:SpaceCancel = $false
    Set-SpaceBusy $true
    try {
        $script:SpaceMode = 'big'
        $script:SpacePath = ''
        $script:SpacePathLbl.Text = 'Gros fichiers (plus de 500 Mo) sur ' + $root + ' - hors Windows et programmes'
        $script:SpaceList.Items.Clear()
        $big = New-Object System.Collections.ArrayList
        $r = Get-DirBytes $root $big (500MB) $true
        $res = @()
        foreach ($b in $big) { $res += [pscustomobject]@{ Name = $b.Path; Path = $b.Path; IsDir = $false; Size = $b.Size; Advice = (Get-SpaceAdvice $b.Path $false) } }
        $script:SpaceEntries = $res
        Show-SpaceList
        $tot = [double]0; foreach ($x in $res) { $tot += $x.Size }
        $pre = ''; if ($r -lt 0) { $pre = 'Recherche arrêtée (résultat partiel). ' }
        $script:SpaceMsg.Text = $pre + "$($res.Count) gros fichier(s) trouvé(s), ensemble : " + (Format-Size $tot) + '. Sélectionne ceux dont tu n''as plus besoin puis « Mettre à la Corbeille ».'
    } catch {
        $script:SpaceMsg.Text = 'La recherche a rencontré un problème.'
    } finally { Set-SpaceBusy $false }
}

# ---------- Nettoyage des projets : caches et dossiers que les outils recréent tout seuls ----------
function Find-ProjectJunk {
    if ($script:SpaceBusy) { return }
    $script:SpaceCancel = $false
    Set-SpaceBusy $true
    $res = New-Object System.Collections.ArrayList
    try {
        $script:SpaceMode = 'projects'
        $script:SpacePath = ''
        $script:SpacePathLbl.Text = 'Nettoyage de tes projets : caches et dossiers recréés automatiquement (tu valides avant)'
        $script:SpaceList.Items.Clear()
        $script:SpaceEntries = @()
        $skipRx = 'GameTrad|\\OneDrive|mtb-carto-work|\\\.git$'
        $roots = New-Object System.Collections.Generic.List[string]
        foreach ($r in @([Environment]::GetFolderPath('Desktop'), [Environment]::GetFolderPath('MyDocuments'), (Join-Path $env:USERPROFILE 'Downloads'))) {
            if ($r -and (Test-Path -LiteralPath $r) -and ($r -notmatch $skipRx)) { $roots.Add($r) }
        }
        foreach ($dv in $script:SpaceDrives) {
            try {
                foreach ($t in (New-Object System.IO.DirectoryInfo $dv.Name).GetDirectories()) {
                    if ($t.Attributes -band [System.IO.FileAttributes]::ReparsePoint) { continue }
                    if ($t.Name -match '^(\$|System Volume|Recovery|Windows|Program|Users|PerfLogs|inetpub|AMD|Config\.Msi|Intel|Documents and Settings)') { continue }
                    if ($t.FullName -match $skipRx) { continue }
                    $roots.Add($t.FullName)
                }
            } catch {}
        }
        # caches connus dans ton profil
        $targets = New-Object System.Collections.ArrayList
        foreach ($c in @(@((Join-Path $env:USERPROFILE '.npm\_cacache'), 'Cache npm : se recrée tout seul, sans risque'), @((Join-Path $env:USERPROFILE '.gradle\caches'), 'Cache Gradle (Android) : se recrée au prochain build, sans risque'))) {
            if (Test-Path -LiteralPath $c[0]) { [void]$targets.Add(@($c[0], $true, $c[1])) }
        }
        $stack = New-Object System.Collections.Generic.Stack[string]
        foreach ($r in $roots) { $stack.Push($r) }
        $n = 0
        while ($stack.Count -gt 0 -and $targets.Count -lt 1500) {
            if ($script:SpaceCancel) { break }
            $d = $stack.Pop()
            try {
                $di = New-Object System.IO.DirectoryInfo $d
                $subs = @($di.GetDirectories())
                $isUnreal = (@($di.GetFiles('*.uproject')).Count -gt 0)
                $isNode = (Test-Path -LiteralPath (Join-Path $d 'package.json'))
                foreach ($sd in $subs) {
                    if ($sd.Attributes -band [System.IO.FileAttributes]::ReparsePoint) { continue }
                    $nm = $sd.Name
                    $fp = $sd.FullName
                    if ($fp -match $skipRx -or (Test-SpaceNoDelete $fp)) { continue }
                    if ($nm -eq 'node_modules') { [void]$targets.Add(@($fp, $true, 'Dépendances du projet : se réinstallent avec « npm install », sans risque')); continue }
                    if ($isUnreal -and $nm -match '^(Saved|Intermediate|DerivedDataCache)$') { [void]$targets.Add(@($fp, $true, 'Cache Unreal : se recrée tout seul (ferme l''éditeur avant)')); continue }
                    if ($isNode -and $nm -match '^(dist|build)$') { [void]$targets.Add(@($fp, $true, 'Dossier généré par le projet : à vérifier, puis sans risque')); continue }
                    if ($nm -match '^(\.git|\.svn)$') { continue }
                    $stack.Push($fp)
                }
                foreach ($f in @($di.GetFiles('*.*'))) {
                    if ($f.Extension -match '^\.(apk|aab)$' -and $f.Length -ge 1MB -and ((Get-Date) - $f.LastWriteTime).TotalDays -gt 30) {
                        [void]$targets.Add(@($f.FullName, $false, 'Ancien fichier Android (plus de 30 jours) : à supprimer si déjà publié'))
                    }
                }
            } catch {}
            $n++
            if (($n % 50) -eq 0) { $script:SpaceMsg.Text = 'Je cherche les caches de tes projets : ' + $d; [System.Windows.Forms.Application]::DoEvents() }
        }
        $i = 0
        foreach ($tg in $targets) {
            if ($script:SpaceCancel) { break }
            $i++
            $script:SpaceMsg.Text = "Mesure $i/$($targets.Count) : " + $tg[0]
            [System.Windows.Forms.Application]::DoEvents()
            $sz = [double]0
            try {
                if ($tg[1]) { $szr = @(Get-DirBytes $tg[0]); if ($szr.Count -gt 0) { $sz = [double]$szr[$szr.Count - 1] }; if ($sz -lt 0) { break } }
                else { $sz = [double](New-Object System.IO.FileInfo $tg[0]).Length }
            } catch { continue }
            if ($sz -lt 1MB) { continue }
            [void]$res.Add([pscustomobject]@{ Name = $tg[0]; Path = $tg[0]; IsDir = [bool]$tg[1]; Size = $sz; Advice = [string]$tg[2] })
            $script:SpaceEntries = @($res)
            Show-SpaceList
        }
        $script:SpaceEntries = @($res)
        Show-SpaceList
        $tot = [double]0; foreach ($x in $res) { $tot += $x.Size }
        if ($script:SpaceCancel) { $script:SpaceMsg.Text = 'Recherche arrêtée : résultat partiel (' + (Format-Size $tot) + ').' }
        elseif ($res.Count -eq 0) { $script:SpaceMsg.Text = 'Je n''ai rien trouvé de régénérable dans tes dossiers de projets.' }
        else { $script:SpaceMsg.Text = "$($res.Count) élément(s), environ " + (Format-Size $tot) + ' récupérables. Sélectionne ce que tu veux (Ctrl + clic) puis « Mettre à la Corbeille ». Aucun original n''est proposé.' }
    } catch {
        $script:SpaceMsg.Text = 'La recherche a rencontré un problème : ' + $_.Exception.Message
    } finally { Set-SpaceBusy $false }
}
$btnSpProj.Add_Click({ Find-ProjectJunk })

# ============================================================
#  TRI DE CLAUDE : liste établie avec toi à partir de tes projets (rien n'est proposé hors de cette liste)
# ============================================================
$script:ClaudeInfo = @{}
$script:ClaudeLog = Join-Path $script:DataDir 'tri-claude.log'
$script:ClaudeNever = 'GameTrad|sauvegarde|\\bike(5|12|13|15|17|18|19|20|21|22)$|mv6_(enduro|vttae)|\\config$|plaques|comp_v4|comp_full|s19_(beauty|empty)|test10-diff-x8|test11-diff-x8-zoom-bord|test12-carre|test12-diff-x8|test16-carre|\\Roue\.caree\.mtb$|ComfyUI_windows_portable|\\Epic Games|\\Android\\Sdk|\\\.git$|\\mtbe-ia$|\\final$|\\\.android$|\\UnrealProjects$'
$script:ClaudeAppRx = 'Smart Backup'

function Write-ClaudeLog([string]$line) {
    try {
        New-Item -ItemType Directory -Force -Path $script:DataDir | Out-Null
        Add-Content -LiteralPath $script:ClaudeLog -Value ((Get-Date).ToString('yyyy-MM-dd HH:mm:ss') + '|' + $line) -Encoding UTF8
    } catch {}
}

# cherche un dossier par son nom (3 niveaux max), hors OneDrive, Windows, programmes, AppData
function Find-NamedDir([string]$name, [string[]]$roots) {
    $hits = New-Object System.Collections.Generic.List[string]
    $q = New-Object System.Collections.Generic.Queue[object]
    foreach ($r in $roots) { if ($r -and (Test-Path -LiteralPath $r)) { $q.Enqueue(@($r, 0)) } }
    $n = 0
    while ($q.Count -gt 0 -and $n -lt 4000) {
        $it = $q.Dequeue(); $d = [string]$it[0]; $lvl = [int]$it[1]
        $n++
        try {
            foreach ($sd in (New-Object System.IO.DirectoryInfo $d).GetDirectories()) {
                if ($sd.Attributes -band [System.IO.FileAttributes]::ReparsePoint) { continue }
                if ($sd.Name -ieq $name) { $hits.Add($sd.FullName); continue }
                if ($lvl -ge 2) { continue }
                if ($sd.Name -match '^(AppData|Windows|Program Files.*|ProgramData|\$Recycle\.Bin|System Volume Information|node_modules|\.git|OneDrive.*)$') { continue }
                $q.Enqueue(@($sd.FullName, ($lvl + 1)))
            }
        } catch {}
    }
    return $hits.ToArray()
}

function Test-ClaudeBusyProcs {
    $names = @()
    foreach ($pr in @(Get-Process -ErrorAction SilentlyContinue)) {
        if ($pr.ProcessName -match '^(UnrealEditor.*|UE4Editor.*)$') { $names += $pr.ProcessName }
    }
    return @($names | Select-Object -Unique)
}

function Get-ClaudeCatalog([bool]$bikesDone) {
    $c = New-Object System.Collections.ArrayList
    $seenP = @{}
    $add = {
        param($path, [string]$cat, [string]$adv, [bool]$idle, [string]$kind)
        if ($path -and -not $seenP.ContainsKey(([string]$path).ToLower()) -and (Test-Path -LiteralPath $path) -and ([string]$path -notmatch $script:ClaudeNever)) {
            $seenP[([string]$path).ToLower()] = $true
            [void]$c.Add([pscustomobject]@{ Path = [string]$path; Cat = $cat; Advice = $adv; Idle = $idle; Kind = $kind })
        }
    }
    $sd = $env:SystemDrive + '\'
    $up = $env:USERPROFILE
    $la = $env:LOCALAPPDATA
    $mt = Join-Path $sd 'mtbe-ia'
    & $add (Join-Path $mt 'comfy.7z') 'ok' 'Archive d''installation de ComfyUI, déjà installé : sans risque.' $false 'trash'
    & $add (Join-Path $la 'pip\Cache') 'ok' 'Cache pip (Python) : se recrée tout seul.' $false 'trash'
    & $add (Join-Path $la 'npm-cache') 'ok' 'Cache npm : se recrée tout seul.' $false 'trash'
    & $add (Join-Path $up '.npm\_cacache') 'ok' 'Cache npm : se recrée tout seul.' $false 'trash'
    & $add (Join-Path $up '.gradle\caches') 'ok' 'Cache Gradle (Android) : se recrée au prochain build.' $false 'trash'
    & $add (Join-Path $up '.android\cache') 'ok' 'Cache Android : se recrée tout seul.' $false 'trash'
    & $add (Join-Path $up '.android\avd') 'care' 'Émulateurs Android : supprimable si tu n''utilises pas d''émulateur.' $false 'trash'
    & $add (Join-Path $up '.cache\huggingface') 'care' 'Modèles des outils traduction, voix, 3D (pas ComfyUI) : supprimable, sauf si tu utilises les voix Piper.' $false 'trash'
    & $add (Join-Path $la 'UnrealEngine') 'care' 'À ATTENDRE : le rendu Unreal tourne jusqu''à environ 18 h 35. Ensuite supprimable (il se recrée).' $true 'trash'
    $ue = Join-Path $sd 'UnrealProjects'
    & $add (Join-Path $ue 'CoachMTBE\Intermediate') 'care' 'À ATTENDRE : rendu Unreal en cours jusqu''à environ 18 h 35. Ensuite supprimable.' $true 'trash'
    & $add (Join-Path $ue 'CoachMTBE\DerivedDataCache') 'care' 'Cache Unreal : se recrée, mais le 1er lancement sera plus long.' $true 'trash'
    $rd = Join-Path $ue 'renders'
    $delRx = '^(mv5_cadence.*|comp_v3.*|leo3d_xc_v2_backup)$'
    $careRx = '^(p5_.*|b3_.*)$'
    $renderAdv = 'Séquence de rendu dont la vidéo finale est en ligne : supprimable (confirmé par ton projet MTB Explorer). Unreal doit être fermé.'
    if (Test-Path -LiteralPath $rd) {
        try {
            foreach ($x in (New-Object System.IO.DirectoryInfo $rd).GetDirectories()) {
                if ($x.Name -match $delRx) { & $add $x.FullName 'del' $renderAdv $true 'trash' }
                elseif ($x.Name -match $careRx) { & $add $x.FullName 'care' 'Rendu intermédiaire (environ 6 Go avec les b3) : seulement si les vidéos finales sont livrées. Unreal doit être fermé.' $true 'trash' }
                elseif ($x.Name -ieq 'leo3d_xc') {
                    try { foreach ($y in $x.GetDirectories()) { if ($y.Name -match $delRx) { & $add $y.FullName 'del' $renderAdv $true 'trash' } } } catch {}
                }
            }
        } catch {}
    }
    # essais d'exercices retrouvés par mots-clés (squat, pompes, pigeon, fessiers, mollets) dans les rendus
    if (Test-Path -LiteralPath $rd) {
        $kwRx = 'squat|pompe|push.?up|pigeon|fessier|glute|mollet|calf'
        $qd = New-Object System.Collections.Generic.Queue[object]
        $qd.Enqueue(@($rd, 0))
        $cnt = 0
        while ($qd.Count -gt 0 -and $cnt -lt 800) {
            $it = $qd.Dequeue(); $cnt++
            try {
                foreach ($sd in (New-Object System.IO.DirectoryInfo ([string]$it[0])).GetDirectories()) {
                    if ($sd.Attributes -band [System.IO.FileAttributes]::ReparsePoint) { continue }
                    if ($sd.Name -ieq 'final' -or $sd.FullName -match $script:ClaudeNever) { continue }
                    if ($sd.Name -match $kwRx) { & $add $sd.FullName 'care' 'Essai d''exercice trouvé par mot-clé : à supprimer seulement si la vidéo finale de cet exercice est en ligne. Unreal doit être fermé.' $true 'trash'; continue }
                    if ([int]$it[1] -lt 2) { $qd.Enqueue(@($sd.FullName, ([int]$it[1] + 1))) }
                }
            } catch {}
        }
    }
    $userRoots = @($up, [Environment]::GetFolderPath('Desktop'), [Environment]::GetFolderPath('MyDocuments'), $sd) | Where-Object { $_ -and ($_ -notmatch 'OneDrive') }
    foreach ($cw in @(Find-NamedDir 'mtb-carto-work' $userRoots)) {
        & $add (Join-Path $cw 'data') 'care' 'EN DERNIER : régénérable (OSM/IGN, sans clé) mais plusieurs heures de retéléchargement. Les sauvegardes ne sont jamais touchées.' $false 'trash'
        & $add (Join-Path $cw 'dem-cache') 'care' 'EN DERNIER : régénérable mais plusieurs heures de retéléchargement.' $false 'trash'
    }
    foreach ($rc in @(Find-NamedDir 'Roue.caree.mtb' $userRoots)) {
        & $add (Join-Path $rc 'node_modules') 'ok' 'Dépendances du projet : se réinstallent avec « npm install ».' $false 'trash'
    }
    if (Test-Path -LiteralPath $mt) {
        # essais vidéo identiques à la copie cloud (vérifiés par empreinte SHA-256 par ton projet MTB Explorer)
        $dupVid = @{ 'bike10' = @('test8'); 'bike11' = @('test9-carre', 'test9-diff-x8', 'test10-carre'); 'bike14' = @('test11-carre', 'test11-diff-x8') }
        foreach ($bk in $dupVid.Keys) {
            $bd = Join-Path $mt $bk
            if (-not (Test-Path -LiteralPath $bd)) { continue }
            try {
                foreach ($f in (New-Object System.IO.DirectoryInfo $bd).GetFiles('*.mp4', [System.IO.SearchOption]::AllDirectories)) {
                    $base = [System.IO.Path]::GetFileNameWithoutExtension($f.Name)
                    if ($dupVid[$bk] -contains $base) { & $add $f.FullName 'del' ('Vidéo d''essai identique à la copie cloud (vérifiée par empreinte) : supprimable.') $false 'trash' }
                }
            } catch {}
        }
        # essais sans vidéo ni copie cloud : seulement avec avertissement
        foreach ($num in @(2, 3, 4, 6, 7, 8, 9)) {
            & $add (Join-Path $mt ('bike' + $num)) 'care' ('Essai bike' + $num + ' : images, scripts et journaux, SANS copie cloud. Copie d''abord les fichiers .py ailleurs.') $false 'trash'
        }
    }
    # OneDrive : libérer de la place en gardant les fichiers dans le cloud
    $od = $env:OneDrive
    if ($od) {
        foreach ($nm in @('enduro regagnas', 'Sans titre2(1)')) {
            foreach ($f in @(Find-NamedDir $nm @((Join-Path $od 'Applications\Desktop'), (Join-Path $od 'Desktop')))) {
                & $add $f 'care' 'Fichiers OneDrive : « Libérer de l''espace » les garde dans le cloud. Vérifie la coche verte avant.' $false 'onedrive'
            }
        }
    }
    return @($c.ToArray())
}

# ---------- Règles du Tri de Claude mises à jour à distance (fichier tri.json), sans mise à jour du logiciel ----------
$script:ClaudeNeverExtra = ''
$script:ClaudeRulesInfo = ''
$script:ClaudeDeny = '\\(Documents|Desktop|Bureau|Downloads|Téléchargements|Pictures|Images|Videos|Vidéos|Music|Musique|OneDrive[^\\]*|\.ssh|\.claude|\.codex|\.gnupg|Microsoft|Packages|Programs)(\\|$)|\.gitconfig'

function Test-ClaudeNever([string]$p) {
    if ($p -match $script:ClaudeNever) { return $true }
    if ($script:ClaudeNeverExtra -and ($p -match $script:ClaudeNeverExtra)) { return $true }
    return $false
}

function Expand-ClaudePath([string]$p) {
    if (-not $p) { return $null }
    $x = $p.Replace('%USERPROFILE%', [string]$env:USERPROFILE).Replace('%LOCALAPPDATA%', [string]$env:LOCALAPPDATA).Replace('%SYSTEMDRIVE%', [string]$env:SystemDrive)
    $x = $x.Replace('/', '\').TrimEnd('\')
    if ($x -match '%|\.\.|["*?<>|]') { return $null }
    return $x
}

# une règle distante ne peut viser que ton profil, AppData\Local ou le disque système, jamais tes dossiers personnels ni Windows
function Test-ClaudeRemotePath([string]$x) {
    if (-not $x) { return $false }
    $low = $x.ToLower()
    $roots = @([string]$env:USERPROFILE, [string]$env:LOCALAPPDATA, ([string]$env:SystemDrive + '\'))
    $ok = $false
    foreach ($r in $roots) { if ($r -and $low.StartsWith($r.ToLower().TrimEnd('\') + '\')) { $ok = $true } }
    if (-not $ok) { return $false }
    if ($x.Split('\').Count -lt 3) { return $false }
    if (Test-ClaudeNever $x) { return $false }
    if ($x -match $script:ClaudeDeny) { return $false }
    $lad = ([string]$env:LOCALAPPDATA).ToLower().TrimEnd('\') + '\'
    $inLocal = ($env:LOCALAPPDATA -and $low.StartsWith($lad))
    if (-not $inLocal -and (Test-BrowseProtected $x)) { return $false }
    $usersRoot = ([string]$env:SystemDrive + '\users\').ToLower()
    $upl = ([string]$env:USERPROFILE).ToLower().TrimEnd('\') + '\'
    if ($low.StartsWith($usersRoot) -and -not $low.StartsWith($upl)) { return $false }
    return $true
}

function Get-ClaudeRemoteRules {
    try {
        $url = $script:RepoRawUrl + '/tri.json?t=' + [DateTime]::UtcNow.Ticks
        $resp = Invoke-WebRequest -UseBasicParsing -Uri $url -TimeoutSec 8
        return ($resp.Content | ConvertFrom-Json)
    } catch { return $null }
}

function Apply-ClaudeRemoteRules($cat, $rules) {
    $list = New-Object System.Collections.ArrayList
    foreach ($e in $cat) { [void]$list.Add($e) }
    $script:ClaudeNeverExtra = ''
    $script:ClaudeRulesInfo = 'liste intégrée à l''appli (hors ligne)'
    if (-not $rules) { return @($list.ToArray()) }
    $script:ClaudeRulesInfo = 'liste de Claude à jour (v' + [string]$rules.version + ', ' + [string]$rules.updated + ')'
    $nv = @()
    foreach ($rx in @($rules.never)) { try { if ($rx) { [void][regex]::new([string]$rx); $nv += [string]$rx } } catch {} }
    if ($nv.Count -gt 0) { $script:ClaudeNeverExtra = ($nv -join '|') }
    $out = New-Object System.Collections.ArrayList
    foreach ($e in $list) {
        $drop = $false
        foreach ($rx in @($rules.hide)) { try { if ($rx -and ($e.Path -match [string]$rx)) { $drop = $true } } catch {} }
        if ($script:ClaudeNeverExtra -and ($e.Path -match $script:ClaudeNeverExtra)) { $drop = $true }
        if ($drop) { continue }
        foreach ($rc in @($rules.recat)) {
            try {
                if ($rc.match -and ($e.Path -match [string]$rc.match)) {
                    if ([string]$rc.cat -in @('del', 'care')) { $e.Cat = [string]$rc.cat }
                    if ($rc.advice) { $e.Advice = ([string]$rc.advice).Substring(0, [Math]::Min(300, ([string]$rc.advice).Length)) }
                    if ($null -ne $rc.idle) { $e.Idle = [bool]$rc.idle }
                }
            } catch {}
        }
        [void]$out.Add($e)
    }
    $seen = @{}
    foreach ($e in $out) { $seen[([string]$e.Path).ToLower()] = $true }
    $addOne = {
        param($path, $r)
        $cat = [string]$r.cat
        if ($cat -notin @('del', 'care')) { return }
        if (-not (Test-ClaudeRemotePath $path)) { return }
        if ($seen.ContainsKey($path.ToLower())) { return }
        if (-not (Test-Path -LiteralPath $path)) { return }
        $adv = [string]$r.advice; if ($adv.Length -gt 300) { $adv = $adv.Substring(0, 300) }
        $seen[$path.ToLower()] = $true
        [void]$out.Add([pscustomobject]@{ Path = $path; Cat = $cat; Advice = $adv; Idle = [bool]$r.idle; Kind = 'trash' })
    }
    foreach ($r in @($rules.add)) {
        try { $px = Expand-ClaudePath ([string]$r.path); & $addOne $px $r } catch {}
    }
    foreach ($r in @($rules.children)) {
        try {
            $dx = Expand-ClaudePath ([string]$r.dir)
            if (-not $dx -or -not (Test-Path -LiteralPath $dx -PathType Container)) { continue }
            if (-not (Test-ClaudeRemotePath $dx)) { continue }
            $depth = [Math]::Min(3, [Math]::Max(1, [int]$r.depth))
            $q = New-Object System.Collections.Generic.Queue[object]
            $q.Enqueue(@($dx, 1)); $cnt = 0
            while ($q.Count -gt 0 -and $cnt -lt 800) {
                $it = $q.Dequeue(); $cnt++
                foreach ($sd in (New-Object System.IO.DirectoryInfo ([string]$it[0])).GetDirectories()) {
                    if ($sd.Attributes -band [System.IO.FileAttributes]::ReparsePoint) { continue }
                    if (Test-ClaudeNever $sd.FullName) { continue }
                    if ($r.match -and ($sd.Name -match [string]$r.match)) { & $addOne $sd.FullName $r; continue }
                    if ([int]$it[1] -lt $depth) { $q.Enqueue(@($sd.FullName, ([int]$it[1] + 1))) }
                }
            }
        } catch {}
    }
    return @($out.ToArray())
}

function Find-ClaudeSort {
    if ($script:SpaceBusy) { return }
    $script:SpaceCancel = $false
    Set-SpaceBusy $true
    $res = New-Object System.Collections.ArrayList
    try {
        $script:SpaceMode = 'claude'
        $script:SpacePath = ''
        $script:SpacePathLbl.Text = 'Tri de Claude : seulement ce qui existe sur ce PC. « SÛR » est déjà coché ; « SUPPRIMABLE » à cocher toi-même ; « PRUDENCE » à attendre ou vérifier.'
        $script:SpaceList.Items.Clear()
        $script:SpaceEntries = @()
        $script:ClaudeInfo = @{}
        $script:SpaceMsg.Text = 'Je cherche les éléments de la liste sur ton PC...'
        [System.Windows.Forms.Application]::DoEvents()
        $cat = @(Get-ClaudeCatalog ([bool]$script:ClaudeBikeChk.Checked))
        $script:SpaceMsg.Text = 'Je récupère la liste à jour de Claude...'
        [System.Windows.Forms.Application]::DoEvents()
        $cat = @(Apply-ClaudeRemoteRules $cat (Get-ClaudeRemoteRules))
        $i = 0
        foreach ($e in $cat) {
            if ($script:SpaceCancel) { break }
            $i++
            $script:SpaceMsg.Text = "Mesure $i/$($cat.Count) : " + $e.Path
            [System.Windows.Forms.Application]::DoEvents()
            $sz = [double]0
            try {
                if (Test-Path -LiteralPath $e.Path -PathType Container) {
                    $szr = @(Get-DirBytes $e.Path)
                    if ($szr.Count -gt 0) { $sz = [double]$szr[$szr.Count - 1] }
                    if ($sz -lt 0) { break }
                } else { $sz = [double](New-Object System.IO.FileInfo $e.Path).Length }
            } catch { continue }
            if ($sz -lt 5MB) { continue }
            $lbl = 'SÛR : '; if ($e.Cat -eq 'care') { $lbl = 'PRUDENCE : ' } elseif ($e.Cat -eq 'del') { $lbl = 'SUPPRIMABLE : ' }
            $isDir = (Test-Path -LiteralPath $e.Path -PathType Container)
            $script:ClaudeInfo[$e.Path.ToLower()] = @{ Cat = $e.Cat; Idle = $e.Idle; Kind = $e.Kind; Size = $sz }
            [void]$res.Add([pscustomobject]@{ Name = $e.Path; Path = $e.Path; IsDir = $isDir; Size = $sz; Advice = ($lbl + $e.Advice) })
            $script:SpaceEntries = @($res)
            Show-SpaceList
        }
        $script:SpaceEntries = @($res)
        Show-SpaceList
        $okSz = [double]0; $careSz = [double]0; $delSz = [double]0
        foreach ($x in $res) {
            $inf = $script:ClaudeInfo[([string]$x.Path).ToLower()]
            if ($inf.Cat -eq 'ok') { $okSz += $x.Size } elseif ($inf.Cat -eq 'del') { $delSz += $x.Size } else { $careSz += $x.Size }
        }
        foreach ($li in $script:SpaceList.Items) {
            $inf = $script:ClaudeInfo[([string]$li.Tag).ToLower()]
            if ($inf -and $inf.Cat -eq 'ok') { $li.Selected = $true }
        }
        if ($res.Count -eq 0) { $script:SpaceMsg.Text = 'Je n''ai rien trouvé de ma liste sur ce PC : tout est déjà propre.' }
        else { $script:SpaceMsg.Text = 'SÛR (coché) : ' + (Format-Size $okSz) + '. SUPPRIMABLE (à cocher toi-même) : ' + (Format-Size $delSz) + '. PRUDENCE : ' + (Format-Size $careSz) + '. Vérifie, puis « Mettre à la Corbeille ». Aucun original n''est proposé. Source : ' + $script:ClaudeRulesInfo + '.' }
    } catch {
        $script:SpaceMsg.Text = 'Le tri a rencontré un problème : ' + $_.Exception.Message
    } finally { Set-SpaceBusy $false }
}

function Invoke-ClaudeDelete {
    if ($script:SpaceBusy) { return }
    $sel = New-Object System.Collections.ArrayList
    foreach ($it in $script:SpaceList.SelectedItems) {
        $p = [string]$it.Tag
        $inf = $script:ClaudeInfo[$p.ToLower()]
        if (-not $inf) { continue }
        if (Test-ClaudeNever $p) { continue }
        [void]$sel.Add([pscustomobject]@{ Path = $p; Cat = $inf.Cat; Idle = [bool]$inf.Idle; Kind = $inf.Kind; Size = [double]$inf.Size })
    }
    if ($sel.Count -eq 0) { $script:SpaceMsg.Text = 'Rien de sélectionné dans la liste de Claude.'; return }
    $needIdle = @($sel | Where-Object { $_.Idle }).Count -gt 0
    if ($needIdle) {
        $busyP = @(Test-ClaudeBusyProcs)
        if ($busyP.Count -gt 0) {
            $script:SpaceMsg.Text = 'Je refuse pour l''instant : ' + ($busyP -join ', ') + ' tourne encore (éditeur ou rendu Unreal). Attends la fin du rendu (vers 18 h 35), ferme Unreal, puis recommence. Les autres lignes (essais bike, SÛR) se suppriment sans attendre : décoche celles d''Unreal et de renders.'
            return
        }
    }
    $tot = [double]0; foreach ($x in $sel) { $tot += $x.Size }
    $od = @($sel | Where-Object { $_.Kind -eq 'onedrive' })
    $tr = @($sel | Where-Object { $_.Kind -ne 'onedrive' })
    $q = 'Voici ce que je vais faire :'
    if ($tr.Count -gt 0) { $q += "`n- Mettre $($tr.Count) élément(s) à la Corbeille (" + (Format-Size (($tr | Measure-Object -Property Size -Sum).Sum)) + ')' }
    if ($od.Count -gt 0) { $q += "`n- Libérer l'espace de $($od.Count) dossier(s) OneDrive (les fichiers restent dans le cloud, seuls les fichiers déjà synchronisés sont concernés)" }
    $q += "`n`n" + (($sel | Select-Object -First 8 | ForEach-Object { '- ' + $_.Path }) -join "`n")
    if ($sel.Count -gt 8) { $q += "`n- ... et " + ($sel.Count - 8) + ' autre(s)' }
    if (@($sel | Where-Object { $_.Cat -eq 'care' }).Count -gt 0) { $q += "`n`nAttention : certaines lignes sont en PRUDENCE. Vérifie qu'elles ne te servent plus." }
    $q += "`n`nContinuer ?"
    if ([System.Windows.Forms.MessageBox]::Show($q, 'Tri de Claude', 'YesNo', 'Question') -ne 'Yes') { return }
    try { Add-Type -AssemblyName Microsoft.VisualBasic } catch {}
    $done = 0; $freed = [double]0
    $script:SpaceCancel = $false
    Set-SpaceBusy $true
    try {
        foreach ($x in $sel) {
            if ($script:SpaceCancel) { break }
            $script:SpaceMsg.Text = 'En cours : ' + $x.Path
            [System.Windows.Forms.Application]::DoEvents()
            try {
                if ($x.Kind -eq 'onedrive') {
                    if ($x.Path.Contains('"')) { continue }
                    $pr = Start-Process -FilePath 'attrib.exe' -ArgumentList ('+U -P /S /D "' + $x.Path + '\*"') -WindowStyle Hidden -Wait -PassThru
                    Write-ClaudeLog ('ONEDRIVE_LIBERE|' + $x.Size + '|' + $x.Path + '|code ' + $pr.ExitCode)
                    $done++
                } else {
                    if (Test-Path -LiteralPath $x.Path -PathType Container) { [Microsoft.VisualBasic.FileIO.FileSystem]::DeleteDirectory($x.Path, 'AllDialogs', 'SendToRecycleBin') }
                    else { [Microsoft.VisualBasic.FileIO.FileSystem]::DeleteFile($x.Path, 'AllDialogs', 'SendToRecycleBin') }
                    if (-not (Test-Path -LiteralPath $x.Path)) { $done++; $freed += $x.Size; Write-ClaudeLog ('CORBEILLE|' + $x.Size + '|' + $x.Path) }
                }
            } catch { Write-ClaudeLog ('ECHEC|0|' + $x.Path + '|' + $_.Exception.Message) }
        }
    } finally { Set-SpaceBusy $false }
    $keep = @($script:SpaceEntries | Where-Object { Test-Path -LiteralPath $_.Path })
    $script:SpaceEntries = $keep
    Show-SpaceList
    $script:SpaceDrives = @(Get-SpaceDrives)
    $script:DrivePanel.Invalidate()
    $script:SpaceMsg.Text = "$done élément(s) traité(s), environ " + (Format-Size $freed) + ' à la Corbeille. Vide la Corbeille pour récupérer vraiment la place. Journal : ' + $script:ClaudeLog
}

$script:ClaudeBikeChk = New-Object System.Windows.Forms.CheckBox
$script:ClaudeBikeChk.Text = 'Mes vidéos finales sont livrées (propose bike2 à bike20)'
$script:ClaudeBikeChk.ForeColor = $script:C.Muted
$script:ClaudeBikeChk.Font = New-Object System.Drawing.Font('Segoe UI', 9.5)
$script:ClaudeBikeChk.AutoSize = $true
$script:ClaudeBikeChk.Visible = $false
$script:ClaudeBikeChk.Location = New-Object System.Drawing.Point(560, ($ry2 + 93))
$pgSpace.Controls.Add($script:ClaudeBikeChk)

$btnSpScan.Add_Click({
    if ($script:SpaceCombo.SelectedIndex -lt 0) { return }
    Load-SpaceFolder ([string]$script:SpaceCombo.SelectedItem)
})
$btnSpBig.Add_Click({ Find-BigFiles })
$btnSpStop.Add_Click({ $script:SpaceCancel = $true })
$btnSpUp.Add_Click({
    if ($script:SpaceMode -ne 'folder' -or -not $script:SpacePath) { return }
    $par = ''
    try { $par = Split-Path -Parent $script:SpacePath } catch {}
    if ($par) { Load-SpaceFolder $par } else { $script:SpaceMsg.Text = 'Tu es déjà à la racine du disque.' }
})
$btnSpOpen.Add_Click({
    try {
        if ($script:SpaceList.SelectedItems.Count -gt 0) {
            $p = [string]$script:SpaceList.SelectedItems[0].Tag
            if (Test-Path -LiteralPath $p -PathType Container) { Start-Process explorer.exe -ArgumentList ('"' + $p + '"') }
            else { Start-Process explorer.exe -ArgumentList ('/select,"' + $p + '"') }
        } elseif ($script:SpacePath) { Start-Process explorer.exe -ArgumentList ('"' + $script:SpacePath + '"') }
    } catch { $script:SpaceMsg.Text = 'Impossible d''ouvrir cet élément.' }
})
$btnSpWin.Add_Click({ try { Start-Process cleanmgr.exe } catch { $script:SpaceMsg.Text = 'Nettoyage de disque introuvable sur ce PC.' } })
$btnSpQuick.Add_Click({
    Show-Page 'clean'
    Show-CleanTab 'clean'
    try { Scan-Clean } catch {}
})
# ---------- Compactage : gagner de la place avec Windows (chaque action est confirmée) ----------
function Get-HiberBytes {
    try { $f = Get-Item -LiteralPath (Join-Path $env:SystemDrive 'hiberfil.sys') -Force -ErrorAction Stop; return [double]$f.Length } catch { return 0 }
}

function Invoke-Elevated([string]$exe, [string]$cmdArgs) {
    try {
        $p = Start-Process -FilePath $exe -ArgumentList $cmdArgs -Verb RunAs -WindowStyle Hidden -Wait -PassThru -ErrorAction Stop
        return ($p.ExitCode -eq 0)
    } catch { return $false }
}

function Show-CompactDialog {
    if ($script:SpaceBusy) { return }
    $hib = Get-HiberBytes
    $hibTxt = 'Fichier d''hibernation : désactive la mise en veille prolongée et libère ce fichier (environ 50 % de ta RAM).'
    if ($hib -gt 0) { $hibTxt = 'Fichier d''hibernation : libère ' + (Format-Size $hib) + ' (désactive la mise en veille prolongée ; le démarrage rapide est aussi désactivé).' }
    $opts = @(
        @{ Key = 'winsxs'; Text = 'Nettoyer les composants Windows (WinSxS) : supprime les anciennes versions de mises à jour. Gain variable, souvent 1 à 5 Go. Sans risque, mais peut durer plusieurs minutes.'; On = $true },
        @{ Key = 'compactos'; Text = 'Compresser Windows (Compact OS) : gain estimé 2 à 3 Go, réversible. Peut ralentir très légèrement un vieux PC ; sans effet notable sur un PC récent.'; On = $false },
        @{ Key = 'hiber'; Text = $hibTxt; On = $false },
        @{ Key = 'restore'; Text = 'Points de restauration : supprime le plus ancien. Gain variable. Irréversible : tu ne pourras plus revenir à ce point.'; On = $false }
    )
    $f = New-Object System.Windows.Forms.Form
    $f.Text = 'Compactage : gagner de la place'
    $f.StartPosition = 'CenterParent'
    $f.FormBorderStyle = 'FixedDialog'
    $f.MaximizeBox = $false; $f.MinimizeBox = $false
    $f.ClientSize = New-Object System.Drawing.Size(720, 420)
    $f.BackColor = $script:C.Bg
    $f.ForeColor = $script:C.Text
    $l = New-Object System.Windows.Forms.Label
    $l.Text = 'Coche ce que tu veux faire. Windows te demandera l''autorisation administrateur, et je te redemande confirmation avant de lancer.'
    $l.Font = New-Object System.Drawing.Font('Segoe UI', 10)
    $l.ForeColor = $script:C.Muted
    $l.Location = New-Object System.Drawing.Point(20, 16)
    $l.Size = New-Object System.Drawing.Size(680, 44)
    $f.Controls.Add($l)
    $y = 70; $boxes = @{}
    foreach ($o in $opts) {
        $cb = New-Object System.Windows.Forms.CheckBox
        $cb.Text = $o.Text
        $cb.Checked = $o.On
        $cb.Font = New-Object System.Drawing.Font('Segoe UI', 10)
        $cb.ForeColor = $script:C.Text
        $cb.Location = New-Object System.Drawing.Point(20, $y)
        $cb.Size = New-Object System.Drawing.Size(680, 58)
        $f.Controls.Add($cb)
        $boxes[$o.Key] = $cb
        $y += 66
    }
    $go = New-FlatButton 'Lancer' 160 38 $true
    $go.Location = New-Object System.Drawing.Point(360, 364)
    $go.DialogResult = 'OK'
    $f.Controls.Add($go)
    $no = New-FlatButton 'Annuler' 160 38 $false
    $no.Location = New-Object System.Drawing.Point(540, 364)
    $no.DialogResult = 'Cancel'
    $f.Controls.Add($no)
    $f.AcceptButton = $go; $f.CancelButton = $no
    $res = $f.ShowDialog($script:Form)
    $f.Dispose()
    if ($res -ne 'OK') { return }
    $sel = @($opts | Where-Object { $boxes[$_.Key].Checked } | ForEach-Object { $_.Key })
    if ($sel.Count -eq 0) { $script:SpaceMsg.Text = 'Aucune action choisie.'; return }
    $q = "Lancer $($sel.Count) action(s) de compactage ?`n`n" + (($opts | Where-Object { $sel -contains $_.Key } | ForEach-Object { '- ' + ($_.Text -split ' : ')[0] }) -join "`n") + "`n`nCela peut prendre plusieurs minutes. Ne ferme pas le programme."
    if ([System.Windows.Forms.MessageBox]::Show($q, 'Confirmation', 'YesNo', 'Warning') -ne 'Yes') { return }
    $before = [double]0
    try { $before = [double](New-Object System.IO.DriveInfo $env:SystemDrive).AvailableFreeSpace } catch {}
    Set-SpaceBusy $true
    $report = @()
    try {
        foreach ($k in $sel) {
            $script:SpaceMsg.Text = 'En cours : ' + $k + ' ... (accepte la fenêtre Windows si elle apparaît)'
            [System.Windows.Forms.Application]::DoEvents()
            $ok = $false
            switch ($k) {
                'winsxs' { $ok = Invoke-Elevated 'dism.exe' '/Online /Cleanup-Image /StartComponentCleanup' }
                'compactos' { $ok = Invoke-Elevated 'compact.exe' '/CompactOS:always' }
                'hiber' { $ok = Invoke-Elevated 'powercfg.exe' '/hibernate off' }
                'restore' { $ok = Invoke-Elevated 'vssadmin.exe' ('delete shadows /for=' + $env:SystemDrive + ' /oldest /quiet') }
            }
            $st = 'échec ou refusé'; if ($ok) { $st = 'terminé' }
            $report += ($k + ' : ' + $st)
        }
    } finally { Set-SpaceBusy $false }
    $after = $before
    try { $after = [double](New-Object System.IO.DriveInfo $env:SystemDrive).AvailableFreeSpace } catch {}
    $gain = $after - $before
    $script:SpaceDrives = @(Get-SpaceDrives)
    $script:DrivePanel.Invalidate()
    $msg = 'Compactage fini. ' + ($report -join ' ; ') + '. Espace libre gagné : ' + (Format-Size ([Math]::Max([double]0, [double]$gain))) + '.'
    if ($sel -contains 'compactos') { $msg += ' (Le gain de Compact OS peut mettre quelques instants à apparaître.)' }
    $script:SpaceMsg.Text = $msg
}

# Compresser le dossier selectionne (NTFS) : reversible, aucun fichier supprime
function Invoke-CompressFolder {
    if ($script:SpaceBusy) { return }
    if ($script:SpaceList.SelectedItems.Count -ne 1) { $script:SpaceMsg.Text = 'Sélectionne un seul dossier à compresser.'; return }
    $p = [string]$script:SpaceList.SelectedItems[0].Tag
    if (-not (Test-Path -LiteralPath $p -PathType Container) -or (Test-SpaceNoDelete $p)) { $script:SpaceMsg.Text = 'Je ne compresse que tes propres dossiers (pas le système ni les programmes).'; return }
    $q = 'Compresser ce dossier pour gagner de la place ?' + "`n`n" + $p + "`n`nAucun fichier n'est supprimé, tu les ouvres comme avant (un peu plus lent sur un vieux disque). Mieux vaut éviter les dossiers de jeux ou de vidéos, déjà compressés."
    if ([System.Windows.Forms.MessageBox]::Show($q, 'Compresser un dossier', 'YesNo', 'Question') -ne 'Yes') { return }
    Set-SpaceBusy $true
    $script:SpaceMsg.Text = 'Compression en cours...'
    [System.Windows.Forms.Application]::DoEvents()
    $ok = $false
    try {
        $pr = Start-Process -FilePath 'compact.exe' -ArgumentList ('/c /s:"' + $p + '" /i /q') -WindowStyle Hidden -Wait -PassThru
        $ok = ($pr.ExitCode -eq 0)
    } catch {}
    Set-SpaceBusy $false
    $script:SpaceDrives = @(Get-SpaceDrives)
    $script:DrivePanel.Invalidate()
    if ($ok) { $script:SpaceMsg.Text = 'Dossier compressé. Clique sur Analyser pour voir la taille sur le disque (l''Explorateur affiche « Taille sur disque »).' }
    else { $script:SpaceMsg.Text = 'La compression n''a pas pu se faire (disque non NTFS ou accès refusé).' }
}

$btnSpZip = New-SpaceButton 'Compresser le dossier' 190 34 ($ry2 + 46)
$btnSpCompact = New-SpaceButton 'Compactage Windows...' 200 234 ($ry2 + 46)
$btnSpCompact.Add_Click({ Show-CompactDialog })
$btnSpZip.Add_Click({ Invoke-CompressFolder })

# ---------- Compacter pour moi : compression NTFS sans perte, avec controle et journal ----------
if (-not ('NtfsCompress' -as [type])) {
    Add-Type -TypeDefinition @"
using System;
using System.Runtime.InteropServices;
using Microsoft.Win32.SafeHandles;
public static class NtfsCompress {
    [DllImport("kernel32.dll", SetLastError = true, CharSet = CharSet.Unicode)]
    static extern SafeFileHandle CreateFile(string f, uint access, uint share, IntPtr sec, uint disp, uint flags, IntPtr tmpl);
    [DllImport("kernel32.dll", SetLastError = true)]
    static extern bool DeviceIoControl(SafeFileHandle h, uint code, ref ushort inBuf, int inSize, IntPtr outBuf, int outSize, out int ret, IntPtr ov);
    [DllImport("kernel32.dll", SetLastError = true, CharSet = CharSet.Unicode)]
    static extern uint GetCompressedFileSizeW(string f, out uint high);
    // on = true : compresse (sans perte) ; false : decompresse. Echoue si le fichier est ouvert ailleurs.
    public static int LastError = 0;
    public static bool Set(string path, bool on) {
        LastError = 0;
        using (SafeFileHandle h = CreateFile(path, 0xC0000000u, 1u, IntPtr.Zero, 3u, 0u, IntPtr.Zero)) {
            if (h.IsInvalid) { LastError = Marshal.GetLastWin32Error(); return false; }
            ushort fmt = (ushort)(on ? 1 : 0);
            int ret;
            bool r = DeviceIoControl(h, 0x9C040u, ref fmt, 2, IntPtr.Zero, 0, out ret, IntPtr.Zero);
            if (!r) LastError = Marshal.GetLastWin32Error();
            return r;
        }
    }
    // taille reellement occupee sur le disque
    public static long DiskSize(string path) {
        uint high;
        uint low = GetCompressedFileSizeW(path, out high);
        if (low == 0xFFFFFFFFu && Marshal.GetLastWin32Error() != 0) return -1;
        return ((long)high << 32) | low;
    }
}
"@
}

$script:CompactLog = Join-Path $script:DataDir 'compactage.log'
$script:CompactExt = '^\.(txt|log|csv|tsv|json|xml|sql|bak|dmp|ini|cfg|conf|md|html?|js|css|ps1|py|cs|cpp|h|bmp|wav|tiff?|tga|doc|xls|ppt|rtf|mdb)$'

function Get-CompactRatio([string]$ext) {
    if ($ext -match '^\.(bmp|wav|tiff?|tga)$') { return 0.45 }
    if ($ext -match '^\.(doc|xls|ppt|mdb)$') { return 0.25 }
    return 0.55
}

function Get-FileSha([string]$path) {
    $sha = [System.Security.Cryptography.SHA256]::Create()
    $fs = $null
    try {
        $fs = New-Object System.IO.FileStream($path, [System.IO.FileMode]::Open, [System.IO.FileAccess]::Read, [System.IO.FileShare]::ReadWrite)
        return [System.BitConverter]::ToString($sha.ComputeHash($fs))
    } catch { return '' }
    finally { if ($fs) { $fs.Dispose() }; $sha.Dispose() }
}

function Write-CompactLog([string]$line) {
    try {
        New-Item -ItemType Directory -Force -Path $script:DataDir | Out-Null
        Add-Content -LiteralPath $script:CompactLog -Value ((Get-Date).ToString('yyyy-MM-dd HH:mm:ss') + '|' + $line) -Encoding UTF8
    } catch {}
}

function Test-NtfsPath([string]$path) {
    try { return ((New-Object System.IO.DriveInfo ($path.Substring(0, 1))).DriveFormat -eq 'NTFS') } catch { return $false }
}

# Cherche les fichiers qui se compressent bien : jamais Windows/programmes, jamais les formats deja compresses
function Get-CompactCandidates {
    $roots = @()
    foreach ($r in @([Environment]::GetFolderPath('MyDocuments'), [Environment]::GetFolderPath('Desktop'), (Join-Path $env:USERPROFILE 'Downloads'))) {
        if ($r -and (Test-Path -LiteralPath $r)) { $roots += $r }
    }
    foreach ($d in $script:SpaceDrives) { if ($d.Name -ne ($env:SystemDrive + '\')) { $roots += $d.Name } }
    # les dossiers synchronisés OneDrive sont exclus : les compresser est inutile et peut bloquer
    $roots = @($roots | Where-Object { $_ -notmatch '\\OneDrive([\\ ]|$)' })
    $found = New-Object System.Collections.ArrayList
    $n = 0
    foreach ($root in ($roots | Select-Object -Unique)) {
        if (-not (Test-NtfsPath $root)) { continue }
        $stack = New-Object System.Collections.Generic.Stack[string]
        $stack.Push($root)
        while ($stack.Count -gt 0) {
            if ($script:SpaceCancel -or $found.Count -ge 3000) { return ,$found }
            $d = $stack.Pop()
            if ($d -match '\\OneDrive([\\ ]|$)') { continue }
            if ($d -ne $root -and (Test-SpaceNoDelete $d)) { continue }
            if ($d -ne $root -and $d -match '\\(Steam|SteamLibrary|steamapps|Epic Games|Games|GOG Galaxy|node_modules|\.git)(\\|$)') { continue }
            try {
                $di = New-Object System.IO.DirectoryInfo $d
                foreach ($f in $di.GetFiles()) {
                    $len = [double]$f.Length
                    if ($len -lt 1MB -or $len -gt 500MB) { continue }
                    if (-not ($f.Extension -match $script:CompactExt)) { continue }
                    $a = [int]$f.Attributes
                    # deja compresse (0x800), chiffre (0x4000), systeme (0x4), raccourci (0x400), fichier en ligne OneDrive (0x1000, 0x40000, 0x400000)
                    if ($a -band (0x800 -bor 0x4000 -bor 0x4 -bor 0x400 -bor 0x1000 -bor 0x40000 -bor 0x400000)) { continue }
                    if (((Get-Date) - $f.LastWriteTime).TotalMinutes -lt 10) { continue }
                    if (Test-SpaceNoDelete $f.FullName) { continue }
                    $est = [double]($len * (Get-CompactRatio $f.Extension))
                    [void]$found.Add([pscustomobject]@{ Path = $f.FullName; Size = $len; Gain = $est })
                }
                foreach ($s in $di.GetDirectories()) {
                    if (-not ($s.Attributes -band [System.IO.FileAttributes]::ReparsePoint)) { $stack.Push($s.FullName) }
                }
            } catch {}
            $n++
            if (($n % 100) -eq 0) { $script:SpaceMsg.Text = 'Je cherche ce qui se compresse bien : ' + $d; [System.Windows.Forms.Application]::DoEvents() }
        }
    }
    return ,$found
}

function Invoke-SmartCompact {
    if ($script:SpaceBusy) { return }
    $script:SpaceCancel = $false
    Set-SpaceBusy $true
    $cands = @()
    try {
        $script:SpaceMode = 'compact'
        $script:SpacePath = ''
        $script:SpacePathLbl.Text = 'Compactage conseillé : documents et fichiers qui se compressent bien (sans perte)'
        $cands = @(Get-CompactCandidates | ForEach-Object { $_ })
        $script:SpaceEntries = @($cands | ForEach-Object { [pscustomobject]@{ Name = $_.Path; Path = $_.Path; IsDir = $false; Size = $_.Size; Advice = ('Gain estimé : ' + (Format-Size $_.Gain)) } })
        Show-SpaceList
    } catch { $script:SpaceMsg.Text = 'La recherche a rencontré un problème.' }
    finally { Set-SpaceBusy $false }
    if ($script:SpaceCancel) { $script:SpaceMsg.Text = 'Recherche arrêtée, rien n''a été modifié.'; return }
    if ($cands.Count -eq 0) { $script:SpaceMsg.Text = 'Je n''ai rien trouvé qui vaille la peine d''être compressé. Rien n''a été modifié.'; return }
    $est = [double]0; $tot = [double]0
    foreach ($c in $cands) { $est += $c.Gain; $tot += $c.Size }
    $q = "Je te conseille de compresser $($cands.Count) fichier(s) (" + (Format-Size $tot) + ') pour gagner environ ' + (Format-Size $est) + '.' + "`n`n" +
        'Ce sont des documents, journaux, sauvegardes et images brutes qui se compressent bien. Je ne touche jamais à Windows, aux programmes, ni aux fichiers déjà compressés (zip, photos, vidéos) ou ouverts.' + "`n`n" +
        'La compression ne supprime rien : pour chaque fichier, je vérifie que le contenu est identique avant et après, et je le remets comme avant s''il n''y a presque aucun gain. Un journal est gardé et le bouton « Annuler le compactage » remet tout comme avant.' + "`n`n" + 'Lancer ?'
    if ([System.Windows.Forms.MessageBox]::Show($q, 'Compacter pour moi', 'YesNo', 'Question') -ne 'Yes') { $script:SpaceMsg.Text = 'Rien n''a été modifié. La liste ci-dessus est ce que je te conseille de compresser.'; return }

    $script:SpaceCancel = $false
    Set-SpaceBusy $true
    $ok = 0; $skip = 0; $gain = [double]0; $i = 0
    $why = @{}
    $freeBefore = [double]0
    try { $freeBefore = [double](New-Object System.IO.DriveInfo $env:SystemDrive).AvailableFreeSpace } catch {}
    try {
        foreach ($c in $cands) {
            if ($script:SpaceCancel) { break }
            $i++
            $p = $c.Path
            $script:SpaceMsg.Text = "Compression $i/$($cands.Count) : " + (Split-Path -Leaf $p)
            [System.Windows.Forms.Application]::DoEvents()
            try {
                if (-not (Test-Path -LiteralPath $p)) { $skip++; continue }
                $fi = New-Object System.IO.FileInfo $p
                $mtime = $fi.LastWriteTime
                $before = [NtfsCompress]::DiskSize($p)
                $h1 = Get-FileSha $p
                if ($before -lt 0 -or -not $h1) { $skip++; $why['lecture impossible'] = 1 + [int]$why['lecture impossible']; Write-CompactLog ("IGNORE|0|0||" + $p); continue }
                if (-not [NtfsCompress]::Set($p, $true)) {
                    $skip++
                    $code = [NtfsCompress]::LastError
                    $lbl = "Windows refuse (code $code)"
                    if ($code -eq 32 -or $code -eq 33) { $lbl = 'fichier ouvert par un autre programme' }
                    elseif ($code -eq 5) { $lbl = 'accès refusé' }
                    elseif ($code -eq 1 -or $code -eq 50 -or $code -eq 396 -or $code -eq 390 -or $code -eq 382) { $lbl = 'non compressible (fichier OneDrive ou disque non NTFS)' }
                    $why[$lbl] = 1 + [int]$why[$lbl]
                    Write-CompactLog ("IGNORE|0|0||" + $p + " [code $code]")
                    continue
                }
                $after = [NtfsCompress]::DiskSize($p)
                $h2 = Get-FileSha $p
                $fi.Refresh()
                $bad = ($h2 -ne $h1)
                $small = (($before - $after) -lt [Math]::Max(0.10 * $before, 256KB))
                if ($bad -or $small -or $after -lt 0) {
                    [void][NtfsCompress]::Set($p, $false)
                    try { $fi.LastWriteTime = $mtime } catch {}
                    $skip++
                    $lbl2 = 'gain trop faible, remis comme avant'; if ($bad) { $lbl2 = 'contenu différent, remis comme avant' }
                    $why[$lbl2] = 1 + [int]$why[$lbl2]
                    if ($bad) { Write-CompactLog ("ANNULE_CONTENU|$before|$after|$h1|" + $p) } else { Write-CompactLog ("REMIS|$before|$after|$h1|" + $p) }
                    continue
                }
                if ($fi.LastWriteTime -ne $mtime) { try { $fi.LastWriteTime = $mtime } catch {} }
                $ok++; $gain += ($before - $after)
                Write-CompactLog ("OK|$before|$after|$h1|" + $p)
            } catch { $skip++ }
        }
    } finally { Set-SpaceBusy $false }
    $freeAfter = $freeBefore
    try { $freeAfter = [double](New-Object System.IO.DriveInfo $env:SystemDrive).AvailableFreeSpace } catch {}
    $script:SpaceDrives = @(Get-SpaceDrives)
    $script:DrivePanel.Invalidate()
    $pre = ''; if ($script:SpaceCancel) { $pre = 'Arrêté à ta demande. ' }
    $detail = ''
    if ($skip -gt 0 -and $why.Count -gt 0) { $detail = ' Raisons : ' + ((@($why.Keys) | ForEach-Object { "$($why[$_]) " + $_ }) -join ' ; ') + '.' }
    $script:SpaceMsg.Text = $pre + "$ok fichier(s) compressé(s), $skip ignoré(s) ou remis comme avant.$detail Place gagnée (vérifiée fichier par fichier) : " + (Format-Size $gain) + '. Rien n''a été perdu. Journal : ' + $script:CompactLog
}

function Undo-SmartCompact {
    if ($script:SpaceBusy) { return }
    if (-not (Test-Path -LiteralPath $script:CompactLog)) { $script:SpaceMsg.Text = 'Aucun compactage à annuler : le journal est vide.'; return }
    $items = @{}
    foreach ($ln in (Get-Content -LiteralPath $script:CompactLog -Encoding UTF8 -ErrorAction SilentlyContinue)) {
        $parts = $ln -split '\|', 6
        if ($parts.Count -lt 6) { continue }
        if ($parts[1] -eq 'OK') { $items[$parts[5]] = $parts[4] }
        elseif ($parts[1] -eq 'ANNULE') { $items.Remove($parts[5]) }
    }
    $todo = @($items.Keys | Where-Object { (Test-Path -LiteralPath $_) -and (([int](Get-Item -LiteralPath $_ -Force).Attributes) -band 0x800) })
    if ($todo.Count -eq 0) { $script:SpaceMsg.Text = 'Rien à annuler : aucun fichier compressé par moi n''est encore compressé.'; return }
    if ([System.Windows.Forms.MessageBox]::Show("Décompresser les $($todo.Count) fichier(s) compressés par PC Update Hub pour tout remettre comme avant ?", 'Annuler le compactage', 'YesNo', 'Question') -ne 'Yes') { return }
    $script:SpaceCancel = $false
    Set-SpaceBusy $true
    $n = 0; $i = 0
    try {
        foreach ($p in $todo) {
            if ($script:SpaceCancel) { break }
            $i++
            $script:SpaceMsg.Text = "Décompression $i/$($todo.Count) : " + (Split-Path -Leaf $p)
            [System.Windows.Forms.Application]::DoEvents()
            try {
                $fi = New-Object System.IO.FileInfo $p
                $mtime = $fi.LastWriteTime
                if ([NtfsCompress]::Set($p, $false)) {
                    $fi.Refresh(); if ($fi.LastWriteTime -ne $mtime) { try { $fi.LastWriteTime = $mtime } catch {} }
                    $n++; Write-CompactLog ("ANNULE|0|0||" + $p)
                }
            } catch {}
        }
    } finally { Set-SpaceBusy $false }
    $script:SpaceDrives = @(Get-SpaceDrives)
    $script:DrivePanel.Invalidate()
    $script:SpaceMsg.Text = "$n fichier(s) décompressé(s) et remis comme avant" + $(if ($n -lt $todo.Count) { " ($($todo.Count - $n) n'ont pas pu l'être : fichier ouvert ou déplacé)." } else { '.' })
}

$btnSpSmart = New-SpaceButton 'Compacter pour moi' 170 444 ($ry2 + 46) $true
$btnSpUndo = New-SpaceButton 'Annuler le compactage' 190 624 ($ry2 + 46)
$btnSpClaude = New-SpaceButton 'Tri de Claude' 110 824 ($ry2 + 46) $true
$btnSpClaude.Add_Click({ Find-ClaudeSort })
$btnSpSmart.Add_Click({ Invoke-SmartCompact })
$btnSpUndo.Add_Click({ Undo-SmartCompact })

$script:SpaceList.Add_DoubleClick({
    if ($script:SpaceList.SelectedItems.Count -eq 0) { return }
    $p = [string]$script:SpaceList.SelectedItems[0].Tag
    if (Test-Path -LiteralPath $p -PathType Container) { Load-SpaceFolder $p }
})
$script:SpaceList.Add_SelectedIndexChanged({
    if ($script:SpaceBusy -or $script:SpaceList.SelectedItems.Count -eq 0) { return }
    $tot = [double]0
    foreach ($it in $script:SpaceList.SelectedItems) {
        $ent = $script:SpaceEntries | Where-Object { $_.Path -eq [string]$it.Tag } | Select-Object -First 1
        if ($ent) { $tot += $ent.Size }
    }
    $script:SpaceMsg.Text = "$($script:SpaceList.SelectedItems.Count) sélectionné(s) : " + (Format-Size $tot) + ' à récupérer.'
})
$btnSpDel.Add_Click({
    if ($script:SpaceBusy) { return }
    if ($script:SpaceList.SelectedItems.Count -eq 0) { $script:SpaceMsg.Text = 'Sélectionne d''abord ce que tu veux supprimer.'; return }
    if ($script:SpaceMode -eq 'claude') { Invoke-ClaudeDelete; return }
    $ok = @(); $skipped = 0; $tot = [double]0
    foreach ($it in $script:SpaceList.SelectedItems) {
        $p = [string]$it.Tag
        if (Test-SpaceNoDelete $p) { $skipped++; continue }
        $ent = $script:SpaceEntries | Where-Object { $_.Path -eq $p } | Select-Object -First 1
        if ($ent) { $tot += $ent.Size }
        $ok += $p
    }
    if ($ok.Count -eq 0) { $script:SpaceMsg.Text = 'Ces éléments sont protégés (système ou programmes), je n''y touche pas.'; return }
    $q = "Mettre $($ok.Count) élément(s) à la Corbeille (" + (Format-Size $tot) + ') ?' + "`n`n" + (($ok | Select-Object -First 8 | ForEach-Object { '- ' + $_ }) -join "`n")
    if ($ok.Count -gt 8) { $q += "`n- ... et " + ($ok.Count - 8) + ' autre(s)' }
    $q += "`n`nTu pourras les récupérer dans la Corbeille. Si un élément est trop gros pour elle, Windows te demandera confirmation."
    if ($skipped -gt 0) { $q += "`n`n($skipped élément(s) protégé(s) ignoré(s).)" }
    if ([System.Windows.Forms.MessageBox]::Show($q, 'Libérer de l''espace', 'YesNo', 'Question') -ne 'Yes') { return }
    try { Add-Type -AssemblyName Microsoft.VisualBasic } catch {}
    $done = 0
    $script:Form.Cursor = [System.Windows.Forms.Cursors]::WaitCursor
    try {
        foreach ($p in $ok) {
            try {
                if (Test-Path -LiteralPath $p -PathType Container) { [Microsoft.VisualBasic.FileIO.FileSystem]::DeleteDirectory($p, 'AllDialogs', 'SendToRecycleBin') }
                else { [Microsoft.VisualBasic.FileIO.FileSystem]::DeleteFile($p, 'AllDialogs', 'SendToRecycleBin') }
                if (-not (Test-Path -LiteralPath $p)) { $done++ }
            } catch {}
        }
    } finally { $script:Form.Cursor = [System.Windows.Forms.Cursors]::Default }
    $script:SpaceEntries = @($script:SpaceEntries | Where-Object { Test-Path -LiteralPath $_.Path })
    Show-SpaceList
    $script:SpaceDrives = @(Get-SpaceDrives)
    $script:DrivePanel.Invalidate()
    $script:SpaceMsg.Text = "$done élément(s) mis à la Corbeille. Vide la Corbeille pour récupérer vraiment la place."
})

# ============================================================
#  MENU : boutons de navigation
# ============================================================
$script:NavButtons = @()
$script:NavMarker = New-Object System.Windows.Forms.Panel
$script:NavMarker.Size = New-Object System.Drawing.Size(4, 30)
$script:NavMarker.BackColor = $script:C.Accent2
$side.Controls.Add($script:NavMarker)

function Show-Page([string]$key) {
    if ($key -eq 'drivers' -and -not $script:DrvScanned) { $script:DrvScanned = $true; $script:Pages[$key].Visible = $true; Scan-Drivers }
    foreach ($k in $script:Pages.Keys) { $script:Pages[$k].Visible = ($k -eq $key) }
    foreach ($b in $script:NavButtons) {
        if ($b.Tag -eq $key) {
            $b.BackColor = (Rgb 34 38 56)
            $b.ForeColor = $script:C.Text
            $script:NavMarker.Location = New-Object System.Drawing.Point(0, ($b.Top + 8))
            $script:NavMarker.BringToFront()
        } else {
            $b.BackColor = $script:C.Side
            $b.ForeColor = $script:C.Muted
        }
    }
}

function New-NavButton([string]$text, [string]$key, [int]$top) {
    $b = New-Object System.Windows.Forms.Button
    $b.Text = '   ' + $text
    $b.Tag = $key
    $b.TextAlign = 'MiddleLeft'
    $b.FlatStyle = 'Flat'
    $b.FlatAppearance.BorderSize = 0
    $b.FlatAppearance.MouseOverBackColor = (Rgb 30 34 50)
    $b.Font = New-Object System.Drawing.Font('Segoe UI Semibold', 11)
    $b.Size = New-Object System.Drawing.Size(236, 46)
    $b.Location = New-Object System.Drawing.Point(0, $top)
    $b.BackColor = $script:C.Side
    $b.ForeColor = $script:C.Muted
    $b.Cursor = [System.Windows.Forms.Cursors]::Hand
    $b.Add_Click({ param($s, $e) Show-Page ([string]$s.Tag) })
    $side.Controls.Add($b)
    $script:NavButtons += $b
}
New-NavButton 'Tableau de bord' 'dash' 110
New-NavButton 'Logiciels' 'soft' 160
New-NavButton 'Pilotes' 'drivers' 210
New-NavButton 'Matériel' 'hardware' 260
New-NavButton 'Nettoyage' 'clean' 310
New-NavButton 'Espace disque' 'space' 360
New-NavButton 'Paramètres' 'settings' 410



# ============================================================
#  MISE EN PAGE ADAPTATIVE (les cases passent à la ligne, la page défile)
# ============================================================
function Set-CardsWidth($flow, [int]$total, [int]$minW) {
    $avail = $total - 6
    $cols = [Math]::Max(1, [int][Math]::Floor($avail / ($minW + 16)))
    $cw = [int][Math]::Floor($avail / $cols) - 16
    foreach ($c in $flow.Controls) { $c.Width = $cw }
}

function Set-DarkChrome {
    try {
        $h = $script:Form.Handle
        $v = 1
        [void][Win32.Dwm]::DwmSetWindowAttribute($h, 20, [ref]$v, 4)
        $v = 1
        [void][Win32.Dwm]::DwmSetWindowAttribute($h, 19, [ref]$v, 4)
        $cap = (22 * 65536) + (15 * 256) + 14
        [void][Win32.Dwm]::DwmSetWindowAttribute($h, 35, [ref]$cap, 4)
        [void][Win32.Dwm]::DwmSetWindowAttribute($h, 34, [ref]$cap, 4)
        $txt = (250 * 65536) + (240 * 256) + 236
        [void][Win32.Dwm]::DwmSetWindowAttribute($h, 36, [ref]$txt, 4)
    } catch {}
    try {
        $targets = @($script:ListView, $script:SpaceList, $script:CleanList, $script:AppList, $script:BrowseList, $script:HomeList, $script:LogBox, $script:HwBox, $script:Content)
        foreach ($k in $script:Pages.Keys) { $targets += $script:Pages[$k] }
        foreach ($c in $targets) {
            if ($c) { [void][Win32.Dwm]::SetWindowTheme($c.Handle, 'DarkMode_Explorer', $null) }
        }
    } catch {}
}

function Update-Layout {
    if (-not $script:Content) { return }
    $w = [Math]::Max(560, $script:Content.ClientSize.Width - 68 - [System.Windows.Forms.SystemInformation]::VerticalScrollBarWidth)
    $script:HeroCard.Width = $w
    $btnHeroAll.Left = $w - 18 - 190
    $btnHeroScan.Left = $w - 18 - 190 - 14 - 150
    $tiles.MaximumSize = New-Object System.Drawing.Size($w, 0)
    Set-CardsWidth $tiles $w 250
    $script:ListView.Width = $w
    $script:FeedPanel.Width = $w
    $script:LogBox.Width = $w
    $btnTech.Left = 34 + $w - $btnTech.Width
    $script:HwBox.Width = $w
    $script:CleanList.Width = $w
    foreach ($lv in @($script:HomeList, $script:CleanList, $script:AppList, $script:BrowseList)) { Fit-LastColumn $lv }
    foreach ($tp in $script:TabPanels) { $tp.Width = $w + 68 }
    $script:HomeList.Width = $w
    $script:HomeMsg.Width = $w
    $script:AppList.Width = $w
    $script:BrowseList.Width = $w
    $script:BrowseMsg.Width = $w
    $script:BrowsePathLbl.Width = $w
    $script:SpaceList.Width = $w
    $script:SpaceMsg.Width = $w
    $script:SpaceProg.Width = $w
    $script:SpacePathLbl.Width = $w
    $script:DrivePanel.Width = $w
    Fit-LastColumn $script:SpaceList
    $script:AppMsg.Width = $w
    $script:CleanMsg.Width = $w
    $script:DriverMsg.Width = $w
    $drvFlow.MaximumSize = New-Object System.Drawing.Size($w, 0)
    Set-CardsWidth $drvFlow $w 400
}
$script:Content.Add_Resize({ Update-Layout })

# ============================================================
#  PASTILLE, ICONE PRES DE L'HORLOGE, SURVEILLANCE AUTOMATIQUE
# ============================================================
$script:Quitting = $false
$script:HintShown = $false
$script:LastNotified = 0
$script:BadgeIcon = $null
$script:Tray = $null
$script:NextCycle = (Get-Date)

function Get-PendingParts {
    $soft = @($script:Updates).Count
    $drv = 0
    foreach ($k in @($script:DrvResult.Keys)) { if ($script:DrvResult[$k].Pending) { $drv++ } }
    $app = 0
    if ($script:AppState -eq 'available') { $app = 1 }
    return @{ Soft = $soft; Drv = $drv; App = $app; Total = ($soft + $drv + $app) }
}

function New-BadgeIcon([int]$count) {
    $size = 64
    $bmp = New-Object System.Drawing.Bitmap($size, $size)
    $g = [System.Drawing.Graphics]::FromImage($bmp)
    try {
        $g.SmoothingMode = 'AntiAlias'
        $g.InterpolationMode = 'HighQualityBicubic'
        $g.TextRenderingHint = 'AntiAliasGridFit'
        if ($script:LogoBitmap) {
            $g.DrawImage($script:LogoBitmap, 0, 0, $size, $size)
        } else {
            $bb = New-Object System.Drawing.SolidBrush $script:C.Accent
            $g.FillEllipse($bb, 4, 4, 56, 56)
            $bb.Dispose()
        }
        if ($count -gt 0) {
            $d = 40
            $x = $size - $d
            $y = $size - $d
            $red = New-Object System.Drawing.SolidBrush (Rgb 235 52 66)
            $white = [System.Drawing.Pen]::new([System.Drawing.Color]::White, [single]3)
            $g.FillEllipse($red, $x, $y, ($d - 2), ($d - 2))
            $g.DrawEllipse($white, $x, $y, ($d - 2), ($d - 2))
            $txt = [string]$count
            $px = 24
            if ($count -gt 9) { $txt = '9+'; $px = 18 }
            $font = New-Object System.Drawing.Font('Segoe UI', $px, [System.Drawing.FontStyle]::Bold, [System.Drawing.GraphicsUnit]::Pixel)
            $sf = New-Object System.Drawing.StringFormat
            $sf.Alignment = [System.Drawing.StringAlignment]::Center
            $sf.LineAlignment = [System.Drawing.StringAlignment]::Center
            $rect = New-Object System.Drawing.RectangleF($x, $y, ($d - 2), ($d - 2))
            $g.DrawString($txt, $font, [System.Drawing.Brushes]::White, $rect, $sf)
            foreach ($o in @($red, $white, $font, $sf)) { $o.Dispose() }
        }
    } finally { $g.Dispose() }
    $h = $bmp.GetHicon()
    $tmp = [System.Drawing.Icon]::FromHandle($h)
    $ico = [System.Drawing.Icon]$tmp.Clone()
    try { [void][Win32.Native]::DestroyIcon($h) } catch {}
    $bmp.Dispose()
    return $ico
}

function Update-Badge {
    $parts = Get-PendingParts
    $n = [int]$parts.Total
    if ($script:HeroCard) {
        $when = ''
        if ($script:LastScanTime) { $when = ('     Dernière recherche : {0:HH:mm}' -f $script:LastScanTime) }
        $sub = ('Logiciels : {0}     Pilotes : {1}     Application : {2}{3}' -f $parts.Soft, $parts.Drv, $parts.App, $when)
        if ($n -eq 0) { Set-CardValue $script:HeroCard 'Tout est à jour' $sub $script:C.Good }
        elseif ($n -eq 1) { Set-CardValue $script:HeroCard '1 mise à jour à faire' $sub $script:C.Warn }
        else { Set-CardValue $script:HeroCard ("$n mises à jour à faire") $sub $script:C.Warn }
    }
    try {
        $ico = New-BadgeIcon $n
        if ($ico) {
            $old = $script:BadgeIcon
            $script:BadgeIcon = $ico
            $script:Form.Icon = $ico
            if ($script:Tray) {
                $script:Tray.Icon = $ico
                if ($n -eq 0) { $script:Tray.Text = 'PC Update Hub : tout est à jour' }
                elseif ($n -eq 1) { $script:Tray.Text = 'PC Update Hub : 1 mise à jour à faire' }
                else { $script:Tray.Text = ('PC Update Hub : {0} mises à jour à faire' -f $n) }
            }
            if ($old) { $old.Dispose() }
        }
    } catch {}
    if ($script:Tray -and $n -gt $script:LastNotified -and $n -gt 0 -and -not $script:Form.Visible) {
        $msg = "$n mises à jour à faire. Clique ici pour les voir."
        if ($n -eq 1) { $msg = '1 mise à jour à faire. Clique ici pour la voir.' }
        try { $script:Tray.ShowBalloonTip(8000, 'PC Update Hub', $msg, [System.Windows.Forms.ToolTipIcon]::Info) } catch {}
    }
    $script:LastNotified = $n
}

# --- sobriete : priorite basse + memoire rendue quand la fenetre est cachee ---
$script:LastTrim = Get-Date
function Set-LowProfile([bool]$low) {
    try {
        $p = [System.Diagnostics.Process]::GetCurrentProcess()
        if ($low) { $p.PriorityClass = [System.Diagnostics.ProcessPriorityClass]::BelowNormal } else { $p.PriorityClass = [System.Diagnostics.ProcessPriorityClass]::Normal }
    } catch {}
}
function Trim-Memory {
    try {
        [GC]::Collect(); [GC]::WaitForPendingFinalizers(); [GC]::Collect()
        $p = [System.Diagnostics.Process]::GetCurrentProcess()
        [void][Win32.Mem]::EmptyWorkingSet($p.Handle)
        $script:LastTrim = Get-Date
    } catch {}
}

function Show-MainWindow {
    Set-LowProfile $false
    $script:Form.ShowInTaskbar = $true
    $script:Form.Opacity = 1
    $script:Form.Show()
    $script:Form.WindowState = 'Normal'
    $script:Form.Activate()
    $script:Form.BringToFront()
}

function Quit-App {
    $script:Quitting = $true
    $script:Form.Close()
}

function Start-BackgroundCycle {
    if ($script:Busy -or $script:AppBusy -or ($script:AppState -in @('checking', 'downloading', 'restarting'))) {
        $script:NextCycle = (Get-Date).AddMinutes(10)
        return
    }
    $hours = [Math]::Max(1, [int]$script:Settings.CheckEveryHours)
    $script:NextCycle = (Get-Date).AddHours($hours)
    $script:StartupScanDone = $false
    try { Scan-Drivers; $script:DrvScanned = $true } catch {}
    if ($script:AppState -eq 'idle') { Start-AppCheck $false } else { Start-StartupScan }
}

# --- icone pres de l'horloge ---
$script:Tray = New-Object System.Windows.Forms.NotifyIcon
if ($script:Form.Icon) { $script:Tray.Icon = $script:Form.Icon } else { $script:Tray.Icon = [System.Drawing.SystemIcons]::Application }
$script:Tray.Text = 'PC Update Hub'
$trayMenu = New-Object System.Windows.Forms.ContextMenuStrip
$miOpen = $trayMenu.Items.Add('Ouvrir PC Update Hub')
$miOpen.Add_Click({ Show-MainWindow })
$miScan = $trayMenu.Items.Add('Rechercher maintenant')
$miScan.Add_Click({ Start-BackgroundCycle })
[void]$trayMenu.Items.Add('-')
$miQuit = $trayMenu.Items.Add('Quitter')
$miQuit.Add_Click({ Quit-App })
$script:Tray.ContextMenuStrip = $trayMenu
$script:Tray.Add_DoubleClick({ Show-MainWindow })
$script:Tray.Add_BalloonTipClicked({ Show-MainWindow })
$script:Tray.Visible = $true

# ============================================================
#  MINUTEURS
# ============================================================
$script:JobTimer = New-Object System.Windows.Forms.Timer
$script:JobTimer.Interval = 700
$script:JobTimer.Add_Tick({
    if ($script:Current) {
        Show-Log (Read-LiveLog $script:Current.File)
        if ($script:Current.Proc.HasExited) { Complete-Job }
    }
})

$script:NetTimer = New-Object System.Windows.Forms.Timer
$script:NetTimer.Interval = 400
$script:NetTimer.Add_Tick({ Handle-NetTick })

$script:AnimTimer = New-Object System.Windows.Forms.Timer
$script:AnimTimer.Interval = 33
$script:AnimTimer.Add_Tick({
    if ($script:Busy -or $script:AppBusy -or $script:SpaceBusy) {
        if ($script:Form.Visible -and $script:Form.WindowState -ne 'Minimized') {
            $script:Phase = [single](($script:Phase + 8) % [Math]::Max(100, $script:Banner.Width))
            $script:Banner.Invalidate()
        }
    } else {
        $script:AnimTimer.Stop()
        $script:Banner.Invalidate()
    }
})

$script:CycleTimer = New-Object System.Windows.Forms.Timer
$script:CycleTimer.Interval = 2000
$script:CycleTimer.Add_Tick({
    if ($script:ShowEvent -and $script:ShowEvent.WaitOne(0)) {
        Show-MainWindow
        if ($script:AppState -eq 'idle' -and -not $script:Busy) { Start-AppCheck $false }
    }
    if ((Get-Date) -ge $script:NextCycle) { Start-BackgroundCycle }
    if (-not $script:Form.Visible -and -not $script:Busy -and -not $script:AppBusy -and ((Get-Date) - $script:LastTrim).TotalMinutes -ge 3) { Trim-Memory }
})

$script:FirstTimer = New-Object System.Windows.Forms.Timer
$script:FirstTimer.Interval = 700
$script:FirstTimer.Add_Tick({
    $script:FirstTimer.Stop()
    if (-not $script:Bg -and -not $script:Settings.AutostartAsked) {
        $script:Settings.AutostartAsked = $true
        Save-Settings
        $q = 'PC Update Hub peut démarrer avec Windows et rester actif près de l''horloge : il cherche alors les mises à jour tout seul et te prévient avec une pastille numérotée.' + "`n`n" + 'Activer cette surveillance automatique ?'
        $ans = [System.Windows.Forms.MessageBox]::Show($q, 'PC Update Hub', 'YesNo', 'Question')
        if ($ans -eq 'Yes') {
            if (Set-Autostart $true) {
                $script:NoEvents = $true; $chkAuto.Checked = $true; $script:NoEvents = $false
                $chkBg.Checked = $true
            }
        }
    }
    if (Test-Autostart) { [void](Set-Autostart $true) }
    $script:NextCycle = (Get-Date).AddYears(1)
    Start-BackgroundCycle
})

# ============================================================
#  DEMARRAGE
# ============================================================
$script:Form.Add_Shown({
    Set-DarkChrome
    Update-Layout
    if ($script:Bg) {
        Set-LowProfile $true
        $script:Form.Hide()
        $script:Form.Opacity = 1
        $script:Form.ShowInTaskbar = $true
    }
    Show-Page 'dash'
    Set-Status 'Détection du matériel...' ''
    try { $script:Form.Refresh() } catch {}
    try { Refresh-Hardware } catch {}
    Set-Status 'Prêt' ('PC Update Hub version ' + $script:AppVersion)
    $script:AppAuto = [bool]$script:Settings.AutoUpdateApp
    Update-Badge
    $script:NextCycle = (Get-Date).AddYears(1)
    $script:CycleTimer.Start()
    $script:FirstTimer.Start()
})

$script:Form.Add_FormClosing({
    param($s, $e)
    if (-not $script:Quitting -and $script:Settings.RunInBackground -and $e.CloseReason -eq [System.Windows.Forms.CloseReason]::UserClosing) {
        $e.Cancel = $true
        $script:Form.Hide()
        Set-LowProfile $true
        Trim-Memory
        if (-not $script:HintShown) {
            $script:HintShown = $true
            try { $script:Tray.ShowBalloonTip(5000, 'PC Update Hub', 'Je reste actif près de l''horloge et je te préviens des mises à jour. Clic droit sur l''icône pour quitter.', [System.Windows.Forms.ToolTipIcon]::Info) } catch {}
        }
        return
    }
    try {
        $script:UninstTimer.Stop(); $script:JobTimer.Stop(); $script:NetTimer.Stop(); $script:AnimTimer.Stop(); $script:CycleTimer.Stop(); $script:FirstTimer.Stop()
        if ($script:Current -and $script:Current.Proc -and -not $script:Current.Proc.HasExited) { $script:Current.Proc.Kill() }
    } catch {}
    try { $script:Tray.Visible = $false; $script:Tray.Dispose() } catch {}
})

if ($script:Bg) {
    $script:Form.Opacity = 0
    $script:Form.ShowInTaskbar = $false
}

try {
    [System.Windows.Forms.Application]::Run($script:Form)
} catch {
    [System.Windows.Forms.MessageBox]::Show("Erreur : " + $_.Exception.Message, "PC Update Hub", 'OK', 'Error') | Out-Null
}
