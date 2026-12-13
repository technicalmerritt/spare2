# Backed tray v2: first task and Phase 1

Built from the brief "Backed tray app v2" (Syncro doc). This folder holds the
new files only. The live scripts are in Syncro, not here.

**Status: not tested on Windows.** The PowerShell is parse-checked and the logic
is tested under PowerShell 7 on Linux (`tests/logic-tests.ps1`, 44 checks). The
WPF window, the tray icon, scheduled tasks, ACLs and every Syncro API call are
**untested**. See "What is untested" below.

## What is here

| Path | What it is | Status |
|---|---|---|
| `tray/BackedTray.ps1` | The tray: status rows, pop-out, Before you ring, help form, My requests, technician panel behind a PIN. Uploaded to Syncro as a required file. | Parse-checked. Logic tested. Not run on Windows. |
| `syncro/08-tray-status-and-help.ps1` | Replacement for script 08: writes `status.ini`, turns tray requests into tickets, installs the tray and its sign-in task, removes the old exe once the new one runs. | Parse-checked. Logic tested. Syncro calls untested. |
| `syncro/snippets/battery-band.ps1` | Battery bands for script 02, copied from TM Toolset `battery-grade.js`. | Parse-checked. Logic tested. |
| `syncro/SCRIPT-CHANGES.md` | What to change in scripts 02, 03, 08 and check in 01 to 12. | Written from the brief. Those scripts' source is not in this repo. |
| `CUSTOM-FIELDS.md` | One new custom field (`Comet username`), the existing fields the scripts read, and the Syncro script variables. | Ready to use. |
| `TEST-CHECKLIST.md` | The test laptop checklist. | Ready to use. |
| `server/comet-sync.ps1` | **Stub only.** The Comet lookup. It throws on purpose until the API token exists. | Not built. |
| `tools/Set-BackedPin.ps1` | Makes the technician PIN hash for script 08. | Parse-checked. Not run. |
| `tests/logic-tests.ps1` | Logic tests for the real functions in the tray and script 08. | 44 of 44 pass under PowerShell 7 on Linux. |
| `mockups/panel-1.png` to `panel-8.png` | One mock-up per panel, for approval. `mockups/index.html` is the source. | **Awaiting approval.** |

## Build order (what the brief asked for)

1. First task: the tray is a PowerShell script in Syncro, not a compiled program. Done in `tray/`.
2. Phase 1, item 1, "Before you ring": in `08`, the `$BeforeRing` block and the Before you ring panel. Done.
3. Phase 1, item 1, urgency choice in "Get help": done. The shop number shows only on "It's stopping me working".
4. Phase 1, item 2, Backed Up status: the tray reads a real last-backup line from `Backup status`. The Comet lookup that writes it is a **stub**. The "Add Backed Up" button raises a ticket. Done, apart from the Comet lookup.
5. Phase 1, item 3, device allowance: "3 of 4 devices covered" and "Add a device". Done.
6. Phase 1, item 4, Tips: `$Tips` block in `08`. Done.
7. Phase 1, item 5, technician mode behind a PIN: done for the PIN, lockout, technician panel, "Run this script now" (as a ticket for John), "Open this PC in Syncro" and "Launch TM Toolset" (USB stick only). **Not built:** downloading TM Toolset, and the full detail list (drive health, crash decoding, network status, startup items, antivirus) — the panel shows the detail each check already has.

## Decisions I made (change any of them)

- **Row levels** in script 08 use these thresholds: updates 30 days OK, 31 to 60 needs a look, over 60 action needed. Restart 7 days OK, 8 to 14 needs a look, 15 or more action needed. Battery uses the TM Toolset bands. Backup: a last backup within 2 days is OK.
- **Allowance:** `Devices covered` (customer field) is the allowance. "Covered" counts this customer's assets on policy 235956.
- **Ticket priority:** "It's stopping me working" and scam requests are High; "Today please" and run-script are Normal; "It can wait" and device/backup requests are Low. The priority names are a guess and need checking.
- **Request subjects** start with the urgency in brackets, for example `[Stopping work] Printer`.
- **Stages** in "My requests": New is "Waiting for John"; In Progress is "John is working on it"; Resolved and similar are "Finished".
- **Encryption** "Not encrypted" shows as OK, to match your screenshot.
- **Tray lockout** after five wrong PINs is held in memory, so restarting the tray clears it. It is a bench gate, not a security boundary. Admin actions are checked again by the System script.

## Changing the technician PIN

The PIN is never stored, only a salted hash. Script 08 ships with the hash for **0000**, which is a placeholder. The technician panel shows a warning while it is still 0000.

1. On any PC, run `tools/Set-BackedPin.ps1` (no admin needed). Type the new PIN twice.
2. It prints one line starting `$PinConfig = '...'`.
3. In Syncro, open the cloned script 08 and replace the `$PinConfig` line at the top with the new one.
4. Run script 08 on the test laptop. It writes `pin.json`, and the tray accepts the new PIN.

Do this before the first member is invited.

## What is untested, in plain words

- **Nothing has run on Windows.** Not the window, the icon, the sign-in task, the ACLs, or the request files.
- **The Syncro calls are from memory of the Syncro API** and may be wrong: `/customer_assets`, `/customers`, `/tickets`, `/tickets/{id}/comments`, and the priority names `Low`, `Normal`, `High`. The asset and customer `properties` lookup is assumed. Check each one with a test ticket.
- **Syncro variable names** `ApiKey`, `AssetId`, `CustomerId` are assumed. Check them on the test laptop.
- **`TraySourceDir`** must be set to the folder Syncro uses for required files. It is a placeholder until you copy the path from the current script 08. The script stops if it is still the placeholder.
- **The status values** the other scripts write may be worded differently from the rules in `08`. The rules are written to match your screenshot, not to the real scripts, which I could not see.
- **`health\restart.json`** key name `daysSinceRestart` is assumed.
- **The old `status.ini` format** is not known to me. I have written the new one (and the tray reads that). Nothing else reads `status.ini`, as far as I know, but check that on the laptop.
- **Look and feel:** the mock-ups need your approval before the panels are final. The tray's look is in the XAML at the top of the window section and matches the mock-ups.
- **Comet:** the lookup is a stub. The "Backups" row will say "not backed up yet" until it exists, unless a field already holds a Comet line.

## Install order (once John has approved the look)

1. Create the `Comet username` customer field (CUSTOM-FIELDS.md).
2. Clone script 08 and paste in `syncro/08-tray-status-and-help.ps1`. Set the script variables and `$TraySourceDir`, and fill in `$ShopPhone` and the PIN.
3. Upload `tray/BackedTray.ps1` as the required file with the name `BackedTray.ps1`.
4. Edit script 02 as SCRIPT-CHANGES.md says (battery band). Check script 03 and script 11's key name.
5. Run through TEST-CHECKLIST.md on LAPTOP-G2LH868V. Only then consider the live policy, with John's approval.

## Encoding

All files are ASCII. Windows PowerShell 5.1 reads UTF-8 without a BOM as ANSI, so symbols and the pound sign are written as character codes. Keep it that way: check with `grep -P '[^\x00-\x7F]'` before saving.
