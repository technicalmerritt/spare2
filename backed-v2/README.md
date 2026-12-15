# Backed tray v2

Status: built and logic-tested on Linux (PowerShell 7), 258 checks passing. **The window, the tray
icon and everything Windows-only have not been run on Windows since this round of changes.** Test on
LAPTOP-G2LH868V before anything goes near a member's PC. See `TEST-CHECKLIST.md`.

## What is here

| Path | What it is |
|---|---|
| `tray/BackedTray.ps1` | The member's tray app: status list, "Before you ring", help and scam forms, My requests. |
| `syncro/08-tray-status-and-help.ps1` | Live script 08, reworked. Writes `status.ini`, makes tickets from help requests, installs the tray. |
| `syncro/13-technician-checks.ps1` | On-demand checks for one PC: drive health, blue screens, network, antivirus. Read-only. Run from Syncro. |
| `syncro/snippets/battery-band.ps1` | Battery grading from TM Toolset. Not used yet (see open decisions). |
| `server/comet-sync.ps1` | Backed Up (Comet) link. Runs on John's own machine, never a member's PC. Written and logic-tested; **not yet run against the real Comet server or Syncro**. |
| `server/comet-sync.config.example.json` | Settings template for the link. The real settings and key files stay out of the repo. |
| `tests/logic-tests.ps1` | Automatic tests. |
| `mockups/` | Panel mock-ups 1 to 12, with the real logo. Re-render with `node mockups/render.js`. |
| `assets/` | Technical Merritt logo files (see below). |
| `CUSTOM-FIELDS.md`, `SCRIPT-CHANGES.md`, `TEST-CHECKLIST.md` | Reference and test plan. |
| `SWITCH-A-CUSTOMER-TO-BACKED.md` | How to put a customer on Backed in two steps, and the Emsisoft exclusions. |

## Logo files (`assets/`)

| File | Use |
|---|---|
| `technical-merritt-light-nobox.svg` | Full logo, black wording. For light backgrounds. |
| `technical-merritt-logo-set.svg` | Full logo, white wording. For dark backgrounds. It has a stray word "Body" below the logo; crop it out before using. |
| `technical-merritt-mark.svg` | The mark alone (orange box, T and envelope), cut from the files above. |
| `technical-merritt-mark-256.png` | The mark as a 256-pixel PNG with a clear background. |
| `backed.ico` | The mark as a Windows icon, 16 to 256 pixels. |

The tray draws the mark from its vector paths, so **no image file is delivered to members**: there is
still one required file, `BackedTray.ps1`. Script 08 holds a small copy of the icon and writes it as
`backed.ico` for the Start-menu shortcut.

## How it works

1. Script 08 runs every 15 minutes as SYSTEM. It writes `status.ini` for the tray.
2. The tray reads `status.ini` once a minute. It never talks to Syncro.
3. A member's help or scam request becomes a file in `requests\`. Script 08 turns it into a
   Syncro ticket, uploads any screenshot, and moves the file to `requests\sent\`.
4. Syncro delivers `BackedTray.ps1` as a required file to `C:\ProgramData\TechnicalMerritt\Backed\`.
   Script 08 sets up the sign-in task and the Start-menu "Get help" shortcut.
5. When Syncro delivers a newer `BackedTray.ps1`, a running tray notices and restarts itself with
   it (only while its window is closed, and only if the new file has no syntax errors).

Nothing on the member's PC holds a Syncro key or a PIN. There is no technician mode in the tray.
Technician work is done from Syncro: run script 13 against the PC, and use Syncro's remote
tools when you need them.

## What the member gets

- The Technical Merritt mark in the window header, the title bar, by the clock and on the Start-menu shortcut.
- Problems listed first. Each line opens to say what the check is, in plain English (wording in `$Explain`, script 08).
- "Restart now" on the Restart line and on the restart reminder, with a save-your-work question first.
- "Is this a scam?" on the home screen, in the right-click menu and under "Before you ring".
- An optional picture of the screen with a help or scam request (off unless the member ticks it).
- A "Sent" screen that says what happens next, with the shop number when it is urgent.
- My requests shows requests still on their way, and warns if one has been stuck for 30 minutes.
- A new message from John, or a new restart reminder, pops up by the clock once.
- Right-click menu: open, get help, scam check, shop number, and the website, WhatsApp and booking
  links when they are set in script 08.

## Open decisions for John

- **Battery rule:** script 08 warns below 60%. TM Toolset grades by wear band. Pick one.
- **Devices covered:** the tray shows "Your membership covers N devices" from the Devices field. A real
  count of other policies' assets would need a source.
- **Customer portal link:** stored in `status.ini`, still not shown in the tray. Say if you want it in the menu.
- **Screen picture default:** off. It could be on by default for scam checks.
- **Tray status on the asset:** off (`$WriteTrayStatusToAsset = $false`). Turn on once the field exists.
- **Backed Up link:** needs the set-up steps below, and your go-ahead for the new Syncro field and variable.
- **Backup day limits:** "Needs a look" after 4 days without a backup, "Action needed" after 14 (`$BackupWarnDays`, `$BackupAlertDays` in script 08). Change them if members' PCs are often off for longer.
- **TM Toolset on the PC:** whether any of its checks can run without a screen, so they can be Syncro scripts.

## What the home screen shows

Six lines always show, because their answer changes and matters:

| Line | Where it comes from |
|---|---|
| Scam check | Remote-control tools (script field) plus the internet-settings tampering check from script 12. |
| Antivirus | Read on the PC by script 08 from Windows Security, so it names whichever product is switched on (Emsisoft, Defender or another) and warns if it is off or its updates are behind. No key needed. |
| Backups | Backed Up (Comet) when linked, otherwise the old "Backup status" field. |
| Security updates | As before. |
| Storage | Read on the PC by script 08. Shown as a bar, with the percentage free, how fast the drive is filling (GB a week) and the date it would be full at that rate. Amber under 10% or 10 GB free, or when the forecast says full within 60 days. Red under 3% or 3 GB. "Free up space" button. The forecast needs about three days of readings, kept in `storage-history.csv` on the PC. |
| Restart | As before. |

Every other line (Windows, Hard drive, Encryption, Battery, Wi-Fi, Broadband) shows **only when it needs
attention**. While they are fine they sit under one line, "N other checks: all fine", which opens to
list them. So a Windows 11 PC no longer shows a permanent "Windows 11, still supported" tick, but a
Windows 10 PC still gets the warning.

Hard drive, Drive life and Cooling are now one "Hard drive" line. Internet settings is part of Scam check.

To change which lines always show, edit `$AlwaysShown` near the top of script 08.

Not built: figures from the Emsisoft cloud console (last scan, threats blocked). That would be a
server-side link like the Comet one, with its key on John's machine only.

## Quick fixes (in the tray)

A "Quick fixes" button on the home screen and in the right-click menu. Everything except the printer fix runs as the member
and changes nothing on its own:

| Fix | What it does |
|---|---|
| Check my internet | Tests the router, the internet and website look-up, and says in plain English which one is at fault. "Tell John about this" puts the result into a help request. |
| Restart this PC | Asks first, then restarts after 10 seconds. |
| Fix my printer | Asks first. Leaves a marker file; script 08 (within 15 minutes) clears stuck print jobs and restarts the Windows print service, then the screen says it is done. Waiting print jobs are lost; documents are not touched. This is the only fix script 08 will run, and nothing inside the marker file is read. |
| Free up space | Shows how full the drive is. The button opens Windows' own Storage screen. The tray deletes nothing. |
| Windows updates | Opens Windows Update. |
| About this PC | PC name, Windows version, make and model, memory and network address, with a Copy button. |

## Backed Up link (Comet)

What the member sees on the Backups line (mock-up 11): the last backup's date and time, how much is
stored and the limit, **"Backing up now"** while a backup is running, a warning after 4 days without a
backup, and a red line after 14.

How it gets there:

1. `server/comet-sync.ps1` runs every 15 minutes on **your own always-on machine**. It reads accounts,
   devices and jobs from your Comet server, and writes one line per PC into the Syncro asset field
   "Comet Backup".
2. Script 08 on the member's PC reads that field (new variable `CometBackup`) and writes the Backups line.
3. The tray shows it.

The Comet token and the Syncro key live only in two files on your machine. Nothing secret goes to a
member's PC, and the tray never talks to Comet.

Matching is by PC name: a Comet device called `ANNE-LAPTOP` goes to the Syncro computer `ANNE-LAPTOP`.
Where the names differ, or two devices share a name, add a line to `Map` in the config. A name that
cannot be matched safely is skipped and listed in the log, never guessed.

Set-up, in order (steps are also at the top of the script):

1. Syncro: create the asset field **Comet Backup** (text). On the **cloned** script 08, add the
   variable `CometBackup` = `asset_custom_field_comet_backup`.
2. Comet: use the password of an admin account kept for this job (an API token also works, where the server offers them). Syncro: create an API token that can list and edit assets only.
3. Copy the script and the example config to a private folder on your machine, fill the config in,
   and save each key as the only line of its own file.
4. Run it with no switches. It changes nothing and prints what it would write. Check the lines.
5. Run it with `-OnlyPC LAPTOP-G2LH868V -Write`. It writes that one PC, reads it back, and stops with
   an error (after putting things back) if any other field on the computer changed.
6. Schedule it every 15 minutes with `-Write`.

Limits and things not proven:

- **Not run against a real Comet server or the real Syncro API.** The Comet calls follow Comet's
  published API pages, but those pages do not confirm that an API token works on the two job calls,
  and I could not read the exact parameter tables for them. Step 4 will show this straight away.
- "Backing up now" can lag by up to about 30 minutes (15 for the link, 15 for script 08), so a short
  backup may start and finish without the tray ever showing it.
- Stored space is for the whole Comet account, not one PC.
- If the link stops running, "Backing up now" drops off after an hour, and the day count keeps going
  from the last backup date, so a dead link shows up as a warning, not as a false "OK".

### Backed Up plans (storage limit follows the customer's plan)

Switched on by the `Plans` table in the config. Leave the table out and this part does nothing.

- **Source of truth:** the Syncro customer field **Backed Up plan** (dropdown: `None`, `250 GB`, `1 TB`).
- **Storage:** each run, the Comet vault limit is set to the plan's size. Raised straight away.
  Never lowered below what is already stored: that is skipped and reported. `None` or blank changes
  nothing in Comet. Nothing is ever deleted or switched off. An account with two vaults, or a shared
  server-side limit, is left for you to set by hand.
- **After a change** the profile is read back. If the limit did not take, or anything other than the
  limit changed, the run stops with an error naming what changed.
- **Billing is only read.** The customer's recurring invoices are checked for the plan's product. On a
  mismatch one ticket is raised, titled `Backed Up billing: ...`, with a hidden note and no email. No
  second ticket while one is open (any status other than those in `ClosedTicketStatuses`).
- **Only customers with a matched Comet account are checked.** A customer billed for Backed Up with no
  Comet account at all is not seen by this script.
- A new size is one line in `Plans` plus the same value added to the dropdown.

Syncro API token permissions now needed: Customers - View Detail; Assets - List/Search and Assets -
Edit; Recurring Invoices - List (read only); Tickets - List/Search and Tickets - Create. The names
are as Syncro's API reference gives them where I could read them; pick the nearest on the token page.

Not proven against the real systems: every Comet and Syncro call, including the profile write
(`set-user-profile`), whether Syncro returns the dropdown as its text or as a number (a number is
reported as an unknown plan; map it under `PlanAliases`), whether the recurring invoice list includes
its lines (the script asks for each invoice when it does not), and whether Syncro emails the customer
when a ticket is created through the API. The full run is tested only against a fake Comet and a fake
Syncro, on PowerShell 7, not Windows PowerShell 5.1.

Where it can run: any always-on Windows PC (Windows PowerShell 5.1), or PowerShell 7 on Linux, for
example in a small virtual machine or container on a TrueNAS server. Use file paths that suit that
machine in the config. Its sums are tested on PowerShell 7 on Linux; the live calls are not.

## Known limits

- A console window may flash for a moment at sign-in, because the tray is a PowerShell script.
- The pop-up by the clock may be labelled "Windows PowerShell" by Windows.
- There is no "Close Backed" item in the menu: script 08 restarted the tray within 15 minutes anyway. To hide the icon, use the Windows taskbar settings.
- The tray keeps its own small log and its list of announced messages in
  `%LOCALAPPDATA%\TechnicalMerritt\Backed\` (`tray.log`, `seen.txt`).

## Testing

Run `powershell -ExecutionPolicy Bypass -File .\tests\logic-tests.ps1` from `backed-v2`.
Last run on Linux (PowerShell 7): 258 passed, 0 failed. The earlier version passed 82 of 82 on
Windows PowerShell 5.1; this version has not been run there yet. The tests do not cover the window,
the tray icon, the screen picture, the restart button, the scheduled task, or any real Syncro call.
To look at the window without installing anything:
`powershell -Sta -ExecutionPolicy Bypass -File .\tray\BackedTray.ps1 -Preview`
