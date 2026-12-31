# Changelog

All notable changes to Tides. Versions follow `MAJOR.MINOR.PATCH`; the
version is shown in the app (Settings → About, and at the bottom of Home).

## 0.20.0 — Numbers that add up, looks and speed

### Fixed: totals and balances
- Money taken out of a savings goal lowers what's saved, also in recaps and reports.
- A closed account or a sold asset stays in past net worth.
- "Set balance" changes today's balance only, not earlier months.
- Trading 212 stock splits are applied.
- A deposit or withdrawal that your bank and Trading 212 both list is asked about, not counted twice.
- Older foreign transactions wait for that day's ECB rate; without one you're asked. Nothing is counted 1:1 on import.
- A changed reimbursement or refund is settled again; a changed purchase gets its RevPoints again (hand-set ones stay).
- Debt payments carry one month of interest a month; CSV imports are split too.
- A balance includes what's dated later today, as budgets do.

### Fixed: reports and budgets
- The yearly recap compares budgets over the months that had one, with what rolled over.
- A month or year that isn't over is compared with the same part before; best, worst and average leave it out.
- Averages and tips leave out the time before your first transaction.
- "This year" follows a custom month start.
- Budget alerts also come while another month is on screen.
- Deleting or merging a category moves its recurring items, subscriptions, goals, accounts and rules (merging: budgets too).

### Changed: looks and speed
- Charts no longer dip below zero or show an empty extra month; "%" stays with its number.
- Red bulk Delete button, no grey band behind scrolling rows, currency on the side your region writes it.
- One colour for higher spending; no more contradicting tips; the Mac has one Settings window.
- With iCloud on, saved month totals are reused when nothing changed.

## 0.11.1 — Safer data, Mac fixes

### Fixed
- **Shared budget:** on a partner's device, a backup can only be merged. Replace would have deleted the budget for both of you.
- **Restoring over a shared budget** now says that your partner loses it too.
- **Deleting many transactions** or turning on iCloud sync stops if the backup can't be saved. "Back up now" says so too.
- **Backups:** the copies made before big changes no longer push out the weekly ones.
- **Merging a backup** on a partner's device goes into the shared budget.
- **Mac Activity:** totals leave out what others paid; new filters for Paid by others and each person (in "More"); printing names every filter.
- **Mac:** ⌘] reaches future months; quitting from the menu bar saves to the sync folder.

## 0.11.0 — Settings, redesigned

### Changed
- **Settings** is grouped by topic: Budget, Adding transactions, Alerts, Privacy & security, Appearance and Data. Each row has its own icon and shows what it's set to.
- **iPhone:** one scrolling list, with a card at the top for who the budget is for and whether it syncs.
- **Mac:** the topics in a sidebar, with aligned cards beside it.
- Settings pages share one look: a title with a short line, and longer explanations behind ⓘ.

## 0.10.2 — Your budget arrives from iCloud

### Fixed
- A new device could show the welcome screen although your budget was in iCloud: the (empty) download of budgets shared with you could finish first and was taken as the answer. Only your own budget's download decides now.
- If the budget arrives while the welcome screen is up, it opens by itself.
- The welcome screen shows iCloud errors instead of hiding them.

## 0.10.1 — Mac on TestFlight, a fresh iCloud container

### Changed
- **Mac through TestFlight**, in the same App Store entry as the iPhone app. The Mac app now has the iPhone app's identifier and runs in Apple's sandbox, so it keeps its data in its own private folder and **starts empty**: restore a full backup. Choose the sync folder again and re-enter keys under Connections.
- **New iCloud container** (`iCloud.app.tide.Tide.v2`). The old one was set up before fields were encrypted, and iCloud can't change them. Syncing an old budget against it could blank amounts and places. Turn sync on only after restoring a backup; see docs/ICLOUD.md.
- Mac: "Check for updates" is gone; TestFlight does that.

## 0.10.0 — Widgets, welcome, recaps

### New
- **Widgets (iPhone):** "Safe to spend" for the Home Screen and Lock Screen, with a button to add a transaction, and "Upcoming bills". They only get finished figures, never your data. Settings → Privacy → **Amounts in widgets** hides the numbers (off from the start if Tides is locked with Face ID).
- **Welcome setup:** a new device asks what you want: start a new budget (names, currency, accounts with today's balances, first budgets, inviting your partner), open the one in iCloud, join your partner's, or restore a backup.
- **Who changed what:** in a budget shared through iCloud, see who added or changed transactions, budgets, accounts, goals, recurring items, categories and subscriptions in the last 30 days (Settings → Data & iCloud, or Activity → ⋯). Home tells you what your partner did since you last looked, and a transaction's page names who added it and who changed it last.
- **Monthly and yearly recap:** the month or year in plain words: what you kept, how it compares, where the money went, which budgets held. In Reports, on Home in the first days of a month, and as a notification you can switch off. Written on your device by fixed rules.
- **Add again:** purchases you make often, one tap away when adding a transaction.
- Settings → Adding transactions → **Open the number pad straight away** (iPhone).
- **Activity (iPhone):** swipe right on a transaction to duplicate it or change its category.

### Changed
- **+ on every tab (iPhone)**, top left as on Home. In Wealth, adding an account now says "New account".
- **Settings** is six groups with a search instead of one long list.
- **Plan** leads with the same "Safe to spend" as Home, after upcoming bills. The status next to it has its own colour and a "Slightly ahead" and "Short for bills" step.
- Spending more than last month is shown in amber instead of the calm teal.
- **Transaction rows** show time and category; the badge says who paid. Account, pocket and country are on the transaction's page.
- The tip about recurring bills no longer suggests cancelling your rent.
- **Reduce Motion and Reduce Transparency** are respected.

### Fixed
- **Starting:** if your data can't be opened, Tides says so and offers to try again, restore a backup or download it from iCloud, instead of showing an empty budget. A new budget is only made when you ask for one. Damaged files are kept, never deleted.
- **Locked iPhone:** when iCloud wakes Tides in the background before the first unlock, it waits.
- **Recurring items added twice** by two devices are pointed out on Home; you choose which one stays.
- **Notifications** appear while Tides is open, and only count as sent when they were. Tapping one opens what it's about.
- **Old amounts in other currencies** use the exchange rate of their day (the ECB's full history, not only the last 90 days), so past net worth can change a little.
- **Spotlight** opens the transaction or account itself.
- Plan's "today" label is no longer cut off.
- Reading errors are reported instead of showing up as missing data.

### Faster
- **Plan** builds its cards as you scroll and looks categories and recurring items up once.

## 0.9.3 — Cleaned up

Every part of the code was read again for bugs and slow spots. No change to
how your data is stored.

### Fixed
- **Recurring items that have ended** no longer add their transactions again each time the app opens.
- **Net worth ▸ Fill in missing values:** a debt's month-end balance is kept as money owed; it was saved as money you have.
- **Recurring debt payments** are split into interest and repayment, as they are when added by hand.
- **Undo:** pressing ⌘Z and then the Undo bar no longer brings a transaction back twice. Deleting a refund opens the expenses it paid back, and undoing settles them again.
- **Merging places** keeps recurring items, subscriptions and RevPoints rates.
- **RevPoints:** amounts over 1,000 read back correctly, unreadable text no longer sets 0, and a place can't end up with two rates for the same person.
- **Currency exchanges** open their own editor everywhere, also when duplicated.
- **App left open overnight:** a new day or month is noticed at midnight, and what's due is added.
- **Budget alerts** count money carried over, bill reminders work with the other alerts off, and hidden transactions stay out of alerts and Spotlight.
- **Trading 212 import:** trades without an ISIN are matched by symbol.
- Editing an overpaid credit card keeps its opening balance.
- "Make it a pocket" stops if the backup before it can't be saved.
- Search understands "über", "für" and "März".
- **Mac:** messages no longer appear twice, "Open Tides" in the menu bar opens a window when none is left, two windows no longer share old figures, search works like on the iPhone (accents, amounts, accounts), and copies of receipts made for Quick Look are removed.

### Faster
- Amounts, months, exchange rates and long-running recurring items take less work to show.
- Lists of places, category pages, the trip map, account pages, trades and cash movements only work out what's needed.
- Search in Activity remembers each transaction's text while you type.

## 0.9.2

- **iPhone:** the name under the icon is "Tide" again, because Apple doesn't allow "Tides" there (the name is taken). The app itself, the Mac app, reports and export files still say Tides.

## 0.9.1

- **New name: Tides.** Shown under the icon, on the Mac, and throughout the app, reports and new export file names. Your data carries over: the internal identifiers, the iCloud container, the database and the sync folder file names are unchanged, and older backups still open.
- **New main icon, Moonset.** The same glass style as before, with the moon now setting behind the waves instead of sitting in front of them, plus dark and tinted versions. The other icon choices are unchanged.
- **Mac:** the built app is now `Tides.app`. It keeps reading the same data folder as before. If an old `Tide.app` is still around, you can delete the app itself; your data stays.

## 0.9.0 — Faster

### Changed
- Weekly backups and the sync folder are written in the background, and not
  at all when nothing changed.
- Importing large files is much faster, and the preview no longer works
  everything out again on each tap.
- Activity waits a moment while you type a search, and a hidden tab doesn't
  rebuild its list.
- Dragging across the comparison chart is smooth.
- Reports, investments and the Wealth tab remember what they worked out until
  something changes.
- Net worth ▸ All shows one bar per quarter beyond 3 years, and per year
  beyond 10.
- Logos are read and decoded without stalling lists.
- On the Mac, switching between windows no longer recalculates everything.
- The search index and bill reminders only update what changed.
- Transactions are indexed by date (a new data version; your data is
  upgraded in place on first start).

## 0.8.9 — Privacy and other fixes

### Fixed
- The lock screen covers sheets and, on the Mac, every window including
  Settings.
- On the Mac, the month, income and reimbursement cards open Activity with
  their filter.
- No false "Reinstall from Xcode" date on TestFlight or Mac builds.
- Logos are looked up again after being offline.
- Deleting a place or holding while logos or prices load no longer risks a
  crash.
- Notifications beyond three arrive later instead of being dropped, and old
  budget warnings no longer repeat.
- Dates on the comparison chart are right after the clock change.
- Old price settings are cleaned up.
- The Undo bar always undoes the deletion it shows.

## 0.8.8 — iCloud sync and sharing

### Fixed
- Upgrading the database now happens in the same file, so iCloud keeps its
  bookkeeping and doesn't upload everything again. The shared budget is
  upgraded too.
- A new device waits for the first download before adding starter categories,
  places or recurring items, and no longer freezes while it looks for your
  budget.
- Recurring items wait for other devices' changes before adding a bill.
- Month totals and balances refresh when changes arrive.
- A failing upload stays visible until an upload succeeds.
- A share invitation opens Tide even when it was closed.
- Your partner's other devices find the shared budget.
- The sync folder only writes when something changed, and keeps asking about
  another device's file until you answer.

## 0.8.7 — Keeping your data safe

### New
- **Check my data** (Settings) lists values older versions may have saved
  wrongly, and possible duplicates. Nothing changes until you choose it; a
  backup is saved before the first change.
- Un-pausing a recurring item asks whether to add the missed ones.

### Fixed
- Opening and saving a form no longer drops a minus sign or moves a decimal
  point (account balances, share prices). Month-end fill-in handles debts.
- Backups include tags. A restore that fails leaves your data unchanged, and
  merging doesn't double budgets or month-end balances.
- Editing a transfer keeps its destination; editing an account no longer makes
  it someone's default.
- Foreign amounts are converted with the exchange rate, or you're asked for
  one (CSV import, exchanges, trades in another currency).
- Tide's own CSV export imports back with types, accounts and currencies.
- Trading 212 quantities and prices keep three and more decimals; "01.02.26"
  is 2026; identical Revolut rows are two transactions.
- Every possible duplicate in an import can be answered, and Trading 212 rows
  imported before are only left out once you confirm it.
- Merging accounts keeps month-end totals.
- Editing a recurring item doesn't bring back skipped dates; recurring
  transfers go where the last one went.
- Changing a transaction's account or type clears pockets and split parts
  that no longer fit.
- A failed save is now reported.

## 0.8.6 — Creating the iCloud tables, fixed

### Fixed
- Creating the iCloud tables (Debug builds) now runs in its own throwaway
  container instead of the live one, which made it fail with "A Core Data
  error occurred". A failure is shown separately in Settings with every
  detail, and no longer claims iCloud didn't start.

## 0.8.5 — iCloud errors say why

### Changed
- **iCloud errors show the reason.** "Failed to modify some records" now
  also names why the first record failed (for example, that the table isn't in
  the Production schema yet).
- **Debug builds create the iCloud tables themselves** (once per schema
  version) in CloudKit's Development environment, so the schema can be
  deployed to Production before a TestFlight build syncs (docs/ICLOUD.md).
- The TestFlight workflow builds with the runner's newest Xcode when 27 isn't
  available (lowering the minimum iOS for that upload only).

## 0.8.4 — Share with your partner

### Added
- **Invite your partner.** Settings ▸ iCloud sync ▸ "Invite your partner…"
  opens Apple's sharing sheet (Messages, AirDrop, a link). When your partner
  opens the link on a device with Tide, they join your budget with full read
  and write and you both see changes live, with the same iCloud encryption.
  The sheet also shows who has access and lets you stop sharing; your partner
  can leave through "Manage sharing".
- A device that joins keeps the shared budget in its own second store and
  opens it first after Tide is started again. If sync was off there, Tide
  keeps the invitation, turns sync on and accepts it at the next start. Your
  partner's device should be fresh (no Tide data of its own); nothing is merged
  or deleted automatically.

### Not yet
- Choosing "who paid" from the iCloud identity and a who-owes-whom balance
  (0.8.5). Untested here: sharing needs two iCloud accounts.

## 0.8.3 — Encrypted fields (schema v22)

### Changed
- **End-to-end encrypted in iCloud.** Every amount and the free-text fields
  that say who, where or what (names, payees, notes, card and loyalty
  numbers, institutions, rule texts) are marked as CloudKit encrypted fields,
  so Apple can't read them; they use the keys in your iCloud Keychain. Dates,
  flags and types stay readable so iCloud can order and sync the records.
  Nothing changes on the device. (Schema v22; the older versions are kept.)
- **Not encrypted yet:** photos (receipts, logos), because encrypted photo
  assets can't be verified here and a failed export would stop syncing.
- **Do this before the first sync:** a field can't change to encrypted after
  its records are already in iCloud, so turn iCloud sync on only with this
  version or newer. Deploy the CloudKit schema to Production again
  (docs/ICLOUD.md) before TestFlight.

## 0.8.2 — Team set in the project

### Changed
- The Apple Developer team (`KYBXFYJGQS`) is now set in the project for the
  app, the Mac app, the Control Center extension and the tests, so a fresh
  download signs without choosing the team again. CI still builds unsigned.

## 0.8.1 — iCloud sync on the Mac

### Added
- **iCloud sync on the Mac**, the same Settings ▸ iCloud sync switch, so the
  device that holds your data can be the one that starts it. The Mac app
  registers for iCloud's change notifications when sync is on.

### Changed
- **The Mac app is now signed with your Apple Developer team** (identity
  "Apple Development", entitlements in `Config/TideMac.entitlements`) instead
  of ad hoc, because iCloud needs it. In Xcode select your team for the
  TideMac target (Signing & Capabilities) before building; without a team the
  Mac build stops with a signing error. The app stays unsandboxed.
- Untested here, like the iPhone part: see docs/ICLOUD.md for the setup,
  and turn sync on first on the Mac (it uploads your existing data), then
  install Tide fresh on the iPhone and turn it on there before adding anything.

## 0.8.0 — iCloud sync (iPhone)

### Added
- **iCloud sync.** Settings ▸ iCloud sync: keeps your budget, accounts,
  transactions and settings the same on your own devices through your private
  iCloud database (Core Data's CloudKit mirroring, container
  `iCloud.app.tide.Tide`). Off by default; it applies the next time Tide
  starts. Turning it on saves a backup first. A fresh device with sync on
  looks for your budget in iCloud for up to 10 seconds before it starts an
  empty one, so you don't end up with two. If two budgets do exist, Settings
  says so and nothing is merged or deleted without you. If iCloud can't start
  (a build without the iCloud capability), Tide opens your data without it
  and shows why.
- The app now carries the iCloud and push entitlements
  (`Config/Tide.entitlements`) and the remote-notification background mode,
  which iCloud needs to tell your devices about changes.

### Not yet
- **The Mac** follows once its signing is set up for iCloud (it is signed
  ad hoc today, which cannot carry the iCloud entitlement). Partner sharing,
  "who paid" from iCloud identity and field-level encryption are the next
  0.8.x steps.
- **Untested:** CloudKit needs a real iCloud account and a signed build, so
  none of the syncing itself could be run here; only the switches are tested.
  See docs/ICLOUD.md for the one-time setup (container, schema deploy).

## 0.7.22 — TestFlight from GitHub

### Added
- **TestFlight upload workflow.** GitHub ▸ Actions ▸ TestFlight ▸ Run
  workflow builds the iPhone app, signs it with your Apple Developer account
  (automatic signing through an App Store Connect API key) and uploads it to
  TestFlight. It needs four repository secrets: `ASC_KEY_ID`,
  `ASC_ISSUER_ID`, `ASC_KEY_P8` (the .p8 file's contents) and `TEAM_ID`. The
  build number of an upload is GitHub's run number, so it always goes up. It
  stops with a clear message if the runner has no Xcode 27.
  **Untested:** there is no Apple account here, so the first real run may need
  fixes; send me the error from the Actions log.
- The app declares that it uses no non-exempt encryption
  (`ITSAppUsesNonExemptEncryption` = NO; Tide only uses HTTPS), so TestFlight
  doesn't ask the export-compliance question for every build.

## 0.7.21 — Net worth in detail

### Added
- **Net worth overview.** Wealth ▸ tap the net worth chart: your total
  (every account plus other assets, the same sum as the card) with a
  1 year / 3 years / all chart you can scrub, a stacked chart by account,
  the accounts of any month you pick, and a month-by-month list with the
  change.
- **Month-end balances you enter.** Months where an account has no
  transactions and no balance you gave are flagged ("No data: carried over").
  "Fill in missing values" walks through them (with "Same as before"), and you
  can tap any account in a month to enter or correct its balance, for example
  a closed account whose expenses you don't know but whose balances you do.
  An entered balance is used as it is at that month end (also in the
  net-worth card and account charts); later months start from it plus the
  transactions after it. Removing one can be undone. A closed account has no
  gaps after its last value.

### Changed
- The net worth card on Wealth now opens this overview. Savings & investing
  is still under Reports.

## 0.7.20 — Loyalty cards

### Added
- **Loyalty cards.** Settings ▸ Loyalty cards: keep shop and membership
  cards with a name, the number, a color and a code (QR, Code 128, EAN-13,
  PDF417 or Aztec). Tap a card to show the code full screen on white, with
  the screen at full brightness (and back to normal afterwards), for the
  till. Deleting one can be undone; cards are part of your .tide backups.
  (Schema v21.)
- **Apple Wallet.** Settings ▸ Loyalty cards ▸ Apple Wallet: enter your Pass
  Type ID and Team ID, choose the Pass Type ID certificate (.p12, with its
  password, kept in this device's Keychain) and Apple's WWDR certificate.
  Once set up, a card's full-screen view has "Add to Apple Wallet" (iPhone:
  Wallet's own sheet; Mac: saves a .pkpass that Wallet opens). It needs a
  paid Apple Developer account.
  **Untested:** there is no certificate to try it with, so the signing path
  is covered by unit tests of the file format only (pass.json, manifest, zip
  and the signature structure). If Wallet refuses a pass once you have the
  account, tell me what it says.

## 0.7.19 — Find things

### Added
- **Search by asking.** Type a question into Activity's search ("groceries
  bought in march", "restaurants over 50 euros last year", "rewe under 20
  last month") and Tide reads it with plain rules, offline, no Apple
  Intelligence needed: month names and years, today / yesterday / this or
  last week, month or year, "last 30 days", amounts (over, under, between),
  income or spending words, and your category, place and tag names. What it
  understood shows as chips above the list; tap a chip to ignore that part.
  Words it didn't understand stay a normal text search. iPhone and Mac.
- **Find in system search.** Settings ▸ Find in system search (off by
  default) lets Spotlight find your newest 500 transactions, places and
  accounts; tapping a result opens it in Activity. Switching it off removes
  everything from the index; with Hide amounts on, amounts are left out.

## 0.7.18 — Wealth and planning

### Added
- **Other assets.** Wealth ▸ Other assets: a house, a car, a collection,
  anything you own whose value you update yourself. Each keeps the values you
  gave it (a value on a day you already gave replaces it), counts in your net
  worth now and in its history, and in net-worth goals and "Net worth ahead".
  Deleting one can be undone. (Schema v20.)
- **Savings suggestions.** In Plan ▸ Goals: from what you kept in the last
  months and what your goals with a date need each month, Tide suggests how
  much to set aside (with a 20 % cushion) and for which goal, most pressing
  first. "Plan it" sets this month's budget for the goal's category; "Ignore
  this month" hides it. Tide never moves money.
- **What if? planner.** Reports ▸ What if?: when you could stop working
  (a year of spending divided by 4 %) or reach an amount, with sliders for
  saving more, spending less and the yearly return, a chart against how things
  are now, and how much sooner or later your plan is. An estimate, not advice.

## 0.7.17 — Salary-day months

### Added
- **Budget month starts on day …** (Settings ▸ Budget month, 1 to 28; 1 is
  the calendar month and stays the default). With 25, "November" is
  25 Oct – 24 Nov; with 5, "November" is 5 Nov – 4 Dec: a month is named after
  the calendar month holding most of its days. Home, Plan, Reports, goals,
  recurring items, the calendar report, comparisons and account balances all
  follow it, and changing the day rebuilds every month total. Budgets stay
  with their month's name, so nothing is lost by switching back and forth.
  Nothing is stored differently: your transactions keep their real dates.

## 0.7.16 — Subscriptions and notifications

### Added
- **Price-rise warnings.** Plan ▸ Subscriptions lists every active
  subscription whose latest charge is higher than the one before, with the
  old and new price, since when, and what it costs more a year.
- **"Still using this?"** Every few months (3 by default; every month, 6
  months, year or off in Settings) each active subscription is asked about:
  Yes, Not sure or Cancel it…. Tide only sees charges, so it asks. "Not
  sure" ones are listed with their cost a year. (Schema v19.)
- **Notifications**, each switchable in Settings ▸ Notifications and worked
  out on the device: a category at 85 % of its limit and over it, an unusually
  large charge (3× the usual in its category), a bill due tomorrow, a
  subscription's price going up, and a goal behind a steady pace (once a
  month). Each one is announced once; the first check after updating only
  records what is already true.

## 0.7.15 — Organise

### Added
- **Tags.** Labels that cut across categories ("Holiday 2026", "Tax
  deductible"), several per transaction. Add them in the transaction editor
  (new ones can be made on the spot), manage them in Settings ▸ Tags, see
  every transaction with a tag and what it cost, filter Activity by tag, and
  export one tag as CSV. (Schema v18.)
- **Rules.** Settings ▸ Rules: "place contains rewe → category Groceries",
  optionally also a new place name and a tag. Rules never change anything by
  themselves: matching transactions (old, new and imported) are listed as
  "N suggested changes" and you Apply or Skip each one, or all at once.
  Skipped ones stay skipped. Transfers, split categories and verified
  transactions' places are left alone.

### Changed
- The Plan tile's "of … budgeted · … spent" line now sits under the amount
  at the full width of the tile on one row; only if it truly doesn't fit it
  gets a little smaller, then splits between "budgeted" and "spent".

## 0.7.14 — Safer editing

### Added
- **Undo after deleting.** Deleting a transaction (or several at once), a
  category, a pocket, a place, a goal, a recurring item, a subscription, a
  person, a holding, a trade, a metal item, a reward shop or a redemption
  shows a short "Deleted … Undo" bar. On the Mac ⌘Z (Edit ▸ Undo) and redo
  work too; on iPhone, shake to undo. Everything that went with it
  (splits, a pocket's transfers, a category's budgets) comes back.
- **Duplicate checks on import.** CSV rows with no ID of their own are
  matched on day, amount and place against what you already have, one to
  one (two coffees on a day aren't both taken for the one you entered). A
  row that looks like one you typed in a day earlier or later under the
  bank's name is marked too. Every marked row has an "Import anyway"
  choice, in the CSV preview and in the Revolut/bank preview (row menu).
  Nothing is left out on its own: Import stays off until you have decided
  every marked row (Leave out or Import anyway, or all at once).
- **Hide amounts.** Settings ▸ Hide amounts, View ▸ Hide Amounts (⌃⌘H) on
  the Mac and an eye button in the iPhone top bar show ••• for every figure.
  Chart axis labels and the amount you are typing stay visible; report
  exports are paused while amounts are hidden.

## 0.7.13 — Cash

### Added
- **Add cash from the sidebar and the transaction editor.** Cash accounts
  have their own Cash group in the Mac sidebar and in Wealth. Until you have
  one, the sidebar's Cash group shows Add cash…, and the transaction
  editor's Account and To account menus end with it (for a cash machine
  withdrawal, pick it as To account). It opens the account form ready for
  cash, and the new account is picked for the transaction.
- **Transactions change the balance (cash accounts).** A switch on each cash
  account, on by default. Off, cash transactions still count in your budgets
  and reports, but the cash balance stays what you set (Set balance… or a
  month-end check-in), for when you don't count your cash to the cent. The
  other account of a transfer still changes: taking €50 out at a cash
  machine still lowers your current account. Such an account shows no
  "Balance after" column and has no pockets.
- The database gets a new version (v17) with this setting; older versions
  are kept, so your data upgrades as before.

### Removed
- Holding off App Nap after you use Tide (0.7.12). CI measured the first
  switch after a pause the same with and without it (about 205–215 ms, twice
  a quick switch), so it didn't help and is gone. Help ▸ Measure Tab
  Switching After Pauses stays.

## 0.7.12 — A clearer Plan header, easier clicks, quicker after pauses

Measured on a real Mac with 0.7.11: Activity 101 ms, Plan 67 ms, Wealth
53 ms, Reports 54 ms, Home 55 ms (average 66 ms, down from 85 ms in 0.7.9).

### Changed
- **Plan's top tile leads with what's left to spend** (Limits mode, iPhone
  and Mac). The big figure is what's left of the budget, with "of €3,160
  budgeted · €1,935 spent" under it and a tag saying On track, Ahead of pace
  or Over budget. A bar shows what's spent, striped for bills still to come,
  with a "today" tick where you'd be spending evenly through the month, and
  how much you can spend a day for the days left. The bills line is now part
  of the tile (tap it for the list) instead of a card of its own, so Plan
  draws one card less. Tap the tile for the budget history, as before.
- **Tide stays quick for a few minutes after you use it (Mac).** When an app
  sits idle, macOS slows it down (App Nap), so the first tab switch after a
  pause was slower than the ones after it. Tide now asks macOS not to for
  3 minutes after your last click, key or scroll in it. This uses no CPU of
  its own and ends when you switch to another app, so the Mac's speed and
  battery are unaffected.
- **Help ▸ Measure Tab Switching After Pauses** (Mac) times each tab after
  leaving Tide alone for 20 seconds (about 4 minutes; leave the Mac alone
  while it runs). CI times this too, with and without the change above.

- **Press V to verify the selected transaction** (Mac), in Activity and on
  account pages; press it again to undo. Use ↑/↓ to move between
  transactions, so you can check a whole list without the mouse. Space still
  verifies when the verify option is on in Settings, and otherwise opens the
  receipt.

### Fixed
- **Amounts take the keyboard.** Type digits and . or , ; Delete (⌫)
  removes the last digit. On the Mac the on-screen number pad is gone from
  the transaction and budget editors: the amount takes the keys as soon as
  the editor opens (click the amount to give it the keys back after typing a
  place or note). On an iPhone or iPad with a keyboard attached, the keys
  work while the number pad is open, and Return is Done.
- **Every option in the transaction editor is in view.** The row with Who
  paid, Account, To account, To pocket, Country and so on scrolled sideways,
  so the last ones (often "To pocket", for a transfer into a pocket of
  another account such as a joint account) could be hidden off the edge,
  above all in the Mac's editor window. It now wraps onto a second line.
- **The page buttons under a list are clickable across the whole tile,**
  not only on the number. The same for the ‹ › buttons and for the column
  titles in Activity and on account pages (click anywhere in the title's
  column to sort).
- **"New goal" stays beside your goals whenever there is room.** Making the
  window wider puts Plan's goals into a narrower column; before, New goal
  then dropped below the goals. Now the goals narrow a little to make room
  for it, and it only goes onto its own line when it really doesn't fit.
  Every row of tiles with an add tile at the end follows this rule.

 Account pages list transactions like Activity (Mac)

### Changed
- **An account's transactions on the Mac use the same list as Activity.**
  Columns Date, Payee, Category, Amount and Balance after (for accounts with
  their own balance), 50 to a page with the page bar, click a column title to
  sort. Click a transaction to select it and mark it on the graph,
  double-click to open it, right-click for Open, Edit, Duplicate, Mark as
  Verified, Show on graph and Delete; ↑/↓, Delete and Space work as in
  Activity. Transfers show where the money went ("→ Savings") or came from
  ("From Joint account"). Picking a point on the graph turns to the page
  that holds it. The list replaces the first 15 transactions and "Show all
  transactions".
- **Settings → Transactions per page (Mac):** 25, 50 or 100 transactions to a
  page in Activity and on account pages (50 by default). The iPhone keeps its
  "Transactions on account screens" setting.
- Activity and the account pages share one list, so a change to one shows in
  the other.
- Activity's ✓ buttons and the filter bar's buttons are drawn by SwiftUI
  instead of the Mac's button controls, which were put back into the window
  each time the tab was shown. On CI Activity now shows again in about
  127 ms (153 ms in 0.7.10, about 230 ms in 0.7.9).

## 0.7.10 — Activity in pages, quicker Activity and Plan on the Mac

Measured on a real Mac with Help ▸ Measure Tab Switching in 0.7.9: Activity
took about 166 ms to show again and Plan about 106 ms (the others about 50).

### Changed
- **Activity on the Mac shows 50 transactions a page.** A bar under the list
  shows "1–50 of 149" with page buttons (long runs of pages are shortened
  with "…"). Search, filters and sorting count every transaction, and
  changing them goes back to the first page; editing or deleting a
  transaction keeps the page. The totals at the top still count every
  transaction that matches. The iPhone is unchanged.
- **Activity's list is drawn by SwiftUI instead of the Mac table
  component.** The table kept an AppKit view for every cell and put them all
  back into the window each time the tab was shown. The list looks the same:
  same columns, striped rows, click a column title to sort (again to reverse),
  double-click to edit, right-click menu, ↑/↓ to move the selection (onto
  the next page at the end of one), Delete and Space as before, and the ✓
  column. Columns can no longer be resized or reordered by dragging.
- **Plan's goals wrap into rows on the Mac** instead of scrolling sideways,
  so the page has one scroll view less to put back when it's shown.
- Home's "Owed to you" card no longer reloads each time Home is shown, only
  when your data changes.

### Fixed
- **The Mac sidebar's accounts no longer change places** when you mark a
  transaction verified (or anything else redraws the sidebar). Accounts with
  the same position in the list came back in a random order each time; they
  now always keep the same order. Categories, goals, cards, members and splits
  got the same fix.

## 0.7.9 — Mac tabs in macOS's own tab container

On the CI Mac (no graphics card, so slower than a real Mac), the longest
freeze when switching tabs went from about 140 ms on average in 0.7.8 to
about 105 ms. Home (about 55 ms), Reports (about 35 ms) and Wealth (about
50 ms) are under 100 ms; Plan went from about 280 ms to about 130 ms.
Activity is unchanged at about 250 ms: its cost is the Mac table component
putting each cell back into the window when the tab is shown.

### Changed
- **The Mac window uses SwiftUI's tab container.** The tabs used to be
  stacked pages with all but one hidden; macOS's own tab view now keeps
  them, which costs much less when a tab is shown again. The tab bar looks
  the same (centred at the top of the window).

### Added
- **Help ▸ Measure Tab Switching.** Switches through every tab a few times
  on your Mac and shows the longest freeze per tab, so the numbers come from
  a real Mac instead of the CI machine.

### Tried, not kept
- Drawing the visible cards first and the rest a moment later, and lighter
  hover effects on cards: neither made a measurable difference in three
  interleaved CI runs each.

### CI
- Releases do one tab-timing pass (the three-way comparison only runs when
  asked for), screenshot publishing fetches only the latest commit, and the
  extra Debug timing step is gone: a run is about 15–20 minutes shorter.

## 0.7.8 — Quicker Mac tab switching

Measured with a CPU profiler on CI this time (the main thread's call tree
during the tab switches), so each change below targets a cost the profile
showed. On the CI Mac (no graphics card, so slower than a real Mac), the
longest freeze when switching tabs went from about 400 ms on average in
0.7.7 to about 170–220 ms; Plan from about 790 ms to about 230 ms. Activity
is now the slowest tab, at about 290 ms: showing it again re-attaches its
table to the window.

### Changed
- **Tabs stay built on the Mac.** A tab opened once is kept (hidden) while
  you're elsewhere, so switching back only shows it instead of building and
  measuring every card again. A hidden tab adds no toolbar items or search
  field to the window, and its keyboard shortcuts (⌘P, ⌘Y, ⌥⌘I, Delete,
  Space in Activity) are off.
- **The window's toolbar is the same on every tab.** Each tab adding and
  removing its own toolbar buttons made AppKit lay the whole toolbar out again
  on every switch. Those buttons now sit in their page on the Mac: Home's
  month picker and Settings and Wealth's Add account in the top-right corner
  of the first card, Plan's options menu next to the month. (The iPhone keeps
  them in its toolbar.)
- **Glass cards are drawn together.** Each page's cards share one Liquid
  Glass container instead of drawing their glass one by one: a little less
  work per switch in most CI runs (a small effect next to the two above),
  same look.
- The Mac's column layout measures each card once (it measured every card
  twice, and again whenever SwiftUI asked for a second width), and cards read
  the Liquid Glass and Compact cards settings once per page instead of each.

### Added
- CI profiles the Mac tab switches with `sample` and prints where the main
  thread spends its time. It times the app as shipped against tabs rebuilt on
  every switch and cards outside a shared glass container, each three times
  in turn, and reports the CPU time per switch (steadier than wall time on a
  shared machine). A commit marked `[mac-profile]` runs only the Mac job, for
  quick measuring rounds.

## 0.7.7 — Budget bars, lighter Plan

### Changed
- **Where the budget goes** (Plan on the Mac) is one bar per expense
  category, biggest budget first: the bar's length is the budget, the filled
  part what's been spent, coral when over. Click a row to edit that budget.
- Plan on the Mac places all its cards with one column layout instead of a
  column layout inside another, which measured every card many times.

### Added
- CI times switching Mac tabs in three setups: as shipped, with Liquid Glass
  off, and with tabs kept built after their first visit (an experiment, not
  in the app).

## 0.7.6 — Scrolling accounts again, Liquid Glass back

### Fixed
- **An account's transactions could hardly be scrolled.** Since 0.7.0, the
  pointer passing over a transaction picked it on the graph, and every pick
  rebuilt the whole page: all transactions sorted again, the balance after
  each worked out again, the graph redrawn and scrolled. Rows no longer react
  to the pointer (right-click → Show on graph still works, and picking a
  point on the graph still highlights its row); the page's figures are worked
  out once per data change; graphs with many transactions draw one point per
  day.
- **Liquid Glass cards are back** on the Mac. The flat cards from 0.7.2 didn't
  make switching tabs noticeably smoother; the switch in Settings stays.

### Added
- CI times switching between the Mac tabs (Debug and Release builds), so the
  remaining lag can be measured instead of guessed.

## 0.7.5 — Category, balances

### Added
- **Set balance…** in an account's menu: enter what the account holds (or
  owes) right now. Tide moves the account's starting point (the latest
  confirmed month-end, or the opening balance) by the difference; no
  transaction is added.

### Fixed
- Tapping Category on a transaction's screen on the Mac opened an empty
  window. Sheets there (category, exchange, counting, trips, repeat) now
  have a proper size.
- The month-end check-in showed Tide's own calculation even when you had
  already confirmed a different balance for that month, so Wealth (which uses
  the confirmed figure) seemed to disagree. It now shows the confirmed balance
  and, beside it, what Tide calculated.

## 0.7.4 — Wealth and Reports load faster

### Fixed
- Timing on a household of 6,000 transactions showed that the 12-month
  balance histories (Wealth tiles, net worth in Wealth and Reports) took
  about 450 ms each, because every month reloaded and re-sorted all of an
  account's transactions. They are now loaded once per account and the result
  is kept until data changes.
- Each transaction's effect on an account is worked out once for a whole
  history instead of once per month.
- Reports no longer freezes while its tiles are worked out: the page appears
  first and fills in step by step.
- A timing test for everything each tab works out now runs on CI.

## 0.7.3 — Faster screens, Activity filters on the Mac

### Added
- **Activity filters on the Mac**, next to the type chips: a time frame menu
  (presets, any of the last 24 months, or a custom range), a Filters button
  (category with its subcategories, account, amount range) and Clear. The
  totals above the table follow the filters; an account picked in the
  sidebar keeps them.

### Fixed
- **Switching tabs was slow** because account balances were worked out again
  and again while a screen was drawn: each one goes through all of an
  account's transactions, and the Wealth tiles did that 13 times per account
  for their small charts. Current balances and month-end histories are now
  worked out once and reused until any data changes (unsaved edits always
  get fresh numbers), on the iPhone too.
- The Activity table builds its rows once per data or filter change instead
  of on every redraw (selecting a row no longer rebuilds thousands of rows).
- Home keeps its “this month vs. before” comparison between visits.

## 0.7.2 — Mac: smoother screens

### Changed
- On the Mac, cards and tiles use a lighter frosted look instead of Liquid
  Glass, which was slow with dozens of cards on a wide screen. Settings has
  a “Liquid Glass cards” switch to bring it back. The iPhone is unchanged.
- The column layout remembers its last arrangement instead of measuring every
  tile twice.
- The account menus in the transaction editor list the accounts you used
  most recently first.

## 0.7.1 — Mac: calmer tab switching

### Fixed
- Switching tabs on the Mac is much lighter: the background gradient is drawn
  once for the window instead of once per screen on top of each other.
- Activity no longer reshuffles the toolbar: search, print, receipt and
  inspector sit in the screen itself, so the section switcher stays put. The
  inspector opens when you select a transaction instead of always taking
  space.

## 0.7.0 — A fuller Mac app

### Added
- **Several windows** on the Mac (File → New Window, ⌥⌘N, or from the menu
  bar icon). Each window has its own tab, month and filters.
- **Quick Look** on receipts in the Activity table: press Space.
- **Hover highlights** on tiles, cards and sidebar rows, and right-click
  menus (account tiles: Show Transactions; transaction rows: Show on graph).
- **Mac-style forms**: grouped sections with labels left and controls right.
- **Hover values** on Home's “This month vs. before” chart: move the pointer
  over a day to read both months.
- **Account graph and list are linked**: hover or right-click a transaction
  to find it on the graph; pick a point on the graph to highlight the row.
- **Reports tiles with real charts**: Budget history (share of budget used per
  month), Trips (flags of visited countries), Trends & movers (biggest
  category changes), RevPoints (sparkline by month).
- **Home Recent** is a table on the Mac (payee, category, account, date,
  amount) with hover.
- **Plan: compact cards** toggle in the Plan menu.
- **Check for updates…** in the app menu and Settings → About opens the
  Releases page.
- Content is centered with a maximum width of about 1800 points.

### Changed
- “Update prices” no longer forces a fetch: prices are only ever fetched at
  the two daily updates (after Xetra opens and after it closes).

### Fixed
- Switching tabs on the Mac is faster: Reports and Wealth keep their
  figures instead of recomputing them on every visit.

## 0.6.6 — Fewer price requests

### Changed
- **Prices are fetched twice a day** on trading days: after Xetra opens
  (about 9:20) and after it closes (about 17:50), the same for gold, silver,
  platinum and palladium. The hourly refresh and its 15 / 30 / 60 minute
  setting are gone.
- **One request for everything:** all ETFs and metals due are asked for
  together (up to 15 tickers per request). EODHD still counts one call per
  ticker, so this saves round trips, not budget.
- **The evening price is the day's close**, so the daily history is only
  requested when days are missing (first time, or days the app wasn't
  opened). That removes about one call per ETF per day.
- Pull to refresh no longer fetches prices outside those moments; "Update
  prices" in an account's menu still fetches right away.
- A price now shows as out of date only when it is older than the latest
  of those two moments.

## 0.6.5 — Wider screens on the Mac, and account graphs

### New
- **Account graph with every transaction** (iPhone and Mac): the line shows
  the balance after each transaction and scrolls sideways through the
  history. Press a point (Mac: hover) to see the transaction and the
  balance it left; it is highlighted in the list below. Each transaction in
  the list shows the balance after it.
- **Transactions on account screens** show the last 15 by default, with a
  **Show all transactions** button. Change the number in Settings →
  Transactions on account screens (5 to 100, or All).
- Mac **Plan**: a budget bar showing how the month's budget splits across
  categories, Income / Saving & investing / Debts side by side, and the
  expense cards in as many columns as fit.
- Mac **Reports**: a small chart on every tile, and Ways to improve as a
  strip across the top instead of a card among the tiles.
- Mac **Home**: a wide "this month vs before" card with figures next to the
  chart; budget tiles and goals use the full width; budget tiles fill as
  many columns as fit.
- Mac **Wealth**: accounts as tiles with a one-year line.
- Screens use up to three columns on a large window.

### Not yet
- Hover values on the Home comparison chart, and multiple windows.

## 0.6.4 — Change a transfer's destination in place

### Fixed
- A transaction's detail screen now lets you tap **To** on a transfer to
  pick another account, like **From**, without opening Edit.

## 0.6.3 — Sync folder and Mac tools

### New
- **Sync folder** (iPhone and Mac): Settings → Data → Sync folder. Pick a
  folder your cloud app keeps in step (Proton Drive, Dropbox, …). Each
  device saves its own backup there when you leave the app; when another
  device has a newer one, Tide asks whether to restore or merge it (your
  current data is backed up first). Mac: Go ▸ Sync Folder Now.
- **Receipts from PDF or image files** (iPhone and Mac): Scan receipt →
  Choose a PDF or image file.
- Mac: **Accounts, Budgets and Places tables** (Go menu, ⌘6 – ⌘8), sortable;
  double-click an account to see its transactions.
- Mac: **Print** the transactions shown in Activity (⌘P).
- Mac: **Receipt preview** for the selected transaction (⌘Y).

### Not yet
- Multiple windows (each window would show the same screen for now).

## 0.6.2 — Verified filter, Mac extras

### New
- **Verified filter** in Activity (iPhone and Mac), next to Unverified, for
  checking what you have already confirmed while entering data.
- Mac: drag a backup (`.tide`) or CSV export onto the window to open its
  import screen.
- Mac: a menu bar item with Add Transaction.
- Mac: PDF export of reports.

### Fixed
- A transfer that moved money between two pockets of one account had no Edit
  button; it now can be edited like any other transaction.

### Not yet
- Tables for accounts, budgets and places, printing, Quick Look and
  multiple windows.

## 0.6.1 — A more desktop look for the Mac app

### New
- **Accounts sidebar** on every screen: net worth on top, then every
  account with its balance and its pockets underneath. Click an account
  (or a pocket) to see just its transactions in Activity; click the net
  worth to open Wealth. Show or hide it per screen from Settings → Accounts
  sidebar, the toolbar button, or View ▸ Accounts Sidebar (⌃⌘S).
- **Multi-column screens**: Home, Plan, Wealth and Reports lay their cards
  out in two or three columns in a wide window instead of one stretched
  phone column. The summary and month header stay full width.
- Go ▸ Previous / Next Month (⌘[ and ⌘]).

### Not yet
- Tables for accounts, budgets and places, drag-and-drop import and Quick
  Look are planned for 0.6.2.

## 0.6.0 — Tide for Mac

### New
- **A native Mac app** (the TideMac scheme in Xcode, macOS 27). The same
  data model and screens as the iPhone, in a Mac window:
  - the five sections as a segmented control in the middle of the toolbar
    (also ⌘1 – ⌘5 in the Go menu), Add (⌘N) and Import & Export (⇧⌘I) on
    the right;
  - **Activity as a table**: date, payee, category, account, amount and
    verified, sortable by clicking a column, with quick filters, search, and
    the selected transaction in an **inspector** on the right (⌥⌘I). Double
    click edits, right click for Edit, Duplicate, Mark as Verified and
    Delete, ⌫ deletes, Space marks it verified;
  - Home, Plan, Wealth and Reports use the whole window;
  - Settings in its own window (⌘,).
- **Moving data between iPhone and Mac** with backups until iCloud sync:
  back up on one, Restore (or Merge) on the other. Exported files can be
  saved straight to Downloads on the Mac.
- A Mac app icon.

### Not on the Mac yet
- Receipt scanning with the camera (choosing a photo works), alternate app
  icons, PDF report export (CSV works), Control Center buttons.

### Under the hood
- Shared code builds for both: iPhone-only modifiers go through small
  wrappers that do nothing on the Mac. CI builds the Mac app on every push.

## 0.5.12 — Transfers without a category

### Changed
- A **transfer to one of your accounts needs no category**. Savings back to
  your current account, for example, saves with just the two accounts; tap a
  chosen category again to clear it. The row is labeled "Transfer".
- **Money taken out of a savings, investment or debt account** (a transfer
  with no category, out of an account linked to such a category) now lowers
  that category's total for the month, so "saved" shows what you really put
  aside. Moves inside one account, such as between pockets, stay neutral.

## 0.5.11 — Calmer background

### Changed
- The background no longer turns red. By default it stays the calm
  blue-green. Settings → **Background follows budget** (off by default) brings
  the budget mood back, but only part of the way: a gentle amber when
  spending runs ahead of the month, a soft coral when over budget. The
  accent colors follow the same switch.

## 0.5.10 — Pockets & comdirect import

### New
- **Pockets**: sub-accounts inside a current, savings or cash account to keep
  money apart for different things. Wealth → account → **Pockets**: add a
  pocket with a starting balance, see each balance and what's **Unassigned**,
  open a pocket for its transactions, rename, recolor, or delete it (its
  money goes back to Unassigned). Pockets only split the account's balance,
  so net worth never changes.
- **Move money** between pockets (or to and from Unassigned). It's a
  transfer inside one account: no change to the balance, spending, budgets or
  "Saving & paying off". Tide **warns** when a move would take a pocket below
  zero, but lets you do it.
- **Tag transactions** with a pocket in Quick Add and the editor (a Pocket
  chip, and From/To pocket for transfers), on the transaction page, and for
  many at once in Bulk Edit.
- **Revolut imports** can map a Revolut product (or a name in a description)
  to a **pocket of an account**, not only to an account. Moves between your
  products then import as transfers between pockets, and "Tag" works on
  imports you already made.
- **Make it a pocket of…** (account ⋯ menu): turns an account (say a Revolut
  savings pocket you set up as its own account) into a pocket of another
  one. Transactions move over tagged, transfers between the two become moves
  between pockets, the balance carries over and net worth stays the same.
  Tide saves a backup first.
- **comdirect import**: Settings → Data → Import CSV recognizes comdirect
  "Umsätze" files (one section per account). Card payments use the card
  date, cash withdrawals can go to your wallet account, and transfers to
  your own accounts match by name or IBAN. Tide asks once which account each
  section is and remembers it. Only transactions are imported, not balances.
- **Money from people** (comdirect): for each sender that isn't one of your
  accounts you choose, every time, whether it's income, "Paid by" someone
  outside the household, or skipped.

### Under the hood
- Data model version 16 (the Pocket entity, a pocket on each transaction and
  on the receiving side of transfers). Pockets are included in backups.

## 0.5.9 — Planned income, Income report & net worth ahead

### New
- **Plan → Income**: an Income section under Debts where you plan each
  income category per month, with suggestions from recurring income, last
  month and the 3-month average. Rows show received vs. planned and what's
  still to come. Copy last month and 3-month averages include income.
- **Every Euro**: planned income you haven't received yet counts toward
  ready to assign until the month is over (Home and Plan say how much).
  Limits mode is unchanged.
- **Reports → Income**: income per month (6, 12 or 24 months) as bars with
  planned income as dots, this month, the monthly average and the year so
  far. Each month opens a summary: received vs. planned, change from the
  month before, recurring income still expected, by category and by source.
- **Reports → Net worth ahead**: net worth projected 1, 3, 5 or 10 years
  ahead from the average of income minus spending over the last 12 months,
  with a likely range and when you'd reach the next milestones.

### Changed
- The income cards from 0.5.8 are gone from Home, Plan, Wealth and Reports;
  income now lives in the Income report and in Plan.

## 0.5.8 — Income by month & verified transactions

### New
- **Income by month** on Home, Plan, Wealth and Reports: income received,
  what's still expected from recurring income, the change from last month and
  the last six months as bars. Tap it to see that month's income in Activity.
- **Data entry phase** (Settings → Entering transactions): adds a checkmark
  to every transaction to mark it as checked against the real one. Tap it in
  the list or switch it on the transaction page (with the time you checked).
  Changing the amount, date, account or place of a verified transaction
  clears the checkmark; notes and categories keep it.
- **Activity**: an **Unverified** filter and a **Verify** button for many
  selected transactions at once.

### Under the hood
- Data model version 15 (verified, verified at); existing data upgrades
  automatically and everything starts unverified, imports included.

## 0.5.7 — Paid by someone else

### New
- **Paid by someone else**: any transaction can be paid by someone outside
  the household. Pick them under **Paid by** (transaction page) or in Quick
  Add's who-paid chip ("Someone else"; a transfer then reads "From Mum").
  "Add name…" adds a new person on the spot.
- **Debt payments by others** (e.g. Mum pays the car loan) lower what's owed,
  raise net worth and feed the payoff planner and debt goals. Interest and
  principal are split like your own payments. They aren't part of your
  transfers, "Saving & paying off" or Cash flow.
- **Expenses paid by others** keep their place and category but stay out of
  your spending, budgets, safe to spend, breakdowns and savings rate.
- **Gifts into savings** raise the balance, net worth and savings goals, but
  aren't income, Cash flow or savings rate.
- **Gifts into investments** raise balance and cash and count as money put in
  (so they aren't a gain). The portfolio shows them as "from others", apart
  from what you put in.
- **Settings → Paid by others**: add, rename (also on their payments) and
  remove names; each shows what they paid and opens their payments.
- **Account and debt pages**: "Payment by someone else…" / "Paid in by
  someone else…" in the ⋯ menu, and a **Paid by others** card with a total
  per person that opens their payments.
- **Activity**: these payments are marked "Paid by …" with a gift badge, the
  **Paid by others** filter lists them, and filtered totals show them apart.

### Data
- Database version 14 (who paid, when it was someone else, and the list of
  names). Existing data is upgraded automatically.

## 0.5.6 — Rewards, RevPoints for each of you & tap-through reports

### New
- **RevPoints for each of you**: the RevPoints page has a tab per person and
  Both. Points count for whoever paid; with no payer, for the card's or
  account's owner. Joint-account purchases with nobody as the payer wait in
  **Not assigned**, where one tap (or "All to …") gives them to a person.
  Each tab shows its balance, months, shops and points per account.
- **Redemptions belong to a person**; earlier ones are asked about once
  ("Whose points were these?"). Touch and hold a redemption to change it.
- **Rewards**: Amazon and Apple Store Online vouchers (5–100 €, 140 points
  per €). Shows what your balance is worth; vouchers you can afford are
  bright, the best one highlighted, the rest show the points still missing.
  Tap one you've redeemed to take its points off. Add, edit or remove shops.
- **RevPoints shop pages**: tap a shop to see the purchases that earned
  points there, most first; "Show all" lists every shop.
- **RevPoints rate for one person at a place**: on joint accounts, "RevPoints
  rate here" lists Everyone and each of you, and the rate window has a
  "For" choice.
- **Tap through reports**: trip categories and countries, Year overview top
  categories, top places and months, Budget history categories and bars,
  Cash flow bars and months, breakdown rows and bars, and Trends movers open
  their transactions.
- **Swipe through months**: swipe the Home comparison chart (Home follows,
  up to this month) or the Plan month header.
- **Merge accounts**: Wealth → account → ⋯ → Merge with…. Transactions,
  cards, recurring items, subscriptions, goals, defaults, RevPoints rates,
  bank-export names, opening balances and month-end balances move to the
  account you keep; transfers between the two are removed. Same currency
  only; a backup is saved first.
- **Time frame filter in Activity**: Any time, This month, Last month,
  Last 3 months, This year, Last year or Custom (from / to), with the total
  of what's shown. Tapping the month on Home opens Activity on that month.

### Fixed
- The **⋯ menus** (place, account, trip, Activity, Plan) sometimes didn't
  open when the page redrew at the same moment; they now only rebuild when
  what they show changes.
- **Points per 100 €** uses the last month that earned points.

### Under the hood
- Database version 13 (reward shops; who a redemption was for).

## 0.5.5 — RevPoints like Revolut

### Changed
- **RevPoints are cut, not rounded**, like Revolut: 15,45 € at 1 point per 2 €
  is 7,72 (was 7,73). Suggested points from before are corrected once on
  first launch; points you typed stay.
- **"Use 7,72"** in a transaction's RevPoints window saves the calculated
  points in one tap.
- **The keyboard opens by itself** in Original price.

### New
- A **glasses** symbol in the category icon picker.

## 0.5.4 — Fill in RevPoints

### New
- **Fill in missing points** (Settings → RevPoints): older purchases on
  accounts that collect RevPoints get points at their rate (account, person or
  place), from a date you choose, with a preview of how many and how many
  points. Points you typed (also a 0) stay; fees don't earn points.
- **Bulk Edit → "RevPoints from rate (where missing)"**: each selected
  purchase gets its own points from its amount and rate.
- **Transfers without a payer**: "Paid by → No one (from the account)" on a
  transfer (transaction page, Quick Add, Bulk Edit), for money moved from a
  joint account rather than from either person's card. Imported transfers
  from a joint account come in that way.

## 0.5.3 — Faster

### Changed
- **Taps answer at once**: picking a category, country, account, who paid
  or a type on a transaction closes the menu first; the change and the
  recalculation follow a moment later. Edits elsewhere also let the tap be
  drawn before the month is worked out again.
- **Only what changed is recalculated**: editing a transaction in one month no
  longer throws away the saved history of every other month, and new
  subscription charges are only looked for when transactions were added.
- **Worked out once and kept** until the data changes: trips (and the Trip row
  on a transaction, which now skips the work for spending at home), subscription
  suggestions (now one database read instead of one per place), place rankings
  and each place's transactions, visited countries, Activity's grouped days.
- **Fewer database trips**: transactions are loaded with their category, place
  and account in one go on Home, Activity and Reports.
- **Launch**: one-time upkeep runs after the first screen appears.
- **Drawing**: logos are decoded at the size they're shown; the investment chart
  draws at most 400 points.

### Under the hood
- Timing tests on a big household (6,000 transactions, 300 places, 3 years)
  run on CI with limits, so slowdowns are caught. Editing a transaction and
  refreshing: 94 → 19 ms; trips and subscription suggestions opened again:
  about 90 and 440 → 0 ms. See docs/PERFORMANCE.md.
- Subscription grouping works out each charge's day and amount once.
- Tests that the caches notice changes and give the same answers.

## 0.5.2 — Sparkasse import & tappable cards

### New
- **Sparkasse import** (Settings → Export, import & backups → Import bank CSV,
  recognized automatically): your Sparkasse account by its IBAN (remembered),
  transfers to your own accounts (Revolut, Trading 212…) by name or IBAN,
  card payment times from the reference, bank fees under Fees & charges, the
  reference kept as the note, rows not booked yet skipped. Importing again, or
  importing the other bank's side of a transfer, doesn't add anything twice;
  transactions you typed in yourself are recognized too.
- **Direct debits** keep their mandate reference, so two subscriptions at the
  same company stay apart (and a price change doesn't split one).
- **Goal page**: tap a goal (Home or Plan) for the jar, still to go, target
  date, what's needed per month, pace and every payment into it, with Edit.
- **More cards open something**: the month summary on Home (this month in
  Activity), "Owed to you" (open reimbursements), the reinstall banner (exact
  expiry and how to get a fresh 7 days), the Plan header (budget history),
  bills still to come (the list), Net worth and Savings rate (Savings &
  investing).

- **Remove photo** in a place's logo editor: back to the automatic logo (or
  the initial).

### Fixed
- **Control Center buttons now open Tide**: "Add transaction" opens Quick Add
  and "Scan receipt" the scanner, whether Tide was closed or open. Remove and
  add the buttons again in Control Center after updating.

### Changed
- The Control Center "Add transaction" button uses a plus in a circle, the
  same size as "Scan receipt".

## 0.5.1 — Fix

### Fixed
- Editing a RevPoints rate (the account's, a person's on a joint account, or
  a place's) no longer closes the moment the keyboard appears. The points
  field is ready to type in when the editor opens.

## 0.5.0 — Apple extras

### New
- **Control Center buttons**: "Add transaction" opens Quick Add and "Scan
  receipt" opens the scanner. Add them in Control Center, on the Lock Screen or
  on the Action button.
- **Face ID lock** (Settings → Privacy): Tide asks for Face ID (or your
  passcode) when it opens and after being away, by default for more than
  1 minute. Balances are hidden in the app switcher.
- **Seven extra app icons** (Settings → App icon): Midnight, Sunset, Mint, Mono
  and Gold with the glass sun and waves, plus Drop and Ripple. Each has a dark
  and a tinted version.
- **Investments month by month** (Wealth): profit and loss per month for all
  investments together, as a bar chart in € or %, by year, with the best and
  worst month, and per month which holdings gained or lost most. Money put in
  or taken out doesn't count; dividends and interest do.
- **Receipt scanning** (Quick Add → scan button, or Control Center): the
  document camera or a photo, text read on the iPhone (nothing is uploaded).
  The total, date, shop and currency are filled in, the shop is matched to your
  places (so the category comes along), and the photo is kept with the
  transaction (view or delete it from the transaction page).
- **Tide's own category symbols**: food delivery, taxi, toiletries, stationery, pet supplies,
  donations, official fees, subscriptions, cloud storage, video player, AI
  assistant, video and puzzles, at the top of the icon picker.
- **New categories** (added to your list once, nothing renamed): Food delivery
  (Food), Toiletries and
  Donations (Personal), Stationery and Pet supplies (Shopping), Official fees
  (Other: passports, residence permits…), Taxi & Uber (Transport; an existing
  "Uber" or "Taxi" category gets the taxi symbol instead).

### Under the hood
- Database v12 (receipt photos), upgraded automatically.
- A Control Center extension (opens Tide with tide://add and tide://scan).
- New tests: receipt reading (German and English), lock timing, monthly
  results, new categories, icons, links, migration v11 → v12.

## 0.4.9 — Trips, RevPoints rates & subscriptions

### New
- **Your own trips** (Reports → Trips): merge trips (⋯ → Select to merge,
  or "Merge with …" on a trip), add a trip by hand (also before any
  spending), edit its name, dates and countries, split it at a day, or hide
  it (hidden trips don't come back). Merged trips are named after their
  countries ("Austria & Switzerland") until you rename them.
- **Earlier bookings**: flights, hotels or insurance paid weeks before can be
  added to a trip ("Add transactions…", travel spending suggested first, or
  the new **Trip** row on a transaction and in Bulk Edit). They count in the
  trip's total, per day and categories, under "Booked before the trip"; their
  country stays as it is.
- **Spending at home during a trip** can count, per trip (weekend trips in
  your own country).
- Trips with up to **7 days** without spending abroad are joined (was 3);
  change it under Trips → ⋯. Trips you changed are left as you set them.
- **Recent countries** at the top of every country picker.
- **RevPoints rates** per account (Wealth → account → Edit), per person on
  joint accounts (by who paid) and per place with a higher rate (also from
  the place's ⋯ menu). The most specific rate wins.
- **RevPoints keep decimals**, as Revolut shows them (19,90 € at 1 per 10 € =
  1,99). Existing points are moved over on first launch.
- **Recalculate points** (Settings → RevPoints) applies today's rates to
  earlier suggested points; points you typed stay.
- **Subscriptions** (Plan → Subscriptions): monthly and yearly cost, what
  renews next, suggestions found in your charges, and a page per
  subscription with every charge, total paid and price history.
  - Places with several (Apple: iCloud+, Music…) are **separated by amount
    and schedule**; charges can be moved between them.
  - New charges join their subscription automatically (a price rise of up to
    20 % is recognized), and the renewal date moves on.
  - **Renews on** (set it by hand to keep a fixed day) or, once cancelled,
    **Ends on**: it stays listed until then and is flagged if charged again.
  - **Reminders 3 days ahead** of a renewal or end (Settings to turn off).
  - "Make subscription" on a transaction; charges stay normal transactions,
    so nothing counts twice.

### Changed
- The RevPoints row shows on every expense; adding points on an account that
  doesn't collect them offers to turn RevPoints on. The RevPoints report
  counts every transaction with points.

### Under the hood
- Database v11 (saved trips, trip bookings, decimal points, points rates,
  subscriptions), upgraded automatically.
- New tests: trip planning (gap, saved trips, merge, split, hidden, home
  spending, bookings), recent countries, rate precedence and decimals,
  points upgrade and Recalculate, subscription grouping, cadences, matching,
  renewal dates, cancelling and reminders, migration v10 → v11.

## 0.4.8 — Faster

### Changed
- **The investment chart switches time frames instantly.** The day-by-day
  history is worked out once (in one pass, in the background, instead of
  recalculating the whole account for every point) and kept until prices,
  trades or transactions change.
- **Saved calculations**: monthly totals (used by Reports, Plan history and
  comparisons) and investment history are kept on the iPhone, also across
  launches. A change only recalculates the months it touches.
- **Logos are decoded once** and kept in memory instead of on every redraw.
- **Settings → Storage** shows the size of your data and of the cache, with
  **Clear cache**.

### Fixed
- Budget tiles (and other glass cards) react to taps anywhere on the tile,
  not only on their text.
- Transparent logos that are light (like Uber's white wordmark) or dark no
  longer disappear in light or dark mode: they're shown on their own
  background where the glass would hide them.

### Under the hood
- New tests: the one-pass series matches the old calculation, 3 years of
  40 holdings stays fast, month totals update when a month changes and
  rebuild after clearing the cache.

## 0.4.7 — Counting, reimbursements & investment charts

### New
- **Counts in budgets** on every transaction: fully, partly (an amount or
  a percentage, e.g. your share of a shared bill), not at all, or **to be
  reimbursed**. Parts that don't count are left out of budgets, Plan, Home,
  Reports, the savings rate and place totals; the transaction stays in
  Activity with a label, and account balances are unchanged. Works for
  income too. Bulk Edit can set it for many at once.
- **Reimbursements**: Home shows what's **owed to you**; **Settle** links a
  refund to one or more expenses (neither counts; if the refund is smaller,
  the difference counts as spending). Tide suggests a settlement when a
  matching payment arrives. Activity has a Reimbursements filter.
- **Change category for all** transactions at a place (place → ⋯); new ones
  follow.
- **Investment chart**: 1D, 1W, 1M, 3M, YTD, 1Y and 3Y; switch between
  **value** and **profit/loss**; the **return** and **money-weighted rate of
  return** (IRR) for the chosen period (per year for 3Y); drag to read a
  day. 1D uses the prices Tide fetched today.
- **Dividend calendar**: expected dividends for the next 12 months from each
  holding's past payments (rhythm and last amount per share × shares held),
  as a card on the investment account and a month-by-month calendar.
- **Correct cash** (investment account → ⋯): enter the cash your broker
  shows; the difference is kept out of your returns.

### Under the hood
- Database schema v10 (counted amount, reimbursement status and refund
  link, cash correction) with automatic upgrade.
- New tests: IRR and period gain, dividend rhythm, partly/not counted and
  balances, split scaling, settling (partial, several, undo) and
  suggestions, category for all, period return and cash correction,
  upcoming dividends, v9 → v10 migration.

## 0.4.6 — Category pages, RevPoints, trips & precious metals

### New
- **Budget tiles on Home open the category**: spent of budget with what's
  left (and anything carried in), Edit budget, the last 6 months against the
  budget, subcategories, and every transaction (split transactions show
  their part). Month arrows on the page. Plan works as before.
- **RevPoints**: turn on "Collects RevPoints" for an account and add points
  in Quick Add, on a transaction or with Bulk Edit. Settings → RevPoints can
  fill them in from your rate (e.g. 1 point per 10 €), also on Revolut card
  payments you import. Record redeemed points. **Reports → RevPoints** shows
  points per month, points per 100 € spent, where you earned most, and the
  balance.
- **Trip pages**: tap a trip for its dates, total and per day, a map,
  spending by category (and by country), and all its transactions with the
  local price. **Add the original price** (e.g. £42,10) to transactions
  booked in euros, from the trip or the transaction page.
- **Precious metals** in Wealth (new account type): gold, silver, platinum
  and palladium coins and bars with weight (g, kg, oz), pieces and fineness;
  only the pure metal is valued. Prices per gram update after Xetra opens
  (9:00) and closes (17:30), via EODHD (gold falls back to Xetra-Gold), or
  set them by hand. Optional purchase price for gain/loss. Counts in net
  worth.

### Under the hood
- Database schema v9 (RevPoints and redemptions, accounts that collect
  points, metal details on holdings) with automatic upgrade.
- New tests: metal weights and update times, metal values and balances,
  RevPoints suggestion and totals, trip transactions and local currency,
  category page totals with splits, v8 → v9 migration.

## 0.4.5 — Exchanges, logo crop & category comparison

### New
- **Currency exchanges** as a transaction type (e.g. 5,73 € → 6,65 US$
  between pockets of one account): in Quick Add, on any transaction (tap
  **Type**), and in **Bulk Edit → Type** for transactions paid or received
  in another currency. Exchanges don't count as spending or income and don't
  change the account's balance; Revolut's fee is booked separately.
- **Revolut exchanges are imported** instead of skipped; both sides become
  one exchange.
- **Logo crop**: pinch to zoom and drag to place a chosen photo in the
  circle, Fit / Fill / Reset, and a background (white, black, the image's
  edge color or none, on glass). The original is kept so the crop can be
  changed later; automatic logos can be adjusted too.
- **This month vs before → by category**: every category's spending so far
  next to the comparison, largest first, with the difference. Tap one for
  its transactions this month or in the comparison months. Pick a category
  above to see its subcategories.

### Changed
- **Revolut transactions are dated when they started** (Started Date), not
  when Revolut completed them. Transactions imported earlier are corrected
  automatically once.
- **Income shows what was received**: an income transaction's place card
  says "+35 € received this year" (or "earned" for salaries), and places with
  both show Spent and Received separately instead of a mixed total.
- **Add is a round + button.**

### Under the hood
- Database schema v8 (exchange amounts, original logo and crop) with
  automatic upgrade.
- New tests: Revolut started dates and exchange pairing, exchanges and
  balances, date correction, spent vs. received, comparison by category,
  logo crop math and rendering, v7 → v8 migration.

## 0.4.4 — Smoother

### Changed
- **The background is still.** Its colors still follow the month's mood,
  but it no longer drifts: the animation made every glass element redraw
  30 times a second.
- **Switching months is quicker**: the new month shows at once, and
  roll-over and Every Euro history are remembered per month until your data
  changes.
- **Bursts of changes** (imports, bulk edits, typing) cause one update
  instead of one per change.
- **Wealth** (net worth, its history, savings rate) and the **Home
  comparison card** are worked out once per data change, not on every
  redraw.

### Under the hood
- New tests: cached month history matches a fresh calculation; many
  changes in a row cause one rebuild.

## 0.4.3 — Faster, Add moves to the top

### Changed
- **Add** is a button at the top left of Home and Activity. The floating
  pill is gone from every screen.
- **Much quicker response to each new touch**: nothing app-wide changes
  when you touch or scroll a list any more (the pill used to redraw all
  tabs on every touch).
- Activity filters and groups transactions once per update instead of three
  times, and the Reports tab works out its previews once (and again only
  when your data changes), not on every redraw.
- On Home, the month switcher moved to the top right, next to your household.

## 0.4.2 — Fix

### Fixed
- Tapping a transaction in Activity opens it again (since 0.4.1 taps were
  taken by multi-select even when not selecting).

## 0.4.1 — Bulk edit, Revolut import & reinstall reminder

### New
- **Select transactions in Activity** (⋯ → Select): tap rows, or use
  **Select all** (it follows your search and filters) or a day's
  **Select**. The bar at the bottom shows the count and total, with
  **Edit** (category, account, paid by, country for all of them) and
  **Delete**. Deleting 10 or more saves a backup first.
- **Revolut import**: Revolut statements (CSV) are recognized automatically
  in Settings → Data and Activity → ⋯ → Import from bank. Choose the Tide
  account for each Revolut product (current account, savings pockets) or
  create it, and say which names in transfers are your own accounts. Only
  completed rows are imported, fees are included, currency exchanges are
  skipped, and both sides of a move between your own accounts become one
  transfer. Every row can be changed in the preview; re-importing never
  duplicates.
- **Names in bank exports** on every account (Edit account): the names an
  account goes by in your bank's CSV (e.g. your own name on transfers to
  yourself, or a savings pocket). Imports turn money to or from them into
  transfers.
- **Remove unused places** (Settings → Data → Clean up): places with no
  transactions left, e.g. after deleting test data.
- **Reinstall reminder**: Settings → About shows when this install expires
  (read from the app's provisioning profile; 7 days with a free Apple ID),
  Home shows a banner in the last two days, and notifications arrive a day
  and 3 hours before.

### Under the hood
- Database schema v7 (names in bank exports) with automatic upgrade.
- New tests: Revolut parsing and planning (pairs, pockets, fees, skipped
  rows), Revolut import and duplicates, bulk edit, unused places, reading
  the expiry date and reminder times.

## 0.4.0 — Reports, investments & polish

### New
- **Reports tab**:
  - **Calendar** with **Spent | Upcoming**: a daily spending heat map (tap a
    day for its transactions) and recurring bills and income due over the
    next 12 months.
  - **Spending breakdown** by category, place, person, account or country,
    as a donut or bars, for any period; tap a category to drill into its
    subcategories, and compare with the period before.
  - **Cash flow**: money in vs. out per month (6, 12 or 24 months) with a
    3-month forecast from recurring items and your usual spending.
  - **Where money goes**: a flow chart from income to spending, savings,
    investments and debt payments.
  - **Trends**: spending per month and the biggest increases and decreases,
    month over month or year over year.
  - **Ways to improve**: tips worked out on the phone (categories rising,
    budgets you go over most months, recurring bills, savings rate, places
    you visit a lot).
  - **Budget history**: spent vs. budget per category for 6 or 12 months,
    and how often you stayed within budget.
  - **Year overview**: income, spending, what was left, net worth change,
    best and toughest months, top categories and places.
  - **Trips**: detected from spending abroad, with a world map of the
    countries you've spent money in and what share of the world that is.
  - **Savings & investing**: money moved to savings and investments per
    month, savings rate over time, growth per investment account.
  - **Export** any report as PDF or CSV.
- **Cash in investment accounts**: a Cash row in Holdings (with its full
  history of deposits, dividends, interest, buys and sells) and a cash slice
  in the allocation chart.
- **Sold positions as a bar chart**: tickers with **€ Total | % Return**,
  best first, losses left of zero; dividends count toward each return.

### Changed
- **Investment returns are worked out from what you deposited**: You put in
  = deposits − withdrawals; Total return = account value − what you put in,
  with a breakdown into unrealized, realized, dividends and interest that
  adds up exactly. Reinvested dividends are no longer counted twice.
  "Market growth" is gone.
- **Dividends and interest stay inside the investment account**: they no
  longer show in Activity, Home, budgets, Every Euro, Places or the savings
  rate. Only money moving between accounts shows there. They still count in
  net worth, and the investment account lists them under Cash.
- **Automatic logos with a plain background are now transparent** and sit
  on frosted glass; dark logos get a light backing in dark mode. Logos you
  already have are converted once (no new downloads). Place → ⋯ →
  **Logo: original background** brings the original back.
- **More contrast in light mode**: deeper teal, amber, coral and green for
  text and buttons, and darker gray captions.
- **Menus inside cards** (Paid by, Account, split categories) open as a
  small popover next to the row; the page stays visible behind it.

### Under the hood
- Database schema v6 (transparent logo, original-background choice, dark
  logo flag) with automatic upgrade.
- Demo data has five months of history, two trips, sold positions and
  automatic logos.
- New tests: portfolio math (reinvested and paid-out dividends, interest),
  realized return on partial sales, logo background removal, heat map,
  movers, forecast, year summary, flow layout, tips, report breakdowns,
  upcoming items, trips, PDF/CSV export, investment income filtering,
  v5 → v6 migration.

## 0.3.1 — Investments, logos & polish

### New
- **Investments**: holdings in investment accounts with value, gain/loss,
  allocation, what you put in vs. market growth, dividends and realized
  gains; sold positions listed separately. Each holding has a price chart,
  its trades, and Buy / Sell / Set price.
- **Live prices from EODHD** (free plan, ~15 min delayed): only during Xetra
  hours (Mon–Fri 9:00–17:30), at most once per interval (1 hour by default;
  15 or 30 minutes with a paid plan), one closing-price update per trading
  day, cached on the phone, with a "stale" badge when a price is out of
  date. Tide never uses more than 18 of the 20 daily requests.
- **Trading 212 import** (investment account → ⋯): buys, sells, dividends
  (with withholding tax), interest and deposits/withdrawals from the
  History CSV, with a preview; re-importing never duplicates.
- **Dividends and interest** are investment income (Other income ›
  Interest & dividends), linked to the holding.
- **Automatic brand logos** for places via logo.dev, fetched once and kept on
  the phone. Set a place's **website** for better matches, or **Remove
  automatic logo**. Your own logos always win. On by default.
- **Settings → Connections**: EODHD and logo.dev keys (stored in the
  Keychain), test button, price interval, request counter, "Find logos for
  my places".
- **Whose account**: accounts and cards have an owner (a person or Joint).

### Changed
- The wide "Add transaction" bar is now a small floating **＋ Add** pill
  that shrinks to ＋ while you scroll.
- Settings and all list/form screens use frosted-glass rows on Tide's
  background instead of plain white.
- Tide's database is encrypted on the iPhone whenever it's locked.

### Under the hood
- Database schema v5 (holdings, trades, daily prices, account owner,
  automatic logos, withholding tax) with automatic upgrade.
- New tests: positions and realized gains, Xetra hours and refresh rules,
  Trading 212 parsing and import, portfolio values and balances, logo
  priority, v4 → v5 migration.

## 0.3.0 — Wealth, accounts & your data

### New
- **Wealth tab**: net worth with a 12-month chart (assets vs. debts, change
  vs. last month and last year), all your accounts and cards grouped by type
  with live balances, and a savings-rate chart.
- **Accounts and cards** as transaction sources: current accounts, debit
  cards (spending from their account), credit cards, cash, savings,
  investments and loans, each with bank, last 4 digits, currency and color.
  Each person can have a **default account**. Account pages show balance
  over time and their transactions.
- **Transfers between accounts** (to savings, paying off a card or loan).
  Debt payments are split into **interest and principal** automatically.
- **Month-end check-in**: confirm or correct each balance at the end of the
  month; corrections carry forward.
- **Debt payoff planner**: avalanche, snowball or your own order, extra
  payment slider, debt-free date, interest saved vs. minimums only.
- **Net worth milestone goals.**
- **Split by category**: divide one transaction across several categories
  (amounts or percentages, evenly, or "rest"); budgets count each part.
- **This month vs. before**: Home card with spending so far vs. the same
  day last month; tap for the full chart (last month, 3-month average or
  same month last year; any category; drag to compare days).
- **Export**: full backup (.tide), transactions as CSV, and an automatic
  weekly backup in Files → On My iPhone → Tide.
- **Import**: restore a backup (**replace** or **merge**), and import
  transactions from Tide's CSV or **any bank CSV** (match the columns once;
  duplicates are skipped).
- **Country** on every transaction and place (home country in Settings),
  filled in from the place or currency; flags in Activity.
- **Quick changes on a transaction**: tap Paid by, Account, Category or
  Country to change it without opening Edit.
- **Month history**: the calendar lists every month with transactions.
- **Currencies**: Indian rupee added, recently used currencies first, and a
  searchable list of every currency.
- **Remember the last date**: after entering a transaction for an earlier
  day, the next one starts on that day (5 minutes by default; adjustable).
- **Cents-first entry** (Settings): typing 8 gives 0,08 €; the pad shows a
  00 key.

### Fixed
- Repeat / Duplicate / Delete buttons no longer break words; they're round
  quick-action buttons with one-line labels.
- The pencil badge on place logos is gone (change the logo via ⋯).
- The tab bar stays visible, so the end of a list is never hidden behind it.

### Under the hood
- Database schema v4 (split lines, card details, default accounts,
  countries) with automatic upgrade from every earlier version.
- New tests: cents-first entry, debt planner, CSV parsing, countries and
  trips, month comparison, balances, debt payments, check-ins, splits,
  backup round-trip and merge, CSV import, remembered date, v3 → v4.
- CI screenshots now include German formatting with large text and
  scrolled-to-bottom views.

## 0.2.0 — Budgeting

### New
- **Plan tab**: set a budget for every category each month. Tap a category
  to set its amount, with suggestions from last month, your 3-month average,
  and what's been spent so far. Step between months with the arrows.
- **Copy last month** and **Fill with 3-month averages** to set up a month
  in one tap.
- **Roll over**: per category, unspent money (or overspending) moves into
  next month's budget.
- **Every Euro mode in full**: income you received but didn't assign carries
  into the next month; the Plan header shows what's ready to assign (or
  over-assigned). **Move money** between categories.
- **Goals**: create and edit goals to save up, build an emergency fund
  (N months of your average spending), or pay off a debt. Link a category and
  transfers there count automatically. Shows how much is needed each month
  and whether you're ahead, on pace or behind.
- **Recurring items**: salary, rent and subscriptions are added on their date,
  weekly, monthly, quarterly or yearly. Choose "Add automatically" or "Ask me
  to confirm"; items to confirm appear on Home with Confirm / Skip.
  "Repeat" on any transaction turns it into a recurring item.
- **Upcoming bills**: safe to spend subtracts recurring expenses still due
  this month.
- **Activity filters** by category, account and amount range.
- **ECB exchange rates**: when paying in another currency, Tide suggests the
  euro amount using the European Central Bank's reference rate for that day
  (one tap to use it; your bank's amount is still best).

### Changed
- "Set up your budgets" on Home now takes you to the Plan tab.
- Goal cards show real progress and pace.

### Under the hood
- Database schema v3 (recurring items, goal months) with automatic upgrade
  from 0.1.0 and 0.1.1 data.
- New tests: recurrence schedules, carry-over, Every Euro, goal pace, ECB
  parsing, budgets, recurring posting, v2 → v3 migration.

## 0.1.1 — Editing, places & settings

### New
- **Settings** (tap the avatars on Home): household name, people, budgeting
  style, categories, places, and About with the version number.
- **Manage categories and subcategories**: add, rename, change icon and
  color, reorder by dragging, move a subcategory to another category, hide,
  and delete. Deleting a category with transactions asks where to move them
  (or lets you hide it instead, keeping its history).
- **Edit transactions**: tap any transaction for its detail page, then Edit,
  Duplicate or Delete. Swipe in Activity for Edit and Delete. Notes are back.
- **Places**: a Place field right under the amount, with suggestions as you
  type, recent places, and the category filled in from your last visit.
- **Total spent per place**: Activity → Places lists every shop or vendor
  with total, visits and average, for this month, this year or all time.
  Each place has a page with a 6-month chart and all its transactions.
- **Rename and merge places** (e.g. "REWE" and "Rewe").
- **Place logos**: choose a photo, emoji or symbol, or use the automatic
  colored initial.
- **New transaction list**: one card per day with Today / Yesterday headers
  and day totals, place logos with who paid, search, and quick filters
  (All, Expenses, Income, Transfers, per person).
- The version number is shown in the app.

### Changed
- Quick Add no longer opens with the number pad: tap the amount to open it,
  tap Done, anywhere else, or scroll to close it.
- Long-press a category chip (or tap the slider button) to edit categories.

### Fixed
- Spending in a category without a budget no longer turns the background
  amber. With no budgets at all, Home shows "Spent this month" and a calm
  "Set up your budgets" card instead of a negative "safe to spend".

### Under the hood
- Database schema v2 (places) with an automatic upgrade from 0.1.0 data.
- App test suite (migration, categories, places) runs in CI next to the
  TideKit tests; CI screenshots cover the new screens and retry uploads.

## 0.1.0 — Foundation

- Xcode project for iOS 27, Liquid Glass design system and a background
  that tints with the month's budget health.
- Home (safe to spend / ready to assign, budget rings, goals, recent),
  Quick Add with multi-currency support, and a basic Activity list.
- Core Data model ready for iCloud sharing, starter categories, demo data.
- CI on GitHub's Macs: tests, build, and screenshots.
