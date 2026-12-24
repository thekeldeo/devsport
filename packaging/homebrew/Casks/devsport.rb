cask "devsport" do
  version "0.3.2"
  sha256 :no_check # Updated by .github/workflows/release.yml with SHA-256 from build/SHA256SUMS.txt

  url "https://github.com/thekeldeo/devsport/releases/download/v#{version}/Devsport-v#{version}.dmg"
  name "Devsport"
  desc "Native macOS menu bar utility and live log console for localhost"
  homepage "https://devsport.app"

  livecheck do
    url :url
    strategy :github_latest
  end

  depends_on macos: :sonoma

  app "Devsport.app"

  zap trash: [
    "~/Library/Application Support/DevBar",
    "~/Library/Application Support/Devsport",
    "~/Library/Preferences/com.thekeldeo.devbar.plist",
  ]

  # Remove caveats once Developer ID notarization is active and submitting to homebrew/homebrew-cask.
  caveats <<~EOS
    Interim custom tap builds (thekeldeo/tap/devsport) may be ad-hoc signed before Apple notarization is enabled.
    If macOS Gatekeeper blocks first launch, clear the quarantine attribute or open via System Settings → Privacy & Security:
      xattr -dr com.apple.quarantine /Applications/Devsport.app
  EOS
end
