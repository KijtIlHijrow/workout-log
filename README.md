# Workout Log

Keith's gym log. Live at https://kijtilhijrow.github.io/workout-log/

Data: Supabase project `workout-log` (ref cnetfzepibbdrmnwdqmy), table `sessions`.
Deploy: `py -3 deploy.py "message"` stamps a version; open pages reload by themselves.

Read the log (PC): `py -3 read-log.py [--since YYYY-MM-DD]` (service key in ~/.secrets/workout-log.env, never in the repo).
Only one account can exist (trigger `only_one_user` on auth.users).

Phone: Keith uses the app in Safari on an iPhone. The number keyboard has no Enter key, and its tick ("Done") only takes focus off the box. `test-ui.py` runs in Chrome, so for any keyboard change, check how iPhone Safari behaves too (caught 14 Dec 2026: an Enter-key fix did nothing on the iPhone).

iPhone app (`ios/`, 19 Dec 2026): SwiftUI app around the live site. Its rest bar starts a 2:00 AlarmKit timer through the `rest` message handler. Push to `ios/**` and GitHub Actions builds an unsigned IPA on release `app`. SideStore installs it with a free Apple ID. Web changes need no new build. Since 20 Dec 2026 the app is "My Apps": a main page of tiles (Workouts, Drafts, Sell My Stuff; list in `ios/App/MyApps.swift`), same bundle id, so SideStore updates it in place.
