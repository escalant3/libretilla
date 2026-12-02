# Backlog

Smaller items collected from [`STATUS.md`](STATUS.md) (2026-11-09). Release work and the Microsoft Word check are
tracked there, not here. Numbers are stable references; don't renumber when items are done, tick them instead.

## Page and layout

- [x] 1. Margins have no editor. Page Setup only does paper size and orientation. *Done: File ▸ Margins….*
- [x] 2. No Paragraph… dialog for exact spacing and indent values. *Done: Format ▸ Paragraph… (⌥⌘M).*
- [x] 3. Multi-section documents use the last section's page setup everywhere. *Done for print and PDF: each
      section has its own paper, orientation and margins. The editor still shows, and Page Setup and Margins still
      edit, the final section's.*
- [x] 4. The space below the last line equals the top margin (TextKit's inset is symmetric). *Done: it's the
      bottom margin.*
- [x] 5. Superscript and subscript display at full size. *Done: drawn at ⅔ size, as in Word.*
- [x] 6. Lists with unusual indents look approximate (TextKit 2 gap G4). They save exactly. *Done: no
      `NSTextList`; list paragraphs keep their Word indents and the marker is drawn in front.*
- [ ] 32. The editor shows the final section's page setup for the whole document, and Page Setup and Margins
      edit only the final section (print and PDF follow each section since 3). *Partly done: sections laid out
      like the final one now follow its changes, so documents whose sections share a setup stay consistent.
      Editing a section with its own setup (e.g. a landscape one) still needs a design decision: show and edit
      the section at the caret, or offer "Apply to: whole document / this section" as Word does.*
- [ ] 33. Manual look at the Margins and Paragraph sheets in the running app (only unit-tested so far).

## Headers and footers

- [x] 7. A multi-section document prints the last section's headers and footers on every page. *Done: each
      section prints its own or inherited ones, with its own `w:titlePg`. The sheet still edits only the final
      section's (see 32).*
- [x] 38. Page numbers in headers and footers ignore `w:pgNumType` (a section restarting its numbering, or
      numbering in roman numerals), and `SECTIONPAGES` shows the document's page count. *Done for `w:pgNumType`:
      sections restart or continue their numbering in their own format, and the page's number picks odd or even
      headers, as in Word. `SECTIONPAGES` shows its section's page count.*
- [x] 8. A header taller than the top margin overlaps the body instead of pushing it down. *Done: the tallest
      header (footer) of a section moves its top (bottom) margin, unless the margin is negative ("exactly"),
      page by page as in Word: a different first page's taller header or footer moves only the first page.*
- [x] 9. Even-page headers and footers can't be edited in the sheet. *Done for documents that have them: the
      sheet switches between First, Odd and Even Pages.*
- [x] 40. The Header and Footer sheet can't turn odd and even pages on or off (`w:evenAndOddHeaders` in the
      settings part). *Done: "Different odd and even pages"; the settings part changes only by that element.*
- [ ] 10. The editor doesn't show headers and footers inline; they're edited only in the sheet (deliberate, ADR 0007).

## Pictures

- [ ] 11. Floating pictures (`wp:anchor`) show inline, with no text wrapping. *Partly done: pictures placed from
      their paragraph (or line) and the column (or margins), with square, tight, through or top-and-bottom
      wrapping, sit where Word puts them, on screen and in print, with the text wrapped around their rectangle (a
      side narrower than an inch stays empty); a page ends above one that wouldn't fit. Display only: the XML is
      untouched. Pictures without wrapping go behind or in front of the text (the editor draws both behind it).
      Pictures placed horizontally from the page are too (kept inside the column, where the text views draw);
      those placed vertically from the page or its margins still show inline. A floating picture can be selected
      and formatted but not dragged elsewhere. Handles on one not tried with a real mouse.*
- [x] 12. Pictures are formatted from a sheet, with no drag handles. *Done: a selected picture shows eight
      handles (corners scale it, edges stretch it; a rotated picture has corners only), previewed while dragging
      and applied as one Format Picture step. Unit-tested; not yet tried with a real mouse.*
- [x] 13. Copying a picture within Libretilla saves the copy as a new image. *Done within one document: the
      copy is another drawing of the same image part, with a new unique drawing id.*
- [ ] 14. Word 2010's newer brightness/contrast extension (`a14:imgEffect`) isn't read. *Needs a file from real
      Word first: the main picture may already have the effect applied (the layer holds the original), in which
      case drawing it again would apply it twice.*

## Tables

- [x] 15. No typing straight into cells; the sheet edits them. *Done (ADR 0008): a click in a cell opens an editor
      over it; Tab moves between cells, formatting commands work there, and leaving the table is one undo step.
      Up and Down arrows move into a table, between its rows and out of it, and Find searches its cells (see 16).*
- [ ] 16. Find, spell check and VoiceOver don't see cell text. *Partly done: each table row's picture is described
      by its cells' text ("Apples, 3, Green"), as chips are by their labels; not yet tried with VoiceOver. The find
      bar searches the cells that can be typed into, one cell at a time (a match opens its cell; Replace and Replace
      All type into it, one undo step per table). Unit-tested through `NSTextFinder`; not yet tried by hand (UI
      tests can't activate the app in the agent's session). With "Check Spelling While Typing", rows underline
      their cells' misspelled words on screen (not in print); corrections are made in the cell, typed in.*
- [x] 17. Banded rows and first-row shading from table styles (`w:tblStylePr`) aren't drawn. *Done: the
      conditional formats `w:tblLook` turns on (header and last rows, first and last columns, row and column bands,
      corner cells) give cells their shading, borders and bold, italic and colour, under the cell's own.*
- [x] 18. Nested tables show as one line of text per row. *Done: drawn as tables in their cells (the cell
      editor still shows a line per row, and such cells can't be edited, see 21).*
- [x] 19. A vertically merged cell's text sits in its first row. *Done: it flows down its rows, which grow at
      the bottom if needed, as in Word; each row draws only its own lines. Cell vertical alignment (`w:vAlign`)
      places text at the top, centre or bottom of its cell (or merged rows), and the cell editor opens there.*
- [x] 20. A table keeps its width after a page setup change until the document is reopened. *Done: tables
      are redrawn for the new text width (display only). Text that brings a table back drawn for another width
      (an undo) is refitted right after.*
- [x] 21. Cells containing links, images or nested tables can't be edited in the sheet. *Done in place (ADR
      0008): such cells are typed into on the page; links and pictures keep their markup and a nested table is
      kept whole (its own cells still go through Edit Table…). The sheet still shows these cells read-only.*

## Text, links and paste

- [ ] 22. Text inside fields and content controls can't be reformatted. Links containing fields, bookmarks or
      tracked changes stay opaque. *Partly done: fields, content controls, such links and tracked insertions
      can be reformatted, whole (bold, font, colour, … on every run inside; nothing else in their XML changes).
      Text content controls (plain or rich text, of plain runs, not bound to a custom XML part nor locked) are typed
      into like any text: typing over the placeholder replaces it (`w:showingPlcHdr` and the grey style go), and
      their properties are kept byte for byte. Fields and other controls still can't be edited, and part of one
      can't be formatted on its own.*
- [x] 23. Copy and paste inside Libretilla goes through RTF, so pasted formats are derived from their look, and
      links and objects paste as plain text. *Done within one document, for text and pictures: the paste keeps
      the Word paragraph and run formats, styles, links and list numbering (new paragraphs and links; bookmarks
      and comment ranges stay put). A paste into another Libretilla document keeps them too: the styles used are
      copied in (or the ones of the same name there), and links get their own relationships. Copies with
      fields, tables, chips, pictures or list items, and pastes into another document of the last two, still go
      through RTF.*
- [x] 34. Copied list items lose their markers until the list is renumbered (the marker attribute doesn't survive
      RTF). *Done within one document (see 23).*
- [x] 44. Pasting words (no paragraph mark) into a paragraph gave it the copied text's paragraph formatting: a few
      words pasted at the start of a heading turned it into a Normal paragraph, its text given direct formatting
      to look the same. Found while testing 23. *Done: as in Word, the paragraph keeps its own formatting and the
      pasted runs keep theirs.*
- [ ] 24. Footnotes, comments, text boxes and equations are placeholder chips that can't be edited. *Partly
      done for print: footnotes print at the foot of their reference's page (pages end early to fit them), and
      endnotes after the last paragraph, as in Word. A note too long for its page continues at the foot of the
      next, first, under a full-width separator (only if a page follows: the last page doesn't grow one). In the
      editor they're still chips, but double-clicking a footnote or endnote number edits its note in a sheet
      (undoable; a save rewrites only that note), double-clicking a comment's chip edits its text the same way (its
      author and date keep their bytes), and double-clicking a text box edits its text (in the drawing and its VML
      copy). Deleting a note's number or a comment's chip deletes the note or comment when saving (a comment that still has
      replies stays, for its thread). Insert ▸ Footnote and Endnote add notes (not tried by hand). Comments can't be added yet;
      equations stay chips.*

## Print and PDF

- [x] 25. The text of a paragraph that starts a new page also appears in the previous page's PDF text (search,
      copy, accessibility see it). *Done: it was any paragraph split across pages too (a page's PDF text held
      the whole paragraph). Printing now draws each page's own lines.*
- [x] 26. The page-break-before mark is set when the document opens; changing a paragraph's style doesn't affect
      printing until the document is reopened. *Done: restyling a paragraph updates the mark.*
- [x] 27. Placeholder chips print into PDFs as they look in the editor. *Done where Libretilla knows what Word
      prints: footnote and endnote references print their numbers (1, 2, … and i, ii, …), text boxes their text on a
      line of its own, comments nothing, and block content controls their paragraphs. Symbols (`w:sym`) in the
      Symbol font and common Wingdings show and print as their characters, and equations print in Word's linear
      format (`(−b±√(b^2−4ac))/(2a)`). Objects and other symbols still print as chips. Footnote text is printed too (see 24).*
- [x] 39. Print and PDF swapped the top and bottom margins: AppKit placed each page `bottomMargin` below the
      paper's top edge (any text view, macOS 26). Invisible with equal margins. *Done:
      `PrintTextView.locationOfPrintRect`.*

## Dark Mode and accessibility

- [x] 28. Text inside tables, chips and pictures isn't recoloured on a dark page. *Done for tables (text and
      automatic borders made readable; text on a light cell fill stays dark) and chips (no longer cached in one
      appearance). Pictures show as they are, as in Word.*
- [ ] 29. No real VoiceOver session yet; only the rotor unit test and the audit.
- [ ] 30. Manual look at the colour well popover, the highlight menu and the font popup with uninstalled fonts.
- [x] 35. List markers aren't recoloured on a dark page (they're drawn outside TextKit's rendering attributes).
      *Done: a marker takes the rendering colour of the text it gets its colour from.*
- [x] 42. The outline sidebar and the VoiceOver headings rotor missed the "Introducción" heading of
      `12-pages.docx`: Pages names that style `Heading`, and only the names `Title` and `heading 1`–`heading 9` were
      recognized. *Done: when no style in the chain has a heading name, `w:outlineLvl` (0 → level 1, 9 = body
      text) decides.*
- [x] 43. The bulleted lists of `12-pages.docx` showed no markers: their `w:abstractNum` has no levels, only
      `<w:numStyleLink w:val="Imported Style 1"/>`. *Done: such definitions take the levels of the definition the
      numbering style's own `w:numPr` points to (display only; adding a list keeps them).*

## Infrastructure

- [ ] 31. CI is disabled, and `testFindAndReplaceAll` fails only on the runner. Re-enable with
      `gh workflow enable CI`.
- [x] 36. `PictureCommandTests` crash now and then (EXC_BAD_ACCESS in `NSTextAttachment` drawing). Seen before
      2026-11-09's backlog work too. *Done: tests left documents open, which went with their test while their
      windows stayed; AppKit's window controller doesn't retain its document, so validating the toolbar (or drawing
      the window when a sheet put windows on screen) read freed objects. The window controller now holds its
      document weakly and every test closes what it opens. Four suite runs in a row: no crashes. Seen once more
      (2026-11-11, the attachment drawing crash): attachments replaced without an undo step (picture previews, table
      refits, the cell editor's live updates) are now kept alive for two seconds, since TextKit 2 may still draw
      lines laid out with them.*
- [x] 37. UI tests weren't run after backlog 1–6 (the app couldn't be activated in the agent's session), and the
      last attempt's accessibility audit reported "Contrast failed". Run them locally and check. *Done
      (2026-11-11): all 18 UI tests pass, the accessibility audit included.*
- [x] 41. The accessibility audit fails again (2026-11-11 evening) on the Settings window's "Page in Dark Mode"
      label ("Contrast failed"). *Done: it failed only on an external 1× display (an LG Full HD, which had the menu
      bar), where the audit measures text contrast lower; it passes on the built-in Retina display. UI tests now put
      their windows on the built-in display whichever display has the menu bar (`-LibretillaUITestScreen`; set
      `TEST_RUNNER_LIBRETILLA_UI_TEST_SCREEN` to a display's name, or `main`, to choose another).*
- [x] 45. An edit made just after a save started could be lost: `save(to:…)` took the snapshot, but AppKit notes
      which changes the save covers later (`changeCountToken(for:)`, after `save` has returned), so a change in between
      counted as saved without being in the file. *Done: the snapshot is taken in `changeCountToken(for:)`, with a
      test. Not checked by hand in the running app.*
- [x] 46. `duplicate()` (File ▸ Duplicate) writes without going through `save(to:…)`, so it failed ("The file couldn't be
      saved") in a document not saved since it was opened, and copied the last save's text, without later edits, in one
      that was. *Done: on the main thread `write(to:ofType:)` takes the document as it is now, with a test. Not checked
      by hand in the running app.*

## Suggested starting points

- 25 and 26: small, self-contained bugs.
- 37 and 36: confirm the test suites are green after backlog 1–6.
- 15, 16 and 17: one larger "tables" milestone.
