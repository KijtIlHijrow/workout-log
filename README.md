# Workout Log

Keith's gym log. Live at https://kijtilhijrow.github.io/workout-log/

Data: Supabase project `workout-log` (ref cnetfzepibbdrmnwdqmy), table `sessions`.
Deploy: `py -3 deploy.py "message"` stamps a version; open pages reload by themselves.

Read the log (PC): `py -3 read-log.py [--since YYYY-MM-DD]` (service key in ~/.secrets/workout-log.env, never in the repo).
Only one account can exist (trigger `only_one_user` on auth.users).

Phone: Keith uses the app in Safari on an iPhone. The number keyboard has no Enter key, and its tick ("Done") only takes focus off the box. `test-ui.py` runs in Chrome, so for any keyboard change, check how iPhone Safari behaves too (caught 14 Dec 2026: an Enter-key fix did nothing on the iPhone).

iPhone app (`ios/`, 19 Dec 2026): SwiftUI app around the live site. Its rest bar starts a 2:00 AlarmKit timer through the `rest` message handler. Push to `ios/**` and GitHub Actions builds an unsigned IPA on release `app`. SideStore installs it with a free Apple ID. Web changes need no new build. Since 20 Dec 2026 the app is "My Apps": a main page of tiles (Workouts, Doses, Questions, Drafts, Sell My Stuff, Shortcuts; list in `ios/App/MyApps.swift`), same bundle id, so SideStore updates it in place.

Doses (`doses/`, 23 Dec 2026): a second page on the same site and sign-in, for what Keith takes, when, how much and in which site. Table `doses` (own rows only, no access without a sign-in). This repo is public: never put item names in the code, tests or commits, as they are data (row `items`). Read it with `py -3 read-doses.py`. Test with `py -3 test-doses.py <screenshot folder>`. `deploy.py` stamps every page. Signing out in Workouts signs out Doses too.

Questions (`questions/`, 24 Dec 2026): question pages for a viewing or a call, on the same site and sign-in. Table `questions`: a `p-` row is a page (only `questions.py` writes it), an `a-` row is Keith's answers (only the phone writes it). This repo is public: page text is data, never put it in the code, tests or commits. Put a page on the phone with `py -3 questions.py push <page.html>`, where the page is one made from the Page Templates `meeting-checklist.html`. Read the answers with `py -3 questions.py read`. Test with `py -3 test-questions.py <screenshot folder>`. My Apps keeps a copy of this page (`keepsCopy` in `MyApps.swift`), so it also opens with no signal; the page then shows what the phone has and sends new answers later.

Live location (`live/` and `ios/App/LiveShare.swift`, 23 Dec 2026): a shortcut opens `myapps://live?key=..&to=..&minutes=40`. My Apps makes a secret link, sends the position every 5 s for that time (also with the phone locked) and opens that person's WhatsApp chat with the link typed in. `live/` shows the dot. The server (`live-share` function and tables, same Supabase project) and the shortcut builder are in the iPhone Shortcuts project. The key and phone numbers are only in the built shortcuts: never put them in this repo. Test with `py -3 test-live.py <screenshot folder>`.
