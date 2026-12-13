# Tether

Free software that connects a Samsung Galaxy Fit3 to an iPhone without Samsung's Galaxy Wearable app. It comes as an iPhone app and as a web page.

It reads steps, heart rate, sleep, blood oxygen and stress from the band. It also sets the band's time and language and rings the band so you can find it. The web page also sends notes to the band and switches watch faces. Your data stays on your own device. Nothing is uploaded. The iPhone app asks GitHub, at most every 30 minutes, whether a newer build is out; that request carries nothing about you or your data.

## The iPhone app

The app does what a web page can't. It keeps the band connected in the background and syncs by itself. It shows your texts, iMessages and other apps' notifications (WhatsApp, Instagram, Gmail and more) on the band, and rings the band for calls. Tap a card on its Today screen to see that metric's charts and history. It also keeps the band's weather screen up to date with the forecast for where your iPhone is, from [Open-Meteo](https://open-meteo.com) (free, no account). The band's music screen plays, pauses and skips in whatever app is playing (Spotify, YouTube Music, Apple Music, podcasts) and changes the iPhone's volume. Sleep syncs through the day: last night shows in the morning, and a nap or an evening sleep shows soon after it ends.

It isn't on the App Store. On iOS 27 you install it with [siboot](https://github.com/FrizzleM/siboot), a free tool that runs in a-Shell mini and signs apps with your own Apple Account, with no computer. An app signed this way stops opening after 7 days unless it's refreshed, which takes a tap in siboot. It also opens only while Developer Mode is on, so leave Developer Mode on.

The quickest way: on the iPhone, open **[mainakd313-web.github.io/tether/iphone](https://mainakd313-web.github.io/tether/iphone/)** and follow its five steps. They are the same as these:

1. Install a-Shell mini and WireGuard from the App Store.
2. Turn on Developer Mode in Settings, under Privacy & Security. The iPhone restarts; then unlock it and tap **Turn On**. If Developer Mode isn't listed yet, siboot's guide says it appears once siboot starts pairing in step 5: turn it on then, and start siboot again after the restart.
3. Start siboot: paste the install line from [its README](https://github.com/FrizzleM/siboot#how-to-use-it) into a-Shell mini and press Return. When iOS asks to let a-Shell mini find devices on the local network, tap **Allow**: its message talks about Relay, but pairing needs it. siboot shows what else to turn on, such as Loopback in WireGuard.
4. In siboot, under **Install**, tap the app's name and choose **Custom .ipa**. Paste `https://github.com/mainakd313-web/tether/releases/latest/download/Tether.ipa` into **Paste a download link**, tap **Get**, then **Install**. The link goes in siboot's page, not in a-Shell's text screen, which only takes commands. (The setup page's line copies the link for you before it starts siboot.)
5. The first time, siboot pairs with the iPhone. When it says **Pair this iPhone**, tap **Start pairing** and leave the small floating window open until it says **Tap Pair with siboot**. Then, in Settings, under Privacy & Security, open Developer Mode, tap **Pair with siboot** at the bottom, and type your passcode and the code from the floating window. If the entry isn't there, go back and open Developer Mode again; Wi-Fi has to be on. siboot then asks for an Apple Account. A separate, free one is a good idea. Trust that account in Settings, under General, then VPN & Device Management.
6. If the Tether web page is open in Bluefy, close it. The band talks to one app at a time.
7. Open Tether. A short guide asks for Bluetooth, notifications and location, then finds your band.
8. In the **Band** tab, open **Notifications** and follow the steps. They create the Shortcuts automations that pass texts and other apps' notifications to the band, and a test checks they work.

Once a week, turn on Loopback in WireGuard, type `siboot` in a-Shell mini and tap **Refresh all** under **My apps**. **Band** tab › **Version** shows the day this install stops opening.

To update Tether, open **Band** tab › **Version** (Today also shows a card when a newer build is out) and tap **Install build …**. Tether copies the link and opens a-Shell mini, which starts siboot by itself. In siboot, tap **Install**, then the app's name, choose **Custom .ipa**, paste the link, tap **Get**, then **Install it**. If siboot is already open, quit it first (Settings › Quit siboot). Your data stays.

If you already use SideStore, download Tether.ipa from the [latest release](https://github.com/mainakd313-web/tether/releases/latest) and add it in SideStore under **My Apps** with **+**.

## The web page on an iPhone

Safari can't use Bluetooth, so open the page in **Bluefy**, a free browser from the App Store.

1. Install Bluefy from the App Store (free).
2. Open the Tether link in Bluefy.
3. Tap **Connect** and pick your Galaxy Fit3 from the list.
4. Keep the page open while it syncs. It only works while it's open.

If it won't connect, open the iPhone's Settings, then Bluetooth. If Galaxy Fit3 is listed, tap the info button next to it, choose **Forget This Device**, and connect again. An old pairing saved on the iPhone is the usual cause. Resetting the band (on the band: Settings, then Reset) is the last resort, because it erases data the band hasn't synced yet.

## Using it on a computer

Open the page in Chrome or Edge on a computer with Bluetooth, then tap **Connect**.

The band talks to one device at a time. When you switch from a computer back to an iPhone, forget the band in the iPhone's Bluetooth settings first, as described above.

## What it can't do

The web page only works while it's open, and it can't show the iPhone's messages or calls on the band. The iPhone app does both, within what iOS allows:

- iOS doesn't let an app read other apps' notifications by itself. A Shortcuts automation with the Notification trigger passes them to Tether, and iOS makes you create it: the app's Notifications setup walks you through it.
- iOS doesn't tell apps who is calling, so the band shows "Incoming call". Calls only reach the band while Tether is running.
- The band shows song names only for Apple's Music app: iOS keeps the song another app plays private, so for Spotify and the rest the band shows "Your iPhone" with working play, pause and skip buttons. The band's buttons reach other apps through MediaRemote, the iOS service behind Control Center's media buttons; it is private, so a future iOS could close it, and the buttons would then control only the Music app. The band can't show album art, because it fetches art over a kind of Bluetooth link iOS apps can't open. Volume changes from the band may only work while Tether is open.
- Neither the app nor the web page can write to Apple Health or update the band's firmware.
- The app can't open while Developer Mode is off. Apple lets an app installed with a free Apple Account open only while Developer Mode is on, whichever tool installed it. The ways around that, such as TestFlight, need a paid Apple Developer account, and Tether stays free. The web page in Bluefy works without Developer Mode, but only while it's open.

## Try it without a band

Add `?demo` to the address, for example `http://localhost:5179/?demo`. A simulated band with a week of sample data connects instead.

## Run it on your computer

You need [Node.js](https://nodejs.org) 18 or newer. There is nothing to install.

```
npm start
```

Then open http://localhost:5179/ in Chrome or Edge.

Run the tests:

```
npm test
```

## Publish it for free

Any static host works, because Tether is plain HTML, CSS and JavaScript. It must be served over `https://`, which Bluefy requires. GitHub Pages and Cloudflare Pages are both free and provide https.

Publish these files and folders: `index.html`, `manifest.webmanifest`, `css/`, `js/`, `fonts/`, `icons/`, `LICENSE`, `NOTICE.md`. The `tools/` and `tests/` folders are only for development.

## Build the iPhone app

GitHub Actions builds the app on every change to `ios/` and publishes an unsigned `Tether.ipa` as a release ([.github/workflows/ios.yml](.github/workflows/ios.yml)). Each build first runs the protocol checks in `ios/Fit3Kit`.

On a Mac with Xcode, `brew install xcodegen`, then run `xcodegen generate` in `ios/` and open `Tether.xcodeproj`. Run the protocol checks with `swift run Fit3KitChecks` in `ios/Fit3Kit`.

## License

GPL-3.0. See [LICENSE](LICENSE) and [NOTICE.md](NOTICE.md) for credits.

Not affiliated with or endorsed by Samsung. Galaxy and Galaxy Fit are trademarks of Samsung Electronics.
