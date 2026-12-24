cask "gesturehub" do
  version "2.3.1"
  sha256 "REPLACE_WITH_NOTARIZED_DMG_SHA256"

  url "https://github.com/Froloth/GestureHub/releases/download/v#{version}/GestureHub-#{version}.dmg"
  name "GestureHub"
  desc "Multi-touch Simulator hub, 3D foldable stage, and MCP v2 automation suite"
  homepage "https://froloth.github.io/GestureHub/"

  depends_on macos: ">= :tahoe"

  app "GestureHub.app"
  binary "#{appdir}/GestureHub.app/Contents/MacOS/gesturectl"
  binary "#{appdir}/GestureHub.app/Contents/Resources/gesturectl-remote"

  zap trash: [
    "~/Library/Application Support/GestureHub",
    "~/Library/Caches/GestureKit",
    "~/Library/Preferences/dev.gesturehub.GestureHub.plist",
  ]
end
