# Legacy Credential Migration

The previous agent kit used `~/.railspress_token`. Migrate it manually one
project at a time; never source or bulk-convert it.

1. Open the project's `RAILSPRESS.md` and run
   `"$HOME/.railspress/bin/railspress-agent" config check`.
   If trust is missing, explicitly approve its displayed host, API base, and
   token path before running
   `"$HOME/.railspress/bin/railspress-agent" config trust`.
   Stop on a mismatch;
   never automatically use `--replace`.
2. Only after trust succeeds, note the exact `token_file`, read the legacy file
   as plain text, and select the one assignment known to
   belong to this project. Do not execute the file.
3. Extract only that assignment's API token into transient
   `RAILSPRESS_TOKEN` without printing it, then pipe it over standard input to
   `"$HOME/.railspress/bin/railspress-agent" token store` with the manifest path.
4. Re-read the new file and verify `${api_base}/prime`.
5. Only after verification, remove that one legacy assignment while preserving
   the other sites and a private rollback copy.
6. Delete the legacy file only after the user confirms every site has been
   migrated and verified.

The owner-only binding beneath `$HOME/.railspress/bindings/` contains no token
and stays outside the repository. Never guess which assignment belongs to a
project, automatically scan the old file for candidates, or delete an old
credential before the replacement has verified successfully. Verify over
HTTPS except for explicit loopback development, and never follow a redirect or
forward `Authorization` to its target.
