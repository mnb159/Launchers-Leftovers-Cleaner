# Builds a fake folder tree, runs the cleaner against it, checks what was deleted and copied.
# Usage: powershell -ExecutionPolicy Bypass -File tests\smoke.ps1   (never touches real runner folders)
$ErrorActionPreference = 'Stop'
$script = Join-Path (Split-Path $PSScriptRoot -Parent) 'RunnerCacheCleaner.ps1'
$T = Join-Path ([IO.Path]::GetTempPath()) ('rcc_' + [Guid]::NewGuid().ToString('N'))
$win = $env:OS -eq 'Windows_NT'
$fail = 0
function New-F([string]$rel) { $p = Join-Path $T $rel; [void](New-Item -ItemType Directory -Force (Split-Path $p -Parent)); [IO.File]::WriteAllText($p, "x$rel") }
function New-L([string]$rel, [string]$to) {
    $type = 'SymbolicLink'; if ($win) { $type = 'Junction' }
    [void](New-Item -ItemType $type -Path (Join-Path $T $rel) -Target (Join-Path $T $to))
}
function Check([string]$what, [bool]$ok) { if ($ok) { Write-Host "ok    $what" } else { Write-Host "FAIL  $what"; $script:fail++ } }
function Has([string]$rel) { Test-Path -LiteralPath (Join-Path $T $rel) }
function Run([string[]]$keys, [string[]]$more) {
    $exe = (Get-Process -Id $PID).Path
    $a = @('-NoProfile'); if ($win) { $a += '-ExecutionPolicy', 'Bypass' }
    $a += '-File', $script, '-ScanPath', (Join-Path $T 'D'); if ($more) { $a += $more }
    $out = $keys | & $exe @a 2>&1 | Out-String
    $script:code = $LASTEXITCODE; $out
}
$old = $env:LOCALAPPDATA, $env:APPDATA, $env:LARP_CACHE_DIR
try {
    $cache = 'u/Local/darner/cache/shaders/a', 'u/Local/darner/cache/pipelines/a', 'u/Local/larp/cache/shaders/a',
        'u/Local/larp/cache-v06/pipelines/a', 'u/Roaming/app.skuza.vodka/cache/shaders/a', 'D/Games/LMB [v0.8]/cache-v08/shaders/a',
        'D/GTA.larp-cache/pipelines/a', 'D/Rec/userdata/cache/regpu/a', 'custom/shaders/a',
        'u/Local/AmericasLauncher/sources/vodka/target/release/cache/pipelines/a'
    $keep = 'u/Local/darner/data/7952987A/saves/s', 'u/Local/larp/data/7952987A/saves/s', 'u/Local/larp/cache/misc/saves/deep',
        'D/Games/LMB [v0.8]/data/7952987A/saves/s', 'D/Games/LMB [v0.8]/bin/larp.exe', 'D/Games/LMB [v0.8]/options.ini',
        'D/Rec/ssx-recomp.exe', 'D/Dl/vodka.exe', 'D/Dl/OtherApp/cache/keep', 'D/Tool/recompress.exe', 'D/Tool/cache/keep',
        'custom/photos/p', 'custom/epson/p', 'custom/my-shaders-project/p', 'u/Local/Google/cache/shaders/keep',
        'u/Local/NVIDIA/DXCache/keep', 'u/Local/AmericasLauncher/sources/vodka/crates/x/cache/lib.rs',
        'linked/data/7952987A/saves/moved', 'outside/keep',
        'D/Game/darner.exe', 'D/Game/game_scarlett_master.exe', 'D/Game/data/ttdb/gamefile', 'D/Game/data/7952987A/saves/s'
    foreach ($f in $cache + $keep) { New-F $f }
    New-L 'u/Local/victory' 'u/Local/darner'
    New-L 'u/Local/foxhound' 'linked'
    New-L 'u/Local/larp/cache/shaders/link' 'outside'
    $env:LOCALAPPDATA = Join-Path $T 'u/Local'; $env:APPDATA = Join-Path $T 'u/Roaming'; $env:LARP_CACHE_DIR = Join-Path $T 'custom'

    $o = Run @() @('-ListOnly')
    Check 'list only: finds Darner' ($o -match 'Darner / Portheon')
    Check 'list only: deletes nothing' (@($cache + $keep | Where-Object { -not (Has $_) }).Count -eq 0)

    $o = Run @('999,1', 'zzz', '1', 'no', 'q')
    Check 'bad or cancelled choices: delete nothing' (@($cache + $keep | Where-Object { -not (Has $_) }).Count -eq 0)

    $o = Run @() @('-BackupTo', (Join-Path $T 'bk'))
    Check 'backup: reports complete' ($o -match 'Backup complete' -and $code -eq 0)
    $b = @(Get-ChildItem -LiteralPath (Join-Path $T 'bk') -Recurse -File | ForEach-Object { $_.Name })
    Check 'backup: includes saves moved through a link' ($b -contains 'moved')
    Check 'backup: includes settings' (@($b | Where-Object { $_ -like '*options.ini' }).Count -eq 1)
    Check 'backup: leaves out game files' ($b -notcontains 'gamefile')
    $o = Run @() @('-BackupTo', (Join-Path $T 'u/Local/larp/inside'))
    Check 'backup: refuses a runner folder' ($code -eq 1 -and -not (Has 'u/Local/larp/inside'))
    if ($win) { $o = Run @() @('-BackupTo', 'E:relative'); Check 'backup: refuses a relative path' ($code -eq 1) }

    $o = Run @('darner', 'YES', 'q')
    Check 'one runner: only its cache goes' (-not (Has $cache[0]) -and -not (Has $cache[1]) -and (Has $cache[2]))
    $o = Run @('all', 'YES', 'q')
    foreach ($f in $cache) { Check "cleared: $f" (-not (Has $f)) }
    foreach ($f in $keep)  { Check "kept:    $f" (Has $f) }
    if ($fail) { Write-Host $o }
}
finally {
    $env:LOCALAPPDATA, $env:APPDATA, $env:LARP_CACHE_DIR = $old
    # Remove links first so cleanup cannot reach through them
    foreach ($l in 'u/Local/victory', 'u/Local/foxhound', 'u/Local/larp/cache/shaders/link') {
        $p = Join-Path $T $l; if (Test-Path -LiteralPath $p) { (Get-Item -LiteralPath $p -Force).Delete() } }
    Remove-Item -LiteralPath $T -Recurse -Force -ErrorAction SilentlyContinue
}
Write-Host "PowerShell $($PSVersionTable.PSVersion): $fail failure(s)"
exit [int]($fail -gt 0)
