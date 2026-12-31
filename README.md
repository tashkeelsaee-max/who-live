# Who Live

Live streaming app: Flutter (`app/`, Android, iPhone, browser) and a Node.js server (`server/`, no extra packages).

- Browser: https://tashkeelsaee-max.github.io/who-live/web/
- Latest APK: https://github.com/tashkeelsaee-max/who-live/releases/latest/download/who-live.apk

Without the `API_URL` variable both are **demo builds**: fake data, no real video, login or money.

## Features
Sign in with Google, TikTok, phone number (SMS) or username. Live rooms with chat, mute, remove, guests (up to 8),
PK battles, 23 gifts (7 animated), UID search, follow, private chat, paid video calls, Coins and Gold wallet, block, report and ban.

## Fastest server setup (testing)
On https://render.com choose New > Blueprint and pick this repository. `render.yaml` fills in the settings;
you only paste your keys. The free plan erases accounts and balances whenever it restarts.

## Set up the real app
1. Run `server/` on a host with Node.js 22.13+ (`npm start`). Set the variables listed in `server/.env.example`.
2. Live video: create a project at https://cloud.livekit.io and set the three `LIVEKIT_` variables.
3. In the repo: Settings > Secrets and variables > Actions > Variables, add `API_URL` (your server's https address).
4. Actions > Build > Run workflow.

Never put keys or secrets into this repository.

### Sign-in providers (each is optional)
| Provider | Where | Redirect URI |
|---|---|---|
| Google | console.cloud.google.com, OAuth client ID (Web application) | `PUBLIC_URL/auth/google/callback` |
| TikTok | developers.tiktok.com, Login Kit (TikTok must approve the app) | `PUBLIC_URL/auth/tiktok/callback` |
| Phone | twilio.com, Verify service (paid per SMS) | none |

## Real money
Buyers pay to your Easypaisa, JazzCash or bank account (`PAY_` variables) and enter the transaction ID.
Open `https://your-server/admin`, check that the money really arrived in your account, then approve.
Withdrawals work the same way: pay the host yourself, then mark it paid. Set `DEV_TOPUP=0`.

Before taking money:
- The database is one file (`wholive.db`). The host **must keep its disk** across restarts, and you must back it up.
  Free hosting that erases files will erase balances.
- Change the example coin prices in `server/app.js` (`COIN_PACKS`).
- Google Play and the App Store require their own in-app purchase for coins. This manual flow is for the APK and website.
- Publish terms and a privacy policy, and check the legal rules for taking payments and paying out where you operate.

## Not built yet
Google Play / Apple purchases, notifications while the app is closed, automatic video moderation, profile photos, follow.
