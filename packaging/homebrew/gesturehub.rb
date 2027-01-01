# typed: strict
# frozen_string_literal: true

cask "gesturehub" do
  version "3.2.0"
  sha256 "0482770c8c0bf3fe85a47f3b209b85782b482ae3dee1413287a46fa9cac86cbc"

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
