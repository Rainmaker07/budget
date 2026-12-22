# iCloud sync: one-time setup

Needs the paid Apple Developer account.

1. **Container.** developer.apple.com ▸ Certificates, Identifiers & Profiles ▸
   Identifiers ▸ **+** ▸ iCloud Containers ▸ identifier `iCloud.app.tide.Tide`.
2. **App ID.** Open the `app.tide.Tide` identifier ▸ tick **iCloud** (use
   CloudKit) and **Push Notifications** ▸ assign the container ▸ Save.
3. **Xcode.** Tide **and TideMac** targets ▸ Signing & Capabilities: pick your team. The
   iCloud (CloudKit) and Push capabilities come from `Config/Tide.entitlements`.
4. **First run from Xcode** (a Debug build, signed in to iCloud): Settings ▸
   iCloud sync ▸ turn on, close and open Tides. A Debug build creates every
   record type in CloudKit's *Development* environment by itself (once per
   schema version); give it a minute, then check the CloudKit Dashboard ▸
   Development ▸ Schema ▸ Record Types for the `CD_…` types.
5. **Before TestFlight / App Store:** CloudKit Dashboard
   (icloud.developer.apple.com) ▸ the container ▸ **Deploy Schema Changes to
   Production**. TestFlight and App Store builds use the Production
   environment, which stays empty until you deploy.
6. **Your data is on the Mac:** turn sync on first on the Mac (Settings ▸ iCloud sync, then quit and reopen Tides). Wait until Settings shows a "Last synced" time.
7. **Second device:** install Tides fresh, sign in to the same iCloud, turn
   sync on before adding anything. Tides waits up to 10 seconds on its first
   start for the budget to arrive.

If two devices are both offline when a bill is due, each adds it; Tides lists
the pair in Settings ▸ Check my data.

Every new schema version (a new field or table) needs steps 4 and 5 again.
Version 23 (0.9.0) only added a local index, so it needs neither.

**"Failed to modify some records" in a TestFlight build** means the schema
isn't in Production yet (step 5). Settings now shows the reason of the first
failed record.

## Sharing with your partner

- Your partner needs Tides (same TestFlight build or newer), signed in to their
  own iCloud, with no data of their own yet.
- You: Settings ▸ iCloud sync ▸ Invite your partner… (sync must be on and
  Tides restarted since turning it on). Send the link.
- Partner: open the link; Tides asks to restart; after that the shared budget
  opens. New data they add goes into the shared budget.
- The sharing records live in your private iCloud zone; the CloudKit schema
  needs deploying to Production as for sync (step 5).
