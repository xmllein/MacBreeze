cask "macbreeze" do
  arch arm: "arm64", intel: "universal"

  version "0.2.0"
  sha256 arm:   "845bf4ee6a2e3c3575356c2ddf1e8325e354384f8235a3d7bfae96f79a408e4a",
         intel: "d780090340186fe1ca2c897ff47851b43354093c42848568399aa253f728b1f2"

  url "https://github.com/xmllein/MacBreeze/releases/download/v#{version}/MacBreeze-v#{version}-macos-#{arch}.dmg"
  name "MacBreeze"
  desc "Lightweight native system cleaner and menu bar monitor"
  homepage "https://github.com/xmllein/MacBreeze"

  livecheck do
    url :url
    strategy :github_latest
  end

  depends_on macos: ">= :ventura"

  app "MacBreeze.app"

  uninstall quit: [
    "com.macbreeze.agent",
    "com.macbreeze.main",
  ]

  zap trash: [
    "~/Library/Application Support/MacBreeze",
    "~/Library/Caches/com.macbreeze.agent",
    "~/Library/Caches/com.macbreeze.main",
    "~/Library/Preferences/com.macbreeze.agent.plist",
    "~/Library/Preferences/com.macbreeze.main.plist",
    "~/Library/Preferences/com.macbreeze.privacy.plist",
    "~/Library/Preferences/com.macbreeze.shared.plist",
    "~/Library/Saved Application State/com.macbreeze.main.savedState",
  ]
end
