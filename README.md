# Launchers Leftovers Cleaner

I tested a few Xbox Series runners on my PC, like Vodka and LMB, and wanted to clean up what they left behind. Their shader files can take up a lot of space and they sit in different folders. This script finds them, shows you how big they are, and lets you choose what to delete.

It can also back up your saves before you clean anything.

You need Windows 10 or 11. There is nothing to install.

## How to use it

1. Download `RunnerCacheCleaner.ps1` and `RunnerCacheCleaner.cmd` and keep them in the same folder.
2. Double-click `RunnerCacheCleaner.cmd`.
3. Wait for the list. The first search can take a minute.
4. Type `b` to back up your saves.
5. Type what you want to clear, then type `YES` to confirm.

Here is what you can type:

| Type this | To do this |
|---|---|
| `1,3,5-7` | Clear those numbers from the list |
| `darner` | Clear everything for one runner |
| `shaders` or `pipelines` | Clear one type for all runners |
| `all` | Clear all runner and recomp caches |
| `b` | Back up saves and settings |
| `k` | Show the programs and saves it found |
| `r` | Scan again |
| `q` | Quit |

Your next launch will be slow after clearing, because the game has to build its shaders again. That is normal.

## What it finds

**Runners:** Vodka, LARP More Better (LMB), LarpCity, larp-frontier, Original CNF, Larp-AMD, GIMZZY, Darner, Portheon, KLBF, VIctory, VIctory-Bogdy, FoxHound, MiniXS, XSEmu, WorldSmith

**Launchers:** Americas Launcher, ViceLauncher, VILauncher

**Recomps:** Unleashed Recompiled, most ReXGlue recomps, and others with "recomp" in the name

**Also:** Xenia, plus the NVIDIA, AMD, Intel and Windows shader caches. All your games share those last ones, so `all` leaves them alone. You can still pick them by number.

New forks come out all the time, so it may miss some. If yours is missing, open an issue and tell me where it keeps its files.

## Is it safe?

It only deletes cache files, and only after you type `YES`. It does not delete your saves, settings, mods or games. If a runner is open, it asks you to close it first.

> [!CAUTION]
> $\Large\color{red}{\textsf{Deleted files do not go to the Recycle Bin,}}$<br>
> $\Large\color{red}{\textsf{so read the list before you confirm.}}$
>
> $\Large\color{red}{\textsf{Back up your saves before you clear.}}$

Some recomps can only be found through their cache folder, so the script may not find their saves later. To restore a backup, copy the files back yourself. The `backup-list.csv` file in each backup shows where they came from.

Windows may warn you about the files because they are not signed. You can open both in Notepad and read them first.

## Running it without the menu

Only show the list:

```bat
RunnerCacheCleaner.cmd -ListOnly
```

Back up saves to another drive:

```bat
RunnerCacheCleaner.cmd -BackupTo E:\SaveBackups
```

Search a specific drive or folder:

```bat
RunnerCacheCleaner.cmd -ScanPath E:\
```

## Good to know

This is an unofficial tool. It is not connected to any of the projects above and has no game files in it.

You can use, change and share it under the MIT license.
