# Thread Board

Track Codex, Claude Code, and recent Claude Desktop chats from the macOS menu bar. See what's running, what finished, and where an approval might be waiting in coding sessions. Click a thread to open it in its desktop app, or open the full board to search and group threads across projects.

<p align="center">
  <img src="docs/screenshots/menu-bar.png" width="328" alt="Thread Board menu showing sample threads grouped under Offline maps and Trip sharing, with status icons and an Open Thread Board button">
</p>

## Install from source

You'll need macOS 14 or later, Xcode or its Command Line Tools, and a signed-in Codex desktop app with local thread history. If you need the build tools, run `xcode-select --install` first.

The build script uses Swift Package Manager to compile Thread Board and its hook helper, then packages and signs the app locally. Run these commands from the repository root to build, install, and open Thread Board.

```sh
bash build.sh &&
mkdir -p "$HOME/Applications" &&
ditto "build/Thread Board.app" "$HOME/Applications/Thread Board.app" &&
open "$HOME/Applications/Thread Board.app"
```

The board opens on first launch. To reopen it, click the Thread Board icon (a chevron and two slanted lines between horizontal bars) in the menu bar and choose **Open Thread Board**.

## Using the board

Claude Desktop's local Code sessions and [regular chats you messaged in the last hour](docs/guide.md#regular-claude-chats) appear automatically alongside Codex threads. Search for **Claude** or **Codex** to find chats by app. You can group chats across apps. [Claude Code status](docs/guide.md#claude-code-chats) works without installing hooks. Activity cards, approval notifications, and the project dock remain specific to Codex.

Threads follow the last message you sent. Opening a Claude chat leaves its position and archive status unchanged. Regular Claude chats have no live status badge. The narrow board puts the newest thread at the bottom, just above the [usage rings](docs/guide.md#usage-rings) and **Search**. **Settings** is at the top left and **New Group** is at the top right. Expand **Older** to see history above the recent threads. The wide board and menu bar show the newest thread first. A group takes the position of its newest thread. Replies and approval requests update the badges without changing the order.

<p align="center">
  <img src="docs/screenshots/wide-board.png" width="592" alt="Wide board with expanded groups and sample threads marked Running, Review request, Finished, and Needs input">
  &nbsp;
  <img src="docs/screenshots/narrow-board.png" width="264" alt="Narrow board showing sample message counts by project, app shortcuts, and recent threads with collapsed groups">
</p>

With **Older** collapsed, spare space on the narrow board shows [activity cards](docs/guide.md#activity-cards) and global shortcuts. The cards rotate hourly. Hover over a card to pause rotation and reveal the arrows and dots for switching cards. Shortcuts open VS Code, Chrome, Device Hub, Xcode, the [GitHub PR inbox](https://github.com/pulls/inbox), and Claude. They shrink to an icon row as space runs out. Recent threads always take priority.

The [project dock](docs/guide.md#project-dock) below the app shortcuts shows up to six projects. Click a project to start a Codex chat in its folder. Drag an image onto a tile to change its icon. Right-click a project to edit its display name, icon, or monochrome badge.

In **Settings → Projects**, click the pin beside a project to keep it at the front of the dock. Pinned projects appear in the order you pin them. The dock fills the remaining spaces with your most recently messaged projects, sorted alphabetically by display name. Click the project icon, name, or pencil to open the same editor.

- In **Settings → General**, turn **Dark Mode** on or off for the board and menu bar panel. Choose **Use System** to return to the default macOS appearance.
- On the narrow board, click **Search** at the bottom right or press **⌘F** and start typing. Click the chevron in the search field to choose **All Tasks**, **Ungrouped**, **Archive**, or a group without losing your text or project. Clicking outside closes search only when **All Tasks** is selected and there’s no text or project filter. The **×** clears your text. When there’s no text, **×** closes search and returns to **All Tasks**.
- To search within a project, type part of its display name or folder name. Click a suggestion or use **↑** and **↓** to highlight one and press **Return** to filter the list. Keep typing to search within that project. To remove the filter, press **Delete** with the search field empty or click the **×** on the project name.
- Press **⌘R** to refresh recent Claude chats and the 30 most recent local coding sessions from each app.
- **⌘-click** threads, then press **⌘G** to group them.
- Hover over a recent thread on the board or in the menu bar and click the archive icon on the right. This archives just that thread locally.
- To archive multiple threads, select them and press **⌘Delete** or drop them on **Older** or in the blank space on its side of the list. You can also drop them on **Archive** in the sidebar.
- Press **⌘Z** on the board or in the menu bar panel to undo the last archive. Threads archived together return together, with their original inactivity timers.
- Drag a recently archived thread back into the recent list to undo the archive. The original one-hour inactivity timer keeps running.
- **Older** and **Archive** show the same threads. Hover over one and click the restore arrow to bring it back for another hour. You can also right-click it and choose **Restore** or send a message in its app.

History works without hooks. For live activity and approval alerts, follow the [optional hook setup](docs/guide.md#live-activity). The [guide](docs/guide.md) also covers privacy and troubleshooting.

## Development

Open [Package.swift](Package.swift) in Xcode or run `swift build` in Terminal. With Swift 6, `swift test` runs the offline tests. See [development checks](docs/guide.md#development-checks) for release builds, live integration tests and icon generation.
