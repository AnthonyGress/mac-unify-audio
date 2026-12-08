# Written by Scripts/release.sh.
cask "unifyaudio" do
  version "1.0"
  sha256 "e806a51be8a8893e5db3a13a974c0084ffa84e9a73c1cb04d55fbc97f8f87011"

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
