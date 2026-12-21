<#
  Runner Cache Cleaner  (any Windows 10 / 11 PC)
  Finds shader / pipeline caches left by Xbox Series runners, their launchers and
  console recomps, lists them, and clears only the ones you pick.

  - Scanning changes nothing.
  - Only cache folders can be cleared. Saves, settings, mods, programs and game
    files are never deleted; they are listed at the end for information.
  - Saves can be backed up to a folder you choose; every copy is verified.
  - Deleting never follows junctions or symbolic links.

  Scans the Windows account that runs it, plus every fixed drive.

  Easiest:        double-click RunnerCacheCleaner.cmd (keep both files together)
  Run:            powershell -ExecutionPolicy Bypass -File .\RunnerCacheCleaner.ps1
  List only:      ... -ListOnly
  Back up saves:  ... -BackupTo "E:\SaveBackups"   (backs up, then exits)
  Limit search:   ... -ScanPath "D:\Games,E:\Ports"
#>
[CmdletBinding()]
param(
    [switch]$ListOnly,
    [string[]]$ScanPath,
    [string]$BackupTo,
    [int]$Depth = 5
)
$ErrorActionPreference = 'Stop'
# "powershell -File" passes a list as one text and leaves a stray quote after "E:\"
if ($ScanPath) {
    $ScanPath = @($ScanPath | ForEach-Object { $_ -split ',' } | ForEach-Object { $_.Trim().Trim('"') } |
        Where-Object { $_ } | ForEach-Object { if ($_ -match '^[A-Za-z]:$') { "$_\" } else { $_ } })
    foreach ($s in $ScanPath) { if (-not [IO.Directory]::Exists($s)) { Write-Host "Folder not found: $s" -ForegroundColor Red; exit 1 } }
}

# ---------------------------------------------------------------- definitions
$L = $env:LOCALAPPDATA
$R = $env:APPDATA
$Docs = [Environment]::GetFolderPath('MyDocuments')

# Known per-user folders. Several runners share "larp", hence its label.
$Known = @(
    @('Vodka (launcher app)',               $R, 'app.skuza.vodka'),
    @('Vodka (launcher app)',               $L, 'app.skuza.vodka'),
    @('larp shared (Vodka/LarpCity/LMB..)', $L, 'larp'),
    @('LARP More Better (LMB)',             $L, 'larp-more-better'),
    @('larp-frontier',                      $L, 'larp-frontier'),
    @('LarpCity (Americas Launcher)',       $L, 'CNF-Larp-Community'),
    @('Original CNF',                       $L, 'CNF-Larp'),
    @('Larp-AMD',                           $L, 'CNF-Larp-AMD'),
    @('GIMZZY',                             $R, 'GimzzyLarp'),
    @('Darner / Portheon / KLBF',           $L, 'darner'),
    @('VIctory / FoxHound',                 $L, 'victory'),
    @('VIctory-Bogdy',                      $L, 'VIctoryBogdy'),
    @('FoxHound',                           $L, 'foxhound'),
    @('Americas Launcher',                  $L, 'AmericasLauncher'),
    @('ViceLauncher',                       $L, 'ViceLauncher'),
    @('Unleashed Recompiled',               $R, 'UnleashedRecomp')
)
# Anything else in AppData that looks related (forks, renamed builds, recomps)
$DocRecomps = New-Object 'Collections.Generic.HashSet[string]'
$FuzzyName = 'larp|vodka|darner|victory|gimzzy|foxhound|minixs|xsemu|worldsmith|portheon|klbf|americaslauncher|vicelauncher|vilauncher|recomp'

# Programs that identify a portable copy anywhere on disk
$ExeMap = [ordered]@{
    '^vodka(-launcher)?\.exe$'           = 'Vodka (portable)'
    '^larp-znver5\.exe$'                 = 'LMB / larp (portable)'
    '^larp(-launcher)?\.exe$'            = 'larp-based runner (portable)'
    '^darner\.exe$'                      = 'Darner (portable)'
    '^victory\.exe$'                     = 'VIctory (portable)'
    '^foxhound\.exe$'                    = 'FoxHound (portable)'
    '^(minixs|xsemu)\.exe$'              = 'MiniXS / XSEmu (portable)'
    '^(AmericasLauncher|ViceLauncher|VILauncher)\.exe$' = 'Launcher (portable)'
    '^xenia.*\.exe$'                     = 'Xenia'
    'recomp(iled|ilation)?([-_. \d].*)?\.exe$' = 'Recomp'
}
$CacheName  = '^(cache|cache[-_].+|shader[-_ ]?cache|pipeline[-_ ]?cache|.+\.larp-cache)$'
$SaveName   = '^(saves?|savedata|mlsave|data|storage|profiles?|content|7952987A)$'
$NoDescend  = '^(\.git|src|crates|docs|node_modules|deps|incremental|\.fingerprint|EBWebView|game|mods)$'
$SkipOnDisk = '^(Windows|Windows\.old|\$.*|System Volume Information|Recovery|ProgramData|AppData|WindowsApps|WinSxS|steamapps|node_modules|\.git|\.cargo|\.rustup)$'
$RunnerProc = '^(vodka|larp|darner|victory|foxhound|minixs|xsemu|game_scarlett_master|AmericasLauncher|ViceLauncher|VILauncher|xenia)|recomp'

# ------------------------------------------------------------------- helpers
function Test-Link([IO.FileSystemInfo]$i) {
    if (-not ($i.Attributes -band [IO.FileAttributes]::ReparsePoint)) { return $false }
    # OneDrive folders are reparse points too, so check for a real link
    try { $t = (Get-Item -LiteralPath $i.FullName -Force).LinkType } catch { return $true }
    return ($t -eq 'Junction' -or $t -eq 'SymbolicLink')
}
# "C:\" trimmed to "C:" would mean the current folder, so whole drives are never a runner
function Test-DriveRoot([string]$p) { return (-not [IO.Path]::GetDirectoryName([IO.Path]::GetFullPath($p))) }
function Get-Dirs([string]$p) {
    try { $d = (New-Object IO.DirectoryInfo $p).GetDirectories() } catch { return }
    foreach ($x in $d) { if (-not (Test-Link $x)) { $x } }
}
function Get-Files([string]$p) {
    try { (New-Object IO.DirectoryInfo $p).GetFiles() } catch { }
}
function Measure-Tree([string]$p) {
    $bytes = [long]0; $n = 0
    if ([IO.File]::Exists($p)) { return @((New-Object IO.FileInfo $p).Length, 1) }
    $stack = New-Object 'Collections.Generic.Stack[string]'; $stack.Push($p)
    while ($stack.Count) {
        $c = $stack.Pop()
        foreach ($f in (Get-Files $c)) { $bytes += $f.Length; $n++ }
        foreach ($d in (Get-Dirs $c)) { $stack.Push($d.FullName) }
    }
    return @($bytes, $n)
}
function Format-Size([long]$b) {
    if ($b -ge 1GB) { return ('{0:N2} GB' -f ($b / 1GB)) }
    if ($b -ge 1MB) { return ('{0:N1} MB' -f ($b / 1MB)) }
    return ('{0:N0} KB' -f [math]::Ceiling($b / 1KB))
}
function Find-CacheDirs([string]$root, [int]$max) {
    $queue = New-Object 'Collections.Generic.Queue[object]'; $queue.Enqueue(@($root, 0))
    while ($queue.Count) {
        $q = $queue.Dequeue()
        foreach ($d in (Get-Dirs $q[0])) {
            if ($d.Name -match $CacheName) { $d.FullName }
            elseif ($d.Name -notmatch $NoDescend -and $d.Name -notmatch $SaveName -and $q[1] -lt $max -and
                # Portable copies (max 1) may sit in a general folder such as Downloads,
                # so only look inside the runner's own subfolders there
                ($max -ne 1 -or $d.Name -match '^(bin|userdata|user)$')) {
                $queue.Enqueue(@($d.FullName, ($q[1] + 1)))
            }
        }
    }
}

# --------------------------------------------------------------- scan results
function Add-Item2($runner, $kind, [string[]]$paths, $where, [bool]$shared) {
    $b = [long]0; $n = 0
    foreach ($p in $paths) { $m = Measure-Tree $p; $b += $m[0]; $n += $m[1] }
    if ($n -eq 0) { return }
    [void]$script:Items.Add([pscustomobject]@{
        Id = 0; Runner = $runner; Kind = $kind; Bytes = $b; Files = $n
        Paths = $paths; Where = $where; Shared = $shared })
}
# Splits one cache folder into Shaders / Pipelines / Images / Other.
# Strict = custom location with an unexpected name: only recognised parts count.
function Add-Cache($runner, [string]$path, [bool]$strict) {
    if (Test-DriveRoot $path) { return }
    $path = $path.TrimEnd('\', '/')
    if (-not $script:SeenCache.Add($path)) { return }
    $parts = @{ Shaders = @(); Pipelines = @(); Images = @(); Other = @() }
    foreach ($d in (Get-Dirs $path)) {
        if ($strict -and $d.Name -notmatch '^(shaders?|pipelines?|pso|dxil)$') { continue }
        if     ($d.Name -match 'pipelin|pso')  { $parts.Pipelines += $d.FullName }
        elseif ($d.Name -match 'shader|dxil')  { $parts.Shaders   += $d.FullName }
        elseif ($d.Name -match '^images?$')    { $parts.Images    += $d.FullName }
        elseif ($d.Name -notmatch $SaveName)   { $parts.Other     += $d.FullName }
    }
    if (-not $strict) { foreach ($f in (Get-Files $path)) { $parts.Other += $f.FullName } }
    foreach ($k in 'Shaders', 'Pipelines', 'Images', 'Other') {
        if ($parts[$k].Count) {
            $where = $path; if ($parts[$k].Count -eq 1) { $where = $parts[$k][0] }
            Add-Item2 $runner $k $parts[$k] $where $false
        }
    }
}
function Add-Root($runner, [string]$root, [int]$max) {
    if (-not [IO.Directory]::Exists($root) -or (Test-DriveRoot $root)) { return }
    $di = New-Object IO.DirectoryInfo $root
    if (Test-Link $di) {
        # The whole runner folder was moved elsewhere: scan the real one
        $t = [string]@((Get-Item -LiteralPath $root -Force).Target)[0]
        [void]$script:Links.Add("$root  ->  $t")
        if ($t -and [IO.Directory]::Exists($t) -and (Split-Path $t -Parent) -and
            -not (Test-Link (New-Object IO.DirectoryInfo $t))) { Add-Root $runner $t $max }
        return
    }
    $root = $di.FullName.TrimEnd('\', '/')
    if (-not $script:SeenRoot.Add($root)) { return }
    $script:Roots[$root] = $runner; $script:RootDepth[$root] = $max
    foreach ($c in (Find-CacheDirs $root $max)) {
        $name = $runner
        # Launchers keep one folder per runner: name that runner
        if ($c -match '[\\/](sources|ports)[\\/]([^\\/]+)[\\/]') { $name = "$($Matches[2]) (via launcher)" }
        Add-Cache $name $c $false
    }
}
function Invoke-Scan {
    $cmp = [StringComparer]::OrdinalIgnoreCase
    $script:Items     = New-Object Collections.ArrayList
    $script:Links     = New-Object Collections.ArrayList
    $script:SeenCache = New-Object 'Collections.Generic.HashSet[string]' ($cmp)
    $script:SeenRoot  = New-Object 'Collections.Generic.HashSet[string]' ($cmp)
    $script:Roots     = @{}
    $script:RootDepth = @{}

    Write-Host 'Checking known folders...'
    foreach ($k in $Known) { if ($k[1]) { Add-Root $k[0] (Join-Path $k[1] $k[2]) 5 } }
    foreach ($base in $L, $R) {
        if (-not $base) { continue }
        foreach ($d in (Get-Dirs $base)) {
            if ($d.Name -match $FuzzyName) { Add-Root $d.Name $d.FullName 5 }
        }
    }

    # Caches moved elsewhere through environment variables or Darner's folder file
    foreach ($scope in 'Process', 'User', 'Machine') {
        foreach ($v in 'LARP_CACHE_DIR', 'DARNER_CACHE_DIR', 'VICTORY_CACHE_DIR') {
            $p = [Environment]::GetEnvironmentVariable($v, $scope)
            if ($p -and [IO.Directory]::Exists($p)) {
                Add-Cache "Custom ($v)" $p ((Split-Path $p.TrimEnd('\', '/') -Leaf) -notmatch $CacheName)
            }
        }
        $p = [Environment]::GetEnvironmentVariable('DARNER_HOME', $scope)
        if ($p) { Add-Root 'Darner (DARNER_HOME)' $p 1 }
    }
    if ($L) {
        $ft = Join-Path (Join-Path $L 'darner') 'folders.txt'
        if ([IO.File]::Exists($ft)) {
            foreach ($line in [IO.File]::ReadAllLines($ft)) {
                if ($line -match '([A-Za-z]:\\[^"|<>*?]+)') {
                    $p = $Matches[1].Trim()
                    if ([IO.Directory]::Exists($p)) {
                        Add-Cache 'Darner (moved cache)' $p ((Split-Path $p.TrimEnd('\') -Leaf) -notmatch $CacheName)
                    }
                }
            }
        }
    }

    # Recomps built on ReXGlue / Xenia keep Documents\<game>\cache
    if ($Docs) {
        foreach ($d in (Get-Dirs $Docs)) {
            $c = Join-Path $d.FullName 'cache'
            # Remembered, so a recomp is still known after its cache was cleared
            if ($d.Name -match 'recomp|^xenia' -or $script:DocRecomps.Contains($d.FullName) -or
                ([IO.Directory]::Exists($c) -and
                 @(Get-Dirs $c | Where-Object { $_.Name -match 'shader|pipelin|regpu' }).Count)) {
                [void]$script:DocRecomps.Add($d.FullName)
                Add-Root "Recomp: $($d.Name)" $d.FullName 0
            }
        }
    }

    # Portable copies anywhere on the fixed drives
    $starts = $ScanPath
    if (-not $starts) {
        $starts = [IO.DriveInfo]::GetDrives() |
            Where-Object { $_.DriveType -eq 'Fixed' -and $_.IsReady } | ForEach-Object { $_.RootDirectory.FullName }
    }
    foreach ($s in $starts) {
        Write-Host "Searching $s for portable copies (can take a minute)..."
        $queue = New-Object 'Collections.Generic.Queue[object]'; $queue.Enqueue(@($s, 0))
        while ($queue.Count) {
            $q = $queue.Dequeue(); $dir = $q[0]
            $leaf = Split-Path $dir -Leaf
            $hit = $null
            try { $exes = [IO.Directory]::GetFiles($dir, '*.exe') } catch { $exes = @() }
            foreach ($e in $exes) {
                $en = [IO.Path]::GetFileName($e)
                foreach ($rx in $ExeMap.Keys) { if ($en -match $rx) { $hit = $ExeMap[$rx]; break } }
                if ($hit) { break }
            }
            if ($hit) {
                $root = $dir; if ($leaf -eq 'bin') { $root = Split-Path $dir -Parent }
                if ($hit -eq 'Recomp') { $hit = "Recomp: $(Split-Path $root -Leaf)" }
                Add-Root $hit $root 1
            }
            if ($q[1] -lt $Depth) {
                foreach ($d in (Get-Dirs $dir)) {
                    if ($d.Name -match '\.larp-cache$') { Add-Cache 'larp cache beside game' $d.FullName $false }
                    elseif ($d.Name -notmatch $SkipOnDisk -and $d.Name -notmatch $CacheName) {
                        $queue.Enqueue(@($d.FullName, ($q[1] + 1)))
                    }
                }
            }
        }
    }

    # Graphics driver caches: used by every game, so never part of "all"
    if ($L) {
        $low = Join-Path (Split-Path $L -Parent) 'LocalLow'
        $gpu = @(
            @('NVIDIA DirectX cache',  (Join-Path $L 'NVIDIA\DXCache')),
            @('NVIDIA DirectX cache',  (Join-Path $low 'NVIDIA\PerDriverVersion\DXCache')),
            @('NVIDIA GL/Vulkan cache',(Join-Path $L 'NVIDIA\GLCache')),
            @('AMD DirectX cache',     (Join-Path $L 'AMD\DxCache')),
            @('AMD DirectX cache',     (Join-Path $L 'AMD\DxcCache')),
            @('AMD Vulkan cache',      (Join-Path $L 'AMD\VkCache')),
            @('AMD OpenGL cache',      (Join-Path $L 'AMD\OglCache')),
            @('Intel cache',           (Join-Path $low 'Intel\ShaderCache')),
            @('Windows D3D cache',     (Join-Path $L 'D3DSCache')))
        foreach ($g in $gpu) {
            if ([IO.Directory]::Exists($g[1]) -and -not (Test-Link (New-Object IO.DirectoryInfo $g[1]))) {
                Add-Item2 $g[0] 'Driver' @($g[1]) $g[1] $true
            }
        }
    }

    $script:Items = @($script:Items | Sort-Object Shared, Runner, @{ Expression = 'Bytes'; Descending = $true })
    $i = 0; foreach ($x in $script:Items) { $i++; $x.Id = $i }
}

# ---------------------------------------------------------------------- output
function Show-Items {
    $last = ''
    Write-Host ''
    if (-not $Items.Count) { Write-Host 'No caches found.' -ForegroundColor Green }
    foreach ($x in $Items) {
        $h = $x.Runner; if ($x.Shared) { $h = 'SHARED BY ALL GAMES (not part of "all")' }
        if ($h -ne $last) {
            $sum = ($Items | Where-Object { ($x.Shared -and $_.Shared) -or (-not $x.Shared -and -not $_.Shared -and $_.Runner -eq $x.Runner) } |
                Measure-Object Bytes -Sum).Sum
            Write-Host "`n$h  [$(Format-Size $sum)]" -ForegroundColor Cyan; $last = $h
        }
        $k = $x.Kind; if ($x.Shared) { $k = $x.Runner }
        Write-Host ('  [{0,2}] {1,-10} {2,10} {3,8:N0} files  {4}' -f $x.Id, $k, (Format-Size $x.Bytes), $x.Files, $x.Where)
    }
    $own = ($Items | Where-Object { -not $_.Shared } | Measure-Object Bytes -Sum).Sum
    Write-Host "`nRunner and recomp caches in total: $(Format-Size ([long]$own))" -ForegroundColor Yellow
}
function Show-Kept {
    Write-Host "`nFolders that also hold programs, saves or settings (this script never deletes them):" -ForegroundColor Cyan
    foreach ($r in ($Roots.Keys | Sort-Object)) {
        $m = Measure-Tree $r
        Write-Host ('  {0,10}  {1}  ({2})' -f (Format-Size $m[0]), $r, $Roots[$r])
    }
    if (-not $Roots.Count) { Write-Host '  none' }
    foreach ($l in $Links) { Write-Host "  link: $l" }
}

# -------------------------------------------------------------------- deletion
function Remove-Tree([string]$p) {
    # Returns bytes freed; counts failures in $script:Failed. Links are not followed.
    $freed = [long]0
    if ([IO.File]::Exists($p)) { $files = @(New-Object IO.FileInfo $p); $dirs = @() }
    else {
        $files = New-Object Collections.ArrayList; $dirs = New-Object Collections.ArrayList
        $stack = New-Object 'Collections.Generic.Stack[string]'; $stack.Push($p)
        while ($stack.Count) {
            $c = $stack.Pop(); [void]$dirs.Add($c)
            foreach ($f in (Get-Files $c)) { [void]$files.Add($f) }
            foreach ($d in (Get-Dirs $c)) {
                if ($d.Name -match '^(saves?|savedata|7952987A)$') { Write-Host "  kept (looks like saves): $($d.FullName)" -ForegroundColor Yellow }
                else { $stack.Push($d.FullName) }
            }
        }
    }
    foreach ($f in $files) {
        try { $len = $f.Length; if ($f.IsReadOnly) { $f.IsReadOnly = $false }; $f.Delete(); $freed += $len }
        catch { $script:Failed++ }
    }
    for ($i = $dirs.Count - 1; $i -ge 0; $i--) {
        try { [IO.Directory]::Delete($dirs[$i], $false) } catch { }   # not empty: something was kept
    }
    return $freed
}
function Select-Items([string]$text) {
    $picked = @()
    foreach ($t in ($text -split ',')) {
        $t = $t.Trim(); if (-not $t) { continue }
        $m = @()
        if ($t -eq 'all') { $m = @($Items | Where-Object { -not $_.Shared }) }
        elseif ($t -match '^(\d{1,6})$') { $n = [int]$t; $m = @($Items | Where-Object { $_.Id -eq $n }) }
        elseif ($t -match '^(\d{1,6})\s*-\s*(\d{1,6})$') {
            $a = [int]$Matches[1]; $b = [int]$Matches[2]; $m = @($Items | Where-Object { $_.Id -ge $a -and $_.Id -le $b }) }
        elseif ($t -in 'shaders', 'pipelines', 'images', 'other') { $m = @($Items | Where-Object { -not $_.Shared -and $_.Kind -eq $t }) }
        else { $m = @($Items | Where-Object { -not $_.Shared -and $_.Runner.IndexOf($t, [StringComparison]::OrdinalIgnoreCase) -ge 0 }) }
        # One bad entry cancels the whole selection rather than guessing
        if (-not $m.Count) { Write-Host "Nothing matches '$t'. Nothing was selected." -ForegroundColor Red; return }
        $picked += $m
    }
    $picked | Sort-Object Id -Unique
}

# --------------------------------------------------------------- save backup
function Test-HasSaves([string]$p) {
    # True when a save folder or an 8-digit Xbox title ID is within 3 levels
    $queue = New-Object 'Collections.Generic.Queue[object]'; $queue.Enqueue(@($p, 0))
    while ($queue.Count) {
        $q = $queue.Dequeue()
        foreach ($d in (Get-Dirs $q[0])) {
            if ($d.Name -match '^([0-9A-F]{8}|saves?|savedata)$') { return $true }
            if ($q[1] -lt 2) { $queue.Enqueue(@($d.FullName, ($q[1] + 1))) }
        }
    }
    return $false
}
function Add-Save($runner, [string]$path, [string]$rel) {
    $path = $path.TrimEnd('\', '/')
    foreach ($s in $script:Saves) {   # already covered by a folder found earlier
        if (($path + '\').Replace('/', '\').StartsWith(($s.Path + '\').Replace('/', '\'), [StringComparison]::OrdinalIgnoreCase)) { return }
    }
    $files = @(Get-SaveFiles $path)
    if (-not $files.Count) { return }
    $b = [long]0; foreach ($f in $files) { $b += $f.Length }
    [void]$script:Saves.Add([pscustomobject]@{ Runner = $runner; Path = $path; Rel = $rel; Files = $files; Bytes = $b })
}
function Get-SaveFiles([string]$p) {
    if ([IO.File]::Exists($p)) { return (New-Object IO.FileInfo $p) }
    $stack = New-Object 'Collections.Generic.Stack[string]'; $stack.Push($p)
    while ($stack.Count) {
        $c = $stack.Pop()
        Get-Files $c
        foreach ($d in (Get-Dirs $c)) { if ($d.Name -notmatch $CacheName) { $stack.Push($d.FullName) } }
    }
}
function Find-Saves {
    $script:Saves = New-Object Collections.ArrayList
    $dirRx  = '^(data|data-profile\d+|saves?([._-].+)?|savedata|mlsave|storage|profiles|userdata|[0-9A-F]{8})$'
    $fileRx = '^(options|bindings|env|settings|native-bindings|darner-settings|game-dir|config|folders)\.(ini|txt|toml|json)$'
    foreach ($root in ($Roots.Keys | Sort-Object)) {
        $runner = $Roots[$root]; $max = $RootDepth[$root]
        # Recomp user folders: everything except the caches
        if ($max -ne 1 -and ($runner -match '^Recomp' -or (Split-Path $root -Leaf) -match 'recomp')) { Add-Save $runner $root ''; continue }

        $queue = New-Object 'Collections.Generic.Queue[object]'; $queue.Enqueue(@($root, 0, ''))
        while ($queue.Count) {
            $q = $queue.Dequeue()
            $hasGame = [IO.File]::Exists((Join-Path $q[0] 'game_scarlett_master.exe'))
            foreach ($f in (Get-Files $q[0])) {
                if ($f.Name -match $fileRx) { Add-Save $runner $f.FullName ($q[2] + $f.Name) }
            }
            try { $all = (New-Object IO.DirectoryInfo $q[0]).GetDirectories() } catch { continue }
            foreach ($d in $all) {
                $p = $d.FullName; $rel = $q[2] + $d.Name
                if (Test-Link $d) {
                    # Saves moved to another drive through a link: back up the real folder
                    if ($d.Name -notmatch $dirRx) { continue }
                    $p = [string]@((Get-Item -LiteralPath $p -Force).Target)[0]
                    if (-not $p -or -not [IO.Directory]::Exists($p)) { continue }
                }
                if ($d.Name -match $CacheName) { continue }
                if ($d.Name -match $dirRx) {
                    if ($max -eq 5) { Add-Save $runner $p $rel; continue }
                    # Portable copy: "data" may belong to the game itself, so check
                    if ($hasGame -and $d.Name -eq 'data') {
                        foreach ($t in (Get-Dirs $p)) { if ($t.Name -match '^[0-9A-F]{8}$') { Add-Save $runner $t.FullName "$rel\$($t.Name)" } }
                    }
                    elseif ($d.Name -match '^(saves?|savedata|mlsave|userdata)$' -or (Test-HasSaves $p)) { Add-Save $runner $p $rel }
                    continue
                }
                if ($d.Name -notmatch $NoDescend -and $q[1] -lt $max -and ($max -ne 1 -or $d.Name -match '^(bin|user)$')) {
                    $queue.Enqueue(@($p, ($q[1] + 1), "$rel\"))
                }
            }
        }
    }
    foreach ($v in 'LARP_DATA_DIR', 'DARNER_DATA_DIR', 'VICTORY_DATA_DIR') {
        foreach ($scope in 'Process', 'User', 'Machine') {
            $p = [Environment]::GetEnvironmentVariable($v, $scope)
            if ($p -and [IO.Directory]::Exists($p) -and (Split-Path $p -Parent) -and (Test-HasSaves $p)) { Add-Save "Custom ($v)" $p 'data' }
        }
    }
}
function Show-Saves {
    Write-Host "`nSaves and settings found:" -ForegroundColor Cyan
    if (-not $Saves.Count) { Write-Host '  none' }
    foreach ($s in $Saves) { Write-Host ('  {0,10} {1,6:N0} files  {2}  ({3})' -f (Format-Size $s.Bytes), $s.Files.Count, $s.Path, $s.Runner) }
}
function Get-Sha([string]$p) {
    $sha = [Security.Cryptography.SHA256]::Create(); $st = [IO.File]::Open($p, 'Open', 'Read', 'ReadWrite')
    try { [BitConverter]::ToString($sha.ComputeHash($st)) } finally { $st.Dispose(); $sha.Dispose() }
}
function Test-RunnersClosed {
    $run = @(Get-Process | Where-Object { $_.ProcessName -match $RunnerProc } | Select-Object -ExpandProperty ProcessName -Unique)
    if ($run.Count) { Write-Host "Close these first, then choose again: $($run -join ', ')" -ForegroundColor Red; return $false }
    return $true
}
function Backup-Saves([string]$dest) {
    # Returns $true only when every file was copied and verified
    if (-not (Test-RunnersClosed)) { return $false }
    $dest = [Environment]::ExpandEnvironmentVariables($dest.Trim().Trim('"'))
    if (-not [IO.Path]::IsPathRooted($dest) -or $dest -match '^[A-Za-z]:(?![\\/])|^[\\/][^\\/]') {
        if ($env:OS -eq 'Windows_NT') { Write-Host 'Please give a full path such as E:\SaveBackups. Nothing was copied.' -ForegroundColor Red; return $false }
    }
    $dest = [IO.Path]::GetFullPath($dest)
    foreach ($r in (@($Roots.Keys) + @($Saves | ForEach-Object { $_.Path }))) {
        if (($dest + '\').Replace('/', '\').StartsWith(($r + '\').Replace('/', '\'), [StringComparison]::OrdinalIgnoreCase)) {
            Write-Host "That is inside a runner folder ($r). Choose somewhere else. Nothing was copied." -ForegroundColor Red; return $false
        }
    }
    $folder = Join-Path $dest ('RunnerSaves_' + (Get-Date).ToString('yyyy-MM-dd_HHmmss', [Globalization.CultureInfo]::InvariantCulture))
    try { [void][IO.Directory]::CreateDirectory($folder) }
    catch { Write-Host "Cannot create $folder. Nothing was copied." -ForegroundColor Red; return $false }

    $log = New-Object Collections.ArrayList; $bad = 0; $ok = 0; $bytes = [long]0
    $names = @{}
    foreach ($s in $Saves) {
        if (-not $names.ContainsKey($s.Runner)) {
            $names[$s.Runner] = '{0:00}_{1}' -f ($names.Count + 1), (($s.Runner -replace '[^\w.-]+', '_').Trim('_', '.'))
        }
        # Two portable copies can share a runner name, so number the source folder too
        $n = $Saves.IndexOf($s) + 1
        $base = Join-Path (Join-Path $folder $names[$s.Runner]) ("$n" + '_' + (Split-Path $s.Path -Leaf))
        foreach ($f in $s.Files) {
            $relf = $f.FullName.Substring($s.Path.Length).TrimStart('\', '/')
            $to = $base; if ($relf) { $to = Join-Path $base $relf }
            $state = 'OK'
            try {
                [void][IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($to))
                [IO.File]::Copy($f.FullName, $to, $false)
                if ((Get-Sha $f.FullName) -ne (Get-Sha $to)) { throw 'copy does not match the original' }
                $ok++; $bytes += $f.Length
            }
            catch { $bad++; $state = "FAILED: $($_.Exception.Message)"; Write-Host "  failed: $($f.FullName)" -ForegroundColor Red }
            [void]$log.Add([pscustomobject]@{ Runner = $s.Runner; Original = $f.FullName; Backup = $to; Bytes = $f.Length; Status = $state })
        }
    }
    try { $log | Export-Csv -LiteralPath (Join-Path $folder 'backup-list.csv') -NoTypeInformation -Encoding UTF8 }
    catch { $bad++; Write-Host '  failed: could not write backup-list.csv' -ForegroundColor Red }
    if ($bad) { Write-Host "BACKUP INCOMPLETE: $bad problem(s), $ok files copied to $folder" -ForegroundColor Red; return $false }
    Write-Host "Backup complete: $ok files, $(Format-Size $bytes), all verified." -ForegroundColor Green
    Write-Host "Saved in: $folder"
    return $true
}
function Start-Backup {
    Find-Saves; Show-Saves
    if (-not $Saves.Count) { return }
    $def = Join-Path $Docs 'RunnerSaveBackups'
    Write-Host "`nWhere should the backup go? Another drive is safest, for example E:\SaveBackups"
    $a = Read-Host "Folder (Enter = $def, c = cancel)"
    if ($null -eq $a -or $a.Trim() -eq 'c') { Write-Host 'Cancelled. Nothing was copied.'; return }
    if (-not $a.Trim()) { $a = $def }
    [void](Backup-Saves $a)
}

# ------------------------------------------------------------------------ main
Write-Host "Runner Cache Cleaner - PC: $([Environment]::MachineName), user: $([Environment]::UserName)"
Invoke-Scan
Show-Items
if ($BackupTo) {
    Find-Saves; Show-Saves
    if (-not $Saves.Count) { exit 1 }
    if (Backup-Saves $BackupTo) { exit 0 } else { exit 1 }
}
if ($ListOnly) { Show-Kept; Find-Saves; Show-Saves; return }

while ($true) {
    Write-Host "`nClear what?  numbers: 1,3,5-7 | runner name: darner | type: shaders / pipelines | all"
    Write-Host 'Saves:       b = back up saves and settings'
    Write-Host 'Other:       k = show programs and saves found | r = rescan | q = quit'
    $a = Read-Host 'Choice'
    if ($null -eq $a) { break }
    $a = $a.Trim()
    if ($a -eq 'q') { break }
    if ($a -eq '')  { continue }
    if ($a -eq 'k') { Show-Kept; continue }
    if ($a -eq 'b') { Start-Backup; continue }
    if ($a -eq 'r') { Invoke-Scan; Show-Items; continue }

    $sel = @(Select-Items $a)
    if (-not $sel.Count) { continue }

    if (-not (Test-RunnersClosed)) { continue }

    Write-Host "`nThis will permanently delete:" -ForegroundColor Yellow
    foreach ($x in $sel) { Write-Host ('  {0} - {1}  {2}  {3}' -f $x.Runner, $x.Kind, (Format-Size $x.Bytes), $x.Where) }
    Write-Host "Total: $(Format-Size ([long]($sel | Measure-Object Bytes -Sum).Sum)). They are rebuilt the next time you play, so the first launch is slow."
    if ((Read-Host 'Type YES to delete') -cne 'YES') { Write-Host 'Cancelled. Nothing was deleted.'; continue }

    $script:Failed = 0; $freed = [long]0
    foreach ($x in $sel) { foreach ($p in $x.Paths) { $freed += Remove-Tree $p } }
    Write-Host "Freed $(Format-Size $freed)." -ForegroundColor Green
    if ($Failed) { Write-Host "$Failed files were in use or protected and were left in place." -ForegroundColor Yellow }
    Invoke-Scan
    Show-Items
}
