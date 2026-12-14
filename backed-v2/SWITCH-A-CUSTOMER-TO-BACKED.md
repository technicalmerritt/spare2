# Switching a customer to Backed

The goal: one dropdown on the customer, one policy on their PCs, nothing else.

## Why moving TM-DESKTOP into the test policy was not enough

Syncro policies add up. A PC runs the scripts of its own policy **plus** every policy above it
(its folder, then the customer's top level). Source: Syncro, "Work with policies"
(https://docs.syncrosecure.com/policies/work-with-policies): "if a parent policy has script A and the
child policy has script B, the effective policy runs both."

So the laptop was probably getting the field-filling Backed scripts (backup status, updates, battery,
drive, BitLocker, restart, weekly) from a policy higher up, and "Backed Up TEST" on top. TM-DESKTOP's
customer has no policy above it, so it only got what "Backed Up TEST" holds. **Show Effective Policy**
on each PC confirms this.

## Set up once (John, in Syncro)

1. **One policy that holds everything Backed needs.** Call it "Backed". In it:
   - the field-filling scripts, on their usual schedules: backup status, last update, battery,
     Windows 11, drive health, BitLocker, script 11 (restart), script 12 (weekly);
   - script 08, every 15 minutes, with `BackedTray.ps1` as its required file;
   - Install Backed Up as a **Setup Script**. Syncro runs setup scripts "when you first install the
     Syncro Agent or when the policy is applied" (same article), so it should run when a PC is moved
     in. Not yet confirmed for a PC moved from another policy: check it on TM-DESKTOP.
2. **Emsisoft exclusions** in your Emsisoft policy, so nothing above is blocked. See below.
3. Keep "Backed Up TEST" for trying new versions on the laptop. When a version is good, paste it into
   "Backed".

## Every new Backed customer

1. On the **customer**: set Backed (tier), Backed since, Backed renewal, Devices covered and
   Backed Up plan.
2. **Assign the "Backed" policy to the customer's top folder.** Every PC of theirs, including ones
   added later, gets it. Syncro says this can take up to 15 minutes.

That is the whole job. Within about a day every line in the tray fills in. Lines still waiting show
"Not checked yet".

## Emsisoft exclusions

Add these as **monitoring exclusions** (folders) in the Emsisoft Management Console, in the policy your
members' PCs use. Emsisoft's notes: folder names must end with a backslash, subfolders are included,
and monitoring exclusions apply across the workspace (https://www.emsisoft.com/en/help/1657/exclusions-settings/).
Emsisoft advises folder or name based exclusions over per-PC application rules, which are tied to a
file's hash and break after updates (https://www.emsisoft.com/en/help/5709/).

| Folder | Why |
|---|---|
| `C:\Program Files\RepairTech\` | Syncro agent. From Syncro's "Exceptions and Allowlists" article. |
| `C:\ProgramData\Syncro\` | Where Syncro runs its scripts. Same article. |
| `C:\Program Files\Comet Backup\` | The Backed Up (Comet) client. Comet's default install folder; check the real name on a PC where it installed, as a branded client may use another. |
| `C:\ProgramData\TechnicalMerritt\Backed\` | The tray and its files. |

Do **not** exclude `cmd.exe` or `powershell.exe`. That would switch protection off for every program
that uses them, including scam tools.

Not covered by Emsisoft's published help pages: whether **exploit protection** (the alert you saw) obeys
these exclusions. Look at the alert in the Emsisoft console: it should name the program involved. If it
is the Comet installer or Syncro, and the block continues after these exclusions, send the alert's
full details to Emsisoft support and ask for the exploit-protection exception for that program.

Not tested: none of these exclusions have been tried. Check them on TM-DESKTOP: add them, then run
Install Backed Up again from its Scripts tab.
