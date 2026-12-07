#!/usr/bin/env python3
#
# SPDX-FileCopyrightText: 2026 holzcloud
# SPDX-License-Identifier: GPL-3.0-only
#
# spdx-check.py
#
# Proves that every file in the repository names its copyright holders and its license, in
# the format of https://reuse.software:
#
#   - a file that can carry comments (Swift, shell, Python, Ruby, YAML, JavaScript, TOML,
#     Markdown, SVG, the scripting dictionary, the allowlists in .github, NOTICE and the Git
#     files) has an
#     SPDX header near its top: one or more `SPDX-FileCopyrightText:` lines and one
#     `SPDX-License-Identifier:` line;
#   - every other file (images, JSON, string catalogs, the Xcode project and its property
#     lists) is matched by an annotation of REUSE.toml;
#   - every license named has its text in LICENSES/<identifier>.txt, every text there is
#     used, and LICENSES/GPL-3.0-only.txt equals LICENSE.
#
# Runs in CI (build.yml, job licenses) and locally:
#
#   python3 .github/scripts/spdx-check.py              check the repository
#   python3 .github/scripts/spdx-check.py --self-test  prove the rules on fixtures
#
# Needs only Python's standard library (3.9 or later). It reads REUSE.toml with a small
# parser for the subset that file uses: [[annotations]] tables whose keys are `path`,
# `precedence`, `SPDX-FileCopyrightText` and `SPDX-License-Identifier`, with string or
# string-array values.

import os
import re
import subprocess
import sys

ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), "..", ".."))

HEADER_EXTENSIONS = (".swift", ".sh", ".py", ".rb", ".yml", ".yaml", ".js", ".toml", ".md", ".svg", ".sdef")
HEADER_FILES = re.compile(r"^(NOTICE|\.gitignore|\.gitattributes|\.github/[^/]+\.txt)$")
HEADER_LINES = 15
# REUSE leaves the license texts themselves alone.
EXEMPT = re.compile(r"^(LICENSE|LICENSES/[^/]+\.txt)$")
ALLOWED_LICENSES = {"GPL-3.0-only", "CC-BY-4.0", "LicenseRef-holzBar-Brand"}

COPYRIGHT = re.compile(r"SPDX-FileCopyrightText:\s*(\S.*)$")
LICENSE = re.compile(r"SPDX-License-Identifier:\s*(\S+)\s*$")


def glob_to_regex(pattern):
    """REUSE.toml globbing: `**` crosses folders, `*` does not, `\\*` is a literal star."""
    out = ""
    i = 0
    while i < len(pattern):
        if pattern.startswith("**/", i):
            out += "(?:.*/)?"
            i += 3
        elif pattern.startswith("**", i):
            out += ".*"
            i += 2
        elif pattern[i] == "*":
            out += "[^/]*"
            i += 1
        elif pattern.startswith("\\*", i):
            out += re.escape("*")
            i += 2
        else:
            out += re.escape(pattern[i])
            i += 1
    return re.compile("^" + out + "$")


def parse_strings(value, line_number):
    value = value.strip()
    if value.startswith("["):
        if not value.endswith("]"):
            raise ValueError(f"REUSE.toml:{line_number}: unterminated array")
        items = re.findall(r'"((?:[^"\\]|\\.)*)"', value[1:-1])
        rest = re.sub(r'"((?:[^"\\]|\\.)*)"', "", value[1:-1])
        if rest.replace(",", "").strip():
            raise ValueError(f"REUSE.toml:{line_number}: only strings are allowed in arrays")
        return items
    match = re.fullmatch(r'"((?:[^"\\]|\\.)*)"', value)
    if not match:
        raise ValueError(f"REUSE.toml:{line_number}: expected a string or an array of strings")
    return [match.group(1)]


def parse_reuse_toml(text):
    """Returns the annotations as dicts with `paths`, `copyrights` and `license`."""
    annotations = []
    current = None
    pending_key = None
    pending_value = ""
    pending_line = 0
    saw_version = False
    for number, raw in enumerate(text.splitlines(), 1):
        line = raw.split("#", 1)[0] if '"' not in raw else raw
        line = line.strip()
        if pending_key:
            pending_value += " " + line
            if line.endswith("]"):
                current[pending_key] = parse_strings(pending_value, pending_line)
                pending_key = None
            continue
        if not line or line.startswith("#"):
            continue
        if line == "[[annotations]]":
            current = {}
            annotations.append(current)
            continue
        match = re.fullmatch(r"([A-Za-z-]+)\s*=\s*(.+)", line)
        if not match:
            raise ValueError(f"REUSE.toml:{number}: cannot read this line")
        key, value = match.group(1), match.group(2).strip()
        if current is None:
            if key != "version" or value != "1":
                raise ValueError(f"REUSE.toml:{number}: only `version = 1` may precede the annotations")
            saw_version = True
            continue
        if key not in ("path", "precedence", "SPDX-FileCopyrightText", "SPDX-License-Identifier"):
            raise ValueError(f"REUSE.toml:{number}: unknown key {key}")
        if value.startswith("[") and not value.endswith("]"):
            pending_key, pending_value, pending_line = key, value, number
            continue
        current[key] = parse_strings(value, number)
    if pending_key:
        raise ValueError(f"REUSE.toml:{pending_line}: unterminated array")
    if not saw_version:
        raise ValueError("REUSE.toml: `version = 1` is missing")
    result = []
    for index, annotation in enumerate(annotations, 1):
        for key in ("path", "SPDX-FileCopyrightText", "SPDX-License-Identifier"):
            if key not in annotation:
                raise ValueError(f"REUSE.toml: annotation {index} lacks {key}")
        if len(annotation["SPDX-License-Identifier"]) != 1:
            raise ValueError(f"REUSE.toml: annotation {index} must name one license expression")
        result.append({
            "paths": [glob_to_regex(p) for p in annotation["path"]],
            "copyrights": annotation["SPDX-FileCopyrightText"],
            "license": annotation["SPDX-License-Identifier"][0],
        })
    return result


def header_of(text):
    """Returns (copyright holders, licenses) from the first lines of a file."""
    copyrights, licenses = [], []
    for line in text.splitlines()[:HEADER_LINES]:
        match = COPYRIGHT.search(line)
        if match:
            copyrights.append(match.group(1).strip())
        match = LICENSE.search(line)
        if match:
            licenses.append(match.group(1))
    return copyrights, licenses


def check(files, read, annotations, license_texts, license_file):
    """Returns a list of problems. `files` are repository paths, `read(path)` their text."""
    problems = []
    used = set()
    for path in files:
        if EXEMPT.match(path):
            continue
        if path.endswith(HEADER_EXTENSIONS) or HEADER_FILES.match(path):
            copyrights, licenses = header_of(read(path))
            if not copyrights:
                problems.append(f"{path}: no SPDX-FileCopyrightText line in the first {HEADER_LINES} lines")
            if len(licenses) != 1:
                problems.append(f"{path}: needs exactly one SPDX-License-Identifier line in the first {HEADER_LINES} lines")
            used.update(licenses)
            continue
        match = None
        for annotation in annotations:
            if any(p.match(path) for p in annotation["paths"]):
                match = annotation
        if match is None:
            problems.append(f"{path}: no SPDX header possible and no REUSE.toml annotation matches")
        else:
            used.add(match["license"])
    for license_id in sorted(used):
        if license_id not in ALLOWED_LICENSES:
            problems.append(f"license {license_id} is not one of {sorted(ALLOWED_LICENSES)}")
        if license_id not in license_texts:
            problems.append(f"LICENSES/{license_id}.txt is missing")
    for license_id in sorted(set(license_texts) - used):
        problems.append(f"LICENSES/{license_id}.txt is not used by any file")
    if license_texts.get("GPL-3.0-only") is not None and license_texts["GPL-3.0-only"] != license_file:
        problems.append("LICENSES/GPL-3.0-only.txt differs from LICENSE")
    return problems


def run():
    files = subprocess.run(
        ["git", "-C", ROOT, "ls-files", "-z"], capture_output=True, text=True, check=True
    ).stdout.split("\0")
    files = [f for f in files if f and os.path.isfile(os.path.join(ROOT, f))]

    def read(path):
        with open(os.path.join(ROOT, path), encoding="utf-8", errors="replace") as handle:
            return handle.read()

    with open(os.path.join(ROOT, "REUSE.toml"), encoding="utf-8") as handle:
        annotations = parse_reuse_toml(handle.read())
    license_texts = {}
    for name in sorted(os.listdir(os.path.join(ROOT, "LICENSES"))):
        if name.endswith(".txt"):
            license_texts[name[:-4]] = read("LICENSES/" + name)
    problems = check(files, read, annotations, license_texts, read("LICENSE"))
    for problem in problems:
        print(f"::error::{problem}")
    if problems:
        print(f"==> {len(problems)} file(s) or license(s) lack SPDX information.")
        return 1
    print(f"==> All {len(files)} files name their copyright holders and license.")
    return 0


def self_test():
    toml = """version = 1
[[annotations]]
path = ["*.json", "**/*.png", "docs/**"]
SPDX-FileCopyrightText = "2026 holzcloud"
SPDX-License-Identifier = "GPL-3.0-only"

[[annotations]]
path = [
    "CODE_OF_CONDUCT.txt",
]
SPDX-FileCopyrightText = ["2020 A", "2026 holzcloud"]
SPDX-License-Identifier = "CC-BY-4.0"
"""
    annotations = parse_reuse_toml(toml)
    good_header = "//\n//  A.swift\n//\n//  SPDX-FileCopyrightText: 2026 holzcloud\n//  SPDX-License-Identifier: GPL-3.0-only\n//\n"
    texts = {
        "a.swift": good_header,
        "s.sh": "#!/bin/sh\n# SPDX-FileCopyrightText: 2026 holzcloud\n# SPDX-License-Identifier: GPL-3.0-only\n",
        "README.md": "<!--\nSPDX-FileCopyrightText: 2026 holzcloud\nSPDX-License-Identifier: GPL-3.0-only\n-->\n# x",
        "data.json": "{}",
        "CODE_OF_CONDUCT.txt": "c",
        "Resources/i.png": "",
        "i.png": "",
        "docs/sub/x.json": "",
        "LICENSE": "GPL",
        "LICENSES/GPL-3.0-only.txt": "GPL",
    }
    licenses = {"GPL-3.0-only": "GPL", "CC-BY-4.0": "CC"}
    failures = []

    def expect(name, files, extra_texts, expected, license_texts=licenses, license_file="GPL"):
        all_texts = dict(texts)
        all_texts.update(extra_texts)
        problems = check(files, all_texts.__getitem__, annotations, license_texts, license_file)
        ok = (not problems) if expected is None else any(expected in p for p in problems)
        if not ok:
            failures.append(f"{name}: expected {expected!r}, got {problems!r}")

    base = list(texts)
    expect("clean tree passes", base, {}, None)
    expect("root png matches **/*.png", base + ["i.png"], {}, None)
    expect("missing header", base + ["b.swift"], {"b.swift": "import Foundation\n"}, "b.swift: no SPDX-FileCopyrightText")
    expect("two licenses", base + ["c.py"], {"c.py": "# SPDX-FileCopyrightText: x\n# SPDX-License-Identifier: GPL-3.0-only\n# SPDX-License-Identifier: MIT\n"}, "exactly one")
    expect("header too far down", base + ["d.yml"], {"d.yml": "\n" * 20 + "# SPDX-FileCopyrightText: x\n# SPDX-License-Identifier: GPL-3.0-only\n"}, "d.yml: no SPDX-FileCopyrightText")
    expect("unannotated json", base + ["x/y.json"], {"x/y.json": "{}"}, "x/y.json: no SPDX header possible")
    expect("single star stays in its folder", base + ["sub/z.json"], {"sub/z.json": ""}, "sub/z.json: no SPDX header possible")
    expect("markdown without header", base + ["m.md"], {"m.md": "# m\n"}, "m.md: no SPDX-FileCopyrightText")
    expect("NOTICE without header", base + ["NOTICE"], {"NOTICE": "holzBar\n"}, "NOTICE: no SPDX-FileCopyrightText")
    expect("foreign license", base + ["e.rb"], {"e.rb": "# SPDX-FileCopyrightText: x\n# SPDX-License-Identifier: MIT\n"}, "license MIT is not one of")
    expect("missing license text", base, {}, "LICENSES/CC-BY-4.0.txt is missing", license_texts={"GPL-3.0-only": "GPL"})
    expect("unused license text", ["a.swift", "LICENSE"], {}, "LICENSES/CC-BY-4.0.txt is not used")
    expect("license copy differs", base, {}, "differs from LICENSE", license_file="other")
    try:
        parse_reuse_toml('version = 1\n[[annotations]]\npath = "a"\nSPDX-License-Identifier = "MIT"\n')
        failures.append("annotation without copyright: expected an error")
    except ValueError:
        pass
    try:
        parse_reuse_toml('[[annotations]]\npath = "a"\n')
        failures.append("missing version: expected an error")
    except ValueError:
        pass
    for failure in failures:
        print(f"FAIL {failure}")
    if failures:
        return 1
    print("==> spdx-check self-test passed.")
    return 0


if __name__ == "__main__":
    if sys.argv[1:] == ["--self-test"]:
        sys.exit(self_test())
    if sys.argv[1:]:
        print("usage: spdx-check.py [--self-test]")
        sys.exit(2)
    sys.exit(run())
