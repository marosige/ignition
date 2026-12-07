# UI patterns

Shared building blocks so the screens feel like one app. Individual screens may still need their own things.

## Toolbar
- Every page ends with the Apply/Sync pill at the right edge (`PageToolbar` / `BarePageToolbar`).
- The page's own buttons come first, each in its own pill, left of it. The add action comes first and is named
  "Add" with a plus icon (`Track…` on Dotfiles). Labels stay short so the buttons fit a narrow window; the tooltip
  says the rest.
- Secondary page actions follow it: Import, Copy from…, Refresh.

## Profile pages (Dock, Finder Favorites, Login Apps, Folder Structure, Dotfiles)
- `List` with `.cardList()`; the top row is `ProfileTargetPicker().profilePickerRow()` ("Edit for").
- Sections have `Text(...).listTitle()` headers and `.listCaption()` footers.
- Rows are cards (`.cardRow()`), no separator lines, about 34 pt high.
- Empty lists show `EmptyRow(symbol:title:hint:)`.
- Row actions, right to left from the end: remove (minus), reveal in Finder, edit (pencil), move to profile
  (`ProfileMoveMenu`), then state / primary action (Link, Install).
- Folders and dotfiles are sorted A to Z; the Dock and Finder lists are ordered by dragging.

## Software pages (All Software, Install Software, Extensions, From GitHub)
- Grouped `Form` lists; the profile membership is shown with `PackagePills` and the uninstall button comes last.
- Extensions installed in an editor (VS Code, Android Studio, …) that no profile lists appear on the Overview under
  "Not Saved Yet", like apps, and are included in "Save Everything".
- From GitHub lists one section with an `InfoBox`, an add row (like Extensions) and a row per tool: pills, link to
  GitHub, then install or update, and uninstall last.
- Detail pages use `DetailCard`, `DetailRow` and `ProfilesCard`; the header shows the source logo and name.

## Dialogs
- Settings that belong to a page open as a sheet with a Done button (GitHub connection, Apply handles).
- Short explanations are popovers; destructive choices use confirmation dialogs.
