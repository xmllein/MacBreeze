cask "macbreeze" do
  arch arm: "arm64", intel: "universal"

  version "0.1.0"
  sha256 arm:   :no_check,
         intel: :no_check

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
