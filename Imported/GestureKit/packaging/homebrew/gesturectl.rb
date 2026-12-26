class Gesturectl < Formula
  desc "Multi-touch Simulator & physical Apple device CLI and MCP v2 automation server"
  homepage "https://github.com/Froloth/GestureKit"
  url "https://github.com/Froloth/GestureKit/archive/refs/tags/v2.3.1.tar.gz"
  sha256 "ac79bf495d3a41160bd72d5389d1cb2383ba0d436e345c4d1e1afd87f04386bb"
  license "GPL-3.0-only"
  head "https://github.com/Froloth/GestureKit.git", branch: "main"

  depends_on :macos
  depends_on xcode: ["26.0", :build]

  def install
    system "swift", "build", "--disable-sandbox", "-c", "release", "--product", "gesturectl"
    bin_path = Utils.safe_popen_read("swift", "build", "--disable-sandbox", "-c", "release", "--show-bin-path").strip

    # Keep SwiftPM resource bundles alongside the binary in libexec so Bundle.module resolves SimHelper sources.
    libexec.install "#{bin_path}/gesturectl"
    Dir["#{bin_path}/*_*.bundle"].each { |b| libexec.install b }

    # Prebuild simulator helpers if Xcode iphonesimulator SDK is present at install time.
    if File.exist?("SimHelper/build.sh")
      system "zsh", "SimHelper/build.sh"
      libexec.install "SimHelper/build/GestureHubSimHelper" if File.exist?("SimHelper/build/GestureHubSimHelper")
      libexec.install "SimHelper/build/SimNetInterceptor.dylib" if File.exist?("SimHelper/build/SimNetInterceptor.dylib")
    end

    bin.install_symlink libexec/"gesturectl"
    bin.install "scripts/gesturectl-remote" if File.exist?("scripts/gesturectl-remote")
  end

  test do
    assert_match "gesturectl", shell_output("#{bin}/gesturectl --help")
  end
end
