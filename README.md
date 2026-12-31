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

**A debug build and the real server.** The server only answers the real app, which debug builds prove with a token of their own: Firebase's App Check debug provider. Once for each phone:

1. Start the app from the Mac with its console open (`xcrun devicectl device process launch --console --device <id> com.thescarpagroup.ArtHouse.debug`) and read the line with "App Check debug token".
2. Register it for the iOS app under Firebase console > App Check > Apps > Manage debug tokens. It stays valid as long as the app stays installed. Treat it like a password: not in the repo, not in a chat.
3. Anonymous sign-in has to be on in Firebase Authentication. If the API key is limited to bundle IDs, add the debug one.

Release builds don't have this: they use App Attest. Checkout stays a practice one in debug builds even with the server up (`practiceOnly` in `Shop.swift`).

**Version numbers.** `CFBundleShortVersionString` in `v2/project.yml` goes up only for a build worth putting on a phone. `master` should build at every commit.

**Debug builds are their own app**, "Arthouse 2" (`com.thescarpagroup.ArtHouse.debug`), so they sit beside the App Store app instead of replacing it. They leave out App Attest, so any team development profile signs them.

### Where things are

- `WallGuide.swift` finds the wall, and only that file decides how. The math is in `WallMath.swift`, from the `blank-wall-test` branch. Laser on Pro iPhones, else a line along the floor, else the phone's edge, else three feet.
- `RootView.swift` is the first open ("Tap 3 you'd actually hang") and the four tabs. `ShopView` is home, `WallScreen` one piece on a wall to swipe on from, `DeckView` the daily "Discover", `BuyView` size and pay, `HangView` the camera, `SavedView` saved art and someone's own photo.
- `SupportSheet.swift` is the help and ideas form (message, optional email), opened from the end of the shop and from Settings. `SupportServer.swift` sends it: the same file in every app of the owner, to one server they share, with an App Check token as proof. Debug builds show the form and can send, once the phone's App Check debug token is registered (see above); without that it says it didn't send. Release builds leave the form out while `isLive` is false. Turn it on once one message from a debug build on a phone has arrived. What someone typed stays on the phone until it has been sent, and never goes into a log or a count, only the message's random ID does. The same words keep that ID when they're sent again, so they arrive once.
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

**Until then the old app's rules are in `v1-rules/`**, live since 2026-12-30: a signed-in guest can read its six lists of art, and nobody can write. Put back with `firebase deploy --config firebase.v1-rules.json --only firestore:rules,storage --project arthouse-571c6`. Tested by `rules-test/v1.test.js`, on the same emulators.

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

**Clean-up by date.** Turn on a Firestore TTL policy on the field `until` for the collections `usage`, `taste` and `yeses`. Photos, addresses and unpaid orders are cleaned by the hourly `sweep`.

### Art

A piece is a folder with `piece.json` and one print file for each shape it comes in. The top of `functions/tools/art.js` says how to check, add, approve and pick pieces and how to set the rows. New pieces wait until someone approves them. "Most hung" and "Top sellers" count only which piece and which day, never who, and test orders never count. One phone can add at most 40 batches a day, so "Most hung" can be nudged but not flooded.

### Photo looks

Someone's own photo, made into art by an AI, then hung and printed like any other picture. Off until it is switched on.

- **Server:** `looks.js` runs it, `look-check.js` says no, `look-fal.js` is the only file that knows the AI company (`look-maker.js` stands in for it), `look-menu.js` reads the menu, `device.js` ties free tries to one iPhone. They run as a function of their own, `looks`, because only that one may use the AI key.
- **The menu** (looks, prompts, the text people agree to, blocked words, the cards on the home screen) is not in this repo. `tools/looks.js` checks it and puts it live.
- **A look is a new scene, not a filter,** except anime, which keeps the photo's pose, clothes and framing and only redraws it. Each has a prompt for pets and one for people; the check of the photo says which. Nothing is ever written on a picture: no title, no name, no signs. The scene fills it edge to edge, and one with letters in it, or a stranger, is thrown away and made once more by itself; if that fails too it costs no try. A look with `"off": true` in the menu isn't offered.
- **18 or older:** fal wants everyone who uses an app built on it to be 18. With `adult` in the menu the app asks once, before the first look, and the server refuses one without that yes and keeps it with the job. "Not yet" leads back to plain prints, which ask nobody's age.
- **Photos with kids** are refused unless three things are there: `LOOK_KIDS=ready`, `guardian` in the menu, and a model for the second opinion on age. Then the phone asks "Any kids in this photo?" when it sees a person in it, and whoever sends it says they are the parent or legal guardian, or have their permission in writing. That yes is kept in `yeses` for three years with its date and wording, as fal advises, and says nothing about the photo. If they said no and either check thinks somebody may be under 18, the question comes back and nothing is made. With a kid in it: only looks with `kids: true`, never their own words, a model of their own (`LOOK_KIDS_MODEL`), `kidsAlways` added to the prompt, six more questions about the result, a second model that is asked of the photo and of the result whether everyone is in ordinary clothes, and the picture is gone within two hours. That second model is `young` in `trial.json`: try it with a call before you switch kids on, because without its answer no photo with a person in it gets through. A photo that is refused as sexual and may show a minor logs an error with `alert: look-child`.
- **Who is in it, in words** (`look-who.js`): the model that draws invents strangers and mixes up beards and glasses unless the prompt says how many people there are and what each looks like. So the checker describes the photo in a fixed form just before, and it goes where a prompt says `{who}`. Used once, never logged or stored. An answer with anything odd in it is dropped, and a plainer sentence takes its place. If it calls somebody a kid whom nobody mentioned, the photo is treated as one with kids.
- **What may change with a kid in it:** fal allows no change to a kid's clothes, body or age. So a look for kids keeps the clothes from the photo: no robe, cape, crown or space suit.
- **Who gets the photo:** the text people say yes to has to name fal, OpenAI (fal's check for abuse) and Thorn (fal's comparison with known abuse pictures), or no look is made.
- **Only who is in the photo:** the prompt says how many people there are, `[[for one||for more]]` in it fits the words to the number, and what someone holds and their glasses go along. Then a model that draws a box around each person counts them in the picture (`LOOK_COUNT_MODEL`), and each kind of animal. One too many or too few: made once more, then thrown away. No count, no picture. The same model looks for what they held, more glasses or hands than there should be, and a signature. `<<when they hold something||when not>>` and `{held}` in a prompt fit it to that. A place without people or pets isn't counted.
- **Every check is asked twice,** of two different models: a photo and a result by the checker and by a model made to spot nudity, words by two checkers, age by the checker and by a model that is asked nothing else. One yes from either is a no from us, and a check that breaks stops the picture.
- **App:** `LookStudio.swift` talks to the server, `LookView.swift` has the screens and the cards.
- **The cards** on top of the shop are samples and all lead to the same place: add a photo, then pick a look (or type one, or leave the photo as it is). Which card was tapped only goes into the count `look_card_opened`. Nothing is sent, made or taken off the tries before they pick.
- **What the phone sends:** `POST /v1/looks` with `agreed` (the version of the text they said yes to) and `look` (an ID from the menu), or `words` in place of `look`, plus `adult` and `guardian`, the versions of those two texts, when they apply. A `name` from an older build is ignored and not kept.
- **IDs of the looks:** `royal`, `monster`, `astronaut`, `outlaw`, `anime`, `comic`, `fight`. A sample in the app is `sample-look-<id>.jpg`. The pictures come back tall, 3 by 4; anime and their own words follow the photo, so 4 by 3 for a wide one.
- **What prints is what they saw.** The picture is made once. An order enlarges that same picture and compares the two before it is kept; nothing is made anew.
- **The photo** is never stored. The finished picture goes after a day, a reported one after a week. With kids in it: an hour and a day, plus up to an hour until the sweep.

In the app nothing of it shows until the menu says it is on. Debug builds are the exception: they show the cards and the looks with samples, and say that the AI isn't connected when one is picked (`v2/Arthouse/Samples/`), which are left out of release builds. Until it is on, "Your pic" goes straight to the sizes.

**The samples** are remakes an AI made from two photos on Pexels: a [corgi](https://www.pexels.com/photo/portrait-of-corgi-14730837/) by Alina Skazka and a [cat](https://www.pexels.com/photo/cat-looking-right-into-camera-lens-16565464/) by Betül Şengel. The [Pexels license](https://www.pexels.com/license/) allows use in an app and changing them, with no credit needed (read 2026-12-30). Both are cropped, with more of the plain wall added on top. The couple on the anime card doesn't exist: an AI made that photo too, on 2026-12-30. No pictures of real people in here without their written yes.

To switch it on: set the secrets `FAL_KEY` and `DEVICE_KEY`, take the `//` off the last line of `functions/index.js`, put a menu live, deploy.

| Setting | Starts as | What it does |
|---|---|---|
| `LOOKS` | `off` | `off`, `pretend` (free stand-in, refused while selling is live) or `fal`, which wants `adult` in the menu |
| `LOOK_MODEL`, `LOOK_MODEL_MORE` | FLUX.3 Klein, `{}` | Which model on fal makes them, and settings that go along as JSON, like `{"num_inference_steps":40}` |
| `LOOK_KIDS_MODEL`, `LOOK_KIDS_MODEL_MORE` | Qwen Image Edit, `{}` | The same for photos with kids. Never FLUX.3: its maker’s terms forbid photos of anyone under 18, so the code refuses to send one there. `fal-ai/nano-banana-2/edit`, by Google, is the one fal's support names for these photos: 12 cents, made at 2K. The text people say yes to then has to name Google, or no look is made |
| `LOOK_CHECK_MODEL`, `LOOK_SECOND_MODEL`, `LOOK_YOUNG_MODEL` | see `looks-index.js` | Which ones check. The first is empty and has to be picked, and it can't be the same as the second. None is OpenAI's |
| `LOOK_COUNT_MODEL` | `fal-ai/moondream3-preview/detect` | Counts people and animals in the picture. `count` in `trial.json` |
| `LOOK_KIDS` | `no` | `ready` allows photos with kids, with the looks for them only. Also needs `guardian` in the menu |
| `LOOKS_FREE`, `LOOKS_PER_ORDER` | 3, 10 | Tries for everyone, and more for each paid order |
| `LOOKS_PER_DAY` | 100 | Everyone together. This is the spending cap: at 80% and at the end it logs an error with `alert: looks-cap` |
| `LOOK_ASKS_PER_PERSON`, `LOOK_REFUSALS_PER_PERSON` | 20, 6 | Daily limits per person |
| `LOOK_TESTERS` | empty | Our own guest accounts, with commas. They run past their tries, never past the caps on money or per day. Ignored with `SELLING=live`. In the trial it's `testers` in `trial.json` |
| `DEVICE_KEY_ID` | | Apple's DeviceCheck key. Empty: free tries follow the guest account only |

A reported picture logs an error with `alert: look-reported`. Someone has to look at it within the week, or within a day if there is a kid in it. These alerts and `look-child` need a log alert in Cloud Monitoring on `jsonPayload.alert`.

### Try the looks on one phone

A trial that goes online without the shop, orders, the printer or any of their keys. It runs whichever models its `trial.json` names (without any, the ones it started with), with a fixed amount of money that never fills up again (`purse.js`), and answers only a phone whose App Check debug token is registered. Photos with kids are refused and nobody is asked their age, unless `trial.json` says `"adult": true` and `"kids": true`. It has a database of its own, `looks`, and leaves the rules and data of version 1 alone.

fal retires models without warning: the catalog still lists them, a call gets a 410. On 2026-12-30 that hit `fal-ai/x-ailab/nsfw` and `nvidia/nemotron-3-5-super`, vision and text. One checker, `nvidia/nemotron-3-nano-omni/vision`, still answers, so in the trial `check` and `second` are the same. Then "Your idea" is off, because words need two different ones. Tried on known pictures, it refused or flagged a painted nude and two painted children, but **missed strangers and letters in every bad picture** (3 of 3 and 2 of 2). On 2026-12-31 it let six strangers through again, so people are now counted by another model. **How well that counts in a painting or a comic isn't tried yet: do that with old pictures before a deploy.** Look at a picture before it is printed. Before launch: a second checker, one that sees letters, and a pick for `LOOK_CHECK_MODEL`, which `looks-index.js` leaves empty on purpose.

```sh
# 1. Look first. All of this only reads.
P=arthouse-571c6                                               # the same as PROJECT_ID in ArtHouse/GoogleService-Info.plist
firebase projects:list                                         # is it there?
gcloud billing projects describe $P                            # billingEnabled: true? If not, stop: only the owner turns it on
firebase functions:secrets:get FAL_KEY --project <other app>   # is there a key to copy?

# 2. Copy the key without showing it, only if step 1 found one. Otherwise the owner types it: leave off "--data-file -".
firebase functions:secrets:access FAL_KEY --project <other app> | firebase functions:secrets:set FAL_KEY --project $P --data-file -

# 3. Put it together and online. Nothing else is in this deploy.
node functions/tools/trial.js build <menu folder>
npm ci --prefix .looks-trial
firebase deploy --config firebase.trial.json --project $P

# 4. One real picture, the way the phone makes it. The token is the phone's, see "A debug build and the real server".
read -rs APP_CHECK_TOKEN && export APP_CHECK_TOKEN
node functions/tools/trial.js try $P v2/Arthouse/Samples/sample-dog-a.jpg royal /tmp/dog-royal.jpg

# Undo
firebase functions:delete looks looksSweep --region us-central1 --project $P
firebase functions:secrets:destroy FAL_KEY --project $P
firebase firestore:databases:delete looks --project $P
```

Orders stay practice ones: `firebase functions:list --project $P` shows `looks` and `looksSweep` and no `api`. Before the real `looks` goes online with the shop, delete the trial's.

## Tests

```sh
cd functions && npm ci && cd ../rules-test && npm ci && cd ..
firebase emulators:exec --project demo-arthouse --only firestore,storage "npm --prefix functions test && node --test rules-test/rules.test.js"
```

Stripe, the printer and the file store are stand-ins; the database is the real emulator. 116 server tests and 12 rules tests pass (2026-12-31). firebase-tools 16 needs Java 25; version 15 runs on 21.

## Logs

Every tap that calls the server gets an ID. The phone and the server write it on every line, so one search shows both halves.

- **Server:** Cloud Logging. Search `jsonPayload.tapId="…"`. An order keeps the ID of the tap that started it.
- **Phone, debug builds:** a few seconds after something fails the log goes to the server; look for `phone log`. Launch with `-logtest` to try it, `-crash` for a crash report.
- **Phone, release builds:** only Crashlytics, with the last steps before a crash.
- **Never in a log:** photos, tokens, keys, emails, names, addresses. Every line is cleaned on the phone and again on the server.
- **Alerts:** `monitoring/setup.sh you@example.com` sets up an email for when calls fail. A paid order that can't be printed logs an error with `alert: paid-not-printed`, which needs its own log alert in Cloud Monitoring on `jsonPayload.alert="paid-not-printed"`.

### Premium mode, in debug builds

Settings has a switch, "Premium mode", in debug builds only (`PremiumTest.swift`, compiled out of release builds). On, photo looks act as after buying a print: 10 more tries that don't run out. Off, the app shows and obeys the real count. It counts no purchase and tells the server nothing.

The server still counts the tries itself. To really go past them, put the phone's guest account ID (`uid` in the server's log, for a photo look from that phone) in `LOOK_TESTERS`, or in the trial's `testers`, and deploy. Never in this repo. Nobody else can use it: the ID comes from the verified sign-in, not from anything the phone says, and with `SELLING=live` the list is ignored. Test accounts stay under every other limit: the money in the trial, `LOOKS_PER_DAY`, and the daily limits per person.

### What we count

Google Analytics, with the names every app of the owner uses, so they can stand side by side. `TrackWords.swift` has the list, `Track.swift` sends it. Every event goes through one gate (`TrackFacts`): only known facts, and only bands of numbers, yes or no, and short codes like `12x16`. A photo, a name, an address or anything typed can't pass; `tests/run.sh` checks that.

**The win** is art on their own wall (`win`, `kind: wall`) or their photo made into art (`kind: look`). The first one on a phone is also `first_win`.

| Path | In order. Where the count falls is where people leave |
|---|---|
| First open | `first_open` (Google's own), `setup_done` with `kind`: picked or skipped, `art_opened` |
| Art to a print | `art_opened`, `paywall_seen` (the sizes and prices), `begin_checkout`, `purchase`. Left: `checkout_left` |
| Their wall | screen `camera`, `permission_answered`, `win`. Trouble: `wall_missed` |
| Photo to a look | `look_card_opened`, `photo_picked`, screen `looks`, `look_asked`, `win`, `paywall_seen` with `place: look`. Left: `look_left` with `kind`: as-is, said-no, cancelled or new-terms, and `look_refused` with `kind`: rules or tries |
| What they like | `art_saved` (hearts and yeps), `deck_answered`, `deck_done`, `size_picked`, `art_searched` with a band for how many it found, `genres_opened`, `genre_picked` with `place`: bar or menu, `share` once it really left the app |
| Help or ideas | `support_opened` with `place`: shop or settings, `support_sent` with `answer`: yes if they left an email. Failed: `action_failed`, `send-support` |
| What broke | `action_failed` with our name for it and the error's number. The same name in Crashlytics has the reason |

**Screens** (`screen_view`): first, shop, deck, saved, photo, wall, camera, zoom, looks, orders, settings, support.

`purchase` counts once the server says it's paid (a practice order in a debug build counts too, when counting is on there). It leaves out the order number on purpose: with it, the counts could be tied to a person. The server's own lines for the same moments carry `event`: `purchase`, `refund`, `action_failed`.

**Off switch:** Settings, "Share crash and usage reports". On by default, covers both. Off, no counts go out and no new crash reports are kept or sent; Crashlytics itself follows from the next launch. Debug builds print what they would count and count nothing, unless started with `-FIRDebugEnabled`. `build` (debug, testflight or store) goes with every event.

**See it arrive.** Seen on 2026-12-30 with a debug build of 2.0.15: Analytics is on, the crash test arrived in Crashlytics with file and line, and the first counts showed in DebugView (8 events: `screen_view`, `user_engagement`, `app_exception`, `art_opened`). Not seen yet: a win, a failure, a practice `purchase`, and that nothing comes with the switch off.

1. Is Google Analytics on for the Firebase project? Reads only: `curl -s -H "Authorization: Bearer $(gcloud auth print-access-token)" -H "x-goog-user-project: arthouse-571c6" https://firebase.googleapis.com/v1beta1/projects/arthouse-571c6/analyticsDetails`. An `analyticsProperty` in the answer means yes. If not, the owner turns it on in the console under Project settings, Integrations, because that accepts Google's terms.
2. **Counts:** launch with `-FIRDebugEnabled`, hang something (`first_win` comes once per install, so delete the app first), make something fail, do a practice order, and look in the console under Analytics, DebugView. Then turn the switch off and see nothing. The debug build has another bundle ID than the one in `GoogleService-Info.plist`; its counts arrive all the same.
3. **A crash:** launch with `-crash` without the debugger, open the app again, and look in Crashlytics. The trace has to show file names and lines.
4. **A failure on both sides:** launch with `-logtest`. The server has to be online for this one.

**App Store privacy.** `PrivacyInfo.xcprivacy` has what this adds: product interaction and coarse location (Google works out the region from the internet address), for analytics and not linked to a person; crash data and other diagnostics, linked, because a crash carries the ID of the last tap and an order carries it too. No tracking.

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
| Photo looks: tries, daily cap and refusals counted on the server, one over is refused | Pass, tested, also two calls at once |
| Photo looks: someone else's picture | Pass, tested: 404. The file itself is closed by the rules |
| Photo looks: nothing is sent without a yes to the current text; photo not stored; no location in it | Pass, tested |
| Photo looks: a check that fails or answers in part stops the picture | Pass, tested |
| Photo looks: nothing is made for someone who hasn't said they are 18, once the menu asks | Pass, tested |
| Photo looks: photos with kids refused while any safeguard is missing; with all of them, only the looks for kids | Pass, tested with stand-ins, not with the real checkers |
| Photo looks: tried with the real AI company | **Not checked**, needs a key |
| Photo looks: a spending limit at the AI company | **Not checked**, needs its console |
| App Attest is on for the app ID | **Not checked**, needs Apple's developer site |
