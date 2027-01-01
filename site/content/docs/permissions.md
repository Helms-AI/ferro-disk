# Give FerroDisk access

FerroDisk works without extra permission, but it can only measure what macOS lets it read.

## Turn on Full Disk Access

macOS hides some folders, such as Mail and parts of the Library, from every app until you allow it.

1. Open **System Settings**, then **Privacy & Security**, then **Full Disk Access**.
2. Turn on **FerroDisk**. If it is not in the list, add it with the plus button.
3. Go back to FerroDisk. In **Settings**, then **Safety**, select **Re-check**.

It says **Granted** when it worked.

## Without it

Folders that macOS hides are left out of the totals. The map then shows less space than your disk really uses. Everything else works.

## Coding agents need their own access

A coding agent runs `ferrodisk-mcp` from your terminal or editor, so macOS looks at the access of that app instead. An agent can check with the `ferro_maintenance_action` tool and the action `verify_permissions`. The action `open_fda_settings` opens the right page of System Settings. Only you can turn the switch on.
