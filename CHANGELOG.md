# Changelog

All Panels+ features development history, from the very beginning. Want to know how it has changed through time?

## Unreleased

- Panels+ settings now have their own tab in KOReader's top menu.
- Fixed visual artifacts when moving or resizing the zoom control.

## v1.7.0 — 2026-11-27

[Release notes](https://github.com/KristanLaimon/PanelsPlus/releases/tag/v1.7.0)

### Reading and navigation

- Added a customizable floating zoom widget: drag it to adjust zoom without opening the settings. Its size, position, transparency, and zoom range can be adjusted, or readers can use the existing settings-based control instead.
- Zoom can be triggered by a two-finger pinch, two-finger tap, or long press. When long press is assigned to zoom, hold and drag to look up text.
- Added smooth animated transitions across page turns in EPUB, KEPUB, and MOBI books. The transition reuses the current view where possible to reduce unnecessary screen flashes.
- Improved Safe and Smart panel detection and reading order for manga and comics, including better handling of complex layouts.
- Added customizable full-screen refresh settings to reduce e-ink ghosting: follow KOReader's settings, refresh on each panel or page change, or choose an interval.
- Fixed a visual artifact when dragging the zoom control and corrected a panel display issue on e-ink devices.

### Working with other plugins

- Added Ink-Away integration so readers can view and edit annotations while reading focused panels. Settings control how the panel view appears beside Ink-Away's annotation toolbar and how annotations are folded.
- Ink-Away 4.5.0 or later is required. Integration supports CBZ, CBR, and PDF; it is disabled for EPUB, KEPUB, and MOBI in this release. Annotations remain visible during smooth transitions and in the surrounding page area in No Crop mode.
- Improved compatibility with Meguru's double-page display and other supported plugins.
- Compatible plugins are recognized when installed alongside Panels+. The release notes list Meguru 1.7.0 or later and LiveLight 1.2.0 or later; LiveLight support was first introduced in v1.6.0.
- Introduced a refreshed Panels+ identity and an [official website](https://www.panelsplus.site/) with an interactive demonstration.

## v1.6.0 — 2026-11-06

[Release notes](https://github.com/KristanLaimon/PanelsPlus/releases/tag/v1.6.0)

- Added LiveLight compatibility for adjusting the light with gestures while reading.
- Added controls to invert panel colors while keeping KOReader's interface in dark mode. Color preferences are saved per document, and Panels+ now follows KOReader's document inversion setting. Thanks to @Nabistay for reporting the inversion issue that led to this improvement.
- Added Brazilian Portuguese translation. Thanks to @MatheusLope for the translation.
- Fixed display refresh when changing colors in No Crop mode and incorrect icon sizing in landscape orientation.

## v1.5.1 — 2026-10-24

This patch release fixes model selection for the OCR features introduced in v1.5.0; see that release's notes below for the feature details.

- Fixed OCR language selection so Panels+ recognizes Tesseract models installed manually in KOReader and no longer shows duplicate models in the language menu.

## v1.5.0 — 2026-10-18

### Panel reading

- Introduced **Safe and Smart** panel detection modes. Safe is the default and favors keeping uncertain connected areas together; optional Smart tries to separate more panels, including some connected by artwork or speech bubbles, but can produce false positives.
- Added editable reading profiles, with suggested settings for e-readers and Android or desktop devices. Existing users can restore the suggested profiles with **Add defaults**.
- Added an optional two-finger tap to open panels, leaving the long press available for other gestures or plugins.
- Added smooth transition styles, from steady movement to different acceleration and slowing effects. These are especially noticeable on faster screens.
- Added options to rotate double-page spreads in the panel viewer, while reading, or both, with a choice of rotation direction. The screen returns to its previous orientation after the spread.
- Added removal of detected dark fold lines, enabled by default. These options work with a spread stored as one wide page or image; they do not combine separate pages or restore missing artwork. Rotation while reading is unavailable in continuous view, and fold removal may not apply at very high zoom.
- Improved the panel viewer's controls, night mode, contrast and saturation, and memory use.
- Redesigned the configuration interface with layouts that adapt to screen orientation and icons in **More Config...**.

### Text and languages

- Improved touch-and-hold word selection and dictionary lookup, including OCR for image-based books and text selection in PDFs. Recognition can still vary with the page and lettering.
- Added OCR support for images in text-based books, language selection per document, and an option to use a PDF's existing text layer instead of OCR. An optional build bundles English and Spanish OCR models tuned for manga lettering; the standard build uses language models already installed in KOReader.
- Added Simplified Chinese translation and refined the Spanish translation.

### Fixes

- Improved word selection and recognition, including selection on rotated panels and handling of unreadable text.
- Fixed unintended exits when zooming out with the left-edge gesture and reduced unnecessary memory use.
- Improved compatibility with Android rotation, KOReader gestures, and older KOReader versions.

[v1.5.0 release notice](https://github.com/KristanLaimon/PanelsPlus/releases/tag/v1.5.0) · [Detailed v1.5.1 notes for this update](https://github.com/KristanLaimon/PanelsPlus/releases/tag/v1.5.1)

## v1.4.0 — 2026-09-12

[Release notes](https://github.com/KristanLaimon/PanelsPlus/releases/tag/v1.4.0)

### Reading and panel detection

- Added panel-by-panel reading for images embedded in EPUB, KEPUB, and MOBI books, alongside CBZ, CBR, and PDF. Panel navigation can continue across embedded-image pages, with smooth camera movement and animated page turns where the device supports them.
- Reworked panel detection and reading order for manga and comics, including stacked vertical panels, complex Western layouts, and four-panel comics. The release's hand-annotated benchmark reported 95.8% precision, 93.8% recall, and 94.8% F1, compared with 78.2%, 80.5%, and 79.4% respectively in v1.3.0; correct reading order rose from 46.9% to 81.9% of benchmark pages.
- Replaced the separate Quick, Smart, and Deep detection choices with one improved detector, intended to handle manga and comics more consistently while reducing detection time.
- Added the optional **Nav. Animated** mode for supported e-ink devices, including Kindle and Kobo. It uses device page-refresh animations; it is unavailable on Android and desktop/Linux.

### Preferences and controls

- Panels+ now remembers reading preferences separately for each book, including reading mode and crop settings, and restores them when the book is reopened.
- Tap and swipe navigation now follow the selected reading direction by default. Separate options let readers invert tap direction and panel-swipe direction.
- Added keyboard navigation with **A** / **D** and the left / right arrow keys.
- Restored Kobo physical page-turn buttons and support for compatible Bluetooth page turners. Page-turn controls can cross between the last panel of one page and the first panel of the next.
- Moved less frequently used options into the viewer's **More config...** menu to keep the main controls simpler.

### Languages and installation

- Added a Spanish translation and an internationalization system for additional translations.
- Added package-manager discovery and installation through the KOReader Plugin Appstore and ZEN Package Manager, using standardized package metadata.

### Fixes and performance

- Fixed panel order and navigation on irregular comic layouts and stacked manga panels, reversed swipe directions, and smooth navigation that failed to preserve the selected margin crop.
- Fixed rotation handling so panel framing and zoom survive orientation changes in image-based and reflowable books without KOReader overwriting the active view.
- Fixed sudden viewer closes or crashes when another plugin closes or changes the document.
- Reduced redundant rendering, memory use, and CPU overhead when navigating embedded images, including on low-memory e-ink readers. Cleaned up several verbose menu labels.

The release package was reissued on 12 September 2026 to correct ZenPM metadata and a release-day bug. If you downloaded the package that day, install the updated ZIP; if you installed through a package manager, uninstall and reinstall it through the same manager.

## v1.3.0 — 2026-08-19

[Full release notes](https://github.com/KristanLaimon/PanelsPlus/releases/tag/v1.3.0) · “The Touchy Update”

### Touch controls and navigation

- Enabled Panels+ by default for CBZ, CBR, and PDF books, with improved panel detection for Western comics and fewer tiny false panels from marks such as footer rules.
- Added options to move between panels by tapping the screen edges and to turn swipe navigation off. Forward direction follows the selected comic or manga reading mode.
- Added one-handed zoom: swipe up or down along the left edge to zoom into or out of the current panel.
- Added support for Kobo page-turn buttons, compatible Bluetooth remotes, and Kobo corner and zoom gestures. Page-turn buttons can move between the last panel of one page and the first panel of the next.
- Added a visual rotation picker that shows the available page orientations.

### Text lookup and display

- Added experimental touch-and-hold word selection and dictionary lookup in comic and manga panels in CBZ, CBR, and PDF books. This feature requires KOReader's OCR engine and at least one installed dictionary. OCR recognition can miss or misread stylized or handwritten lettering.
- Added dark mode support to the panel viewer so it follows KOReader's night mode.
- Improved rotation handling and preserved the panel zoom and framing when rotating the device.

### Compatibility

- Added compatibility with supported Kobo plugin gestures and page-turner events.
- EPUB, MOBI, and other reflowable text formats are not officially supported in this release.

## [v1.2.0 — 2026-07-30](https://github.com/KristanLaimon/PanelsPlus/releases/tag/v1.2.0)

- Added optional smooth camera transitions between panels, with adjustable duration and frame count. Transitions across page boundaries run when the next page is already cached; otherwise, navigation switches pages immediately.
- Added **No Crop** mode, which centers a screen-shaped view on the selected panel and keeps nearby page content visible. Expanded **Loose Crop** bleed to 100%, measured against the panel's longer dimension.
- Fixed transition and page-tile memory leaks, improved panel navigation on low-memory devices, and skipped expensive native detection renders when memory is low.
- Added support for older KOReader versions and clarified the detector mode names.

## v1.0.0 release candidates — May–July 2026

The early releases introduced automatic panel-by-panel reading and prepared upcoming pages in the background.

### [RC5 — July 26, 2026](https://github.com/KristanLaimon/PanelsPlus/releases/tag/v1.0.0-RC5)

- Made panel detection and opening the viewer much faster, with smoother panel switching and background pre-rendering.
- Improved detection on dark pages and for small panels separated by narrow or tilted gutters. Added Auto, Gutter, and Outline detection modes, selectable from the menu or viewer.
- Added controls for preparing upcoming panels in advance and choosing the detection mode.
- Fixed long-session crashes, stale prefetch work, and several panel cache and low-memory issues.

### [v1.0.0-RC4](https://github.com/KristanLaimon/PanelsPlus/releases/tag/v1.0.0-RC4) — May 23, 2026

- Added mouse zooming and panning, and let readers use their document gestures while panel view is open. Added a shortcut back to KOReader's native focus zoom and an optional bottom progress bar.
- Fixed gesture forwarding, page refresh handling, and a memory leak during long reading sessions.

### [v1.0.0-RC3](https://github.com/KristanLaimon/PanelsPlus/releases/tag/v1.0.0-RC3) — May 23, 2026

- Reduced memory use during long reading sessions and made release downloads available as packaged ZIP files.

### [v1.0.0-RC2](https://github.com/KristanLaimon/PanelsPlus/releases/tag/v1.0.0-RC2) — May 23, 2026

- Made panel detection safer and faster, and added build scripts for Windows users.
