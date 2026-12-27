# Thread Board guide

## Live activity

The optional hooks report activity across local Codex sessions. They can receive sensitive prompt and tool data. The [helper](../Sources/Observe/main.swift) discards that content and keeps a single record per thread with the latest event name, turn ID, and activity timestamps.

1. Install Thread Board in `~/Applications` using the [build instructions](../README.md#install-from-source). The hooks still use the original **Agent Desk** name so existing installations keep their trusted commands. On a fresh install, create the compatibility link.

   ```sh
   cd "$HOME/Applications" && test ! -e "Agent Desk.app" && ln -s "Thread Board.app" "Agent Desk.app"
   ```

   If `Agent Desk.app` already exists, check that it points to `Thread Board.app` before continuing. Leave unrelated apps in place.

2. In Thread Board, choose **Settings → Set Up Hooks… → Add Hooks**. This creates `~/.codex/hooks.json`. If the file already exists, setup leaves it untouched. Review the [five definitions](../Sources/ThreadBoard/Hooks.swift) and merge them manually if needed.
3. In **Codex → Settings → Hooks**, review and approve the five commands that run `Agent Desk.app/Contents/MacOS/Observe`. Refresh Thread Board with **⌘R** and check for **5 of 5** trusted hooks in Settings.
4. To receive alerts, enable **Notify when Codex requests approval** in Thread Board.

### Status icons

- **Needs input** shows a blue raised hand when Codex posts a question card in an active thread. It stays up while work continues and clears on the next user message or when the turn ends. Ordinary questions in chat text do not trigger the hand.
- **Review request** uses the same hand for possible approvals. Thread Board waits 12 seconds after a permission request and checks for newer activity before showing the hand or sending an approval alert. Slow automatic reviews can still appear here. The approval clears on new activity or five minutes after the request.
- **Computer use** can ask for permission without firing the permission hook. While the board or menu is visible, a computer use call that stays open for 12 seconds also shows **Review request**. The hand clears when the call returns or the turn ends. A slow call can trigger the same badge. Only permission hooks send notifications.
- A **green checkmark** marks an unopened reply. Open a chat from Thread Board to turn its checkmark gray. New replies in that chat also finish gray, even if a reply was already running when you opened it. Both colors expire one hour after completion.
- A collapsed group keeps a green checkmark while any recent reply in it is unopened. Requests and running tasks take priority over checkmarks.

The board and menu bar highlight the last chat you opened through Thread Board. Opening another row moves the highlight. Opening a project shortcut, switching chats in Codex, and sending a follow-up in the highlighted chat all leave it in place.

The highlight clears when you send a message in a different chat or quit Thread Board. For an unfamiliar Codex chat, Thread Board waits for Codex history to confirm it before clearing the highlight. Background sessions that never appear in history leave it alone.

## Claude Code chats

Thread Board reads local Code session metadata from the profiles stored in `~/Library/Application Support/Claude/claude-code-sessions`. It imports the 30 most recent unarchived chats, keeps previously imported chats up to date, and includes active chats. A chat archived or removed in Claude disappears from the list. Archiving in Thread Board only affects the board.

Thread Board watches that folder and `~/.claude/sessions` for changes, even with the board closed. It matches a live Desktop process to its chat by session ID. It never starts the Claude CLI, modifies Claude settings, reads transcripts, or sends a prompt. Cowork, cloud coding sessions and standalone terminal sessions are outside this integration.

- **Running** indicates a busy session. **Review request** indicates a permission or sandbox prompt. Other waits show **Needs input**.
- **Finished** requires a recorded turn end. An interrupted turn shows **Stopped**. Without enough evidence, the board shows **Unknown**. Closing a process alone doesn't count as a reply.
- The board uses the last recorded prompt time for ordering. If that is missing, it uses a user timestamp confirmed by a turn end or falls back to the creation time for a chat with a recorded turn. Empty sessions stay off the board.

**Open in Claude** and **Copy Chat Link** use the Desktop session ID. Claude's local file formats and session links can change with app updates. Press **⌘R** to reread the files if updates appear to be missing.

## Regular Claude chats

Thread Board imports a regular Claude chat when it finds a message you sent within the last hour. A follow-up moves the chat up and brings it back from **Older**, even if you stayed in the same chat. Opening the chat or receiving a reply leaves its position and archive status unchanged. Regular chats have no project or live status badge.

Thread Board watches Claude Desktop's local cache under `~/Library/Application Support/Claude`. It reads message senders and creation times from cached conversations in `IndexedDB` and looks up titles in `Session Storage`. It skips message text and saves only the chat ID, title and last send time from these files. No polling, hooks, or Accessibility permission are needed.

Claude may take time to cache a new message. If the local cache is missing or unreadable, Thread Board waits for a confirmed send. Chats saved by older versions with only a visit time remain in **Older**. After an hour, imported chats normally move there too. This local history cannot reliably detect deletions in Claude.

## Usage rings

Both usage rings appear in the bottom bar by default. On the narrow board, search uses the full bar and the rings return when you close search. In **Settings → Usage**, turn off Codex, Claude, or both. Thread Board remembers your choices across launches. The switches affect only the bottom bar.

Hover over a logo for the remaining balance and countdown, or click it for the progress bar and reset date. The arc shows the weekly allowance left. The tick marks how much would remain at an even pace through the week. If Codex reports only a shorter limit, its ring and tick use that window.

Claude's orange tip estimates how much of the weekly allowance you can use before the five-hour limit. The arc and progress bar use the same weekly scale. Initially a full five-hour allowance covers 10% of that scale, so half covers 5%. The tip never extends past the remaining weekly balance. If the five-hour allowance runs out, the footer shows the reset countdown when available.

After three five-hour windows with enough consistent data, Thread Board estimates the ratio from changes in both percentages. It skips comparisons across resets and gives more weight to larger changes. It saves the baseline and latest readings plus up to 12 recent session changes per organization in `~/Library/Application Support/Agent Desk/`. The estimate excludes sessions older than 60 days.

Thread Board reads Claude Desktop's local `plan-usage-history.json` and cached usage responses for the most recently sampled organization. It checks while the board is visible and on refresh. The readings can lag behind Claude. Expired readings are hidden, and the tick appears only when a reset time is available. If a reading is missing, open Claude Desktop's usage settings, then press **⌘R** in Thread Board. Thread Board makes no request to Claude.

## History and privacy

Thread Board reads local Codex thread metadata through the installed Codex app server. It ignores message previews and never sends prompts or resumes threads.

Thread Board reads the recent list on launch and when you reopen the menu or board after a minute without a refresh. Press **⌘R** to refresh sooner. When both lists are closed, Thread Board still receives local hooks but defers Codex history lookups until you reopen a list. If approval alerts are enabled, a permission request in a new chat can trigger one lookup for the title and project. Retries wait until a list opens.

While Codex is running, Thread Board watches local session files for active, unarchived chats shown by the current search or group. The open menu covers all visible projects. Watching stops when both lists are out of view.

For question cards and computer use, Thread Board reads up to the last 4 MiB of each watched file, then reads new records when macOS reports a write. It checks thread and turn IDs, message types, the presence of questions, and tool names, call IDs and timestamps. It skips message text, question text, answers, tool arguments and results. If the file is unavailable or the request is outside the initial read, the hand may be missing. There is no polling fallback.

- **Codex history unavailable** — Check that you're signed in and have local chats. Thread Board looks for the [Codex executable](../Sources/ThreadBoard/Feed.swift) bundled with ChatGPT or Codex in `/Applications`, then in `/opt/homebrew/bin` and `/usr/local/bin`. Press **⌘R** to retry.
- **Missing threads** — Settings can import up to 100 recent chats for the current account. Hosted chats are excluded. Check **Older** for threads inactive for an hour. A group moves there when all its threads are inactive.
- **Unknown status** — Open Codex and refresh. A running indicator expires after 15 minutes without fresh evidence.

Thread titles, project paths, groups, settings, event records, and the last turn marked opened per chat stay in `~/Library/Application Support/Agent Desk`. Switching accounts or archiving a thread in Codex does not clear saved rows. Pins and display names apply to every checkout with the same folder name.

The board shows the project and app beneath each chat title. For chats without a project, that line shows only **Codex** or **Claude**. The menu bar shows the app beside the title.

Thread Board treats chats whose working directory matches `~/Documents/Codex/YYYY-MM-DD/<folder>` as chats without a project. Their folders stay out of project settings.

### Project dock

With **Older** collapsed, the narrow board shows up to six projects below the app shortcuts when space permits. If only one row fits, use the arrow to switch between groups of three. Projects with the same folder name share a tile that opens the most recently used checkout.

In **Settings → Projects**, click the pin beside any project to keep it in the dock. Pins appear first in the order you added them. The dock fills the remaining spaces with your most recently messaged projects, sorted alphabetically by display name. Sending a message in a project already in the dock leaves its tile in place.

Click a filled pin to unpin a project. Pinning and unpinning leave the thread list unchanged. If you hid a project in an earlier version, click **Show** to make it visible again.

Click a tile to start a chat in that project. Thread Board passes the project path directly to Codex without checking or scanning the folder. To start a chat without a project, press [**⌘⌥O** in Codex](https://learn.chatgpt.com/docs/reference/commands).

Project tiles show the first letter of the display name until you choose an icon. Drop an image onto a tile to change its icon and keep its badge. Right-click or Control-click a tile to edit it. To edit any project, open **Settings → Projects** and click its icon, name, or pencil. Renamed projects show their folder name under the display name in Settings.

Both places open the same editor. Change the display name in the text field, or clear it to use the folder name. Renaming leaves the folder on disk unchanged. Click the icon on the left to choose a local image. Under **Badge**, pick a symbol, **None**, or **Custom** for a grayscale image. Click the checkmark or press Return to finish.

Thread Board saves small copies of your selected images in its local settings, up to 84 pixels for icons and 48 pixels for badges. The originals can be moved or deleted after import.

### Activity cards

The narrow board uses the space above **Older** while it is collapsed. The carousel and shortcuts disappear when you expand history. The cards share the board’s recent thread list and keep their data and current selection in memory. Weekly history and token totals refresh only while their card is visible, at 15-minute intervals or on **⌘R**.

- **Today** counts user messages and distinct chats since local midnight in the 30 most recent local chats on the current account. **Messages by project** shows the same activity by project. Both respect hidden projects and display names. The board reads up to 60 turns per chat and skips message content. A partial label indicates an incomplete read.
- **Weekly plan** shows the percentage of your Codex allowance used so far at the top right. Each bar shows the share used that local day. Today is highlighted in blue and upcoming weekdays are dimmed. Hover over a weekday for the date and usage details. The card uses the current Codex total and readings with the same reset from the last 4 MiB of each of up to 30 recent local session files.
- **Token activity** uses daily account totals and streaks supplied by Codex. Hover over a day to see its token count. The heatmap covers the current week and 16 preceding weeks. It can include activity outside this board.

## Update or remove

Quit Thread Board before repeating the install steps. Keep the install path and data folder to preserve hooks and settings.

Before moving or uninstalling the app, use **Settings → Remove Hooks…**. If you edited `hooks.json`, remove only the Thread Board commands manually. Disable **Launch at login**, quit, then remove the compatibility link and app. Delete the data folder only if you want to erase your saved board.

## Development checks

Open [Package.swift](../Package.swift) in Xcode or run the following commands from the repository root. The package has two executable targets and no external dependencies. SwiftPM picks up new Swift files under [ThreadBoard](../Sources/ThreadBoard/) and [Observe](../Sources/Observe/) automatically.

| Command | Result |
| --- | --- |
| `swift build` | Compiles both executables in `.build/` |
| `swift test` | Runs offline model, activity and panel tests using Swift Testing |
| `bash build.sh` | Builds, packages and signs a debug app at `build/Thread Board.app` |
| `bash build.sh release` | Builds an optimized app at the same path |

For local UI testing, run `bash build.sh && open "build/Thread Board.app"`. The bundle includes the menu bar icon, app metadata and hook helper. The [packaging script](../build.sh) signs copies of the executables so SwiftPM can reuse its build products.

Use a Swift 6 toolchain for the [tests](../Tests/ThreadBoardTests/). To include the integration test that queries local history, run `THREAD_BOARD_LIVE_TESTS=1 swift test` with a signed-in account and at least one local thread.

With a local Claude Code chat open in Claude Desktop, run `THREAD_BOARD_CLAUDE_LIVE_TESTS=1 swift test` to verify the local metadata and live session match. The default tests use temporary files for Claude, including the filesystem watcher test.

With a regular Claude Desktop chat cached locally, run `THREAD_BOARD_CHAT_LIVE_TESTS=1 swift test` to check that Thread Board can read user message timestamps.

With a current weekly limit and reset date cached by Claude Desktop, run `THREAD_BOARD_CLAUDE_USAGE_LIVE_TESTS=1 swift test --filter UsageTests` to check the local usage reader.

With Node.js available, run `bash Scripts/test-observer.sh "build/Thread Board.app/Contents/MacOS/Observe"` to check six events using a disposable thread ID. Omit the path to test the installed compatibility link.

### Icons

After editing [Operator.svg](../Resources/Icons/Operator.svg), regenerate the app icon.

```sh
swift Scripts/Icon.swift
iconutil -c icns build/Desk.iconset -o Resources/Desk.icns
```

The build copies [OperatorTemplate.svg](../Resources/Icons/OperatorTemplate.svg) directly into the app. Keep the `Template` suffix so macOS tints the menu bar icon automatically.
