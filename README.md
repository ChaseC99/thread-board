# Thread Board

This is a local, ad hoc signed SwiftUI utility for this Mac. Launch ~/Applications/Thread Board.app. Click the overlapping windows icon in the menu bar and choose Open Thread Board. With the app focused, ⇧⌘M opens the menu, ⌘G groups selected tasks, and ⌘R refreshes. Click a menu task or anywhere on a main window task row to open a local Codex chat. Right-click for local actions, including Archive. Drag to a sidebar group or use Move to. Right-click a sidebar group to rename it or ungroup its tasks.

## Status and privacy

Thread Board uses the installed Codex App Server over its own stdio connection. It lists the current account’s 30 most recently updated local interactive chats on startup and during recent activity, and retains previously discovered rows. Settings can import up to 100 recent chats. The list is local and is not automatically cleared when Codex changes accounts or archives a thread. Hidden project filters and aliases use the checkout folder name. Identically named folders share settings. The app has no cloud chat feed.

The app asks for latest turn metadata with itemsView set to notLoaded. It ignores server previews. It never resumes threads or sends prompts. A separate server cannot see the desktop's runtime directly. Finished means a completed turn or Stop event. Stopped includes interruptions and failures. Archive is a local dismissal keyed to the last turn. A different turn restores the task by default.

In Codex Settings → Hooks review the five commands pointing at ~/Applications/Agent Desk.app/Contents/MacOS/Observe. They are global to local Codex. Their input can include sensitive message or tool data. The helper discards that content and keeps one record per chat containing event, time and turn ID. UserPromptSubmit and PreModelRequest indicate activity. PermissionRequest is an approval hint that expires after five minutes or on another event. There is no general hook for all unanswered questions. Running goes unknown after 15 minutes without fresh evidence. Stale or disconnected history also gives unknown. Hooks do not reconstruct past approvals. Notifications and login launch start off.

## Compatibility

Thread Board keeps its original bundle identifier, local data folder and window preference to preserve settings. Existing trusted Codex commands use a hidden compatibility link at `~/Applications/Agent Desk.app` pointing to `Thread Board.app` in the same folder. For a fresh install, create this link before enabling hooks with `ln -s "Thread Board.app" "$HOME/Applications/Agent Desk.app"` if the old path is unused. On uninstall, remove the link after removing hooks.

## Storage and removal

Settings → Remove Hooks removes only an exact match for the app's hook file. If you edited the file, remove just the Observe commands manually. Remove hooks before moving or uninstalling the app. Disable login launch, quit from Settings and move the app to Trash. Local state and event records are in ~/Library/Application Support/Agent Desk. The source directory is independent. Never delete that data to update the app.

## Build and checks

Run bash build.sh from this folder. The output is build/Thread Board.app. The existing icon is included. To regenerate it, run swift Icon.swift then iconutil -c icns Desk.iconset. Quit before replacing the installed bundle. Keep its location fixed for Codex and review the hook definitions if they change.

Run swiftc Feed.swift Store.swift Hooks.swift test/main.swift -o test/check && test/check for model and local history checks. Run bash test/observer.sh to test the installed helper with a unique disposable identifier. The tests do not message any agents.

## Sidebar layout

Below 650 points the window switches to a compact task list. It can shrink to 280 points. Use the list name at the top to switch views or open Settings. In wide view the plus beside Groups creates a folder and Settings stays at the bottom. Command-click individual tasks or Shift-click a range, then use Command-G. Use Command-F to search.

The history timestamp reflects the latest successful local history read. Opening the menu also requests a refresh. Event files are watched through macOS file notifications independently of history checks. Run bash test/layout.sh to check the panel frame on simulated display layouts.

## Activity

The checkmark lasts for one hour after the latest finished response, including responses you opened. Read receipts are no longer requested. Dismissed tasks stay in Archive until restored or resurfaced by a new turn.

Hook files wake the watcher. For new IDs, the app requests current-account local metadata with includedThreadIds, retrying after 1, 3, 8 and 20 seconds when indexing lags. A missing end timestamp on a historical interruption leaves status unconfirmed until a real event establishes it.

Regular history checks run once a minute for three minutes after activity and then stop. Startup, manual Refresh, opening a stale menu and end-of-turn events also sync history. Manual Refresh checks the latest 30 chats and bypasses the finished-turn cache. If no hook arrives during idle, use Refresh. Hosted chats remain outside the local feed.

## Working with the list

The top-right folder button creates a group with any selected tasks. Right-click a task to manage it. The trailing status on a collapsed group prioritizes attention, then running, then recent finishes. Groups stay together until all their tasks are inactive for at least one hour, when the group moves into Older. Use Refresh beside the update time to check local history. Archive includes manually dismissed chats and an Older disclosure. Restore brings a task back to recent for an hour. The ring shows remaining Codex usage. A counterclockwise tick measures time elapsed in the usage window. Hover for remaining time and click for the reset date. Usage is checked when shown, on hover or click with a one-minute cache, on manual refresh and at reset.
