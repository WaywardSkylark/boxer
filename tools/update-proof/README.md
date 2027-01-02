# Local update smoke test

Run `python3 tools/update-proof/run.py /path/to/pakdin` from the engine root.
This needs Odin, Python 3 and the signing build of Pakdin, which is not
public yet. It creates two
small attached fixtures in a temporary folder and generates disposable keys.
No real account, profile, signing material or game folder is used.

The child signals readiness in place of a rendered frame. The test checks
the installed bytes, argument forwarding, duplicate and damaged updates,
failed writes, concurrent starts, a failed child, timeout and suppression
of a second attempt. Run a packaged game separately to check presentation.

The shared-folder cases include an unrelated download, an update for
another game, both beside a valid update, two updates for this game,
a wrong platform, a short header, a truncated payload and stale receipts.
The proof records the initial checking callback even on signature failure.
