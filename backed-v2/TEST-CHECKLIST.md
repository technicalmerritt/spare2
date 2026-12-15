# Test checklist (v2 tray, script 08, script 13)

**Rules**
- Test only on **LAPTOP-G2LH868V**.
- Test only a **cloned** copy of script 08, never the live script.
- Do not change the live "Backed – Home" policy or any shared policy without John's approval.
- Record each result as pass, fail or not run.

## Already done (Linux, PowerShell 7)
`tests/logic-tests.ps1`: 279 passed, 0 failed. This covers the status reader, request files, the
waiting list, the screenshot file naming, plain-text conversion, link checks, the tray's layout
names, ASCII-only files, script 08 run with stubs, and script 13 parsing and being read-only. It
does not cover anything below.

## 0. First, on the test laptop (no Syncro needed)
| # | Step | Expected | Result |
|---|---|---|---|
| 0.1 | `git pull`, then `powershell -ExecutionPolicy Bypass -File .\tests\logic-tests.ps1` | 258 passed, 0 failed on Windows PowerShell 5.1 | |
| 0.2 | `powershell -Sta -ExecutionPolicy Bypass -File .\tray\BackedTray.ps1 -Preview` | Window opens. Logo in the header and title bar. No error text in the console | |
| 0.3 | In the preview, open "Get help from John" and "Is this a scam?" | Forms open. (Sending needs the Backed folder, so it may say it could not be sent) | |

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
| 2.2 | Sections present | `[plan]`, `[status]`, `[checks]`, `[history]`, `[message]`, `[nudge]`, `[tips]`, `[beforering]`, `[explain]`. **No** `[technician]` | |
| 2.3 | No `pin.json` in the Backed folder | Not present | |
| 2.4 | ACLs: Backed folder (Users read), `requests` (Users modify), `requests\sent` (SYSTEM and Admins only) | As stated | |
| 2.5 | Scheduled task `Backed by Technical Merritt - tray` | Runs the tray at sign-in for BUILTIN\Users | |
| 2.6 | Start-menu "Get help from Technical Merritt" | Arguments end with `-Help`. Shows the Technical Merritt icon (`backed.ico` is in the Backed folder) | |
| 2.7 | Second run of script 08 | One task, one shortcut, no duplicates | |

## 3. Tray (sign in as a test member)
| # | Step | Expected | Result |
|---|---|---|---|
| 3.1 | Tray icon by the clock; left-click | Icon is the Technical Merritt mark with a coloured dot. Window opens just above the clock, Segoe UI | |
| 3.1a | Hover over the icon | "Backed by Technical Merritt: all good" (or the current state) | |
| 3.1b | Right-click the icon | Open, Get help, Is this a scam?, Ring the shop, website, My account and invoices (only when the portal link field is filled in). No "Close Backed" item. Menu closes when you click away | |
| 3.2 | Headline and rows | Match `status.ini`. Problems are listed first | |
| 3.2a | Click a line | Opens with a plain-English explanation; the arrow turns. Click again to close | |
| 3.2b | Restart line, "Restart now" | Asks first. "No" does nothing. "Yes" restarts the PC after about 10 seconds | |
| 3.2c | Small screen (or many lines) | The list scrolls; the window never runs off the screen | |
| 3.3 | Backups row when not backed up | Amber, "Needs a look" | |
| 3.4 | Click a row; "Tell John about this" | Detail shows; help form opens with the text filled in | |
| 3.5 | Tips | Two tips shown | |
| 3.6 | "Your membership covers N devices" | N from the Devices field | |
| 3.7 | "Before you ring" | Three lines, `{Tier}` and `{Devices}` filled in, phone 01923 549008 | |
| 3.8 | Message banner (set a message) | Shows, text matches. A pop-up by the clock announces it once; clicking it opens the window | |
| 3.9 | Restart banner (script 11 reminder) | Shows until the PC restarts, with a "Restart now" button. Announced by the clock once | |
| 3.9a | Esc key | Goes back a screen, or closes the window from the home screen | |
| 3.9b | Change `BackedTray.ps1` on the PC (new required file) with the window closed | Within about two minutes the tray restarts itself with the new file | |
| 3.10 | Close, then left-click again | Reopens; tray keeps running | |
| 3.11 | No technician options anywhere | No PIN, no technician panel, no Shift-right-click entry | |

## 4. Member requests
| # | Step | Expected | Result |
|---|---|---|---|
| 4.1 | Help form, empty text | "Tell us what is going on, in a sentence or two." | |
| 4.2 | Text but no urgency | "Choose how urgent it is." | |
| 4.3 | "It's stopping me working" | Amber shop line with 01923 549008; request sent; "Sent to John" screen with the shop number and a reference | |
| 4.4 | Request file | `help-…txt` in `requests\` with `Urgent: yes`, `Reference:`, `Screenshot:` and `---` | |
| 4.5 | Script 08 next run | Ticket "Backed URGENT: …"; comment hidden=false, no email | |
| 4.6 | Tick "Include a picture of my screen", then send | The window hides briefly. A `.png` with the same name as the `.txt` appears in `requests\`. The picture shows the screen without the Backed window | |
| 4.6a | Script 08 next run after 4.6 | `Upload-File` attaches the picture to the computer's record | |
| 4.7 | "Is this a scam?" (home screen button, and the right-click menu) | Red advice box, no urgency question. `scam-…txt`; ticket "Backed: possible scam - ring … now" | |
| 4.7a | A request with a pound sign, accents and curly quotes | Arrives readable: "GBP", plain letters, straight quotes | |
| 4.8 | Ticket creation fails (Syncro unavailable) | Alert raised with the member's words | |
| 4.9 | My requests | Requests still waiting say "on its way to John"; sent ones say "with John" and the ticket number; newest first | |
| 4.9a | Leave a request unsent for 30 minutes (stop the cloned script 08) | My requests shows the amber "has not reached John yet" note with the shop number | |
| 4.10 | "Add Backed Up" on the Backups row | Asks first. "Yes" sends "Please add Backed Up to this PC." once; a second click says you have already asked | |
| 4.10a | "Add a device" | Same: asks first, sends once | |
| 4.11 | Start-menu "Get help" while the tray runs | Help window opens; closing it leaves the tray running | |

## 4a. Folder permissions and limits (new 15 Dec, changed since the last Windows test)
These permission commands have never run on Windows. Do 4a.1 first: if it fails, members cannot send requests.

| # | Step | Expected | Result |
|---|---|---|---|
| 4a.1 | After the new script 08 has run once, sign in as a standard (non-admin) user and send a help request with a picture | It sends. The `.txt` and `.png` appear in `requests\`, then move to `sent\` on the next run | |
| 4a.2 | As that user, try to make a new folder inside `requests\` | Refused | |
| 4a.3 | As that user, try to change `status.ini` or `BackedTray.ps1`, and try to open `requests\sent` | All refused | |
| 4a.4 | As admin: `icacls C:\ProgramData\TechnicalMerritt\Backed` and `...\Backed\requests` | Owner is SYSTEM (`dir /q`). Users have read on Backed; on requests they have "write data" on the folder and Modify on files only | |
| 4a.5 | "Fix my printer" as the standard user | Still works (the `.fix` file can be written) | |
| 4a.6 | Request file | Now also has a `From: user on PC-NAME` line | |
| 4a.7 | Stop the cloned script 08 for 3 days (or set status.ini's date back with PowerShell as admin) | Headline changes from "All good" to "Checks are out of date", blue dot on the icon, and a line saying how old they are | |
| 4a.8 | Drop 12 small request files in at once | 10 tickets on the first run, 2 on the next | |
| 4a.9 | On a Windows 10 PC and a Windows 11 PC | The Windows line is right on each without relying on the "Win11 ready" field | |
| 4a.10 | Set a "Backed message" on the test asset and wait for the pop-up by the clock | The pop-up is headed "Backed by Technical Merritt" with the logo, NOT "Windows PowerShell". If it still says PowerShell, look in `%LOCALAPPDATA%\TechnicalMerritt\Backed\tray.log` for "Toast failed" | |
| 4a.11 | Send a request with a picture, then as a second Windows account try to open the `.png` in `requests\` before script 08 collects it | Refused. Script 08 still uploads it and moves it to `sent\` | |
| 4a.12 | Open a line that needs attention | No line says John already knows. The button reads "Tell John about this" and opens the help form with the line's text filled in | |
| 4a.13 | Taskbar and Alt-Tab while the Backed window is open | Shows the Backed logo and name, not grouped with PowerShell | |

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

## 6a. Quick fixes and Backed Up (new)

| # | Do this | Expect | Result |
|---|---|---|---|
| 6a.1 | `-Preview`, click **Quick fixes** | The screen in mock-up 10. Drive space and PC details filled in | |
| 6a.2 | **Check now** with the internet working | "Checking", then a green "Your internet is working" within about 10 seconds | |
| 6a.3 | Turn Wi-Fi off, **Check now** | Red box: not connected to Wi-Fi or a network cable | |
| 6a.4 | **Open clean-up**, **Open updates** | Windows Storage and Windows Update screens open | |
| 6a.5 | **Copy details**, paste into Notepad | The same lines as on screen | |
| 6a.6 | **Restart now**, answer No | Nothing happens | |
| 6a.6a | Send a test page to a printer that is switched off, then **Fix printer**, Yes | Line says "Asked". After script 08 next runs: "cleared at HH:MM", the queue is empty, and printing works again | |
| 6a.6b | Home screen on the laptop after script 08 runs | Six lines (Scam check, Antivirus, Backups, Security updates, Storage, Restart), then "N other checks: all fine". Antivirus names the real product. Storage bar matches File Explorer | |
| 6a.6c | Click "N other checks: all fine" | Opens to list Windows, Hard drive, Encryption and the rest | |
| 6a.7 | Right-click the tray icon | "Quick fixes" is in the menu and opens the screen | |
| 6a.8 | `comet-sync.ps1` with no switches, on your own machine | Prints "Would write" lines. Nothing changes in Syncro | |
| 6a.9 | `comet-sync.ps1 -OnlyPC LAPTOP-G2LH868V -Write` | "Comet Backup" filled on that one computer. No other field changed | |
| 6a.10 | After script 08 next runs on the laptop | Backups line shows the last backup date and space. During a backup: blue "Running now" | |

## 7. Not tested anywhere yet
- This version on Windows PowerShell 5.1 (the earlier version passed 82 of 82 there; this one has only run on PowerShell 7).
- The window, the logo drawing, the tray icon, the pop-up by the clock, the screen picture, "Restart now", and the tray restarting itself for a new file.
- Real `Get-PhysicalDisk` and SMART values, real Event Log entries.
- The real Syncro module: `Set-Asset-Field`, `Upload-File`, `Rmm-Alert` signatures.
- The Backed Up link (`server/comet-sync.ps1`) against the real Comet server and the real Syncro API. Only its sums and wording are tested, with made-up jobs.
- Quick fixes on Windows: the internet check, the Storage and Windows Update buttons, Copy details.
- TM Toolset download (not built).
