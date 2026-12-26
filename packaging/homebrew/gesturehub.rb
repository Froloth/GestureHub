# typed: strict
# frozen_string_literal: true

cask "gesturehub" do
  version "3.0.0"
  sha256 "54034d0bc7d21766c73c3ff593a09168e53d31f19cead12ac8332a9f0139023f"

  url "https://github.com/Froloth/GestureHub/releases/download/v#{version}/GestureHub-#{version}.dmg"
  name "GestureHub"
  desc "Unified Xcode Simulator, native app, and desktop browser automation hub with MCP"
  homepage "https://froloth.github.io/GestureHub/"

  depends_on macos: :tahoe

  app "GestureHub.app"
  binary "#{appdir}/GestureHub.app/Contents/MacOS/gesturectl"
  binary "#{appdir}/GestureHub.app/Contents/MacOS/mac-cu"
  binary "#{appdir}/GestureHub.app/Contents/MacOS/browserctl"
  binary "#{appdir}/GestureHub.app/Contents/Resources/gesturectl-remote"

  zap trash: [
    "~/Library/Application Support/GestureHub",
    "~/Library/Caches/GestureKit",
    "~/Library/Preferences/dev.gesturehub.GestureHub.plist",
  ]
end
