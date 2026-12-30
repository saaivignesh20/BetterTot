# Manual Testing

Run `scripts/test.sh` before this checklist. Test an app bundle built with
`scripts/bundle.sh`, not only `swift run`.

## Panel and Editing

- [ ] Return inserts a newline and never dismisses the panel.
- [ ] Return continues `- ` and `* ` bullets, including indented bullets.
- [ ] Return after `☐`, `☑`, or legacy Markdown checkbox markers creates a new
      unchecked `☐` checkbox.
- [ ] Clicking `☐` or `☑` toggles it without changing the task text.
- [ ] Command-Return toggles the checkbox on the current line and is undoable.
- [ ] Toggling a legacy `- [ ] ` or `- [x] ` line converts it to `☑` or `☐`.
- [ ] Return on an empty bullet or checkbox removes its marker and exits the
      list.
- [ ] Markdown headings, bold, italic, strikethrough, inline code, fenced code,
      and web links style live; complete delimiters are hidden, bold follows
      the pad color, and exported text retains the original Markdown.
- [ ] `snake_case_name` and `https://example.com/a_b_c` stay literal; the URL
      is clickable.
- [ ] Command-B with no selection, type a word, Command-B, keep typing: only the
      word is bold. Return at the end of a bold line leaves no visible `**`.
- [ ] The editor is focused when opened from both the status item and shortcut.
- [ ] Escape and outside clicks dismiss only an unpinned panel.
- [ ] Clicking the menu-bar icon while open closes it without reopening it.
- [ ] Dragging the panel background pins it at the dragged position.
- [ ] The pin button beside Settings reflects click-to-pin and drag-to-pin.
- [ ] Pinning does not recreate the editor or discard its undo history.
- [ ] The close button dismisses both modes; reopening a closed pinned panel
      returns it beneath the menu-bar icon.
- [ ] The Settings button closes the panel and opens Settings.
- [ ] The footer shows Ask AI and the save status on the left, and Settings at the
      right edge.
- [ ] Seven distinct colored pad selectors are visible, and selection does not
      rely on color alone.
- [ ] Control-Tab selects the next pad and Control-Shift-Tab selects the
      previous pad; Command-Left and Command-Right navigate within text without
      switching pads.
- [ ] Rapidly switching pads while typing never loses or crosses text.
- [ ] Undo after switching pads never edits the wrong pad.
- [ ] Selection and scroll position are restored for each pad.
- [ ] The panel remains correctly positioned on a second display and near each
      screen edge.
- [ ] Japanese or Chinese IME composition works; Escape cancels composition
      before it dismisses the panel, and Return remains owned by the IME while
      text is marked.

## Persistence and Recovery

- [ ] Type, immediately terminate BetterTot with `kill -9`, and confirm that the
      text is recovered on relaunch.
- [ ] Create a manual backup and restore it without losing newer data.
- [ ] Import into a non-empty pad using both Replace and Append.
- [ ] Export one pad and all pads, then verify the UTF-8 text files.

## Command Bar and Ask AI

- [ ] Command-K opens a one-line box with the cursor in it and the note still visible.
      Escape closes the box, not the panel.
- [ ] Typing a word lists at most three matches; Down and Return open the note with the
      match selected.
- [ ] An answer streams in, Command-C copies it, and Return adds it as one undo.
- [ ] With text selected, the box says Selection and the answer uses only that text.
- [ ] Tab switches to All Notes, and the answer uses every note. A very long note shows its reading progress.
- [ ] With Apple Intelligence off, the bar explains how to turn it on.
- [ ] The panel outline and shadow stay round over light and dark windows.

## Quick Bar

- [ ] Option-Shift-Space opens the bar over another app, also in full screen, and typing
      goes into it at once. The other app stays active after Escape.
- [ ] Command-Return adds the text to the note shown in the bar. Tab chooses the note.
- [ ] A saved link gets its title and a short summary. Offline, the link alone is saved.
- [ ] A link with a question gives an answer from that page.
- [ ] "hello world" gets a short greeting that does not mention the notes.
- [ ] "what time is the meeting?" without a meeting in the notes gives no made-up time.
- [ ] The shadow fades out on all sides over a white window, with no straight edge.
- [ ] Click another window with text in the bar, then reopen it. The text is still there.
- [ ] With locked notes, the shortcut shows the unlock window.

## Menu Bar Icon

- [ ] On macOS 27, the icon has the system highlight while the panel is open, after a
      click and after the shortcut. It goes away when the panel closes in any way.
- [ ] Right-click and Control-click show the menu and do not open the panel.

## Settings

- [ ] General, Pads, Editor, Storage, and Updates are reachable from the vertical
      navigation and fit within the compact window in light and dark appearances.
- [ ] A changed global shortcut works outside BetterTot and survives relaunch.
- [ ] Select each pad on the Pads page, assign a name and color, and confirm its
      panel dot, tooltip, and editor accessibility label update immediately.
- [ ] Relaunch BetterTot and confirm custom pad names and colors persist.
- [ ] Clearing a custom name restores `Scratchpad N`; overlong and multiline
      names show an error without changing the existing customization.
- [ ] Plain letters are rejected while recording a shortcut.
- [ ] Starting shortcut recording and then focusing a pinned pad ends recording
      and sends typing to the note.
- [ ] A shortcut already owned by another app produces an actionable alert and
      leaves the previous shortcut active.
- [ ] Choosing a font or size updates the preview and every pad at once; font and
      text-substitution settings survive relaunch.
- [ ] On an Apple Intelligence-compatible Mac running macOS 15.1 or later,
      Writing Tools & Siri is off by default; enabling it restores the system
      writing-tools cursor affordance, and disabling it removes that affordance.
- [ ] While a Writing Tools session is active, intermediate suggestions are not
      written to the pad file; ending the session saves the accepted text.
- [ ] Pads shows seven numbered colored circles, Color is a native pop-up, and
      the rounded Name field has a visible focus ring and current system styling.
- [ ] Storage contains no local-recovery, local-folder, mirror, enable, or
      destination controls.
- [ ] With iCloud Drive available, Back Up Now publishes to `BetterTot Backups
      (org.bettertot.BetterTot)` and Storage shows the latest time and size.
- [ ] With iCloud Drive unavailable, pad editing survives relaunch, no local
      `Backups` folder is created, and the status menu reports that backup needs
      attention.
- [ ] Place an unknown file in the deterministic iCloud folder. Automatic
      Settings refresh blocks backup and pruning, preserves the file unchanged,
      and shows the problem after the window regains focus.
- [ ] Replace `BetterTot.app`, then reinstall it without deleting Application
      Support. Existing pads, journals, and iCloud backups are rediscovered.
- [ ] A bundled release checks once at launch, does not check again within 24
      hours after success, and still permits Check for Updates manually.
- [ ] Update checks never download or install software automatically.

## Encryption

- Turn on Encrypt Notes. Check that pad files are not readable in a text editor.
- Lock the Mac, unlock it, then open BetterTot. Unlock with Touch ID.
- Cancel Touch ID and unlock with the password. Try a wrong password first.
- With a signed build, turn on Unlock with iCloud Keychain. Quit and reopen BetterTot,
  then lock and unlock the Mac. The notes open without a question both times.
- Choose Lock Notes, then quit and reopen BetterTot. It asks for the password.
- On a second Mac with the same Apple account, wait for iCloud Drive and open BetterTot
  for the first time. Choose Restore. The notes open without a password, also when the
  first Mac's notes are locked with Lock Notes.
- Turn encryption off. Check that every note is still there.
- Choose Forgot password? and Reset. The old folder is in the Trash.

## Accessibility

- [ ] VoiceOver announces pad changes as `Scratchpad N`, includes a custom name
      when present, and includes the empty state when appropriate.
- [ ] The editor identifies the selected pad.
- [ ] Every panel and settings control is keyboard-reachable and labelled.
