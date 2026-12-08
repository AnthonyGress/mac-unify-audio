# Written by Scripts/release.sh.
cask "unifyaudio" do
  version "1.1"
  sha256 "2715280ad78c15b235525ea9a21e4b5ec885ee7d35f15e92cfde89e3f65909a4"

  url "https://github.com/AnthonyGress/mac-unify-audio/releases/download/v#{version}/UnifyAudio-#{version}.dmg"
  name "UnifyAudio"
  desc "Volume keys for aggregate and multi-output audio devices"
  homepage "https://github.com/AnthonyGress/mac-unify-audio"

  livecheck do
    url "https://raw.githubusercontent.com/AnthonyGress/mac-unify-audio/main/appcast.xml"
    strategy :sparkle, &:short_version
  end

  auto_updates true
  depends_on macos: :tahoe

  app "UnifyAudio.app"

  uninstall quit: "org.zen-labs.UnifyAudio"

  zap trash: [
    "~/Library/Caches/org.zen-labs.UnifyAudio",
    "~/Library/HTTPStorages/org.zen-labs.UnifyAudio",
    "~/Library/Preferences/org.zen-labs.UnifyAudio.plist",
  ]
end
