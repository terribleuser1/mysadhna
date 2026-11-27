# Web publishing

The production workflow is `.github/workflows/deploy.yml`. It runs on pushes to `main`, builds Flutter Web, copies `vercel.json` and the signed Android download into `build/web`, verifies the target Vercel project is `my-sadhna`, and deploys to Vercel.

## One-time repository settings

1. In Firebase Console for project `my-sadhna1`, open **Project settings → Cloud Messaging → Web Push certificates** and copy the public key.
2. In the GitHub repository, open **Settings → Secrets and variables → Actions → Variables** and add `FIREBASE_VAPID_KEY` with that public key. The workflow rejects empty, placeholder, and malformed values.
3. In **Settings → Secrets and variables → Actions → Secrets**, configure `VERCEL_TOKEN`, `VERCEL_ORG_ID`, and `VERCEL_PROJECT_ID`. The IDs must point to the existing Vercel project `my-sadhna` (`mysadhna.vercel.app`), not the separate `web` project created by the manual CLI attempt. The workflow verifies `project.name == "my-sadhna"` before deploying.
4. Keep the current signed APK at `web/downloads/my_sadhna.apk`; the workflow copies it into `build/web/downloads/my_sadhna.apk`. Obsolete APKs (`web/MySadhna.apk`, `web/app-release.apk`) are removed from the published repository (backups preserved locally in `.backups/obsolete_apks/`).

After the settings are in place, publish reviewed source changes to `main`; GitHub Actions performs the build and Vercel deployment. Do not put the Vercel token in source control or chat. The VAPID value is a public key, but keep it in the GitHub Actions variable so the build uses one known configuration.

`vercel.json` disables Vercel's direct Git deployment (`"git": { "deploymentEnabled": false }`) so `.github/workflows/deploy.yml` is the single automatic production deployment path, avoiding duplicate builds.
