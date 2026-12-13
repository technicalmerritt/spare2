# Syncro fields and script variables (v2)

Script 08 uses the 15 existing script variables **exactly as named**. Do not rename or remove them:
Syncro warns that this can break scheduled runs. Add new variables only.

## Script variables (script 08, all type "platform")

| Variable | Platform value | Used for |
|---|---|---|
| `RemoteTools` | `asset_custom_field_remote_tools_found` | Scam check row |
| `Backup` | `asset_custom_field_backup_status` | Backups row |
| `Battery` | `asset_custom_field_battery_health` | Battery row (expects `NN%`) |
| `Win11` | `asset_custom_field_win11_ready` | Windows row |
| `LastUpdate` | `asset_custom_field_last_update_installed` | Security updates row |
| `DriveHealth` | `asset_custom_field_drive_health` | Hard drive row |
| `BitLocker` | `asset_custom_field_bitlocker_status` | Encryption row |
| `Snapshot` | `asset_custom_field_health_snapshot` | Declared in the live script, not used by v2 |
| `Message` | `asset_custom_field_backed_message` | Message banner (id is a hash of the text) |
| `Tier` | `customer_custom_field_backed` | Membership name |
| `Since` | `customer_custom_field_backed_since` | Member since |
| `Renewal` | `customer_custom_field_backed_renewal` | Renewal date |
| `Devices` | `customer_custom_field_devices_covered` | Devices covered |
| `MemberName` | `customer_business_name_or_customer_full_name` | Member name, ticket subjects |
| `PortalLink` | `customer_custom_field_portal_link` | Stored in the status file; not shown in the tray yet |

Nothing else is a platform variable. The tray and the shop details are set in the script
itself, not in Syncro.

## Optional new field

| Field | Type | Needed? | Used for |
|---|---|---|---|
| `Tray status` (asset) | text | Only if `$WriteTrayStatusToAsset = $true` | One line: overall result, number of checks, time. Written with `Set-Asset-Field`. Off by default. |

`Set-Asset-Field` is called with `-Name` and `-Value`. Its exact signature in the Syncro module is
**not verified**. Test it on LAPTOP-G2LH868V before switching the flag on.

## Reserved for later

| Field | Used for |
|---|---|
| `Comet username` (asset or customer, to be decided) | The Comet lookup. Not read by any v2 script; the lookup is a stub until John creates the API token. |

## Files script 08 reads on the PC (not Syncro fields)

Written by the other Backed scripts into `C:\ProgramData\TechnicalMerritt\Backed\health\`:

| File | Read for | Keys used |
|---|---|---|
| `restart.json` | Restart row, restart banner | `days`, `nudgeId`, `nudgeTitle`, `nudgeText`, `nudgeAt` |
| `weekly.json` | Drive life, cooling, internet, Wi-Fi, broadband rows | `drive.wearPct`, `drive.hot`, `internet.state`, `wifi.state`, `wifi.problems`, `wifi.ssid`, `wifi.signal`, `broadband.downMbps`, `broadband.upMbps` |

The key names are the ones script 08 expects. They are **my assumption** and need checking against
the live scripts 11 and 12 (see `SCRIPT-CHANGES.md`).

## Customer-facing values

The shop details in script 08 are constants, not fields:
phone `01923 549008`, email `help@technicalmerritt.com`, website `https://technicalmerritt.com`.
WhatsApp and booking are blank, so those items stay hidden.

## Backed Up link (new, optional)

| Field | Where | Type | Written by | Read by |
|---|---|---|---|---|
| Comet Backup | Asset | Text | `server/comet-sync.ps1` on John's machine | Script 08, variable `CometBackup` = `asset_custom_field_comet_backup` |

Example value: `Backing up now, started 13 Dec 2026, 14:05. Last backup 12 Dec 2026, 03:10. 42 GB stored of 250 GB. Checked 13 Dec 2026, 14:10.`

| Backed Up plan | Customer | Dropdown: `None`, `250 GB`, `1 TB` | John, by hand | `server/comet-sync.ps1` (sets the Comet storage limit, checks billing). The install script can read it as `customer_custom_field_backed_up_plan`. |
