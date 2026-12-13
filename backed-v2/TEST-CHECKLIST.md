# Test checklist (v2 tray and script 08)

**Rules for testing**

- Test only on **LAPTOP-G2LH868V**.
- Test only on a **cloned** copy of script 08, never the live script.
- Do not change the live "Backed – Home" policy or any shared policy without John's approval.
- Record each result as pass, fail or not run. Do not mark a row as passed from the logic tests alone.

## Already done (Linux, PowerShell 7.4)

Run `pwsh -NoProfile -File tests/logic-tests.ps1` from `backed-v2`. Last result: **86 passed, 0 failed.**
This covers the status reader, request files, PIN, XAML names, ASCII-only files, and a full
script 08 run with stubs. It does **not** cover anything below.

## 1. Set up

| # | Step | Expected | Result |
|---|---|---|---|
| 1.1 | Change the PIN: `tools\Set-BackedPin.ps1`, paste `$PinConfig` into the **cloned** script 08 | One line printed, starts `$PinConfig = ` | |
| 1.2 | Create the Syncro asset field `Tray status` (only if turning on the write) | Field exists | |
| 1.3 | Add `BackedTray.ps1` as a required file to `C:\ProgramData\TechnicalMerritt\Backed\` | File present after the job runs | |
| 1.4 | Run the cloned script 08 as SYSTEM | Script finishes; output line `Tray status: …` | |

## 2. Script 08 on the PC

| # | Step | Expected | Result |
|---|---|---|---|
| 2.1 | Check `status.ini` is UTF-16 with BOM | First two bytes FF FE | |
| 2.2 | Check sections `[plan]`, `[status]`, `[checks]`, `[history]`, `[message]`, `[nudge]`, `[tips]`, `[beforering]`, `[technician]` | All present | |
| 2.3 | Check `pin.json` holds a hash, no PIN | `algorithm`, `iterations`, `salt`, `hash`, `placeholder` only | |
| 2.4 | Check ACLs: Backed folder (Users read), `requests` (Users modify), `requests\sent` (SYSTEM and Admins only) | As stated | |
| 2.5 | Check the scheduled task `Backed by Technical Merritt - tray` | Runs `powershell.exe -Sta -WindowStyle Hidden -File …BackedTray.ps1` for BUILTIN\Users at sign-in | |
| 2.6 | Check the Start-menu shortcut "Get help from Technical Merritt" | Arguments end with `-Help` | |
| 2.7 | Check a second run of script 08 does not duplicate the task or shortcut | One task, one shortcut | |

## 3. Tray: look and content (sign in as a test member)

| # | Step | Expected | Result |
|---|---|---|---|
| 3.1 | Tray icon appears by the clock; left-click opens the window | Window opens, Segoe UI text | |
| 3.2 | Headline and rows match `status.ini` | Same words and states as script 08 output | |
| 3.3 | Backups row, when not backed up | Amber dot, "Needs a look" | |
| 3.4 | Click a row | Detail opens; "Ask John about this" opens the help form | |
| 3.5 | Tips panel | Shows the two tips | |
| 3.6 | "Your membership covers N devices" | N is the Devices field | |
| 3.7 | "Before you ring" | Three lines; `{Tier}` and `{Devices}` filled in; phone 01923 549008 | |
| 3.8 | Message banner (set a message in the field) | Banner shows; text matches | |
| 3.9 | Restart banner (script 11 reminder set) | Banner shows until the PC restarts | |
| 3.10 | Close, then left-click again | Window reopens; the tray keeps running | |

## 4. Member requests

| # | Step | Expected | Result |
|---|---|---|---|
| 4.1 | "Get help from John": empty text | "Tell us what is going on, in a sentence or two." | |
| 4.2 | Text but no urgency | "Choose how urgent it is." | |
| 4.3 | "It's stopping me working" | Amber shop line with 01923 549008 appears; request sent | |
| 4.4 | Request file written | `help-…txt` in `requests\` with `Urgent: yes` and `---` | |
| 4.5 | Script 08 next run | Ticket "Backed URGENT: …" created; comment hidden=false, no email | |
| 4.6 | Screenshot | Not built in the tray. Put a `.png` with the same name by hand and check `Upload-File` runs | |
| 4.7 | "Is this a scam?" | `scam-…txt`; ticket "Backed: possible scam - ring … now" | |
| 4.8 | Ticket creation fails (test with Syncro offline) | Alert raised with the member's words; nothing lost | |
| 4.9 | My requests | Date, kind, ticket number, summary; newest first | |
| 4.10 | "Add Backed Up" on the Backups row | Request sent with the message "Please add Backed Up to this PC." | |
| 4.11 | Start-menu "Get help" while the tray is running | Help window opens on its own; closing it leaves the tray running | |

## 5. Technician panel

| # | Step | Expected | Result |
|---|---|---|---|
| 5.1 | Shift + right-click the icon | PIN panel | |
| 5.2 | Wrong PIN | "That PIN is not right. 4 tries left." | |
| 5.3 | Five wrong PINs | Locked for 10 minutes | |
| 5.4 | Correct PIN `0000` (placeholder) | Panel opens; warning is **amber**, text "The PIN is still the placeholder 0000…" | |
| 5.5 | Drive row | Name, health, wear %, temperature | |
| 5.6 | Crashes row | Count in 30 days, stop code name when there is one | |
| 5.7 | Network row | Ok when router and names answer; warn/alert otherwise | |
| 5.8 | Antivirus row | Product names with active/inactive | |
| 5.9 | "Run this script now" | Ticket raised asking for that script | |
| 5.10 | "Open the member portal" | Opens the `https://` portal link, or says there is none | |
| 5.11 | "Launch TM Toolset" with stick plugged in | Starts it; without a stick, says so | |
| 5.12 | Leave the panel for 10 minutes | Returns to home | |

## 6. Start-up and upgrade

| # | Step | Expected | Result |
|---|---|---|---|
| 6.1 | Sign out and in | Tray starts once (second launch exits silently) | |
| 6.2 | Old v1 `BackedTray.exe` present | Removed once the v2 tray runs | |
| 6.3 | Change a member's Syncro field, wait 15 minutes | Tray shows the change within 1 minute of the next script run | |

## 7. Not tested anywhere yet

- Windows PowerShell 5.1 (the logic tests ran under PowerShell 7).
- Real `Get-PhysicalDisk` / SMART values, real Event Log entries.
- The real Syncro module, including `Set-Asset-Field`, `Upload-File` and `Rmm-Alert` signatures.
- The Comet lookup (stub; needs John's API token).
- Screenshot capture in the tray (not built).
- TM Toolset download (not built).
