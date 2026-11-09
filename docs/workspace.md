# Workspace: several notes open (tabs)

Several notes can be open at once. The library is the first tab and always
there; every note that is opened gets a tab of its own, and opening a note that
is open shows its tab. The design is in the UI concept ("Several notes open
(tabs)").

Tabs are a feature of the app, not of the format: nothing about them is ever
written into a note file (the specification leaves the user interface out,
Section 1.2). Opening, switching and closing tabs never rewrites a note. The
tab list is kept in `workspace.json` in the app support directory, next to
`settings.json`, written atomically.

## What the user sees

- **Wide screens** (720 px and more): a strip of tabs above the page. The
  library first, then the open notes. A tab shows the title, a mark and a close
  button. The strip scrolls sideways when the tabs do not fit (a fade marks the
  end), and the shown tab is scrolled into view. A middle click closes a tab; a
  right click or a long press opens its menu (close, close other tabs, close all
  tabs). The strip is hidden in fullscreen.
- **Phones**: no strip. The top bar of a note has a button with the number of
  open notes. It opens the sheet "Open notes": the library, then every note
  with its folder, its page and its state, and a close button. The pages
  button of the top bar is in the menu there (the bar is full).
- **Marks** on a tab: a dot for unsaved changes, a spinner while saving, a red
  icon if the save failed or the file changed elsewhere, a lock for a note that
  can only be read, a warning and a struck-through title for a note that is
  gone.
- **Keyboard**: Ctrl+W closes the tab, Ctrl+Tab and Ctrl+Shift+Tab (or
  Ctrl+Page down and up) go to the next and the previous tab, Ctrl+1 is the
  library, Ctrl+2 to Ctrl+8 the notes in order and Ctrl+9 the last tab.
- **Back**: the first back leaves fullscreen, the next one goes to the
  library. The tab stays open. Closing is done with the close button.

## What the tabs share

One `ToolState` (pen, color, width, finger drawing, its saving) and one
clipboard (`SharedClipboard`) belong to the workspace, not to a note. The pen
is the same in every tab. A copy can only be pasted into the note it came from
for now: pictures in it are placements of files of that note, and pasting into
another note has to copy the files as well. That is later.

## Sleep

Only the shown tab is awake. A tab that is left is saved and then sleeps; a
sleeping tab runs nothing (no autosave timer, no dialog, no listener that
writes).

| state | in memory | |
|---|---|---|
| awake | everything | the shown tab |
| light, warm | the editor with its undo history, the (saved) save session, the page and the view, **and the decoded pictures, tiles and page thumbnails** | only the screen is gone; showing the tab needs no drawing |
| light, cold | as light, warm, without pictures, tiles and thumbnails | they are freed (the large part of the memory) and drawn again when the tab is shown |
| deep | the path, the version of the saved file, the page | the editor is gone; waking reads the file again |

- **Leaving** a tab: a text edit is finished, the save session is flushed. If
  everything is saved the tab goes to light sleep. If not, the tab does not
  sleep: a conflict (the file changed elsewhere) is answered in the question of
  the editor itself (copy, overwrite, load the other version, decide later), a
  failed save asks "Could not save" with "Stay" and "Discard changes". Discarding
  sends the tab to deep sleep with the file as it was last saved. A read-only
  note has nothing to save and goes to deep sleep at once.
- **Demotion** is lazy and happens when tabs are switched: the `maxWarm` (2)
  tabs that were left last stay warm, the other light sleepers turn cold; at
  most `maxLight` (4) tabs stay in light sleep, and a light sleep older than
  `deepAfter` (10 minutes) becomes a deep one. A low-memory signal of the system
  (`didHaveMemoryPressure`) puts every light sleep to deep sleep, which frees
  everything. No timer runs
  while tabs sleep. Both numbers are a first guess and should be tuned on the
  tablet.
- **No loading when switching**: a tab with its editor (light) is shown in
  the first frame, as it was, with the same zoom and place on the page; the
  file is checked right after, and only a changed file replaces what is
  shown. A warm tab also has its tiles, so nothing is drawn again. A tab that
  has to read its file (deep, or a restart) shows an empty page and the
  message "Opening …" only if that takes longer than 150 ms.
- **Waking**: in a Nextcloud library the quick check for a newer file on the
  server runs first (as when a note is opened). Then the file is looked at:
  - gone: the tab says "This note is gone" (with "Back to library" and "Close
    tab"); everything was saved before the tab was left;
  - light sleep and the version is the one that was saved: the editor continues,
    undo history included;
  - otherwise the file is read again. If the tab had an undo history, a message
    says that it was cleared because the file changed;
  - a file that cannot be read shows "This note could not be opened" with a
    retry button.

## Closing and the rest of the app

- Closing a tab saves it first. If it cannot be saved the same question as when
  leaving is asked, and the tab stays unless the user discards.
- Changing the storage (local or Nextcloud), clearing the Nextcloud cache and
  changing the folder first save the shown tab and close all tabs. If a tab
  cannot be saved and the user stays, nothing changes.
- Closing the window (desktop) saves the shown tab; if it cannot be saved and
  the user stays, the app stays open (`didRequestAppExit`).
- A note that is renamed or deleted from the library while its tab sleeps is
  noticed when the tab wakes; the tab does not follow a rename (later). A
  rename in the editor updates the tab.
- Files handed to the app by other apps open as a tab like the notes of the
  library.

## Saved tabs

`workspace.json` holds, per library (storage mode and folder, so tabs of another
library are never opened), the paths of the open notes, the page, the zoom and the position of each, and
the shown tab. Written when the tab list changes, when a tab is left, and when
the app goes to the background. At the next start the tabs come back as deep
sleepers (a note that is gone is skipped) and the shown one wakes. The setting
"Reopen tabs on start" (Settings, General; `restore_tabs`) turns it off.

## Code

| what | where |
|---|---|
| tabs, sleep, switching, closing, saved tabs | `app/lib/workspace/workspace_controller.dart` |
| the home of the app, shared tools and clipboard, shortcuts | `workspace_shell.dart` |
| strip, phone sheet, count button, marks, state pages | `tab_strip.dart`, `tab_switcher_sheet.dart`, `tab_count_button.dart`, `tab_status.dart`, `tab_pages.dart` |
| file of the saved tabs | `workspace_store.dart` |
| opening a note as a tab | `app/lib/file_opening.dart` (`openBytes`) |
| tests | `app/test/workspace/` |

## Known limits

- Tabs cannot be dragged to reorder yet.
- Copy and paste between notes (see above).
- Not tried on a real device yet: the numbers for warm, light and deep sleep
  (`maxWarm` 2, `maxLight` 4, `deepAfter` 10 minutes), and the memory use with
  many large notes. A warm tab keeps up to 96 tiles of 512 x 512 pixels, so
  `maxWarm` is the setting that trades memory for instant switching.
