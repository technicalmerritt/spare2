# Backed tray v2

Status: built and logic-tested on Linux (PowerShell 7), 115 checks passing. **The window, the tray
icon and everything Windows-only have not been run on Windows since this round of changes.** Test on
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
| `mockups/` | Panel mock-ups 1 to 8, with the real logo. Re-render with `node mockups/render.js`. |
| `assets/` | Technical Merritt logo files (see below). |
| `CUSTOM-FIELDS.md`, `SCRIPT-CHANGES.md`, `TEST-CHECKLIST.md` | Reference and test plan. |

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
- **Comet lookup:** stub until you create the API token.
- **TM Toolset on the PC:** whether any of its checks can run without a screen, so they can be Syncro scripts.

## Known limits

- A console window may flash for a moment at sign-in, because the tray is a PowerShell script.
- The pop-up by the clock may be labelled "Windows PowerShell" by Windows.
- "Close Backed for now" lasts until script 08 next runs (up to 15 minutes) or the next sign-in.
- The tray keeps its own small log and its list of announced messages in
  `%LOCALAPPDATA%\TechnicalMerritt\Backed\` (`tray.log`, `seen.txt`).

## Testing

Run `powershell -ExecutionPolicy Bypass -File .\tests\logic-tests.ps1` from `backed-v2`.
Last run on Linux (PowerShell 7): 115 passed, 0 failed. The earlier version passed 82 of 82 on
Windows PowerShell 5.1; this version has not been run there yet. The tests do not cover the window,
the tray icon, the screen picture, the restart button, the scheduled task, or any real Syncro call.
To look at the window without installing anything:
`powershell -Sta -ExecutionPolicy Bypass -File .\tray\BackedTray.ps1 -Preview`
