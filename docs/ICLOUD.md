# iCloud sync: one-time setup

Needs the paid Apple Developer account.

1. **Container.** developer.apple.com ▸ Certificates, Identifiers & Profiles ▸
   Identifiers ▸ **+** ▸ iCloud Containers ▸ identifier `iCloud.app.tide.Tide`.
2. **App ID.** Open the `app.tide.Tide` identifier ▸ tick **iCloud** (use
   CloudKit) and **Push Notifications** ▸ assign the container ▸ Save.
3. **Xcode.** Tide **and TideMac** targets ▸ Signing & Capabilities: pick your team. The
   iCloud (CloudKit) and Push capabilities come from `Config/Tide.entitlements`.
4. **First run from Xcode** (a Debug build on your iPhone, signed in to iCloud):
   Settings ▸ iCloud sync ▸ turn on, close and open Tide. The first export
   creates the record types in CloudKit's *Development* environment.
5. **Before TestFlight / App Store:** CloudKit Dashboard
   (icloud.developer.apple.com) ▸ the container ▸ **Deploy Schema Changes to
   Production**. TestFlight and App Store builds use the Production
   environment, which stays empty until you deploy.
6. **Your data is on the Mac:** turn sync on first on the Mac (Settings ▸ iCloud sync, then quit and reopen Tide). Wait until Settings shows a "Last synced" time.
7. **Second device:** install Tide fresh, sign in to the same iCloud, turn
   sync on before adding anything. Tide waits up to 10 seconds on its first
   start for the budget to arrive.

Every new schema version (a new field or table) needs step 5 again.

## Sharing with your partner

- Your partner needs Tide (same TestFlight build or newer), signed in to their
  own iCloud, with no data of their own yet.
- You: Settings ▸ iCloud sync ▸ Invite your partner… (sync must be on and
  Tide restarted since turning it on). Send the link.
- Partner: open the link; Tide asks to restart; after that the shared budget
  opens. New data they add goes into the shared budget.
- The sharing records live in your private iCloud zone; the CloudKit schema
  needs deploying to Production as for sync (step 5).
