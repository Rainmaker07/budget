# iCloud sync: one-time setup

Needs the paid Apple Developer account.

1. **Container.** developer.apple.com ▸ Certificates, Identifiers & Profiles ▸
   Identifiers ▸ **+** ▸ iCloud Containers ▸ identifier `iCloud.app.tide.Tide.v2`.
2. **App ID.** Open the `app.tide.Tide` identifier ▸ tick **iCloud** (use
   CloudKit) and **Push Notifications** ▸ assign the container ▸ Save.
3. **Xcode.** Tide **and TideMac** targets ▸ Signing & Capabilities: pick your team. The
   iCloud (CloudKit) and Push capabilities come from `Config/Tide.entitlements`.
4. **Create the record types** (once per new container or schema version).
   A Debug build from Xcode makes them in CloudKit's *Development*
   environment when sync is on. Do this with a throwaway budget, never your
   real data: Start a new budget, Settings ▸ Data & iCloud ▸ iCloud sync ▸
   on, quit, reopen, wait two minutes; no "Creating the iCloud tables failed".
5. **Deploy** (icloud.developer.apple.com ▸ the container ▸ Deploy Schema
   Changes to Production). TestFlight builds use Production. Check in
   Production ▸ Record Types ▸ `CD_LedgerEntry` that the amounts are
   encrypted. A field can never change to encrypted later.
6. Turn sync off, quit, and delete the throwaway data
   (`~/Library/Containers/app.tide.Tide` in Finder).
7. **Your data:** install from TestFlight on the device that has it, restore a
   full backup, then turn sync on and wait for "Last synced".
8. **Second device:** install from TestFlight, sign in to the same iCloud
   (with iCloud Keychain on), and choose "My budget is in iCloud".

If two devices are both offline when a bill is due, each adds it; Tides lists
the pair in Settings ▸ Check my data.

Every new schema version (a new field or table) needs steps 4 and 5 again.
Version 23 (0.9.0) only added a local index, so it needs neither.

**"Failed to modify some records" in a TestFlight build** means the schema
isn't in Production yet (steps 4 and 5). Settings now shows the reason of the first
failed record.

## Sharing with your partner

- Your partner needs Tides (same TestFlight build or newer), signed in to their
  own iCloud, with no data of their own yet.
- You: Settings ▸ iCloud sync ▸ Invite your partner… (sync must be on and
  Tides restarted since turning it on). Send the link.
- Partner: open the link; Tides asks to restart; after that the shared budget
  opens. New data they add goes into the shared budget.
- The sharing records live in your private iCloud zone; the CloudKit schema
  needs deploying to Production as for sync (steps 4 and 5).
