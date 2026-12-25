# Homestretch

Deliveries for small shops with their own drivers: the driver's whole round becomes one straight street, and no order counts as delivered without a photo of the door.

[![The film: a tangled round is pulled into one straight street](docs/preview.webp)](docs/homestretch.mp4)

*Tap it for the whole film, 30 seconds with sound.*

**[Try the demo in the browser](https://homestretch-street.vercel.app).** An invented shop, no sign-up.

![Homestretch: every delivery on one straight street](docs/cover.png)

## At a glance

| | |
| --- | --- |
| **For** | A shop with one to a handful of its own drivers |
| **The problem** | Customers ring to ask where the order is, drivers juggle a map and a pile of notes, and nobody can prove what was left at which door |
| **Runs on** | Android, and the web from the same code |
| **Built with** | Flutter and Dart, Supabase (Postgres), OpenStreetMap data |
| **Tested** | Rules, screens, a real Postgres with people racing each other, the main path in Chrome and on an Android 14 emulator |

## What is in it

- **The driver** sets off, and the winding route on the map uncurls into one street. The next turn, the door number, the note and the cash are painted on the road ahead. A photo closes the door and is laid on the road there.
- **The shop** puts orders on the shelf, hands them to a driver, sees the vans move, and sees each photo with its time and how far from the door it was taken.
- **The customer** opens a link: how many doors before theirs, the van on the map, and in the end the photo. Until they are next, the van is only shown roughly, so nobody can read the neighbours' doors from it.
- **No signal?** The driver carries on. Each delivery is written to the phone, read back, and only then called saved. It is sent when the signal returns, and sending it twice changes nothing.
- **A demo that drives itself.** One tap opens an invented shop in the real town of Kinsale, with all three views. It needs no sign-up, no GPS and no connection.

## Run it

You need Flutter 3.44.2 or newer.

```sh
flutter pub get
flutter run              # an Android phone or emulator
flutter run -d chrome --no-web-resources-cdn    # the web
```

Without keys the app holds the demo only.

### The real side

This needs Docker and the Supabase command line tool.

```sh
npx supabase start       # a Supabase on this computer; prints its address and its publishable key
flutter run -d chrome --no-web-resources-cdn --dart-define=SUPABASE_URL=http://127.0.0.1:55441 --dart-define=SUPABASE_KEY=<the publishable key>
```

An Android emulator reaches this computer at `http://10.0.2.2:55441`. With `--dart-define=PAGE_URL=<where the web version is>` the shop can copy a link for each customer.

Open a shop on one device, make a code under "Drivers and codes", and type it on another one.

The map is a file, `assets/map/town.json`. `tool/make_map.dart` makes one for another town; the demo's shop and doors stay in Kinsale.

## The database

One migration in `supabase/migrations`. No table can be read or written directly; the app calls functions that check who is asking. The important rules are held by keys and constraints, so a mistake in the app cannot get around them:

- An order can only be "delivered" if a row with its photo exists. That is a foreign key.
- An order, its photo and its place are deleted 90 days after it is done, the next time any shop looks at its day.
- An order can lie in one van only, and its cash can be taken once. Those are primary keys.
- Every act carries an id made on the phone. An act that was accepted is never done twice: sent again, it gets the same answer.

## Tests

```sh
dart run tool/check.dart                    # format, analyze, guard, unit and widget tests, web build
dart run tool/check.dart database           # the migration and the rules on an empty Postgres (Docker)
dart run tool/check.dart browser            # the main path in Chrome (chromedriver)
flutter test integration_test -d <device>   # the main path on Android
```

The demo keeps its rules in Dart and the real side keeps them in SQL, so one list of cases runs against both. `test/server` runs against a Supabase of your own; it takes `SUPABASE_URL` and `SUPABASE_KEY` from the environment, and is skipped without them, on GitHub too.

`film/shoot.dart` films the real app frame by frame, out of a widget test.

## Good to know

- **No iPhone version was built or tested.** Flutter could make one; this project never tried.
- Android was tested on an emulator, not on a real phone on a real round.
- The driver's app sends the van's place only while it is open on the screen. With another app in front or the screen off, the shop sees the last place, and saved deliveries may wait until the app is open again.
- The shop, the people and the orders are invented. The streets are real, and the demo shows no house numbers. Demo photos are drawings.
- Nothing deletes a whole shop, or the names of its drivers. That would have to come before a real shop used it.
- The web version brings its own fonts. For letters they do not have, such as Arabic, Flutter fetches a font from Google.
- The map covers one town per file, and routes are worked out from OpenStreetMap streets. There is no live traffic.
- The shop's first code is the key to the shop. Write it down: there is no e-mail to get it back. Whoever uses it puts the shop's other phones out; the drivers stay.
- If Android closes the app while the camera is open, the photo has to be taken again. The app does not guess which door a found photo belongs to.
- The time of a photo comes from the phone, because it may be taken without a signal. A clock that is wrong is put right when the photo is sent, but not if somebody changes the clock in between.
- A customer's link opens the web version, also when the app is installed.
- The APK is signed with a debug key, so it is for trying out and not for a store.
- On a desktop computer the street moves at well over 60 frames a second. With the processor slowed four times, straightening the round ran at about 40.
- The real side was run on a local Supabase only. What is online is the demo: it has no server behind it, and forgets everything when the page is closed.

The code is under the [MIT licence](LICENSE): use it as you like and keep the copyright line. The map file and the typeface keep their own licences.

Map data © [OpenStreetMap contributors](https://www.openstreetmap.org/copyright), under the [Open Database Licence](https://opendatacommons.org/licenses/odbl/1-0/). The typeface is [Overpass](assets/fonts/OFL.txt), under the SIL Open Font Licence.
