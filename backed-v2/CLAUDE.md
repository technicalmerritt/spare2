# Backed tray app: standing notes for Claude

These notes apply to every Claude Code session working in `backed-v2/`. Read them before starting.

## Branding
- Technical Merritt logo files (committed, use these, do not ask again):
  - `backed-v2/assets/technical-merritt-logo-set.svg`: full logo with wordmark.
  - `backed-v2/assets/technical-merritt-light-nobox.svg`: mark only, no wordmark.
- The tray needs PNG and ICO, not SVG. Make them from the SVG and commit them under `backed-v2/assets/`.
- The current "TM" circle in the tray is a placeholder. Replace it with the logo once the header choice is confirmed.
- Do not use the Oaklands logos in `tm-toolset` (`logo-oaklands.svg`, etc.). They belong to another business.

## Git
- Work on branch `tm/kind-newton-b37vgx` only.
- Do not create a pull request unless asked.
- Commit footers:
  - `Co-Authored-By: Claude Haiku 5.5 <noreply@anthropic.com>`
  - `Claude-Session: https://claude.ai/code/session_01Fw4gv8vpPLQfVFnnaJnqrE`
- Do not put model identifiers in code, comments, commit messages or PR text.

## Syncro and live systems
- Nothing in Syncro changes without John's explicit approval, including policies and scripts.
- Test only on LAPTOP-G2LH868V, and only on a cloned copy of script 08. Never edit the live script or the live "Backed – Home" policy.
- Do not rename or remove the 15 existing script variables in script 08.
- Do not put a Syncro API key on a member's PC. Use only Syncro module functions.
- TM-Toolset is read-only. Do not change it.

## Member-facing text
- Plain UK English.
- Shop phone: 01923 549008.
- ASCII only in PowerShell files.

## Security
- No PIN or technician mode. These were removed on purpose.
- Comet lookup stays a stub until John supplies the API token.
