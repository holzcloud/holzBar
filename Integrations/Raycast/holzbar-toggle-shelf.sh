#!/bin/bash
# SPDX-FileCopyrightText: 2026 holzcloud
# SPDX-License-Identifier: GPL-3.0-only


# Required parameters:
# @raycast.schemaVersion 1
# @raycast.title Toggle holzBar Shelf
# @raycast.mode silent
# @raycast.packageName holzBar

# Optional parameters:
# @raycast.icon 🪵
# @raycast.description Turn the holzBar Shelf on or off.

open "holzbar://shelf/toggle"
