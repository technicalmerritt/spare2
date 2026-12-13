# Test checklist (v2 tray, script 08, script 13)

**Rules**
- Test only on **LAPTOP-G2LH868V**.
- Test only a **cloned** copy of script 08, never the live script.
- Do not change the live "Backed – Home" policy or any shared policy without John's approval.
- Record each result as pass, fail or not run.

## Already done (Linux, PowerShell 7)
`tests/logic-tests.ps1`: 82 passed, 0 failed. This covers the status reader, request files, the
tray's layout names, ASCII-only files, script 08 run with stubs, and script 13 parsing and being
read-only. It does not cover anything below.

## 1. Set up
| # | Step | Expected | Result |
|---|---|---|---|
| 1.1 | Add `BackedTray.ps1` as a required file to `C:\ProgramData\TechnicalMerritt\Backed\` (cloned copy) | File present after the job runs | |
| 1.2 | Run the cloned script 08 as SYSTEM | Output line `Tray status: …` | |
| 1.3 | Create the asset field `Tray status` only if turning on the write | Field exists | |

## 2. Script 08 on the PC
| # | Step | Expected | Result |
|---|---|---|---|
| 2.1 | `status.ini` first two bytes | FF FE (UTF-16 with BOM) | |
| 2.2 | Sections present | `[plan]`, `[status]`, `[checks]`, `[history]`, `[message]`, `[nudge]`, `[tips]`, `[beforering]`. **No** `[technician]` | |
| 2.3 | No `pin.json` in the Backed folder | Not present | |
| 2.4 | ACLs: Backed folder (Users read), `requests` (Users modify), `requests\sent` (SYSTEM and Admins only) | As stated | |
| 2.5 | Scheduled task `Backed by Technical Merritt - tray` | Runs the tray at sign-in for BUILTIN\Users | |
| 2.6 | Start-menu "Get help from Technical Merritt" | Arguments end with `-Help` | |
| 2.7 | Second run of script 08 | One task, one shortcut, no duplicates | |

## 3. Tray (sign in as a test member)
| # | Step | Expected | Result |
|---|---|---|---|
| 3.1 | Tray icon by the clock; left-click | Window opens, Segoe UI | |
| 3.2 | Headline and rows | Match `status.ini` | |
| 3.3 | Backups row when not backed up | Amber, "Needs a look" | |
| 3.4 | Click a row; "Ask John about this" | Detail shows; help form opens with the text filled in | |
| 3.5 | Tips | Two tips shown | |
| 3.6 | "Your membership covers N devices" | N from the Devices field | |
| 3.7 | "Before you ring" | Three lines, `{Tier}` and `{Devices}` filled in, phone 01923 549008 | |
| 3.8 | Message banner (set a message) | Shows, text matches | |
| 3.9 | Restart banner (script 11 reminder) | Shows until the PC restarts | |
| 3.10 | Close, then left-click again | Reopens; tray keeps running | |
| 3.11 | No technician options anywhere | No PIN, no technician panel, no Shift-right-click entry | |

## 4. Member requests
| # | Step | Expected | Result |
|---|---|---|---|
| 4.1 | Help form, empty text | "Tell us what is going on, in a sentence or two." | |
| 4.2 | Text but no urgency | "Choose how urgent it is." | |
| 4.3 | "It's stopping me working" | Amber shop line with 01923 549008; request sent | |
| 4.4 | Request file | `help-…txt` in `requests\` with `Urgent: yes` and `---` | |
| 4.5 | Script 08 next run | Ticket "Backed URGENT: …"; comment hidden=false, no email | |
| 4.6 | Screenshot | Not built in the tray. Test by placing a `.png` with the same name by hand; `Upload-File` should run | |
| 4.7 | "Is this a scam?" | `scam-…txt`; ticket "Backed: possible scam - ring … now" | |
| 4.8 | Ticket creation fails (Syncro unavailable) | Alert raised with the member's words | |
| 4.9 | My requests | Date, kind, ticket, summary; newest first | |
| 4.10 | "Add Backed Up" on the Backups row | Request sent: "Please add Backed Up to this PC." | |
| 4.11 | Start-menu "Get help" while the tray runs | Help window opens; closing it leaves the tray running | |

## 5. Script 13 (technician checks, run from Syncro on the test PC)
| # | Step | Expected | Result |
|---|---|---|---|
| 5.1 | Run script 13 on the test PC | Output lists drive, crashes, network and antivirus, each with a state | |
| 5.2 | Drive line | Name, health, wear %, temperature (on a real drive) | |
| 5.3 | Crashes line | Count in 30 days; stop code name when present | |
| 5.4 | Network line | ok when router and names answer | |
| 5.5 | Antivirus line | Product names with active/inactive | |
| 5.6 | Files on the PC after the run | Nothing new written in the Backed folder | |

## 6. Start-up and upgrade
| # | Step | Expected | Result |
|---|---|---|---|
| 6.1 | Sign out and in | Tray starts once | |
| 6.2 | Old v1 `BackedTray.exe` | Removed once the v2 tray runs | |

## 7. Not tested anywhere yet
- Windows PowerShell 5.1 (the automatic tests ran on PowerShell 7).
- Real `Get-PhysicalDisk` and SMART values, real Event Log entries.
- The real Syncro module: `Set-Asset-Field`, `Upload-File`, `Rmm-Alert` signatures.
- The Comet lookup (stub). Screenshot capture (not built). TM Toolset download (not built).
