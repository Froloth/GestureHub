# typed: strict
# frozen_string_literal: true

cask "gesturehub" do
  version "3.2.1"
  sha256 "e72d6d983c7490dcaacd57d22efb3899422b7a406c8d59dcdb3d383253e36699"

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
