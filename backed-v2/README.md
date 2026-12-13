# Backed tray v2

Status: built and logic-tested on Linux (PowerShell 7). **Not yet run on Windows.** Test on
LAPTOP-G2LH868V before anything goes near a member's PC. See `TEST-CHECKLIST.md`.

## What is here

| Path | What it is |
|---|---|
| `tray/BackedTray.ps1` | The member's tray app: status list, "Before you ring", help and scam forms, My requests. |
| `syncro/08-tray-status-and-help.ps1` | Live script 08, reworked. Writes `status.ini`, makes tickets from help requests, installs the tray. |
| `syncro/13-technician-checks.ps1` | On-demand checks for one PC: drive health, blue screens, network, antivirus. Read-only. Run from Syncro. |
| `syncro/snippets/battery-band.ps1` | Battery grading from TM Toolset. Not used yet (see open decisions). |
| `server/comet-sync.ps1` | Stub. Comet lookup, not built until the API token exists. |
| `tests/logic-tests.ps1` | Automatic tests. |
| `mockups/` | Approved panel mock-ups (panels 1 to 6). |
| `CUSTOM-FIELDS.md`, `SCRIPT-CHANGES.md`, `TEST-CHECKLIST.md` | Reference and test plan. |

## How it works

1. Script 08 runs every 15 minutes as SYSTEM. It writes `status.ini` for the tray.
2. The tray reads `status.ini` once a minute. It never talks to Syncro.
3. A member's help or scam request becomes a file in `requests\`. Script 08 turns it into a
   Syncro ticket, uploads any screenshot, and moves the file to `requests\sent\`.
4. Syncro delivers `BackedTray.ps1` as a required file to `C:\ProgramData\TechnicalMerritt\Backed\`.
   Script 08 sets up the sign-in task and the Start-menu "Get help" shortcut.

Nothing on the member's PC holds a Syncro key or a PIN. There is no technician mode in the tray.
Technician work is done from Syncro: run script 13 against the PC, and use Syncro's remote
tools when you need them.

## Open decisions for John

- **Battery rule:** script 08 warns below 60%. TM Toolset grades by wear band. Pick one.
- **Devices covered:** the tray shows "Your membership covers N devices" from the Devices field. A real
  count of other policies' assets would need a source.
- **My requests stages:** the tray shows no stage words, because the history has none.
- **Tray status on the asset:** off (`$WriteTrayStatusToAsset = $false`). Turn on once the field exists.
- **Comet lookup:** stub until you create the API token.
- **TM Toolset on the PC:** whether any of its checks can run without a screen, so they can be Syncro scripts.

## Testing

Run `powershell -ExecutionPolicy Bypass -File .\tests\logic-tests.ps1` from `backed-v2`.
Last run on Linux: 82 passed, 0 failed. That does not cover Windows PowerShell 5.1, the window,
the tray icon, the scheduled task, or any real Syncro call. See `TEST-CHECKLIST.md`.
