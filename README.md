# Who Live (version 0.1)

- `server/` : Node.js backend (koi extra package nahi). Login, live rooms, chat, gifts, coins, multi-guest, PK, paid 1-on-1 call, block/report/ban.
- `app/` : Flutter app (Android aur iPhone).

## 1. Zaroori cheezein
- Node.js 22.13 ya naya
- Flutter SDK, Android Studio. iPhone ke liye Mac + Xcode.
- https://cloud.livekit.io par account (live video isi se chalti hai). URL, API key aur secret copy karein.

## 2. Server chalayein
    cd server
    cp .env.example .env      # phir .env mein values bharein
    npm test
    npm start

## 3. App chalayein
    cd app
    flutter create --org com.wholive --platforms=android,ios .
    flutter pub get

`test/widget_test.dart` ban jaye to delete kar dein. Build mein minSdk ya iOS version ka error aaye to error mein likha number `android/app/build.gradle(.kts)` ya `ios/Podfile` mein rakh dein.

`android/app/src/main/AndroidManifest.xml` mein `<application>` se upar:

    <uses-feature android:name="android.hardware.camera"/>
    <uses-permission android:name="android.permission.INTERNET"/>
    <uses-permission android:name="android.permission.CAMERA"/>
    <uses-permission android:name="android.permission.RECORD_AUDIO"/>
    <uses-permission android:name="android.permission.ACCESS_NETWORK_STATE"/>
    <uses-permission android:name="android.permission.CHANGE_NETWORK_STATE"/>
    <uses-permission android:name="android.permission.MODIFY_AUDIO_SETTINGS"/>
    <uses-permission android:name="android.permission.BLUETOOTH_CONNECT"/>

Sirf testing ke liye (http server), `<application>` tag mein `android:usesCleartextTraffic="true"`.

`ios/Runner/Info.plist` mein:

    <key>NSCameraUsageDescription</key><string>Live video ke liye camera</string>
    <key>NSMicrophoneUsageDescription</key><string>Live awaaz ke liye mic</string>

Phir:

    flutter run                                              # Android emulator
    flutter run --dart-define=API=http://192.168.1.5:3000    # asli phone (apne computer ka IP)

iPhone par http testing ke liye https server ya Info.plist mein ATS exception chahiye.

## 4. Public launch se pehle (abhi nahi bana)
- Asli coin khareedna: Google Play Billing / Apple In-App Purchase, server par receipt verify karke. `DEV_TOPUP=0` karein.
- OTP / Google login, profile photo, follow, notifications (app band ho to call nahi aati).
- Video moderation (nudity/violence), report dekhne ka admin panel, terms aur privacy policy.
- Withdrawals abhi sirf request save karte hain; paisa aap khud bhejte hain.
- Hosting with https. Live rooms memory mein hain: server restart par live band ho jati hain.

## Browser mein dekhein
https://tashkeelsaee-max.github.io/who-live/web/

## APK download
[Sab se nayi APK](https://github.com/tashkeelsaee-max/who-live/releases/latest/download/who-live.apk). Har push par khud banti hai. `API_URL` set na ho to DEMO APK banti hai.

## GitHub se APK banana (computer par Flutter ke baghair)
1. Repository ke root mein `.github`, `app`, `server` hon (zip ke `who-live` folder ke andar wali cheezein).
2. Server kisi hosting par chalayein (GitHub server nahi chalata). Us ka https address lein.
3. Repo > Settings > Secrets and variables > Actions > Variables: `API_URL` = server ka address.
4. Actions tab > Build > Run workflow. Khatam hone par `who-live-apk` download karein.

Ye APK testing ke liye hai. Play Store ke liye apni signing key chahiye. iPhone build ke liye Apple Developer account aur signing chahiye (is workflow mein nahi).
