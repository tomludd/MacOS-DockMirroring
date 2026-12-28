# Homebrew formula: this repository doubles as a tap.
#   brew tap tomludd/dock https://github.com/tomludd/MacOS-DockMirroring
#   brew install tomludd/dock/dock-everywhere      (--HEAD builds the latest main)
class DockEverywhere < Formula
  desc "Mirror the macOS Dock onto every display that isn't showing it"
  homepage "https://github.com/tomludd/MacOS-DockMirroring"
  url "https://github.com/tomludd/MacOS-DockMirroring/archive/refs/tags/v1.0.0.tar.gz"
  sha256 "d04de90c7c339633fee68366ca268eed7d81cb27becc450911a0f057ae779daa"
  head "https://github.com/tomludd/MacOS-DockMirroring.git", branch: "main"

  depends_on macos: :sonoma

  def install
    # The app is built on this Mac (no Developer ID signing or notarization needed) and signed ad hoc.
    ENV["SWIFT_BUILD_FLAGS"] = "--disable-sandbox"
    ENV["APP_VERSION"] = version.to_s
    system "./scripts/build.sh"
    prefix.install "build/MacDockEverywhere.app"
  end

  service do
    run [opt_prefix/"MacDockEverywhere.app/Contents/MacOS/MacDockEverywhere"]
    process_type :interactive
  end

  def caveats
    <<~EOS
      Start Dock Everywhere now and at every login:
        brew services start dock-everywhere

      Or open it once:
        open #{opt_prefix}/MacDockEverywhere.app

      Use `brew services` rather than the app's own "Start ved innlogging", which
      points at this version's folder and stops working after an upgrade.

      Allow it under System Settings > Privacy & Security > Accessibility.
      The app is signed on your Mac, so macOS asks again after each upgrade:
      remove the old Dock Everywhere entry there and allow the new one.
    EOS
  end

  test do
    app = prefix/"MacDockEverywhere.app"
    assert_path_exists app/"Contents/MacOS/MacDockEverywhere"
    assert_equal version.to_s,
                 shell_output("plutil -extract CFBundleShortVersionString raw #{app}/Contents/Info.plist").strip
    system "codesign", "--verify", app
  end
end
