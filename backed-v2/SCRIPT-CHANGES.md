# Changes to the other Backed scripts

Only script 08 is reworked in this round. The other live scripts are not in this repository,
so what is below is what script 08 and the tray **depend on**. Check each against the live script
before it goes into a test run.

## Script 08 (reworked, in this repo)

- Keeps the live status.ini format, request-file handling and 15 variables.
- Adds `[tips]`, `[beforering]` and `[technician]` sections (the tray ignores anything it does not know).
- Adds the technician checks: drive (`Get-PhysicalDisk`, `Get-StorageReliabilityCounter`), crashes
  (Event IDs 1001 and 41 over 30 days, stop code decoded), network (default route, router ping,
  name lookup, hosts file) and antivirus (SecurityCenter2, active bit 0x1000).
- Backups rule widened: "not backed up", "not being backed up" or "signed in, but" now warn. The old
  rule only matched "NOT backed up", which the screenshot wording did not.
- Security updates rule accepts "N days ago" with or without brackets.
- Installs the tray as a required file (no copy), adds `-Help` to the Start-menu shortcut,
  retires the old v1 `BackedTray.exe` only once the new tray is running.
- Sent-request folder: Users are removed from the ACL (they could otherwise change sent files).
- Optional `Set-Asset-Field 'Tray status'`, off by default.

## Script 02 (battery)

- Write the battery health field as `NN%` (for example `97%`). Script 08 parses the leading number.
- **Open decision:** the rule for "Battery" warnings. Script 08 warns below 60%. TM Toolset uses wear
  bands. `syncro/snippets/battery-band.ps1` holds the TM Toolset bands and is not used yet.

## Script 03 (backups)

- The Backup status field must say one of:
  - a line starting `Last backup …` (healthy), or
  - `OneDrive is signed in, but your folders aren't being backed up yet.` (warns), or
  - `No backup found` / `No user profiles` (alert).
- Script 08 matches these wordings, so a change of wording here will change the tray.

## Script 11 (restart reminder)

- Write `health\restart.json` with `days` (days since the last proper restart) and, when a reminder
  is set, `nudgeId`, `nudgeTitle`, `nudgeText` and `nudgeAt` (ISO time it was set).
- **Check:** the key names above are assumed. Match them to the live script or change script 08.

## Script 12 (weekly checks)

- Write `health\weekly.json` with the keys listed in `CUSTOM-FIELDS.md`.
- **Check:** same as script 11. The keys are assumed.

## Scripts 01, 04–07, 09, 10

No change needed for v2 as far as this round goes. Confirm the field values they write still match
the platform variables in `CUSTOM-FIELDS.md`. Do not rename any field.

## Not changed by this work

- The live "Backed – Home" policy and any shared policy: unchanged, and not to be changed without John's approval.
