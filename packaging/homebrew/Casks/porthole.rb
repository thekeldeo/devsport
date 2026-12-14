cask "porthole" do
  version "0.1.0"
  sha256 :no_check # Updated by .github/workflows/release.yml with SHA-256 from build/SHA256SUMS.txt

  url "https://github.com/thekeldeo/porthole/releases/download/v#{version}/Porthole-v#{version}.dmg",
      verified: "github.com/thekeldeo/porthole/"
  name "Porthole"
  desc "Native macOS menu bar utility and live log console for localhost"
  homepage "https://porthole.app"

  livecheck do
    url :url
    strategy :github_latest
  end

  depends_on macos: ">= :sonoma"

  app "Porthole.app"

  zap trash: [
    "~/Library/Application Support/DevBar",
    "~/Library/Application Support/Porthole",
    "~/Library/Preferences/com.thekeldeo.devbar.plist",
  ]

  # Remove caveats once Developer ID notarization is active and submitting to homebrew/homebrew-cask.
  caveats <<~EOS
    Interim custom tap builds (thekeldeo/tap/porthole) may be ad-hoc signed before Apple notarization is enabled.
    If macOS Gatekeeper blocks first launch, install with `--no-quarantine` or run:
      xattr -dr com.apple.quarantine /Applications/Porthole.app
  EOS
end
