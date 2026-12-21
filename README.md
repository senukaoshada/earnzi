# EarnZI — Earn Easy with Earnzi

Sri Lanka's Part-Time Shift & Quick-Gig Platform (Built for University Students, Job Seekers & Local Employers).

## Live Cloud Resources (`senukaoshada777@gmail.com`)
- **Supabase Project (Singapore):** `https://tfkxpwebcsdmwairlqzr.supabase.co`
- **Cloudflare R2 Public Bucket (`earnzi-public`):** `https://pub-10ecd25331a74f4985eb3e269be668c1.r2.dev`
- **Cloudflare R2 Private Bucket (`earnzi-private`):** Private (Stores NIC Front/Back, Uni ID, BR permanently — Admin-only access)
- **Cloudflare R2 Storage Worker:** `https://earnzi-r2-worker.senukaoshada777.workers.dev`

## Project Structure
- `flutter_app/` — Flutter Mobile & Web App (Worker + Employer dashboards matching EarnZI mockups)
- `supabase/` — `schema.sql` (tables, triggers, RLS) and `seed_demo.sql` (Admin promotion & sample shifts)
- `cloudflare-worker/` — Authenticated R2 public & private storage Worker
- `admin-panel/` — Single-file Admin Web Dashboard (NIC review, Shift moderation, APK update control)
- `landing-site/` — EarnZI Android APK Download & iPhone Web App landing site
- `.github/workflows/` — Cloud Android `.apk` / `.aab` & Web bundle auto-builders

## Automatic Android APK Build
Every push to `main` automatically runs **Build EarnZI Android APK & AAB** in GitHub Actions and publishes `EarnZI.apk` under **Actions -> Artifacts** and **Releases -> latest-apk**!
