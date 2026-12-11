# Tether

A free web page that connects a Samsung Galaxy Fit3 to an iPhone (or a computer) without Samsung's Galaxy Wearable app.

It reads steps, heart rate, sleep, blood oxygen and stress from the band. It also sets the band's time and language, sends a note to the band, rings the band so you can find it, and switches watch faces. Your data stays in the browser on your own device. Nothing is uploaded.

## Using it on an iPhone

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

These need Samsung's app or iPhone system access that no web page has:

- Show iPhone messages, calls or app notifications on the band
- Sync in the background, or while the page is closed
- Write to Apple Health
- Update the band's firmware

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

## License

GPL-3.0. See [LICENSE](LICENSE) and [NOTICE.md](NOTICE.md) for credits.

Not affiliated with or endorsed by Samsung. Galaxy and Galaxy Fit are trademarks of Samsung Electronics.
