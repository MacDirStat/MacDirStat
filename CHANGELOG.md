# Release notes

## 1.0.0 — 1 December 2026

The first public release of MacDirStat.

- Scan the startup disk, individual folders or several selected folders.
- Explore disk usage in a zoomable treemap alongside a file list.
- Search by name, path, extension and size; filter by file type.
- Identify supported extensionless files in the background.
- Review scan exclusions and errors, and move selected items to Trash with safety checks.
- Includes three Dock icons, offline help and optional update checks.

Requires macOS 13 or later. The universal build includes Apple silicon and Intel executables. Intel launch checks passed on macOS 15 and 26.

If you are using the 1.0.15 preview, download 1.0.0 manually. The preview version number is higher than 1.0.0, so its update checker will not offer this release.

## 0.9.0 — Performance and appearance

The treemap became quicker to zoom and pan, with clearer colours and more useful hover details. File recognition, scan diagnostics and permission handling improved, and the app, Help and About copy were brought into line for the first public release.

## 0.8.0 — Improved file recognition

Added background identification for supported files without extensions. Results are cached locally so unchanged files do not need to be checked repeatedly, and file-type colours update as identification completes.

## 0.7.0 — First packaged preview

Introduced the first packaged macOS build, with an interactive treemap, folder and file browsing, search and a file-type breakdown. Early packages added Apple silicon and Intel support, multi-folder scans, Finder integration and storage estimates that account for APFS behaviour.

These milestone numbers group the pre-release development work; they were not separately published releases.
