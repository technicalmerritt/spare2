# Backed tray v2 (first task and Phase 1)

Status: **built, parse-checked, and logic-tested on Linux with PowerShell 7. Not yet run on Windows.**
See `TEST-CHECKLIST.md` before anything goes near a member's PC.

## What is here

| Path | What it is | Where it runs |
|---|---|---|
| `tray/BackedTray.ps1` | The tray app: home list, "Before you ring", help and scam forms, My requests, technician panel. Windows PowerShell 5.1, STA, hidden. | Member's PC, as a **required file** |
| `syncro/08-tray-status-and-help.ps1` | Live script 08, reworked. Writes `status.ini`, turns request files into tickets, installs the tray. | Syncro, as SYSTEM, every 15 min |
| `syncro/snippets/battery-band.ps1` | Battery grading copied from TM Toolset (`battery-grade.js`). Not used by script 08 yet (see open decisions). | Reference for script 02 |
| `tools/Set-BackedPin.ps1` | Makes the PIN hash for `$PinConfig`. Run on John's PC, never on a member's. | John's PC |
| `server/comet-sync.ps1` | **Stub.** Comet lookup. Throws on purpose until John creates the API token. | Server (not built) |
| `tests/logic-tests.ps1` | Tests for the tray functions and for script 08 run end to end with stubs. | Any PowerShell 7 or 5.1 |
| `mockups/` | HTML and PNG mock-ups of each panel, as approved. | Review only |
| `CUSTOM-FIELDS.md` | Syncro fields and script variables. | Reference |
| `SCRIPT-CHANGES.md` | What changes in the other Backed scripts. | Reference |
| `TEST-CHECKLIST.md` | Test plan for LAPTOP-G2LH868V. | Testing |

## How it fits together

1. Script 08 runs every 15 minutes as SYSTEM. It reads the asset and customer fields the other
   scripts fill in and writes `C:\ProgramData\TechnicalMerritt\Backed\status.ini` (UTF-16 with BOM).
2. The tray reads `status.ini` once a minute. It never talks to Syncro.
3. When a member sends a help or scam request, the tray writes a `.txt` file into `requests\`
   (with an optional `.png` screenshot, same name). Script 08 creates a Syncro ticket with the
   member's words as the first comment, uploads the screenshot to the computer's record with
   `Upload-File`, and moves the request to `requests\sent\`.
4. Syncro delivers `BackedTray.ps1` as a **required file** to the Backed folder. Nothing is copied.
   Script 08 registers a per-user scheduled task at sign-in and a Start-menu shortcut,
   "Get help from Technical Merritt", which runs the tray with `-Help`.

No Syncro API key is used on the member's PC. Script 08 uses only the Syncro module
(`Import-Module $env:SyncroModule`): `Create-Syncro-Ticket`, `Create-Syncro-Ticket-Comment`,
`Upload-File`, `Set-Asset-Field`, `Rmm-Alert`, `Log-Activity`.

## The technician PIN

- The tray stores **only a salted PBKDF2-SHA256 hash** (200,000 iterations), never the PIN.
- Script 08 ships with a **placeholder hash for `0000`**. The technician panel shows
  "The PIN is still the placeholder 0000" in amber until it is changed.
- To change it, open PowerShell in the `backed-v2` folder and run:

  ```powershell
  powershell -ExecutionPolicy Bypass -File .\tools\Set-BackedPin.ps1
  ```

  It asks for the new PIN twice (4 to 12 digits, not 0000, 1234 or 1111). It then rewrites the
  `$PinConfig` line in `syncro\08-tray-status-and-help.ps1` in this folder. It does not print or
  save the PIN. Script 08 then writes `pin.json` on each PC.
- Run it on a copy of the repository, not the live script in Syncro. Paste the updated
  `$PinConfig` line into the Syncro copy yourself. Do not commit the changed script 08 to git.
- Five wrong tries lock the panel for 10 minutes. The counter is in memory, so restarting the
  tray clears it. This is a bench gate for technician actions, not a security boundary for the PC.

## Before the first member is invited

1. Change the PIN (above).
2. Read `TEST-CHECKLIST.md` and run it on LAPTOP-G2LH868V, using a **cloned** copy of script 08.
   Do not change the live "Backed – Home" policy or any shared policy without John's approval.
3. Decide the open points listed below.

## Open decisions for John

- **Comet lookup:** stub. Needs an API token that John creates and stores on the server. Until then,
  the Backups row says "not backed up yet" unless the Backup status field already holds a line.
- **Battery rule:** script 08 (live) warns below 60% health. TM Toolset grades by wear band
  (Good under 15%, Worn from 25%, Replace soon from 40%). They disagree. The tray shows the
  live rule for now. Pick one.
- **"N of M devices covered":** the PC cannot count other policies' assets. The tray shows
  "Your membership covers N devices" from the customer's Devices field only. A real count needs
  a source (Syncro query on the server, or a customer field).
- **My requests stage words** ("John is working on it" / "Finished"): the live history has no
  stage. The tray shows date, kind, ticket and summary only. Adding stages needs a source.
- **Tray status on the asset:** off by default (`$WriteTrayStatusToAsset = $false`). Turn it on once
  a `Tray status` asset field exists.
- **Member portal link:** the "Open the member portal" button needs the `Portal link` field to
  hold an `https://` address. Otherwise it says there is no link yet.

## Not built (Phase 1 items left out)

- Screenshot capture in the tray. Script 08 accepts a `.png` next to a request, but the tray does not create one yet.
- Downloading TM Toolset. The tray only launches it from a USB stick.
- The Comet lookup (stub above).
- Phase 2 items from the brief.

## Limits of what was tested

Tested on Linux with PowerShell 7.4 only: parsing of both scripts, the tray's status reader and
request writer, the PIN check, the XAML names, and a full run of script 08 with stubs for the
Syncro module and Windows-only cmdlets (see `tests/logic-tests.ps1`). Not tested: Windows
PowerShell 5.1, the WPF window and tray icon, the scheduled task, the Start-menu shortcut,
`icacls` on real folders, SMART and Event Log values, and any real Syncro call. See `TEST-CHECKLIST.md`.
