# Thread Board

Track local Codex threads from the macOS menu bar. See what's running, what finished, and where an approval might be waiting. Click a thread to open it in Codex, or open the full board to search and group threads across projects.

## Install from source

You'll need macOS 14 or later, Xcode or its Command Line Tools, and a signed-in Codex desktop app with local thread history. If you need the build tools, run `xcode-select --install` first.

Run these commands from the repository root to build, install, and open Thread Board.

```sh
bash build.sh &&
mkdir -p "$HOME/Applications" &&
ditto "build/Thread Board.app" "$HOME/Applications/Thread Board.app" &&
open "$HOME/Applications/Thread Board.app"
```

The board opens on first launch. To reopen it, click the Thread Board icon (a chevron and two slanted lines between horizontal bars) in the menu bar and choose **Open Thread Board**.

## Using the board

Threads appear newest first by the last message you sent. A group takes the position of its most recently messaged thread. Replies and approval requests update the badges without changing the order.

- Press **⌘F** to search or **⌘R** to refresh the 30 most recent local threads.
- **⌘-click** threads, then press **⌘G** to group them.
- To archive locally, select one or more threads and press **⌘Delete** or drop them on or below **Older**. You can also drop them on **Archive** in the sidebar.
- Drag a recently archived thread back above **Older** to undo the archive. The original one-hour inactivity timer keeps running.
- **Older** and **Archive** show the same threads. Right-click one and choose **Restore**, or send a message in Codex to bring it back.

History works without hooks. For live activity and approval alerts, follow the [optional hook setup](docs/guide.md#live-activity). The [guide](docs/guide.md) also covers privacy, troubleshooting, and development checks.
