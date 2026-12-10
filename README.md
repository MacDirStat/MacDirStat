# MacDirStat

[![Website](https://img.shields.io/website?url=https%3A%2F%2Fmacdirstat.com&label=website&style=flat)](https://macdirstat.com)
[![Build](https://img.shields.io/github/actions/workflow/status/MacDirStat/MacDirStat/macos.yml?branch=main&label=build&style=flat)](https://github.com/MacDirStat/MacDirStat/actions/workflows/macos.yml)
[![License](https://img.shields.io/badge/license-GPL--3.0--or--later-blue?style=flat)](LICENSE.md)
![macOS 13+](https://img.shields.io/badge/macOS-13%2B-000000?logo=apple&logoColor=white&style=flat)

MacDirStat is a disk usage viewer for macOS. Scan a folder and see where its space is going in a treemap and file list.

[![MacDirStat showing a disk scan](Resources/Screenshots/MacDirStat.webp)](https://macdirstat.com)

[Website & downloads](https://macdirstat.com) · [Help](https://macdirstat.com/help) · [Source code](https://github.com/MacDirStat/MacDirStat)

## Features

- Treemap showing how files and folders contribute to disk usage.
- Sortable file list, search and file-type breakdowns.
- Zoom and pan through the treemap; reveal items in Finder.
- Scan selected folders without Full Disk Access; enable it only for protected locations.
- Move selected items to macOS Trash, with confirmation.

## Requirements

macOS 13 or later. The release includes builds for Apple silicon and Intel.

## Install

Open the downloaded DMG and drag MacDirStat to Applications.

The download is not notarized, so macOS may show a security warning. See the [installation help](https://macdirstat.com/help) if you need assistance. Do not disable Gatekeeper system-wide.

Full Disk Access is optional and is not requested when the app starts. MacDirStat can scan folders you select without it. If you want scans to include protected locations on your startup disk, open MacDirStat Settings and follow the instructions under Full Disk Access.

## Build from source

Requires macOS, Swift 5.9 or later, Python 3 and librsvg. Xcode or the Xcode Command Line Tools can build the app. Packaging a release DMG also requires `dmgbuild` from `requirements-packaging.txt`.

~~~sh
brew install librsvg
ALLOW_ADHOC=1 ./scripts/build-mac.sh
open dist/MacDirStat.app
~~~

Run the tests with the full Xcode toolchain:

~~~sh
swift test --disable-sandbox
swift run --disable-sandbox RegressionChecks
bash Tests/Safety/run-trash-safety.sh
~~~

## Package a release DMG

The installer uses a Finder window layout and background created with `dmgbuild`:

~~~sh
python3 -m venv .build/dmgbuild-venv
.build/dmgbuild-venv/bin/python -m pip install -r requirements-packaging.txt
PATH="$PWD/.build/dmgbuild-venv/bin:$PATH" ./scripts/package-release.sh
~~~

## Development benchmarks

Performance measurements are separate from correctness tests. See [Benchmarks](Benchmarks/README.md) for the scan, treemap and search benchmark commands and guidance on comparing results.

## Privacy

Scans stay on your Mac. MacDirStat has no account or telemetry and does not upload file contents or scan results. Optional update checks contact GitHub for public release information.

## Acknowledgements

MacDirStat's treemap layout is adapted from [WinDirStat](https://github.com/windirstat/windirstat). Thanks to the WinDirStat Team for the original work. See [NOTICE.md](NOTICE.md) for attribution and licensing details.

## License

GPL-3.0-or-later. See [LICENSE.md](LICENSE.md) and [NOTICE.md](NOTICE.md) for licence terms and third-party acknowledgements.
