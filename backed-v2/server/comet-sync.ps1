# STUB - NOT BUILT. Do not schedule this until the Comet API token exists.
#
# Purpose (for later): on John's server, read each Backed customer's Comet
# backup figures and write one line into the asset field "Backup status".
# Member PCs never see the Comet admin token. Script 08 reads the field.
#
# Planned line, for the tray's backup row:
#   "Last backup 12 Dec 2026, 03:10. 42 GB stored of 250 GB."
#
# Planned Comet Server API calls (from docs.cometbackup.com, to be confirmed):
#   AdminGetJobsForUser   -> last successful job time
#   AdminGetUserProfile   -> plan limit and storage used
#
# Matching: customer field "Comet username" -> Comet user name.
#
# Open items before this can run:
#   1. John creates the Comet API token and stores it on the server (see README).
#   2. Confirm the exact API paths and response fields against the docs.
#   3. Confirm that "Backup status" can be written from the server (Syncro API key on the server, not on PCs).

[CmdletBinding()]
param()
$ErrorActionPreference = 'Stop'
throw 'Comet lookup is a stub. Waiting for the Comet API token (John to create it). Nothing was read or written.'
