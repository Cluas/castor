cask "castor" do
  version "0.1.0"
  sha256 :no_check

  url "https://github.com/OWNER/castor/releases/download/v#{version}/Castor-#{version}-arm64.dmg"
  name "Castor"
  desc "Single-TCC LaunchAgent & 3-Era MCP Bridge for Gemini.app Task mode"
  homepage "https://github.com/OWNER/castor"

  livecheck do
    url :url
    strategy :github_latest
  end

  depends_on macos: ">= :sequoia"

  app "Castor.app"
  binary "#{appdir}/Castor.app/Contents/MacOS/castor", target: "castor"

  postflight do
    system_command "/usr/bin/open", args: ["#{appdir}/Castor.app"]
  end

  uninstall launchctl: "dev.castor.daemon",
            quit:      "dev.castor.app"

  zap trash: [
    "~/Library/Application Support/castor",
    "~/Library/LaunchAgents/dev.castor.daemon.plist",
  ]
end
