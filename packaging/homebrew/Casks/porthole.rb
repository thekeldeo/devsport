cask "porthole" do
  version "0.1.0"
  sha256 :no_check # Replace with SHA-256 printed by scripts/package-dmg.sh on release

  url "https://github.com/thekeldeo/dev-bar/releases/download/v#{version}/Porthole-v#{version}.dmg"
  name "Porthole"
  desc "Native macOS menu bar utility and live log console for localhost"
  homepage "https://github.com/thekeldeo/dev-bar"

  depends_on macos: ">= :sonoma"

  app "Porthole.app"

  zap trash: [
    "~/Library/Application Support/DevBar",
    "~/Library/Application Support/Porthole",
    "~/Library/Preferences/com.thekeldeo.devbar.plist",
  ]
end
