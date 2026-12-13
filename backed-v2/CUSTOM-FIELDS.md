# Syncro custom fields for Backed v2

Phase 1 needs **one new field**. Everything else already exists, or is a Syncro
script variable (not a custom field). Create the new field in Syncro, then tell
Claude Code if the name differs.

## New field to create

| Where | Name (exact) | Type | Used by | What goes in it |
|---|---|---|---|---|
| Customer | `Comet username` | Text | Comet lookup (server job, not built yet) | The member's Comet user name, so the server can match them to their backup. |

## Existing fields the new scripts read

These must already exist, with these names. Script 08 looks them up by name.

| Where | Name | Read by | Expected value (examples) |
|---|---|---|---|
| Asset | `Remote tools found` | Scam check | `None`, or the name of a remote tool found |
| Asset | `Backup status` | Backups | `Last backup 12 Dec 2026, 03:10. 42 GB stored of 250 GB.` or `OneDrive is signed in, but your folders aren't being backed up yet.` |
| Asset | `Last update installed` | Security updates | `Up to date (last installed 19 days ago)` |
| Asset | `Win11 ready` | Windows | `Windows 11, still supported` |
| Asset | `Drive health` | Hard drive | `Healthy` |
| Asset | `BitLocker status` | Encryption | `Not encrypted (normal for many home PCs)` |
| Asset | `Battery health` | Battery | The percentage the battery holds, e.g. `97%` (script 02 writes it; see `syncro/snippets/battery-band.ps1`) |
| Asset | `Health snapshot` | Headline | `Something needs a look` |
| Asset | `Backed message` | Message (not yet shown) | Free text, can be blank |
| Customer | `Backed` | Tier, subtitle | `Complete` |
| Customer | `Backed since` | Membership | Date text |
| Customer | `Backed renewal` | Membership | Date text |
| Customer | `Devices covered` | Device allowance | `4`, `8` or `15` (the allowance for the tier) |

## Check these before launch

- **Field values may differ.** The scripts 01 to 07 and 09 to 12 write these
  fields today, and I could not see their source. If a value is worded
  differently, the row still shows, but it may show the wrong level. The
  row rules are in `syncro/08-tray-status-and-help.ps1` (`Get-*Row` functions).
- **Battery health** must hold the percentage left (for example `97%`), not
  the wear. Script 02 must write it that way (see `SCRIPT-CHANGES.md`).

## Syncro script variables (not custom fields)

Set these on script 08 in Syncro. Never put the key in the script file.

| Variable | What it is |
|---|---|
| `ApiKey` | The Syncro API key. Secret. |
| `AssetId` | The asset this PC belongs to. |
| `CustomerId` | The customer that asset belongs to. |

Confirm the names Syncro passes for the asset and customer ids on the test laptop.
