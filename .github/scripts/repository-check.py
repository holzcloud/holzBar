#!/usr/bin/env python3
#
# SPDX-FileCopyrightText: 2026 holzcloud
# SPDX-License-Identifier: GPL-3.0-only
#
# repository-check.py
#
# Keeps maintainer-only material out of the repository and checks that commits are signed off.
#
#   repository-check.py files              no maintainer-only file is tracked, and no
#                                          tracked file refers to one
#   repository-check.py signoff BASE HEAD  every commit of BASE..HEAD has a Signed-off-by line
#                                          (CONTRIBUTING.md, Developer Certificate of Origin)

import re
import subprocess
import sys

PRIVATE_PATHS = re.compile(r"^(\.planning|\.claude|\.gsd|planning|maintainer)(/|$)|(^|/)CLAUDE\.md$|\.p12$")
PRIVATE_TEXT = re.compile(
    r"\bPhase [0-9]{1,3}\b|\bD-[0-9]{2}\b|\b(CONTEXT|RESEARCH|ROADMAP|REQUIREMENTS|STATE)\.md\b"
    r"|\.planning/|holzbar-planning|holzBar-archive",
    re.IGNORECASE,
)
SELF = ".github/scripts/repository-check.py"


def git(*arguments):
    return subprocess.run(["git", *arguments], check=True, capture_output=True, text=True).stdout


def check_files():
    problems = []
    for path in git("ls-files", "-z").split("\0"):
        if not path:
            continue
        if PRIVATE_PATHS.search(path):
            problems.append(f"{path}: this file does not belong in the repository")
        elif path != SELF:
            try:
                with open(path, encoding="utf-8") as file:
                    for number, line in enumerate(file, 1):
                        if PRIVATE_TEXT.search(line):
                            problems.append(f"{path}:{number}: refers to maintainer-only material")
            except (UnicodeDecodeError, FileNotFoundError, IsADirectoryError):
                pass
    return problems


def check_signoff(base, head):
    log = git("log", "--no-merges", "--format=%h%x00%(trailers:key=Signed-off-by,valueonly,separator=%x2C)", f"{base}..{head}")
    return [
        f"{commit}: no Signed-off-by line (git commit -s; see CONTRIBUTING.md)"
        for commit, signers in (line.split("\0") for line in log.splitlines())
        if not signers.strip()
    ]


def main(arguments):
    if arguments == ["files"]:
        problems = check_files()
    elif len(arguments) == 3 and arguments[0] == "signoff":
        problems = check_signoff(arguments[1], arguments[2])
    else:
        sys.exit("usage: repository-check.py files | signoff BASE HEAD")
    for problem in problems:
        print(f"::error::{problem}")
    if problems:
        sys.exit(1)
    print("==> OK")


if __name__ == "__main__":
    main(sys.argv[1:])
