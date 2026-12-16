cask "ferret9" do
  version "2.1.0"
  sha256 :no_check # Replace with SHA256 from SHA256SUMS.txt on each tagged release

  url "https://github.com/pengzuhao/ferret9/releases/download/v#{version}/Ferret9-#{version}-macos.zip"
  name "Ferret9"
  desc "Zero-leak credential broker and Touch ID approval firewall for macOS and AI agents"
  homepage "https://github.com/pengzuhao/ferret9"

  depends_on macos: ">= :sonoma"

  app "Ferret9.app"
  binary "#{appdir}/Ferret9.app/Contents/Resources/bin/ferret9", target: "ferret9"
  binary "#{appdir}/Ferret9.app/Contents/Resources/bin/ferret9d", target: "ferret9d"

  postflight do
    ohai "Start the zero-sudo user daemon with: ferret9 daemon install && ferret9 doctor"
  end

  uninstall launchctl: "com.ferret9.agent",
            quit:      "com.ferret9.app"

  zap trash: [
    "~/.config/ferret9",
    "~/.ferret9/logs",
    "~/Library/LaunchAgents/com.ferret9.agent.plist",
  ]

  caveats <<~EOS
    Ferret9 keeps your encrypted vault at ~/.ferret9/vault.f9v (preserved across upgrades).
    To finish setup:
      1. Run: ferret9 daemon install && ferret9 doctor
      2. Open Ferret9.app to import credentials and enable native AI Agent Guard hooks (⌘,).
  EOS
end
