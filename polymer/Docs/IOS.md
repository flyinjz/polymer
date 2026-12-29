# i2s on iPhone

The iPhone app is the `I2S` target built for iOS; on iOS it shows the phone screens (`i2s/Sources/I2S/Phone/`).

## Building

- **On GitHub, every push to main:** `.github/workflows/apple.yml` builds the unsigned app (`i2s-unsigned.ipa`) and
  runs a Simulator build, with screenshots, in the run's `i2s-ios` artifact.
- **On a Mac with Xcode 26:** `cd i2s && bash Tools/build_ios_app.sh device` (or `simulator`), then
  `bash Tools/simulator_run.sh dist/ios-simulator/i2s.app out/simulator`.
- **Headless, any OS:** `swift run I2S --screen phone-now-playing --size 393x852 --scale 3 --headless-render np.png`
  (`--list-screens` lists every `phone-` screen).

## TestFlight (the owner's steps; nothing here holds Apple credentials)

1. Join the Apple Developer Program, then in App Store Connect create the app with a bundle ID you register
   (the build uses `com.meimei.player.polymer` unless `I2S_BUNDLE_ID` says otherwise).
2. Make an Apple Distribution certificate: on any computer, `openssl req -new -newkey rsa:2048 -nodes -keyout dist.key
   -out dist.csr`, upload the CSR under Certificates in the developer site, download the `.cer`, then
   `openssl x509 -inform der -in distribution.cer -out dist.pem && openssl pkcs12 -export -inkey dist.key -in dist.pem -out dist.p12`.
3. Make an App Store provisioning profile for the bundle ID and that certificate; download the `.mobileprovision`.
4. Make an App Store Connect API key (Users and Access, Integrations, App Manager role); note its key ID and issuer ID.
5. In the GitHub repo's Settings, Secrets and variables, Actions, add: `IOS_DIST_P12` (the `.p12`, base64),
   `IOS_DIST_P12_PASSWORD`, `IOS_PROFILE` (the profile, base64), `ASC_KEY_ID`, `ASC_ISSUER_ID`, `ASC_KEY_P8` (base64).
6. Ask for the upload job: it signs the bundle with those secrets and sends it to TestFlight; then install TestFlight
   on the iPhone and open the build there.

Before the first upload the App Store also wants a 1024 px opaque app icon (the repo has a 256 px one) compiled into an
asset catalog; the build script makes plain PNG icons for now.

## Not done yet

Lock Screen and Control Center controls are written (`IOSMediaControls`) but only seen to build, not used on a phone.

The phone shows the library (albums, artists, songs), an album, an artist, playlists, search with the on-screen
keyboard, the mini player and Now Playing with lyrics and up next. The keyboard is only seen to build, not used on a
phone. Not yet: a light status bar for light themes, two-finger gestures, and Polymer's other windows (equalizer,
settings) on iOS.
