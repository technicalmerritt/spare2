# Backed tray app: standing notes for Claude

These notes apply to every Claude Code session working in `backed-v2/`. Read them before starting.

## Branding
- Technical Merritt logo files are committed in `backed-v2/assets/`. Use these; do not ask for them again.
  - `technical-merritt-light-nobox.svg`: full logo, black wording, for light backgrounds.
  - `technical-merritt-logo-set.svg`: full logo, white wording, for dark backgrounds. Crop out the stray word "Body".
  - `technical-merritt-mark.svg`, `technical-merritt-mark-256.png`, `backed.ico`: the mark alone.
- Brand colours: orange `#FF6600`, black, and navy `#193661` for the tray header.
- The tray draws the mark from vector paths in `BackedTray.ps1` (`$MarkT`, `$MarkEnv`). No image file is delivered to members.
- Do not use the Oaklands logos in `tm-toolset` (`logo-oaklands.svg`, etc.). They belong to another business.

## Git
- Work on branch `tm/kind-newton-b37vgx` only.
- Do not create a pull request unless asked.
- Use the commit attribution lines the session gives you.
- Do not put model identifiers in code, comments or documents.

## Checks before committing
- Run `tests/logic-tests.ps1` (all must pass) and re-render `mockups/` with `node mockups/render.js` if the look changed.
- Nothing here can run the WPF window. Say plainly what was not tested on Windows.

## Syncro and live systems
- Nothing in Syncro changes without John's explicit approval, including policies and scripts.
- Test only on LAPTOP-G2LH868V, and only on a cloned copy of script 08. Never edit the live script or the live "Backed – Home" policy.
- Do not rename or remove the 15 existing script variables in script 08.
- Do not put a Syncro API key on a member's PC. Use only Syncro module functions.
- TM-Toolset is read-only. Do not change it.

## Antivirus
- Emsisoft is John's main antivirus. Anything shipped (tray, scripts, installers) must work with it. Keep the exclusion list in `SWITCH-A-CUSTOMER-TO-BACKED.md` up to date, and say plainly when something new may need an exclusion.
- Never advise excluding `cmd.exe` or `powershell.exe`.

## Member-facing text
- Plain UK English.
- Shop phone: 01923 549008.
- ASCII only in PowerShell files.

## Security
- No PIN or technician mode. These were removed on purpose.
- The Comet token and the Syncro API key live only in files on John's own machine, read by `server/comet-sync.ps1`. Never on a member's PC, never in the repo, never pasted into chat.
- `server/comet-sync.ps1` changes nothing without `-Write`. It has not been run against the real Comet server or Syncro.
- `comet-sync.ps1` may change one thing in Comet: a vault's storage limit, from the customer's "Backed Up plan" field. It must never lower a limit below what is stored, never delete or disable anything, and never edit an invoice, recurring invoice or product.
