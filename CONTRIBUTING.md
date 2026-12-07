<!--
SPDX-FileCopyrightText: 2026 holzcloud
SPDX-License-Identifier: GPL-3.0-only
-->

# Contributing to holzBar

Thank you for helping with holzBar. This guide is short; please read it before you open a pull request.

## Talk first

- **Questions and ideas** go to [GitHub Discussions](https://github.com/holzcloud/holzBar/discussions); **bug reports** go to [Issues](https://github.com/holzcloud/holzBar/issues/new/choose), with the bug report form. For anything larger than a small fix, start a discussion before you write code, so we can agree on the approach.
- **Security issues** are never reported in public. Use GitHub's private vulnerability reporting, as described in [SECURITY.md](SECURITY.md).

## Developer Certificate of Origin

The project's policy is that every commit is signed off. By signing off you certify the [Developer Certificate of Origin 1.1](https://developercertificate.org): that you wrote the change, or otherwise have the right to submit it under the license of this repository.

Add the sign-off with `git commit -s`, which appends a line with your name and email:

```
Signed-off-by: Jane Doe <jane@example.com>
```

Use your real name or the name you are known by, and an email you can be reached at. Sign-off is required: pull requests with commits that are not signed off are not accepted. To sign off commits you already made, run `git rebase --signoff main` and force-push your branch.

## Where code comes from

holzBar writes its own code. Please contribute only:

- code you wrote yourself, or
- code you may contribute under terms compatible with the GPL-3.0, with its source and license named in the pull request and its original copyright and license header kept.

Not accepted:

- code copied from other projects without naming the source and its license;
- code from projects under source-available, Business Source or other custom licenses, whatever a copy of it claims;
- output of AI tools that reproduces third-party code.

Ideas from other projects are welcome. Say where an idea comes from, so it can be credited in [NOTICE](NOTICE) and in the app's acknowledgements.

## License of contributions

holzBar is a fork of [Ice](https://github.com/jordanbaird/Ice) by Jordan Baird. Contributions are made under the GNU General Public License v3.0 only (`GPL-3.0-only`), the license of Ice and of this repository ([LICENSE](LICENSE)). holzBar's names and brand files are not under that license ([TRADEMARKS.md](TRADEMARKS.md)).

Every file names its copyright holders and license in the format of [REUSE](https://reuse.software). A new source file starts with an SPDX header after its file comment:

```swift
//
//  MyFile.swift
//  holzBar
//
//  SPDX-FileCopyrightText: 2026 Your Name
//  SPDX-License-Identifier: GPL-3.0-only
//
```

Files that cannot carry a comment (images, JSON, Markdown) are covered by [REUSE.toml](REUSE.toml). `python3 .github/scripts/spdx-check.py` checks both.

## Making a change

- **Build and test.** Build with Xcode 27 and `Scripts/install.sh`, run the unit tests with `swift test`, and lint with SwiftLint in strict mode (`swiftlint lint --strict`). Details are in [Build and troubleshooting](docs/build-and-troubleshooting.md#build-from-source).
- **Translations.** Every user-visible string is translated into every language of `Translations/languages.json`. Add new strings with `python3 .github/scripts/translations.py add-strings FILE`, which checks format specifiers, placeholders and plural forms; see [docs/translations.md](docs/translations.md).
- **No network.** holzBar never connects to the network: no telemetry, analytics, crash reporting, update checks or remote content. Opening a link in the browser is the only exception. Pull requests that add network code are not accepted.
- **Privacy.** Personal data stays on the Mac and out of logs; log it as private or not at all. Request only the permissions a feature really needs, only when it needs them. See [Privacy and permissions](docs/privacy-and-permissions.md).
- **Apple's APIs.** Use current, public Apple APIs. Private macOS interfaces are allowed only in the few places named in [SECURITY.md](SECURITY.md) and listed in `.github/private-api-allowlist.txt`. `python3 .github/scripts/privacy-check.py private` fails `dlopen`, `dlsym`, a `PrivateFrameworks` path, `@_silgen_name`, the GPU statistics key and the Dock badge attribute outside that list; it cannot recognise every private interface, so review does the rest.
- **English.** Code, comments, commit messages and documentation are written in English.
- **Small, focused pull requests.** One topic per pull request, with a clear description of what changes and why.
- **Green checks.** The required check `ci-ok` must be green before a pull request can be merged.

## Code of conduct

Everyone taking part in holzBar follows the [Code of Conduct](CODE_OF_CONDUCT.md).
