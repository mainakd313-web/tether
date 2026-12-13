# Credits

Tether is free software under the GNU General Public License v3.0 (see LICENSE).

Its Bluetooth protocol code is based on these open-source projects, also under GPL-3.0:

- **Fit3-App** by yuriyurin (https://github.com/yuriyurin/Fit3-App): the original reverse-engineered Galaxy Fit3 protocol: setup, health data sync, notifications, calls, watch faces, weather and music controls.
- **Fit3Bridge** by Gokul Arumugam (https://github.com/GokulArumugam/Fit3Bridge): the Swift and web port that confirmed the protocol on a real band from an iPhone.
- **samsung-app-for-ios** by Vinizera-ai (https://github.com/Vinizera-ai/samsung-app-for-ios): a Python and Swift port used as a cross-check.

The band's music buttons reach any app the way **MacRemote** by catskate418 (https://github.com/catskate418/MacRemote, MIT) found works on iOS 27.2: MediaRemote's command sender, loaded at run time. Tether's code for it is its own.

Weather data by **Open-Meteo.com** (https://open-meteo.com), under CC BY 4.0. The iPhone app sends it rounded coordinates (about 1 km) and nothing else about you.

Typeface: **Archivo** by Omnibus-Type, under the SIL Open Font License 1.1 (see fonts/OFL.txt).

Tether is not affiliated with, endorsed by, or connected to Samsung Electronics. Samsung, Galaxy, Galaxy Fit and Galaxy Wearable are trademarks of Samsung Electronics Co., Ltd.
