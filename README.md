# Workout Log

Keith's gym log. Live at https://kijtilhijrow.github.io/workout-log/

Data: Supabase project `workout-log` (ref cnetfzepibbdrmnwdqmy), table `sessions`.
Deploy: `py -3 deploy.py "message"` stamps a version; open pages reload by themselves.

Read the log (PC): `py -3 read-log.py [--since YYYY-MM-DD]` (service key in ~/.secrets/workout-log.env, never in the repo).
Only one account can exist (trigger `only_one_user` on auth.users).
