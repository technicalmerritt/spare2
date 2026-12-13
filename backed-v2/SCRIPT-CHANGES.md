# Changes to the other Backed scripts

**Important:** the source for scripts 01 to 07 and 09 to 12 is **not in this
repository**. Those scripts live in Syncro. I could not read them, so the
changes below are written as instructions for whoever edits them, and I have
not changed any of those scripts. Each change lists what it depends on.

Rules for all of them (from the brief): clone a script before changing it; test
the clone on LAPTOP-G2LH868V only; do not rename or remove existing script
variables; do not change the live "Backed - Home" policy without John's approval.

## Must change for Phase 1

### 02 Battery health
- Paste the function in `syncro/snippets/battery-band.ps1`.
- Write **the percentage the battery holds** into the asset field `Battery health`
  (for example `97%`), using `Get-BatteryFieldText`.
- Keep the wear figure in the script's own output if anything else reads it.
- Test: a battery at 3% wear reads `97%`; 30% wear reads `Worn` in the verdict.

### 03 Backup check
- **Stop** writing a yes/no result into `Backup status`.
- Leave the figures to the Comet server job (`server/comet-sync.ps1`, not built yet).
  Until it exists, script 03 may keep its current result, but the text must
  still say what it found, in plain words, and not just `yes` or `no`.
- Target line when the server job is live: `Last backup 12 Dec 2026, 03:10. 42 GB stored of 250 GB.`

### 08 Tray status and help requests
- Replace the whole script with `syncro/08-tray-status-and-help.ps1`.
- Before you save: set `$TraySourceDir` to the folder where Syncro puts the
  required file `BackedTray.ps1` (copy the path the current script 08 uses for
  `BackedTray.exe`). Upload `tray/BackedTray.ps1` as that required file.
- Set the script variables `ApiKey`, `AssetId`, `CustomerId` (see CUSTOM-FIELDS.md).
- Check the edit block at the top: shop phone, "Before you ring" lines, tips,
  and the PIN hash (placeholder 0000 until changed).
- The old `BackedTray.exe` is removed only after the new tray is running.
- The sign-in task is replaced with one that runs `BackedTray.ps1` hidden in STA mode.

## Look at these (no change expected, but check the field values)

| Script | Check |
|---|---|
| 01 Scam tripwire | Writes `Remote tools found`. `None` or blank = nothing found. |
| 04 Monthly tidy-up | No change. |
| 05 Health snapshot | Writes `Health snapshot`. Plain sentence, e.g. `Something needs a look`. |
| 06 BitLocker key backup | No change. Do not put keys in any field the tray can show. |
| 07 Account record | No change. |
| 09 Monthly report | No change for Phase 1. |
| 10 App updates (winget) | No change. |
| 11 Restart reminder | Writes `health\restart.json`. Script 08 reads `daysSinceRestart` (a whole number). **Check the key name.** |
| 12 Weekly checks | Writes `health\weekly.json`. Script 08 reads it but does not show it yet (Phase 2). |

## Unknown, to check on the test laptop

- `health\restart.json` key name (`daysSinceRestart` is assumed).
- Whether Syncro's customer and asset records really expose custom fields as
  `properties` (name to value). Script 08's `Get-Field` assumes so.
- The Syncro request and field names used in script 08 (`/customer_assets`,
  `/customers`, `/tickets`, `/tickets/{id}/comments`, priority names `Low`,
  `Normal`, `High`). They are written from memory of the Syncro API and are not
  tested. Confirm each one against the Syncro API docs or a test ticket.
