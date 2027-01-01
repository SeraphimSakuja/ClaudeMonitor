<!-- sparkle-sign-warning:
IMPORTANT: This file was signed by Sparkle. Any modifications to this file requires updating signatures in appcasts that reference this file! This will involve re-running generate_appcast or sign_update.
-->
# ClaudeMonitor 1.0.4

Small update.

## Changed: accounts disabled in claude-swap are hidden

Accounts you have disabled with `cswap disable` no longer appear in ClaudeMonitor. They are left
out of the list, the ranking and the menu bar, even if the disabled account is the active one.
After `cswap enable` an account shows up again with the next refresh. If all accounts are
disabled, ClaudeMonitor says so.

## Fixed: clearer message when usage data is missing

If you have enabled accounts but no usage data for them yet, ClaudeMonitor now says so instead of
claiming that there are no accounts.

## Requirements

macOS 14 or later, and a running `claude-swap` installation.
