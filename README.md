# Tether

Free software that connects a Samsung Galaxy Fit3 to an iPhone without Samsung's Galaxy Wearable app. It is an iPhone app; its web page, [mainakd313-web.github.io/tether](https://mainakd313-web.github.io/tether/), shows how to install it.

It reads steps, heart rate, sleep, blood oxygen and stress from the band, keeps the band connected in the background and syncs by itself. Your data stays on your iPhone. Nothing is uploaded. The app asks GitHub, at most every 30 minutes, whether a newer build is out; that request carries nothing about you or your data.

## What the app does

- **Today** shows today only: your activity, heart rate, sleep, blood oxygen and stress. Tap a card to see that metric's charts and history, with your usual range over the last 4 weeks and where each day or night stands in it.
- **Health** scores each morning from 0 to 100 (last night's sleep, yesterday's steps and today's resting heart rate) in a ring round your profile picture, with the last 30 days of it on your profile. It also has a weekly report, your sleep habits (usual bedtime and wake-up, sleep owed, naps), your workouts, and answers to plain questions. Tether's own rules write every line, on the iPhone.
- **Band** shows your texts, iMessages and other apps' notifications (WhatsApp, Instagram, Gmail and more) on the band, and rings the band for calls while **Keep Tether running** is on. It keeps the band's weather screen up to date with the forecast for where your iPhone is, from [Open-Meteo](https://open-meteo.com) (free, no account), and its music screen plays, pauses and skips in whatever app is playing (Spotify, YouTube Music, Apple Music, podcasts) and changes the iPhone's volume. It rings the band so you can find it, and sets the band's clock each time it connects and whenever the iPhone's time or time zone changes.

Sleep syncs through the day: last night shows in the morning, and a nap or an evening sleep shows soon after it ends.

Tether sends a few reminders of its own: a day before this install stops opening, when its 7 days are over, every six days after that (siboot can renew Tether without Tether seeing it), and in the evening when the band's battery is at 20% or less, so it can charge before bed and track the night.

**Backup** (**Band** tab › **Help and data** › **Backup**) saves a copy of your health data, profile, goals and picture to a folder you choose in Files, once a day and again after a night or a workout. It keeps one backup a day, the newest 7. A folder in iCloud Drive keeps the copy safe if you change or lose your iPhone. If the folder already has backups, as after deleting Tether or on a new iPhone, Tether first keeps a copy of the newest one, and of any other it takes to bring everything back, in files with "earlier" in their names that it never replaces or removes. It does the same before it removes an older backup that has a day, a night or a workout the iPhone lacks. **Restore** adds a backup to what's on this iPhone: the nights and workouts here stay, and the profile, goals and picture here are replaced. It checks the whole file first and refuses anything that isn't a backup Tether wrote, and it makes the picture again from its pixels.

## Install it

It isn't on the App Store. On iOS 27 you install it with [siboot](https://github.com/FrizzleM/siboot), a free tool that runs in a-Shell mini and signs apps with your own Apple Account, with no computer. An app signed this way stops opening after 7 days unless it's installed again or refreshed. It also opens only while Developer Mode is on, so leave Developer Mode on.

On the iPhone, open **[mainakd313-web.github.io/tether](https://mainakd313-web.github.io/tether/)** and follow its five steps:

1. Get a-Shell mini and WireGuard from the App Store.
2. Turn on Developer Mode in Settings, under Privacy & Security. The iPhone restarts; then unlock it and tap **Turn On**. If Developer Mode isn't listed yet, it appears once pairing starts in step 4: turn it on then, and start again after the restart.
3. Tap **Install Tether** on the page. a-Shell mini opens, gets siboot, starts it and has it fetch Tether. When iOS asks to let a-Shell mini find devices on the local network, tap **Allow**: its message talks about Relay, but pairing needs it.
4. siboot asks for what only you can do: an Apple Account (a separate, free one is a good idea), Loopback in WireGuard, and pairing. When it says **Pair this iPhone**, tap **Start pairing** and leave the small floating window open until it says **Tap Pair with siboot**. Then, in Settings, under Privacy & Security, open Developer Mode, tap **Pair with siboot** at the bottom, and type your passcode and the code from the floating window. If the entry isn't there, go back and open Developer Mode again; Wi-Fi has to be on.
5. Trust your Apple Account in Settings, under General, then VPN & Device Management. Open Tether: a short guide asks for Bluetooth, notifications and location, then finds your band. Then, in the **Band** tab, open **Notifications** and follow the steps. They create the Shortcuts automations that pass texts and other apps' notifications to the band, and a test checks they work.

### Renew or update it

Do this once a week, or when a new build is out:

1. Turn on Wi-Fi, and Loopback in WireGuard.
2. In Tether, open **Band** tab › **Version** and tap **Install build N** (**Install again** when there's no newer one). a-Shell mini opens and starts siboot by itself, with Tether's link already copied.
3. In siboot, tap **Install**, then the app's name, choose **Custom .ipa**, paste the link into **Paste a download link**, tap **Get**, then **Install**.
4. Open Tether again. Your data stays.

If siboot doesn't come up, swipe a-Shell mini away in the app switcher and tap again. When Tether no longer opens, [its page](https://mainakd313-web.github.io/tether/) has the same button, **Renew Tether**. Don't delete Tether, even when it has expired: that deletes its data. To renew it without a new build, type `siboot` in a-Shell mini: **Refresh all** under **My apps** gives Tether 7 more days.

**Install Tether** on the page and **Turn on Apple Health** in Tether run a helper instead, [tools/siboot/tether.sh](tools/siboot/tether.sh). It has siboot do all of this by itself, and turns on HealthKit for Tether first, because Apple Health's permission needs that before Tether is signed. When it stops, its page says why.

If you already use SideStore, download Tether.ipa from the [latest release](https://github.com/mainakd313-web/tether/releases/latest) and add it in SideStore under **My Apps** with **+**.

If it won't connect, open **Band** tab › **Help and data** › **If it won't connect**. The usual cause is an old pairing saved on the iPhone: in the iPhone's Settings, under Bluetooth, tap the info button next to Galaxy Fit3, choose **Forget This Device**, and search again in Tether. Resetting the band (on the band: Settings, then Reset) is the last resort, because it erases data the band hasn't synced yet.

## Why there's no web app any more

Tether began as a web page that connected to the band in Bluefy. It doesn't any more. The band hands each night's sleep to whichever app syncs first, so a page that synced before the iPhone app took that night, and the app never got it. The page now only shows how to install the app.

## What it can't do

The app works within what iOS allows:

- iOS doesn't let an app read other apps' notifications by itself. A Shortcuts automation with the Notification trigger passes them to Tether, and iOS makes you create it: the app's Notifications setup walks you through it.
- iOS doesn't tell apps who is calling, so the band shows "Incoming call". It also tells Tether about a call only while Tether is awake, and puts it to sleep soon after you leave it. So switch on **Keep Tether running** in the **Band** tab: without it most calls don't ring the band, and one you miss shows there only once something else wakes Tether. Low Power Mode pauses it; to have it go on then too, switch off **Pause in Low Power Mode** right below it. Declining a call on the band only quiets the band, because iOS doesn't let Tether decline a call: the iPhone rings on, and the call can show as missed. If calls you miss don't show on the band at all, turn off Live Voicemail: Settings, Apps, Phone, Live Voicemail. It answers the call, and iOS doesn't tell Tether that it wasn't you.
- iOS doesn't start Tether again after you swipe it away in the app switcher. Nothing syncs and calls don't ring the band until you open Tether or a message comes in through your shortcuts. So leave Tether in the app switcher, and open it once after a flight or after Bluetooth was off.
- The band shows song names only for Apple's Music app: iOS keeps the song another app plays private, so for Spotify and the rest the band shows "Your iPhone" with working play, pause and skip buttons. The band's buttons reach other apps through MediaRemote, the iOS service behind Control Center's media buttons; it is private, so a future iOS could close it, and the buttons would then control only the Music app. The band can't show album art, because it fetches art over a kind of Bluetooth link iOS apps can't open. Volume changes from the band may only work while Tether is open.
- It can't update the band's firmware.
- It can't open while Developer Mode is off. Apple lets an app installed with a free Apple Account open only while Developer Mode is on, whichever tool installed it. The ways around that, such as TestFlight, need a paid Apple Developer account, and Tether stays free.

## Build the iPhone app

GitHub Actions builds the app on every change to `ios/` and publishes an unsigned `Tether.ipa` as a release ([.github/workflows/ios.yml](.github/workflows/ios.yml)). Each build first runs the protocol and health checks in `ios/Fit3Kit`, on made-up data only.

On a Mac with Xcode, `brew install xcodegen`, then run `xcodegen generate` in `ios/` and open `Tether.xcodeproj`. Run the checks with `swift run Fit3KitChecks` in `ios/Fit3Kit`.

## The web page

The page is `index.html` with `fonts/` and `icons/`; `iphone/` sends old links to it. [.github/workflows/pages.yml](.github/workflows/pages.yml) publishes those files, with `LICENSE`, `NOTICE.md`, the helper its button runs (`tools/siboot/tether.sh` and `tether.py`) and a copy of the newest `Tether.ipa`, to GitHub Pages, which is free. `node tools/make-icons.mjs` remakes the icons.

## License

GPL-3.0. See [LICENSE](LICENSE) and [NOTICE.md](NOTICE.md) for credits.

Not affiliated with or endorsed by Samsung. Galaxy and Galaxy Fit are trademarks of Samsung Electronics.
