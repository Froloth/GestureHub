# typed: strict
# frozen_string_literal: true

cask "gesturehub" do
  version "3.0.1"
  sha256 "5765021714329a5695b62164ad08be6af02277e72909e3b19c021c4ee2aca3c5"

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
