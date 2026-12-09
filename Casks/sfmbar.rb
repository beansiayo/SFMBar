cask "sfmbar" do
  version "1.1.0"
  sha256 :no_check

  url "https://github.com/beansiayo/SFMBar/releases/download/v#{version}/SFMBar-#{version}-macos-universal.zip"
  name "SFMBar"
  desc "Minimalist native macOS menu bar client for sing-box"
  homepage "https://github.com/beansiayo/SFMBar"

  depends_on macos: ">= :ventura"
  depends_on formula: "sing-box"

  app "SFMBar.app"

  caveats <<~EOS
    SFMBar is not notarized by Apple. If macOS blocks the first launch, run:
      xattr -dr com.apple.quarantine /Applications/SFMBar.app

    Then right-click the SFMBar menu bar icon and choose "安装并开启原生内核…"
    to authorize the native sing-box LaunchDaemon once.
  EOS

  zap trash: [
    "~/Library/Application Support/SFMBar",
    "~/Library/Preferences/io.sfmbar.app.plist",
  ]
end
