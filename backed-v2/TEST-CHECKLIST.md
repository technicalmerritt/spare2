# Test checklist: Backed v2 on LAPTOP-G2LH868V

Test only on the test laptop, and only on a **cloned** script 08 (never the live one).
Tick each line. Write down anything that fails, with the exact message shown.

## Before you start
- [ ] Logic tests pass on Windows PowerShell 5.1: `powershell -NoProfile -ExecutionPolicy Bypass -File tests\logic-tests.ps1` (expect `Passed: 44   Failed: 0`).
- [ ] Read the current `status.ini` in `C:\ProgramData\TechnicalMerritt\Backed\` (copy it somewhere safe). Compare it with the `[Row.*]` sections the tray expects. Note any differences.
- [ ] Syncro: `ApiKey`, `AssetId`, `CustomerId` set on the cloned script 08. `$TraySourceDir` set. `BackedTray.ps1` uploaded as the required file.
- [ ] Custom field `Comet username` created (customer). See CUSTOM-FIELDS.md.

## Preview (no Syncro needed)
- [ ] `powershell -NoProfile -STA -File BackedTray.ps1 -Preview` opens the pop-out. It looks like the approved mock-up (panel-1.png).
- [ ] Headline, dots, words and ticks match the rows. Click a row: the detail opens and closes.
- [ ] Tips panel shows; empty tips hide it.
- [ ] Device allowance shows "3 of 4 devices covered" (or your test values).
- [ ] Text reads cleanly at 100% and 150% scaling. Nothing is cut off.

## Panels
- [ ] Backups row: "Add Backed Up" appears when the row is open. It is a neutral button.
- [ ] "Get help from John" opens "Before you ring" with the hours, tier and drop-off line.
- [ ] "Is this a scam?" is the first button on that panel.
- [ ] Help form: "Send to John" with an empty message shows "Tell us what is going on...". No request is written.
- [ ] Help form: no urgency chosen shows "Choose how urgent it is.". No request is written.
- [ ] "It's stopping me working" shows the shop line. Other choices hide it.
- [ ] "My requests" lists recent items, or "No requests yet.".
- [ ] Back returns to the home panel from every panel.

## Requests reach Syncro (needs the cloned script 08 to run)
- [ ] Send a "can wait" request: one ticket appears in Syncro with `[Can wait]` in the subject, priority Low, and the message as the first comment.
- [ ] Send a "stopping" request: priority High, subject `[Stopping work]`.
- [ ] Send a scam request: subject `[Scam check]`, priority High.
- [ ] "Add a device" and "Add Backed Up" each make one ticket.
- [ ] Running script 08 again does **not** create a second ticket for the same request.
- [ ] The request file is moved out of `requests\` after it is handled.
- [ ] `My requests` shows the new item within one 15-minute run, with stage "Waiting for John".

## Technician mode
- [ ] Shift + right-click the tray icon opens the PIN panel. Plain right-click opens the menu (Open Backed / Quit).
- [ ] Wrong PIN: "That PIN is not right. N tries left." Five wrong PINs: "Locked for 10 minutes."
- [ ] PIN 0000 (placeholder) unlocks. The panel then shows "The PIN is still the placeholder 0000...".
- [ ] "Run this script now" with script 02 makes one ticket: `[Run script 02]`.
- [ ] "Open this PC in Syncro" opens the asset page in the browser.
- [ ] "Launch TM Toolset" with no USB stick says so in plain words. With a USB stick, it starts the app.
- [ ] Leave the panel for 10 minutes: it goes back to home and locks.

## Status values (edit a field in Syncro, wait for the next run)
- [ ] Backup status set to `Last backup <today's date>. 42 GB stored of 250 GB.` shows OK.
- [ ] Backup status set to `Last backup <date 9 days ago>.` shows "Needs a look".
- [ ] Battery health `97%` shows OK. `60%` shows "Worn" or "Replace soon".
- [ ] Remote tools found set to `AnyDesk` shows "Action needed" and the scam row goes red.
- [ ] Restart: `daysSinceRestart` 20 shows "Action needed".

## Install and update
- [ ] Old `BackedTray.exe` is still there before the first run, and gone after the new tray has started.
- [ ] Sign out and back in: the new tray starts hidden. Only one tray icon appears (a second copy exits).
- [ ] Running script 08 again with no change does not rewrite `BackedTray.ps1` or `pin.json`.
- [ ] `requests\` lets the member write; `processed\` and `pin.json` do not let the member change them (try it; it should be refused).

## Stop and report
- [ ] Anything that failed, with the exact message.
- [ ] Anything you could not test, and why.
- [ ] The first 20 lines of the current `status.ini`, with the Syncro token and any personal details removed.
