# ============================================================
#  PC Update Hub  -  v2
#  Detecte le matériel, centralise les mises à jour, et se met
#  a jour tout seul depuis GitHub.
#  Lancer avec "Lancer PC Update Hub.bat" (double-clic).
# ============================================================
$script:AppVersion = '2.1.1'
$script:RepoRawUrl = 'https://raw.githubusercontent.com/bastou12345/pc-update-hub/main'
$script:ScriptPath = $PSCommandPath

# --- Nettete sur ecrans haute resolution (avant toute fenetre) ---
try {
    Add-Type -Namespace Win32 -Name Dpi -MemberDefinition '[DllImport("user32.dll")] public static extern bool SetProcessDPIAware();'
    [Win32.Dpi]::SetProcessDPIAware() | Out-Null
} catch {}

# --- Relance automatique en administrateur ---
$isAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
if (-not $isAdmin) {
    try {
        Start-Process powershell -Verb RunAs -WindowStyle Hidden -ArgumentList "-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File `"$PSCommandPath`""
    } catch {}
    exit
}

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
$script:Settings     = @{ AutoUpdateApp = $true; AutoScanSoftware = $true; LastAutoTarget = '' }

function Load-Settings {
    try {
        if (Test-Path $script:SettingsFile) {
            $o = Get-Content $script:SettingsFile -Raw -Encoding UTF8 | ConvertFrom-Json
            foreach ($k in @('AutoUpdateApp', 'AutoScanSoftware')) {
                if ($null -ne $o.$k) { $script:Settings[$k] = [bool]$o.$k }
            }
            if ($null -ne $o.LastAutoTarget) { $script:Settings.LastAutoTarget = [string]$o.LastAutoTarget }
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
        Graphique = @(); Memoire = ''; Stockage = @()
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
    $active = ($script:Busy -or $script:AppBusy)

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

function Add-Job([string]$title, [string]$wingetArgs, [string]$kind) {
    $script:Queue.Enqueue(@{ Title = $title; Args = $wingetArgs; Kind = $kind; File = $null; Proc = $null })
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
    } elseif ($job.Kind -eq 'upgrade') {
        if ($code -eq 0) { $script:OkCount++ } else { $script:FailCount++ }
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
        Set-Status 'Terminé avec des avertissements' ("{0} réussie(s), {1} à revoir (voir le journal)." -f $script:OkCount, $script:FailCount)
    } elseif ($script:OkCount -gt 0) {
        $script:StatusColor = $script:C.Good
        Set-Status 'Mises à jour terminées' ("{0} logiciel(s) mis à jour." -f $script:OkCount)
    } else {
        $script:StatusColor = $script:C.Good
        $n = @($script:Updates).Count
        if ($n -gt 0) { Set-Status 'Recherche terminée' ("{0} mise(s) à jour disponible(s)." -f $n) }
        else { Set-Status 'Tout est à jour' 'Aucun logiciel à mettre à jour.' }
    }
    $script:Banner.Invalidate()
}

function Update-SoftwareView {
    $n = @($script:Updates).Count
    if ($script:ListView) {
        $script:ListView.BeginUpdate()
        $script:ListView.Items.Clear()
        foreach ($u in $script:Updates) {
            $li = New-Object System.Windows.Forms.ListViewItem $u.Name
            [void]$li.SubItems.Add($u.Version)
            [void]$li.SubItems.Add($u.Available)
            [void]$li.SubItems.Add($u.Id)
            $li.Tag = $u.Id
            $li.Checked = $true
            [void]$script:ListView.Items.Add($li)
        }
        $script:ListView.EndUpdate()
    }
    if ($script:HeroCard) {
        if ($n -gt 0) {
            $txt = if ($n -eq 1) { '1 mise à jour disponible' } else { "$n mises à jour disponibles" }
            Set-CardValue $script:HeroCard $txt ("Dernière recherche : {0:HH:mm}" -f (Get-Date))
        } else {
            Set-CardValue $script:HeroCard 'Tout est à jour' ("Dernière recherche : {0:HH:mm}" -f (Get-Date))
        }
    }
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
            Add-Job ("Mise à jour : " + $u.Name) ('upgrade --id ' + $u.Id + ' --exact ' + $script:CommonArgs) 'upgrade'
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
        Add-Job 'Mise à jour de tous les logiciels' ('upgrade --all ' + $script:CommonArgs) 'upgrade'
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
            Start-Process powershell -ArgumentList ('-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File "' + $script:ScriptPath + '"') -WindowStyle Hidden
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

$script:HeroCard = New-Card 820 128 'Mises à jour des logiciels' 'Recherche en cours...' 26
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
$tiles.Size = New-Object System.Drawing.Size(900, 320)
$tiles.Anchor = 'Top, Left, Right, Bottom'
$tiles.BackColor = $script:C.Bg
$tiles.WrapContents = $true
$tiles.AutoScroll = $true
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
    Set-CardValue $script:TileDisk (($hw.Stockage | ForEach-Object { ($_ -split ' - ')[0] + ' - ' + ($_ -split ' - ')[1] }) -join "`n") ''
    Set-CardValue $script:TileOs $hw.Windows ''
    if ($script:HwBox) { $script:HwBox.Text = (Format-HardwareText $hw) }
}

function Refresh-Hardware {
    $script:Hw = Get-HardwareInfo
    Update-Dashboard
}

# ---------- Page : Logiciels ----------
$pgSoft = New-Page 'soft'
New-Heading $pgSoft 'Logiciels' 'Les applications installées qui ont une version plus récente (via winget).'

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
[void]$script:ListView.Columns.Add('Logiciel', 330)
[void]$script:ListView.Columns.Add('Version actuelle', 140)
[void]$script:ListView.Columns.Add('Disponible', 140)
[void]$script:ListView.Columns.Add('Identifiant', 260)
$script:ListView.Location = New-Object System.Drawing.Point(34, 152)
$script:ListView.Size = New-Object System.Drawing.Size(900, 250)
$script:ListView.Anchor = 'Top, Left, Right'
$pgSoft.Controls.Add($script:ListView)

$logLbl = New-Object System.Windows.Forms.Label
$logLbl.Text = 'Journal'
$logLbl.Font = New-Object System.Drawing.Font('Segoe UI Semibold', 11)
$logLbl.ForeColor = $script:C.Muted
$logLbl.AutoSize = $true
$logLbl.Location = New-Object System.Drawing.Point(34, 414)
$logLbl.Anchor = 'Left, Bottom'
$pgSoft.Controls.Add($logLbl)

$script:LogBox = New-Object System.Windows.Forms.TextBox
$script:LogBox.Multiline = $true
$script:LogBox.ReadOnly = $true
$script:LogBox.ScrollBars = 'Both'
$script:LogBox.WordWrap = $false
$script:LogBox.Font = New-Object System.Drawing.Font('Consolas', 9.5)
$script:LogBox.BackColor = (Rgb 10 11 16)
$script:LogBox.ForeColor = (Rgb 190 240 210)
$script:LogBox.BorderStyle = 'None'
$script:LogBox.Location = New-Object System.Drawing.Point(34, 440)
$script:LogBox.Size = New-Object System.Drawing.Size(900, 150)
$script:LogBox.Anchor = 'Top, Bottom, Left, Right'
$pgSoft.Controls.Add($script:LogBox)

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

function Scan-Drivers {
    $script:Form.Cursor = [System.Windows.Forms.Cursors]::WaitCursor
    try {
        Set-Status 'Analyse des pilotes...' 'Lecture des versions installées et du catalogue en ligne.'
        $script:Form.Refresh()
        $inst = Get-InstalledDrivers
        $cat = Get-DriverCatalog
        $catOk = ($cat -and ([string]$cat.board -eq [string]$script:BoardProduct))
        $todo = 0
        foreach ($k in @('gpu', 'chipset', 'bios', 'audio', 'lan', 'wifi')) {
            $card = $script:DrvCards[$k]
            $btn = $card.Tag.Button
            $iv = ''; $name = ''
            if ($inst.ContainsKey($k)) { $iv = [string]$inst[$k].Version; $name = [string]$inst[$k].Name }
            $lv = ''; $ld = ''; $url = ''
            if ($catOk) {
                $latest = $cat.items.$k
                if ($latest) { $lv = [string]$latest.version; $ld = [string]$latest.date; $url = [string]$latest.url }
            }
            $script:DrvResult[$k] = @{ Url = $url; Latest = $lv }
            $shownInst = 'non détectée'
            if ($iv) { $shownInst = $iv }
            $line1 = 'Installée : ' + $shownInst
            if ($lv) { $line1 += '     Dernière : ' + $lv }
            $short = $name
            if ($short.Length -gt 34) { $short = $short.Substring(0, 34) + '...' }
            $line2 = $short
            if ($ld) { $line2 = 'Publiée le ' + (Format-ShortDate $ld) + '  -  ' + $short }
            $sub = $line1 + "`n" + $line2

            if (-not $catOk) {
                Set-CardValue $card 'Catalogue indisponible' $sub $script:C.Muted
                $btn.Enabled = ($k -eq 'gpu')
                continue
            }
            $cmp = Compare-DriverVersion $k $iv $lv
            if ($k -eq 'gpu') { $btn.Text = 'Ouvrir la page NVIDIA' } else { $btn.Text = 'Télécharger la v' + $lv }
            if ($null -eq $cmp) {
                if ($iv) { Set-CardValue $card 'À vérifier' $sub $script:C.Warn }
                else { Set-CardValue $card 'Version installée non détectée' $sub $script:C.Warn }
                $btn.Enabled = $true
            } elseif ($cmp -eq 0) {
                Set-CardValue $card 'À jour' $sub $script:C.Good
                $btn.Enabled = $false
                $btn.Text = 'Rien à faire'
            } elseif ($cmp -gt 0) {
                Set-CardValue $card 'Plus récent que le site' $sub $script:C.Good
                $btn.Enabled = $false
                $btn.Text = 'Rien à faire'
            } else {
                Set-CardValue $card 'Mise à jour disponible' $sub $script:C.Warn
                $btn.Enabled = $true
                $todo++
            }
        }
        if (-not $cat) {
            Set-Status 'Catalogue en ligne inaccessible' 'Vérifie ta connexion. Les versions installées sont quand même affichées.'
            Show-DriverInfo 'Impossible de lire le catalogue des dernières versions (GitHub).'
        } elseif (-not $catOk) {
            Set-Status 'Matériel non couvert par le catalogue' ('Le catalogue est prévu pour : ' + [string]$cat.board + '. Ta carte : ' + [string]$script:BoardProduct)
            Show-DriverInfo ('Le catalogue de pilotes est prévu pour la carte ' + [string]$cat.board + ', pas pour ' + [string]$script:BoardProduct + '.')
        } elseif ($todo -gt 0) {
            Set-Status 'Analyse des pilotes terminée' ("$todo mise(s) à jour disponible(s). Clique sur Télécharger dans la case concernée.")
        } else {
            Set-Status 'Analyse des pilotes terminée' 'Tous tes pilotes suivis sont à jour.'
        }
    } finally {
        $script:Form.Cursor = [System.Windows.Forms.Cursors]::Default
    }
}

function Open-DriverDownload([string]$key) {
    if ($key -eq 'gpu') { Open-GpuDriver; return }
    $res = $script:DrvResult[$key]
    if (-not $res -or -not $res.Url) { Show-DriverInfo 'Lien indisponible : clique sur Analyser mes pilotes (connexion requise).'; return }
    if ($res.Url -notmatch '^https://(download\.gigabyte\.com|www\.nvidia\.com|www\.amd\.com)/') { Show-DriverInfo 'Lien refusé (domaine non autorisé).'; return }
    if ($key -eq 'bios') {
        $msg = "Tu vas télécharger le BIOS " + $res.Latest + ".`n`nMise à jour du BIOS : à faire uniquement si nécessaire, PC branché, sans jamais l'éteindre pendant l'opération.`n`nContinuer ?"
        $ans = [System.Windows.Forms.MessageBox]::Show($msg, 'Mise à jour du BIOS', 'YesNo', 'Warning')
        if ($ans -ne 'Yes') { return }
    }
    Start-Process $res.Url
    if ($key -eq 'bios') {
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
$drvFlow.Location = New-Object System.Drawing.Point(34, 152)
$drvFlow.Size = New-Object System.Drawing.Size(900, 430)
$drvFlow.Anchor = 'Top, Left, Right, Bottom'
$drvFlow.BackColor = $script:C.Bg
$drvFlow.WrapContents = $true
$drvFlow.AutoScroll = $true
$pgDrv.Controls.Add($drvFlow)

function New-DriverCard([string]$key, [string]$title) {
    $c = New-Card 420 150 $title 'Clique sur Analyser mes pilotes' 11.5
    $c.Tag.Reserve = 50
    $c.Tag.Color = $script:C.Muted
    $b = New-FlatButton 'Télécharger' 270 36 $true
    $b.Tag = $key
    $b.Location = New-Object System.Drawing.Point(18, 106)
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

$script:DriverMsg = New-Object System.Windows.Forms.Label
$script:DriverMsg.Text = ''
$script:DriverMsg.ForeColor = $script:C.Muted
$script:DriverMsg.Font = New-Object System.Drawing.Font('Segoe UI', 10)
$script:DriverMsg.Location = New-Object System.Drawing.Point(34, 590)
$script:DriverMsg.Size = New-Object System.Drawing.Size(880, 64)
$script:DriverMsg.Anchor = 'Left, Right, Bottom'
$pgDrv.Controls.Add($script:DriverMsg)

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
$script:HwBox.Anchor = 'Top, Left, Right'
$pgHw.Controls.Add($script:HwBox)

$btnRefresh = New-FlatButton 'Actualiser' 140 38 $false
$btnRefresh.Location = New-Object System.Drawing.Point(34, 100)
$btnRefresh.Add_Click({ Refresh-Hardware; Set-Status 'Matériel actualisé' '' })
$pgHw.Controls.Add($btnRefresh)
$btnReport = New-FlatButton 'Enregistrer le rapport sur le Bureau' 320 38 $true
$btnReport.Location = New-Object System.Drawing.Point(184, 100)
$btnReport.Add_Click({ Save-Report })
$pgHw.Controls.Add($btnReport)

# ---------- Page : Paramètres ----------
$pgSet = New-Page 'settings'
New-Heading $pgSet 'Paramètres' 'Mises à jour automatiques et informations sur l application.'

$chkApp = New-Object System.Windows.Forms.CheckBox
$chkApp.Text = 'Mettre à jour PC Update Hub automatiquement au démarrage'
$chkApp.Checked = [bool]$script:Settings.AutoUpdateApp
$chkApp.AutoSize = $true
$chkApp.Font = New-Object System.Drawing.Font('Segoe UI', 11)
$chkApp.ForeColor = $script:C.Text
$chkApp.Location = New-Object System.Drawing.Point(36, 112)
$chkApp.Add_CheckedChanged({ $script:Settings.AutoUpdateApp = $chkApp.Checked; Save-Settings })
$pgSet.Controls.Add($chkApp)

$chkScan = New-Object System.Windows.Forms.CheckBox
$chkScan.Text = 'Rechercher les mises à jour des logiciels au démarrage'
$chkScan.Checked = [bool]$script:Settings.AutoScanSoftware
$chkScan.AutoSize = $true
$chkScan.Font = New-Object System.Drawing.Font('Segoe UI', 11)
$chkScan.ForeColor = $script:C.Text
$chkScan.Location = New-Object System.Drawing.Point(36, 148)
$chkScan.Add_CheckedChanged({ $script:Settings.AutoScanSoftware = $chkScan.Checked; Save-Settings })
$pgSet.Controls.Add($chkScan)

$btnCheckApp = New-FlatButton "Vérifier les mises à jour de l'application" 380 40 $true
$btnCheckApp.Location = New-Object System.Drawing.Point(36, 200)
$btnCheckApp.Add_Click({ Start-AppCheck $true })
$pgSet.Controls.Add($btnCheckApp)

$about = New-Object System.Windows.Forms.Label
$about.Text = ("Version installée : {0}`r`nSource des mises à jour : {1}`r`nDonnées : {2}" -f $script:AppVersion, $script:RepoRawUrl, $script:DataDir)
$about.ForeColor = $script:C.Muted
$about.Font = New-Object System.Drawing.Font('Segoe UI', 10)
$about.AutoSize = $true
$about.Location = New-Object System.Drawing.Point(36, 270)
$pgSet.Controls.Add($about)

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
New-NavButton 'Paramètres' 'settings' 310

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
    if ($script:Busy -or $script:AppBusy) {
        $script:Phase = [single](($script:Phase + 8) % [Math]::Max(100, $script:Banner.Width))
        $script:Banner.Invalidate()
    }
})
$script:AnimTimer.Start()

# ============================================================
#  DEMARRAGE
# ============================================================
$script:Form.Add_Shown({
    Show-Page 'dash'
    Set-Status 'Détection du matériel...' ''
    $script:Form.Refresh()
    try { Refresh-Hardware } catch {}
    Set-Status 'Prêt' ('PC Update Hub version ' + $script:AppVersion)
    $script:AppAuto = [bool]$script:Settings.AutoUpdateApp
    Start-AppCheck $false
})

$script:Form.Add_FormClosing({
    try {
        $script:JobTimer.Stop(); $script:NetTimer.Stop(); $script:AnimTimer.Stop()
        if ($script:Current -and $script:Current.Proc -and -not $script:Current.Proc.HasExited) { $script:Current.Proc.Kill() }
    } catch {}
})

try {
    [void]$script:Form.ShowDialog()
} catch {
    [System.Windows.Forms.MessageBox]::Show("Erreur : " + $_.Exception.Message, "PC Update Hub", 'OK', 'Error') | Out-Null
}
