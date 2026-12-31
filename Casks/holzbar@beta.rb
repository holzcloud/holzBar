# SPDX-FileCopyrightText: 2026 holzcloud
# SPDX-License-Identifier: GPL-3.0-only
#
# The beta channel: the newest alpha, beta or plain release. Updated by
# .github/workflows/release.yml for every release.
cask "holzbar@beta" do
  version "2.0.2-beta2"
  sha256 "97e2a44424c42f869ba7d2bb36dac2a2e4ae8b82e934e2179c5bdd22d6842347"

  url "https://github.com/holzcloud/holzBar/releases/download/v#{version}/holzBar-#{version}.zip"
  name "holzBar"
  desc "Menu bar manager: hide, reveal and style menu bar items (fork of Ice)"
  homepage "https://holzcloud.ch/holzbar"

  # :github_latest skips pre-releases, so the tags are read. Suffixes -alphaN and -betaN
  # count.
  livecheck do
    url "https://github.com/holzcloud/holzBar.git"
    strategy :git
    regex(/^v?(\d+(?:\.\d+)+(?:-(?:alpha|beta)\d+)?)$/i)
  end

  conflicts_with cask: [
    "holzbar",
    "jordanbaird-ice",
  ]
  depends_on arch: :arm64 if version != "2.0.0"
  depends_on macos: :sonoma

  app "holzBar.app"

  # The app is signed with its own certificate, not a Developer ID, so Gatekeeper would
  # refuse to open it while it carries the quarantine attribute.
  postflight_steps do
    run "/usr/bin/xattr",
        args:           ["-dr", "com.apple.quarantine", "{{appdir}}/holzBar.app"],
        must_succeed:   false,
        writable_paths: ["holzBar.app"],
        writable_base:  :appdir
  end

  uninstall quit: "com.holzcloud.holzBar"

  zap trash: [
    "~/Library/Application Support/holzBar",
    "~/Library/Caches/com.holzcloud.holzBar",
    "~/Library/HTTPStorages/com.holzcloud.holzBar",
    "~/Library/Preferences/com.holzcloud.holzBar.plist",
  ]
end
