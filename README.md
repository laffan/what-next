# What Next

A personal to-do app for macOS, iPadOS and iOS, organised the way Things is. The apps work offline and sync through a small server of your own. Agents and other tools can read and add to the same lists.

| Folder | What it is |
| --- | --- |
| `app/` | The SwiftUI app and its widgets. `app/Core` holds storage, sync and list logic. |
| `server/` | PHP and SQLite for Apache: sync, REST API and MCP server. No Composer, Docker or background process. |
| `shared/fixtures/` | Cases that the Swift and PHP tests both run, so the two sides agree on lists and repeats. |
| `docs/` | [Install](docs/install.md), [agents](docs/agents.md), [API](docs/api.md), [Kindlebrain](docs/kindlebrain.md) |

## What it does

- **Lists:** Inbox, Today with This Evening, Upcoming, Anytime, Someday, Logbook and Trash.
- **Groups:** areas contain projects, projects contain headings, and all of them contain to-dos.
- **To-dos:** notes, checklists, nested tags, start dates, deadlines, reminders and repeats.
- **Markdown in notes**, with the marks left visible: `# ` headings, `**bold**` (⌘B), `*italic*` (⌘I), `~~struck~~`, `::highlighted::`, `` `code` ``, lists, quotes and links.
- **New to-dos** go to the top of the list. On iPhone and iPad, drag the blue + into a list to put one in a certain place, or on the iPhone's main screen onto a list, project or area.
- **Selecting:** on iPhone and iPad, swipe a to-do or project to the left to select it, then tap or swipe more. A tray at the bottom acts on all of them, and dragging one takes the others along. Another swipe or tap takes one back. On a Mac, swipe with two fingers on the trackpad, or click. ⌘-click adds or removes one and ⇧-click selects a range, also on an iPad with a mouse or trackpad, where ⌥-click selects one without opening it.
- **Dragging to the sidebar** (Mac and iPad): drop a to-do or project, or everything selected, on a list, project or area. Upcoming asks for a day, the Logbook completes, and dragging out of the Trash puts back.
- **Getting around:** Quick Find, drag to reorder, and Quick Entry from any Mac app with ⌃Space.
- **Menu bar** (Mac): the app stays there after its window closes, and is in the Dock only while a window is open. A click on the icon shows Today. Settings can put the next to-do beside the icon.
- **Keyboard** (Mac, and iPad with a keyboard), mostly as in Things: ↑ ↓ select, also after a click in the sidebar (⇧ extends, ⌥ goes to the ends), ⌘↑ ⌘↓ move to-dos, or the checklist item you are writing (⌥⌘ to the ends), ↑ ↓ go from one checklist item to the next while you write, ⌫ deletes, Return opens, ⌘Return or Escape closes, Space adds, ⌘1–⌘8 and ⌃⌥⌘↑ ↓ switch lists, ⌘← goes back. The menus have the rest.
- **Undo:** ⌘Z and ⇧⌘Z go through everything you did, typing included, also while you are writing. On an iPhone or iPad without a keyboard, shaking or a three-finger swipe does the same, except that in a text it undoes only what was typed there.
- **Post-it** (experimental): one square note above the lists, in a section that folds. Draw and erase with Apple Pencil on an iPad with iOS 18 or newer, double-tap to write on any device, and paste pictures. Tap a text or picture to move, resize, turn or delete it. It syncs, follows light and dark mode, and has a widget. Agents cannot see it.
- **Calendars:** events from the calendars on the device appear in Today and Upcoming. They are never sent to the server, so agents cannot see them here.
- **Widgets:** any list, project or area on the Home Screen, desktop or Lock Screen. To-dos can be completed from the widget.
- **Siri and Shortcuts:** an Add To-Do action.
- **Import:** areas, projects, to-dos and the Logbook from Things 3. See [Install](docs/install.md#import-from-things).

Two differences from Things:

- A repeating to-do creates its next occurrence when you complete it. Missed occurrences do not pile up.
- There is no share extension.

## Tests

```sh
php server/tests/run.php
cd app/Core && swift test
```

The app also has a UI test, run from Xcode with ⌘U on an iPhone simulator.

[`docs/github-workflow.yml`](docs/github-workflow.yml) runs all of these on GitHub. Copy it to `.github/workflows/ci.yml` to switch it on.
