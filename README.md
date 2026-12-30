# Arthouse

An iPhone app: hang art or your own photo on your wall in AR, at its real size, then order it as a poster, a canvas or a framed print.

| Folder | What it is |
|---|---|
| `v2/` | Version 2.0 of the app. SwiftUI, RealityKit, iOS 17 and up |
| `functions/` | Its server on Firebase: the list of art, orders, Stripe's payment page, the printer |
| `firestore.rules`, `storage.rules`, `rules-test/` | Who may read and write what (nearly nobody), and the tests for it |
| `monitoring/` | The email alert when server errors jump |
| `ArtHouse/` and the rest | Version 1 from 2020 and its data. Not used by 2.0 |

## Build the app

On a Mac with Xcode and [XcodeGen](https://github.com/yonaskolb/XcodeGen) (`brew install xcodegen`):

```sh
cd v2
tests/run.sh          # the sums: sizes, search, taste, colors
xcodegen
open Arthouse.xcodeproj
```

Build it for an iPhone, not the simulator: the wall needs a real camera, and the simulator lacks parts of RealityKit it uses. Signing is automatic, team `98E8SVTQ29`.

**Debug builds can't charge or print anything.** Until the server sells in test mode they show made-up prices, and paying is a sheet that says "Practice run". They never use a shop that takes real money. The version number stands at the top of the screen.

**Version numbers.** `CFBundleShortVersionString` in `v2/project.yml` goes up only for a build worth putting on a phone. `master` should build at every commit.

**Debug builds are their own app**, "Arthouse 2" (`com.thescarpagroup.ArtHouse.debug`), so they sit beside the App Store app instead of replacing it. They leave out App Attest, so any team development profile signs them.

### Where things are

- `WallGuide.swift` finds the wall, and only that file decides how. The math is in `WallMath.swift`, from the `blank-wall-test` branch. Laser on Pro iPhones, else a line along the floor, else the phone's edge, else three feet.
- `RootView.swift` is the first open ("Tap 3 you'd actually hang") and the four tabs. `ShopView` is home, `WallScreen` one piece on a wall to swipe on from, `DeckView` the daily "Yep or nope", `BuyView` size and pay, `HangView` the camera, `SavedView` saved art and someone's own photo.
- `Hanging.swift` is what hangs right now: art, a set or a photo. The wall, the sizes and the order all work on that, so a restyled photo goes in with `Hanging.swap` and nothing after it changes.
- `Taste.swift` learns what someone likes and picks "For you", the deck, the wall's next piece and the rows for a room. `ArtSearch.swift` is search. Both run on the phone, and what they learn stays there.
- `Theme.swift` holds every color, font and button style. `Stage.swift` draws a wall to scale without the camera.
- `Gallery.swift` holds the art, saved pieces and rows. `Starter/` is art that comes with the app, for the first open and for no connection. `functions/tools/starter.js` makes it from the same folders the server's art comes from.
- `Shop.swift` has prices and orders. Prices only ever come from the server.

## The server

Deploying needs the Firebase project on the pay-as-you-go plan.

```sh
cd functions && npm ci && cd ..
firebase deploy --only functions,firestore,storage --project arthouse-571c6
```

Deploying the rules closes the database version 1 read from. Its data stays.

**Secrets**, typed once each by the owner, never in a file: `firebase functions:secrets:set NAME` for `STRIPE_KEY`, `STRIPE_WEBHOOK_SECRET`, `LUMAPRINTS_KEY`, `LUMAPRINTS_SECRET`.

**Settings**, in `functions/.env` (not in the repo):

| Setting | Starts as | What it does |
|---|---|---|
| `SELLING` | `off` | `off`, `test` or `live`. Test takes only Stripe test keys and the printer's sandbox, so nothing is charged or printed |
| `PRINTER` | `pretend` | `lumaprints` for the real one |
| `PRINT_CODES` | | The printer's product numbers. `tools/print-codes.js` lists them |
| `LUMAPRINTS_STORE` | `0` | The store's number at the printer |
| `PRICES` | | Cents, shipping included, and the lower price for further prints in one order. How to write it: `pricesFrom` in `catalog.js` |
| `TOP_ROW` | see `index.js` | When the top row turns from "Our picks" into "Most hung" (14 days) and "Top sellers" (28 days). `hung=500/10/20/100` is at least 500 in all, over 10 pieces, 20 each, from 100 people |
| `SALES_TAX` | `off` | `on` lets Stripe work out sales tax |
| `REQUIRE_APP_CHECK` | `true` | Only the real app gets in |
| `ORDERS_PER_PERSON`, `ORDERS_PER_DAY`, `LIKED_PER_PERSON`, `PHONE_LOGS_PER_DAY` | 10, 200, 40, 300 | Daily limits |

Stripe's webhook goes to `…/api/hooks/stripe` with `checkout.session.completed`, `checkout.session.expired` and `charge.refunded`.

**Clean-up by date.** Turn on a Firestore TTL policy on the field `until` for the collections `usage` and `taste`. Photos, addresses and unpaid orders are cleaned by the hourly `sweep`.

### Art

A piece is a folder with `piece.json` and one print file for each shape it comes in. The top of `functions/tools/art.js` says how to check, add, approve and pick pieces and how to set the rows. New pieces wait until someone approves them. "Most hung" and "Top sellers" count only which piece and which day, never who, and test orders never count. One phone can add at most 40 batches a day, so "Most hung" can be nudged but not flooded.

## Tests

```sh
cd functions && npm ci && cd ../rules-test && npm ci && cd ..
firebase emulators:exec --project demo-arthouse --only firestore,storage "npm --prefix functions test && node --test rules-test/rules.test.js"
```

Stripe, the printer and the file store are stand-ins; the database is the real emulator. 54 server tests and 8 rules tests pass (2026-12-30).

## Logs

Every tap that calls the server gets an ID. The phone and the server write it on every line, so one search shows both halves.

- **Server:** Cloud Logging. Search `jsonPayload.tapId="…"`. An order keeps the ID of the tap that started it.
- **Phone, debug builds:** a few seconds after something fails the log goes to the server; look for `phone log`. Launch with `-logtest` to try it, `-crash` for a crash report.
- **Phone, release builds:** only Crashlytics, with the last steps before a crash.
- **Never in a log:** photos, tokens, keys, emails, names, addresses. Every line is cleaned on the phone and again on the server.
- **Alerts:** `monitoring/setup.sh you@example.com` sets up an email for when calls fail. A paid order that can't be printed logs an error with `alert: paid-not-printed`, which needs its own log alert in Cloud Monitoring on `jsonPayload.alert="paid-not-printed"`.

## Security

Checked 2026-12-30, before the first deploy. Version 2.0.0, nothing is live.

| Item | Result |
|---|---|
| No secret in the repo | Pass for the 2.0 files by a pattern scan. **Not checked** with gitleaks, and not over the whole history |
| Server secrets only through Secret Manager | Pass in the code. None are set yet |
| The Firebase key is limited to the APIs it needs | **Not checked**, needs the console |
| No downloaded service account keys | **Not checked**, needs the console |
| Database and files closed by default, rules tested | Pass, 8 tests: owner, other person, guest, signed out |
| Prices, payment and status can't be set from the phone | Pass, tested |
| Every call needs a sign-in and App Check | Pass, tested: none or a made-up one gets 401 |
| Someone else's order | Pass, tested: 404 |
| Input limits: size, type, pixels, allowed values | Pass, tested |
| Daily limits per person and in all, `maxInstances` | Pass, tested |
| Payment believed only with Stripe's signature, once | Pass, tested |
| Refunds | Come from Stripe only. Tested |
| The printer's sandbox is used unless selling is live | Pass, tested |
| Each function has its own service account | **Fail**: they run as the default one. Set before launch |
| Budget alert and spend cap | **Not checked**, needs the console |
| Sign-in tokens in the Keychain, HTTPS only | Pass by reading: Firebase keeps them, no exceptions in Info.plist |
| Debug code out of release builds | Pass by reading. **Not checked** in a built app |
| Lockfile committed, no known high holes | Pass: `npm audit` finds 0 |
| Photos have their location removed | Pass, tested on the server. Drawn fresh on the phone too |
| Photos and addresses have an end date | 30 and 180 days after payment, unpaid photos after a day. Tested |
| App Attest is on for the app ID | **Not checked**, needs Apple's developer site |
