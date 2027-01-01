#!/usr/bin/env python3
#
# SPDX-FileCopyrightText: 2026 holzcloud
# SPDX-License-Identifier: GPL-3.0-only
#
# workflow-check.py
#
# Proves that the GitHub Actions workflows (.github/workflows) and composite
# actions (.github/actions) keep the release supply chain closed:
#
#   pins         Every action is pinned by its full commit SHA with a
#                "# vX.Y.Z" comment, so a moved tag cannot change what runs;
#                local actions (./) and docker:// images pinned by digest pass.
#                The only tag reference allowed is the SLSA generic generator,
#                which verifies itself by its tag. "uses:" is written at the start of
#                its own line: a flow-style mapping, an anchor or a tag in front of it
#                fails, as the pin could not be read.
#   permissions  Every workflow sets read-only top-level permissions, and a job
#                asks for write access only where WRITE_ALLOWED says so.
#   secrets      A secret appears only in the jobs SECRETS_ALLOWED names
#                (GITHUB_TOKEN anywhere); no "secrets: inherit", no dynamic
#                secret access, and no pull_request_target or workflow_run
#                trigger, which run with secrets on code from others. Context and
#                secret names count in any letter case, as Actions reads them so.
#   credentials  Every checkout sets persist-credentials: false, so no later
#                step finds a token or key in .git/config; the release
#                workflow's cask job loads its deploy key into an ssh-agent
#                of its last step only.
#   homebrew     No job that may use a secret runs brew: Homebrew updates
#                itself unpinned at run time.
#
# It runs in the workflows job of .github/workflows/build.yml and locally:
#
#   python3 .github/scripts/workflow-check.py [--root DIR]
#
# It reads the files as text instead of parsing YAML (Python's standard
# library has no YAML parser) and relies on the two-space indentation every
# workflow here uses: jobs at two spaces, job keys at four. actionlint, in the
# same job, validates the YAML itself. Every violation is printed as a GitHub
# annotation and makes the script exit with status 1. Python standard library
# only.

import argparse
import glob
import os
import re
import sys

# (workflow file, job) -> scopes the job may write.
WRITE_ALLOWED = {
    ("release.yml", "publish"): {"contents", "id-token", "attestations"},
    ("release.yml", "provenance"): {"contents", "id-token"},
    ("codeql.yml", "swift"): {"security-events"},
    ("codeql.yml", "actions"): {"security-events"},
    ("scorecard.yml", "analysis"): {"security-events", "id-token"},
}

# (workflow file, job) -> secrets the job may use. GITHUB_TOKEN is allowed everywhere.
SECRETS_ALLOWED = {
    ("release.yml", "sign"): {"SIGNING_CERTIFICATE_P12", "SIGNING_CERTIFICATE_PASSWORD"},
    ("release.yml", "cask"): {"CASK_DEPLOY_KEY"},
}

# (workflow file, job) whose checkout keeps its credentials. None does.
CREDENTIALS_ALLOWED = set()

SLSA_GENERATOR = re.compile(
    r"^slsa-framework/slsa-github-generator/\.github/workflows/generator_generic_slsa3\.yml@v\d+\.\d+\.\d+$")
SHA_PINNED = re.compile(r"^[A-Za-z0-9_.-]+/[A-Za-z0-9_./-]+@[0-9a-f]{40}$")
VERSION_COMMENT = re.compile(r"^v\d+\.\d+\.\d+$")
DOCKER_PINNED = re.compile(r"^docker://\S+@sha256:[0-9a-f]{64}$")

USES = re.compile(r"^(\s*)(-\s+)?[\"']?uses[\"']?\s*:\s*(.*)$")
# A "uses" key anywhere else on a line: in a flow mapping ("- {uses: ...}"), behind an anchor
# or a tag.
OTHER_USES = re.compile(r"(?<![A-Za-z0-9_-])uses([\"']\s*:|\s*:(\s|$|[\"'\[{]))")
TOP_LEVEL_KEY = re.compile(r"^([\"']?[A-Za-z_][A-Za-z0-9_-]*[\"']?):(.*)$")
JOB = re.compile(r"^  ([A-Za-z0-9_-]+):\s*(#.*)?$")
JOB_PERMISSIONS = re.compile(r"^    permissions:\s*(.*)$")
SCOPE = re.compile(r"^\s+([a-z-]+):\s*([a-z-]+)\s*(#.*)?$")
# DOTALL: an expression may span lines; a folded scalar joins them into one.
EXPRESSION = re.compile(r"\$\{\{(.*?)\}\}", re.DOTALL)
# Actions reads context and secret names in any letter case.
SECRET = re.compile(r"\bsecrets\s*\.\s*([A-Za-z_][A-Za-z0-9_]*)", re.IGNORECASE)
DYNAMIC_SECRET = re.compile(r"\bsecrets\s*\[|\bsecrets\s*\.\s*\*|[(,]\s*secrets\s*[),]", re.IGNORECASE)
INHERIT = re.compile(r"(^|[{,])\s*[\"']?secrets[\"']?\s*:\s*[\"']?inherit\b", re.IGNORECASE)
UNSAFE_TRIGGER = re.compile(r"\b(pull_request_target|workflow_run)\b")
STEP = re.compile(r"^(\s*)-\s")
BREW = re.compile(r"(^|[\s;&|(`$])brew\s")
PERSIST_FALSE = re.compile(r"^\s*persist-credentials:\s*(false|\"false\"|'false')\s*(#.*)?$")

errors = 0


def annotate(path, line, message):
    global errors
    errors += 1
    print(f"::error file={path},line={line}::{message}")


def indentation(line):
    return len(line) - len(line.lstrip(" "))


def is_blank_or_comment(line):
    stripped = line.strip()
    return not stripped or stripped.startswith("#")


def split_comment(value):
    """Splits `value # comment` into the value without quotes and the comment."""
    comment = ""
    if " #" in value:
        value, comment = value.split(" #", 1)
    elif value.startswith("#"):
        value, comment = "", value[1:]
    return value.strip().strip("\"'"), comment.strip()


def files(root):
    paths = []
    for pattern in (".github/workflows/*.yml", ".github/workflows/*.yaml",
                    ".github/actions/*/action.yml", ".github/actions/*/action.yaml"):
        paths.extend(glob.glob(os.path.join(root, pattern)))
    return sorted(os.path.relpath(path, root) for path in paths)


def jobs_by_line(lines):
    """The job each line belongs to (None outside jobs), and the top-level key of each line."""
    jobs, keys = [], []
    key, job = None, None
    for line in lines:
        match = TOP_LEVEL_KEY.match(line)
        if match and not line.startswith(" "):
            key = match.group(1).strip("\"'")
            job = None
        elif key == "jobs":
            match = JOB.match(line)
            if match:
                job = match.group(1)
        jobs.append(job)
        keys.append(key)
    return jobs, keys


def block_end(lines, start, parent_indentation):
    """The index after the block that starts below lines[start]."""
    end = start + 1
    while end < len(lines):
        if not is_blank_or_comment(lines[end]) and indentation(lines[end]) <= parent_indentation:
            break
        end += 1
    return end


def check_pins(path, lines):
    count = 0
    for number, line in enumerate(lines, 1):
        if is_blank_or_comment(line):
            continue
        match = USES.match(line)
        if not match:
            if OTHER_USES.search(line.split(" #", 1)[0]):
                annotate(path, number, "Write uses: at the start of its own line, so its pin can be checked")
            continue
        value, comment = split_comment(match.group(3))
        count += 1
        if value.startswith("./"):
            continue
        if value.startswith("docker://"):
            if not DOCKER_PINNED.match(value):
                annotate(path, number, f"{value} is not pinned by an image digest (@sha256:...)")
            continue
        if SLSA_GENERATOR.match(value):
            continue
        if value.startswith("slsa-framework/slsa-github-generator/.github/workflows/"):
            annotate(path, number, f"{value} must be referenced by its version tag (@vX.Y.Z): the generator checks its own ref")
            continue
        if not SHA_PINNED.match(value):
            annotate(path, number, f"{value} is not pinned by a full commit SHA")
        elif not VERSION_COMMENT.match(comment):
            annotate(path, number, f"{value} needs a '# vX.Y.Z' comment naming the pinned release")
    return count


def check_permission_block(path, lines, start, parent_indentation, allowed, where):
    """Checks the scopes below a `permissions:` line; allowed is None for read-only."""
    for index in range(start + 1, block_end(lines, start, parent_indentation)):
        if is_blank_or_comment(lines[index]):
            continue
        match = SCOPE.match(lines[index])
        if not match:
            annotate(path, index + 1, f"Unreadable permission line in {where}")
            continue
        scope, level = match.group(1), match.group(2)
        if level in ("read", "none"):
            continue
        if level != "write":
            annotate(path, index + 1, f"Unknown permission level {level} for {scope} in {where}")
        elif allowed is None or scope not in allowed:
            annotate(path, index + 1, f"{where} may not have {scope}: write")


def check_permissions(path, lines, jobs):
    name = os.path.basename(path)
    top_level = False
    for index, line in enumerate(lines):
        if is_blank_or_comment(line):
            continue
        if line.startswith("permissions:"):
            top_level = True
        if re.search(r"\bpermissions:\s*write-all\b", line):
            annotate(path, index + 1, "permissions: write-all is never allowed")
            continue
        if line.startswith("permissions:"):
            value, _ = split_comment(line[len("permissions:"):].strip())
            if value in ("{}", "read-all"):
                continue
            if value:
                annotate(path, index + 1, f"Top-level permissions must be read-only, not {value}")
                continue
            check_permission_block(path, lines, index, 0, None, "The workflow's top-level permissions")
            continue
        match = JOB_PERMISSIONS.match(line)
        if match and jobs[index]:
            job = jobs[index]
            value, _ = split_comment(match.group(1))
            if value in ("{}", "read-all"):
                continue
            if value:
                annotate(path, index + 1, f"Job {job} sets permissions {value}; list the scopes instead")
                continue
            check_permission_block(path, lines, index, 4, WRITE_ALLOWED.get((name, job)), f"Job {job}")
    if not top_level:
        annotate(path, 1, "The workflow sets no top-level permissions; add permissions: contents: read")


def check_secrets(path, lines, jobs, keys, is_action):
    name = os.path.basename(path)
    for index, line in enumerate(lines):
        number = index + 1
        if not is_blank_or_comment(line) and INHERIT.search(line.split(" #", 1)[0]):
            annotate(path, number, "secrets: inherit hands every secret to another workflow")
        if keys[index] == "on" and not line.lstrip().startswith("#") and UNSAFE_TRIGGER.search(line):
            annotate(path, number, "pull_request_target and workflow_run run with secrets on code from others")
    # Expressions count even in comments of a run script: Actions expands them anyway. The
    # whole file is scanned, so an expression split across lines is found too; it belongs
    # to the line and job where it starts.
    text = "\n".join(lines)
    for match in EXPRESSION.finditer(text):
        index = text.count("\n", 0, match.start())
        number = index + 1
        expression = match.group(1)
        if DYNAMIC_SECRET.search(expression):
            annotate(path, number, "Secrets may only be named one by one (secrets.NAME)")
        for secret in SECRET.findall(expression):
            if secret.upper() == "GITHUB_TOKEN":
                continue
            if is_action:
                annotate(path, number, f"A composite action may not use secrets.{secret}")
            elif secret.upper() not in SECRETS_ALLOWED.get((name, jobs[index]), set()):
                where = f"job {jobs[index]}" if jobs[index] else "this place"
                annotate(path, number, f"secrets.{secret} is not allowed in {where} of {name}")


def check_credentials(path, lines, jobs):
    name = os.path.basename(path)
    for index, line in enumerate(lines):
        if is_blank_or_comment(line):
            continue
        match = USES.match(line)
        if not match:
            continue
        value, _ = split_comment(match.group(3))
        # GitHub reads owner and repository names in any letter case.
        if not value.lower().startswith("actions/checkout@"):
            continue
        if (name, jobs[index]) in CREDENTIALS_ALLOWED:
            continue
        # The step starts at its "- " line: this one, or the nearest one above it.
        start = index
        if match.group(2):
            dash = len(match.group(1))
        else:
            while start > 0:
                start -= 1
                step = STEP.match(lines[start])
                if step and len(step.group(1)) < indentation(line):
                    break
            dash = indentation(lines[start])
        end = block_end(lines, start, dash)
        if not any(PERSIST_FALSE.match(lines[i]) for i in range(start, end)):
            annotate(path, index + 1, "actions/checkout must set persist-credentials: false")


def check_homebrew(path, lines, jobs):
    name = os.path.basename(path)
    for index, line in enumerate(lines):
        if is_blank_or_comment(line) or not jobs[index]:
            continue
        if SECRETS_ALLOWED.get((name, jobs[index])) and BREW.search(line.split(" #", 1)[0]):
            annotate(path, index + 1, f"Job {jobs[index]} may use a secret, so it may not run brew")


def main():
    default_root = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
    parser = argparse.ArgumentParser(description="holzBar's workflow supply-chain checks.")
    parser.add_argument("--root", default=default_root, help="repository root (default: %(default)s)")
    arguments = parser.parse_args()
    root = os.path.abspath(arguments.root)
    paths = files(root)
    if not paths:
        annotate(".github/workflows", 1, "No workflow found")
    references = 0
    for path in paths:
        with open(os.path.join(root, path), encoding="utf-8") as file:
            lines = file.read().splitlines()
        is_action = path.startswith(os.path.join(".github", "actions"))
        jobs, keys = jobs_by_line(lines)
        references += check_pins(path, lines)
        if not is_action:
            check_permissions(path, lines, jobs)
        check_secrets(path, lines, jobs, keys, is_action)
        check_credentials(path, lines, jobs)
        check_homebrew(path, lines, jobs)
    if errors:
        return 1
    print(f"==> Workflows: {references} action references pinned, read-only top-level permissions, "
          "secrets and write permissions only where allowed, no brew next to a secret")
    return 0


if __name__ == "__main__":
    sys.exit(main())
